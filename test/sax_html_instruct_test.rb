#!/usr/bin/env ruby
# frozen_string_literal: true

# HTML ends an instruction at the first '>', and Word writes ones without a
# "?>". The SAX parser took the next 4095 characters as their content, so the
# elements in them were lost.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxHtmlInstructTest < ::Test::Unit::TestCase
  class Events < ::Ox::Sax
    attr_reader :events, :errors

    def initialize
      super
      @events = []
      @errors = []
    end

    def instruct(target)
      @events << "<?#{target}"
    end

    def end_instruct(_target)
      @events << '?>'
    end

    def attr(name, value)
      @events << "#{name}=#{value}"
    end

    def text(value)
      @events << value
    end

    def start_element(name)
      @events << name
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_ends_at_the_first_gt
    {
      '<?xml:namespace prefix = "o" ns = "urn:x" />' => ['<?xml:namespace', 'prefix=o', 'ns=urn:x', '?>'],
      '<?IMPORT NAMESPACE="t" IMPLEMENTATION="#x">' => ['<?IMPORT', 'NAMESPACE=t', 'IMPLEMENTATION=#x', '?>'],
      '<?xml version="1.0" >' => ['<?xml', 'version=1.0', '?>'],
      '<?foo />' => ['<?foo', '?>']
    }.each do |instruct, events|
      found = html("#{instruct}<p>a</p><?z k=\"1\"?>")
      assert_equal([:html, *events, :p, 'a', '<?z', 'k=1', '?>'], found.events, instruct)
      assert_equal([], found.errors, instruct)
    end
  end

  # This is how Word writes it. The missing quotes are an error as in an element.
  def test_value_without_quotes
    ['prefix = o />', 'prefix=o>'].each do |content|
      found = html("<?xml:namespace #{content}<p>a</p>")
      assert_equal([:html, '<?xml:namespace', 'prefix=o', '?>', :p, 'a'], found.events, content)
      assert_equal(1, found.errors.size, content)
    end
  end

  def test_others_still_end_at_the_question_mark
    {
      '<?php if ($a > 1) ?>' => ['<?php', 'if ($a > 1) ', '?>'],
      '<?php $a = $b > 1 ?>' => ['<?php', '$a=$b', '$a = $b > 1 ', '?>'],
      '<?php echo "<br />" ?>' => ['<?php', 'echo "<br />" ', '?>'],
      '<?php if($a = b() > 0) { ?>' => ['<?php', 'if($a=b()', 'if($a = b() > 0) { ', '?>'],
      '<?php if($a = b() > 0) echo "<b>" ?>' => ['<?php', 'if($a=b()', 'if($a = b() > 0) echo "<b>" ', '?>'],
      %q(<?php echo'class="a">' ?>) => ['<?php', "echo'class=a", %q(echo'class="a">' ), '?>'],
      '<? $a = $b > 1; echo "<b>" ?>' => ['<?$a', '=$b', '= $b > 1; echo "<b>" ', '?>'],
      '<? $a > 1 and f("<b>") ?>' => ['<?$a', '> 1 and f("<b>") ', '?>'],
      '<?1 > 0 and f("<b>") ?>' => ['<?1', '> 0 and f("<b>") ', '?>'],
      '<?python a = b > 0 and c < 1 ?>' => ['<?python', 'a=b', 'a = b > 0 and c < 1 ', '?>'],
      '<?python a = b > 0 ?>' => ['<?python', 'a=b', 'a = b > 0 ', '?>'],
      '<?note a="1" /> b ?>' => ['<?note', 'a=1', 'a="1" /> b ', '?>'],
      '<?note a="1" b > c ?>' => ['<?note', 'a=1', 'a="1" b > c ', '?>'],
      '<?note a="1>2" ?>' => ['<?note', 'a=1>2', '?>'],
      '<?note?>' => ['<?note', '?>'],
      '<?note ?>' => ['<?note', '?>']
    }.each do |instruct, events|
      found = html("#{instruct}<p>a</p>")
      assert_equal([:html, *events, :p, 'a'], found.events, instruct)
      assert_equal([], found.errors.grep(/terminated/), instruct)
    end
  end

  # The "?>" or the next tag can be far away.
  def test_long_text_after_the_gt
    content = "a=\"1\" >#{'x' * 4087}"
    assert_equal([:html, '<?note', 'a=1', content, '?>', :p, 'a'], html("<?note #{content}?><p>a</p>").events)
    text = 'x' * 5000
    assert_equal([:html, '<?note', 'a=1', '?>', text, :p, 'a'], html("<?note a=\"1\" />#{text}<p>a</p>").events)
  end

  # The '>' is taken as the value, so this has to stay an error.
  def test_no_value
    assert_not_equal([], html('<?note a=><p>a</p>').errors.grep(/terminated/))
  end

  def test_only_in_html
    xml = '<%s><?pi a="1"/><p>a</p>?><b/></%s>'
    assert_equal([:r, '<?pi', 'a=1', 'a="1"/><p>a</p>', '?>', :b], parse(format(xml, 'r', 'r'), :sax_parse).events)
    assert_equal([:html, '<?pi', 'a=1', 'a="1"/><p>a</p>', '?>', :b], parse(format(xml, 'html', 'html'), :sax_parse).events)
    assert_equal([:html, '<?pi', 'a=1', '?>', :p, 'a', '?>', :b], parse(format(xml, 'html', 'html'), :sax_parse, smart: true).events)
    assert_equal([:r, '<?pi', 'a=1', 'a="1"/><p>a</p>', '?>', :b], parse(format(xml, 'r', 'r'), :sax_parse, smart: true).events)
  end

  private

  def html(body)
    parse("<html>#{body}</html>", :sax_html)
  end

  def parse(xml, method, options = {})
    chunks = xml.scan(/.{1,5}/m)
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chunks.shift || raise(EOFError) }
    options = {smart: false}.merge(options) if :sax_parse == method
    found = [xml, StringIO.new(xml), io].map do |input|
      handler = Events.new
      Ox.send(method, handler, input, {convert_special: true, skip: :skip_none, symbolize: true}.merge(options))
      handler
    end
    found.each { |f| assert_equal([found[0].events, found[0].errors], [f.events, f.errors]) }
    found[0]
  end
end
