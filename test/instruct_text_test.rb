#!/usr/bin/env ruby
# frozen_string_literal: true

# The content of an instruction can be any text up to the "?>". Ox took some as
# attributes and ended the instruction too early, or refused the document.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class InstructTextTest < ::Test::Unit::TestCase
  # A '>' in a value without quotes.
  GREATER_THAN = ['$a = $b->c; echo "<b>";', "$a = ['b'=>1];", '$a = $b->c;', "a=x>#{'y' * 5000}", 'a=', '='].freeze
  # In HTML the next tag shows that these have ended.
  ONLY_ATTRIBUTES = ['a=x><s/>', 'b="1" a=x><s/> c="2"', 'a=x ? <s/>'].freeze
  # A '?' without a '>' after it.
  QUESTION_MARK = ['$a = $b ? 1 : 2;', '$a = $b ?? "<b>";', 'a="1"?', 'a="1"?b="2"', '?', '??', '?a', '? ',
                   "? #{'y' * 5000}"].freeze
  LIMIT = 4095

  class Events < ::Ox::Sax
    attr_reader :elements, :texts, :attrs, :errors, :ends

    def initialize
      super
      @elements = []
      @texts = []
      @attrs = []
      @errors = []
      @ends = []
      @pos = @line = @column = nil
    end

    def attr(name, value)
      @attrs << [name, value]
    end

    def text(value)
      @texts << value
    end

    def start_element(name)
      @elements << name
      @ends << [@pos, @line, @column]
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_sax
    (GREATER_THAN + QUESTION_MARK + ONLY_ATTRIBUTES).each do |content|
      xml = "<div><?php #{content}?><p/></div>"
      (ONLY_ATTRIBUTES.include?(content) ? %i[sax_parse] : %i[sax_parse sax_html]).each do |method|
        handler = sax(xml, method)
        assert_equal(%i[div p], handler.elements, content)
        assert_equal([content[0, LIMIT]], handler.texts, content)
        assert_equal([xml.index('<p/>') + 1, 1, xml.index('<p/>') + 1], handler.ends.last, content)
      end
    end
  end

  def test_sax_attributes_before_the_text
    assert_equal([[:b, '1']], sax('<?pi b="1" a=x>y?>').attrs)
    assert_equal([[:a, '1'], [:b, 'x']], sax('<?pi a="1" b=x ? c="2"?>').attrs)
    assert_equal([], sax('<?pi a="1"??>').errors)
  end

  def test_sax_only_attributes
    handler = sax(%(<?pi a="1>?" b=x c='2' d=y?><r/>))
    assert_equal([[:a, '1>?'], [:b, 'x'], [:c, '2'], [:d, 'y']], handler.attrs)
    assert_equal([], handler.texts)
    assert_equal(%i[r], handler.elements)
  end

  def test_sax_only_attributes_after_text
    handler = sax('<?php $a = $b->c; ?><?pi a="1"?><r/>')
    assert_equal([[:a, '1']], handler.attrs)
    assert_equal(['$a = $b->c; '], handler.texts)
  end

  # The '>' or the '?' comes after the longest content that is reported.
  def test_sax_past_the_limit
    ["a=\"#{'x' * 4089}\"? <b/>", "a=\"1\"?#{' ' * 4090}<b/>", "a=\"#{'x' * 4093}\" ? <b/>", "a=#{'x' * 4094}><b/>",
     "a=\"#{'x' * 9000}\" b=x><b/>"].each do |content|
      handler = sax("<r><?php #{content}?><s/></r>")
      assert_equal(%i[r s], handler.elements, "#{content[0, 8]} #{content.size}")
      assert_equal([content[0, LIMIT]], handler.texts)
      assert_include(handler.errors, 'processing instruction content too large')
    end
  end

  # An empty read can lose content, but it must not be read as elements.
  def test_sax_empty_read
    ['$a = $b->c;', '$a = $b ? 1 : 2;', '$a = $b ? ', 'a="1"? b'].each do |start|
      %i[sax_parse sax_html].each do |method|
        parts = ["<div><?php #{start}", '', ' echo "<b/>"; ?><p/></div>']
        io = Object.new
        io.define_singleton_method(:readpartial) { |max| parts.empty? ? raise(EOFError) : parts.shift[0, max] }
        handler = Events.new
        Ox.send(method, handler, io, convert_special: true, skip: :skip_none, symbolize: true)
        assert_equal(%i[div p], handler.elements, start)
      end
    end
  end

  # PHP's short echo tag has no target, so all of it is text. XML needs a target.
  def test_sax_short_echo_tag
    ['= $u->name ', '= "<b/>" ', '=$x', '=', '= $a ? 1 : 2 ', "= #{'y' * 5000} "].each do |content|
      %i[sax_parse sax_html].each do |method|
        handler = sax("<div><?#{content}?><p/></div>", method)
        assert_equal(%i[div p], handler.elements, content)
        assert_equal([content[0, LIMIT]], handler.texts.reject(&:empty?), content)
        assert_equal([], handler.attrs, content)
        errors = method == :sax_parse ? ['Invalid Format: instruction has no target'] : []
        errors << 'processing instruction content too large' if content.size > LIMIT
        assert_equal(errors, handler.errors, "#{method} #{content[0, 20]}")
      end
    end
  end

  # Empty reads lose no more of it than of the same content after <?php.
  def test_sax_short_echo_tag_empty_reads
    [['<div><?= $x', '', ' <b/>', '', ' ?><p/></div>'], ['<div><?= $x', '', ' echo 1; ?><p/></div>']].each do |parts|
      %i[sax_parse sax_html].each do |method|
        echo, php = [parts, parts.map { |part| part.sub('<?=', '<?php') }].map do |list|
          input = list.dup
          io = Object.new
          io.define_singleton_method(:readpartial) { |max| input.empty? ? raise(EOFError) : input.shift[0, max] }
          handler = Events.new
          Ox.send(method, handler, io, convert_special: true, skip: :skip_none, symbolize: true)
          handler
        end
        assert_equal(%i[div p], echo.elements, parts.inspect)
        texts = php.texts.reject(&:empty?).map { |text| "= #{text}" }
        assert_equal(texts, echo.texts.reject(&:empty?), parts.inspect)
      end
    end
  end

  # The read ahead goes past the '>' in $u->name.
  def test_sax_short_echo_tag_empty_reads_after_an_arrow
    parts = ['<div><?= $u->name', '', ' <b/>', '', ' ?><p/></div>']
    io = Object.new
    io.define_singleton_method(:readpartial) { |max| parts.empty? ? raise(EOFError) : parts.shift[0, max] }
    handler = Events.new
    Ox.sax_html(handler, io, convert_special: true, skip: :skip_none, symbolize: true)
    assert_equal(%i[div p], handler.elements)
  end

  # It stops at the "?>", so a slow IO does not hold back the text.
  def test_sax_short_echo_tag_reads_no_further_than_its_end
    parts = ['<div><?= $x ?>', '<p/>', '</div>']
    left = nil
    io = Object.new
    io.define_singleton_method(:readpartial) { |max| parts.empty? ? raise(EOFError) : parts.shift[0, max] }
    handler = Events.new
    handler.define_singleton_method(:text) { |_value| left ||= parts.dup }
    Ox.sax_html(handler, io, convert_special: true, skip: :skip_none, symbolize: true)
    assert_equal(['<p/>', '</div>'], left)
  end

  # Without a '=' it is not an echo tag.
  def test_sax_no_target_and_no_equals_sign
    ['<div><?><p/></div>', '<div><?/x><p/></div>'].each do |html|
      assert_equal(%i[div p], sax(html, :sax_html).elements, html)
    end
  end

  # A handler that raises stops the parse before the rest is read.
  def test_sax_short_echo_tag_too_large
    parts = ['<?=', *(['x' * 4096] * 100)]
    io = Object.new
    io.define_singleton_method(:readpartial) { |max| parts.empty? ? raise(EOFError) : parts.shift[0, max] }
    handler = Events.new
    handler.define_singleton_method(:error) do |message, _line, _column|
      raise(message) if message.include?('too large')
    end
    assert_raise_message('processing instruction content too large') { Ox.sax_html(handler, io) }
    assert_operator(parts.size, :>, 90)
  end

  def test_sax_short_echo_tag_smart
    handler = Events.new
    Ox.sax_parse(handler, '<html><body><?= $x ?></body></html>', smart: true, skip: :skip_none, symbolize: true)
    assert_equal([[], ['= $x ']], [handler.errors, handler.texts.reject(&:empty?)])
  end

  # The parser goes on from where it took the instruction to end.
  def test_sax_without_an_end
    ['a=x>', 'a="1"?', '? ', 'a="1" ? >', '? >'].each do |content|
      handler = sax("<r><?pi #{content}<s/><?pi #{content}<t/></r>")
      assert_equal(%i[r s t], handler.elements, content)
      assert_equal([], handler.texts.reject(&:empty?), content)
    end
  end

  # As in XML, the first "?>" ends it, even if that was written for another one.
  def test_sax_ended_by_a_later_instruction
    ['a=x>', 'a="1"? '].each do |content|
      handler = sax("<r><?pi #{content}<p/><?z k='1'?><s/></r>")
      assert_equal(%i[r s], handler.elements, content)
      assert_equal("#{content}<p/><?z k='1'", handler.texts.first, content)
    end
  end

  # The "?>" of a later instruction is not the end of these.
  def test_sax_before_another_instruction
    ['<?pi a="1" ? >', '<?pi ? >', "<?pi a=\"1\"?#{' ' * 5000}>",
     '<?xml version=1.0>', '<?xml version="1.0"? >'].each do |start|
      handler = sax("#{start}<r><?pi b='2'?></r>")
      assert_equal(%i[r], handler.elements, start)
      assert_include(handler.attrs, [:b, '2'], start)
    end
  end

  def test_sax_html_only_attributes
    ONLY_ATTRIBUTES.each do |content|
      handler = sax("<div><?pi #{content}?><p/></div>", :sax_html)
      assert_equal(%i[div s p], handler.elements, content)
      assert_include(handler.attrs, [:a, 'x'], content)
    end
    # The "?>" after the next tag is not the end of the first one.
    handler = sax('<div><?pi a="1" ?/><p/><?php echo 1 ?></div>', :sax_html)
    assert_equal(%i[div p], handler.elements)
    assert_equal(['/>', 'echo 1 '], handler.texts)
  end

  def test_sax_html_without_an_end
    ['$a=x>', '@a=x>', '$a="1" ?/>', '$a="1" ? >'].each do |content|
      handler = sax("<div><?pi #{content}<p/><?php echo 1 ?><br/></div>", :sax_html)
      assert_equal(%i[div p br], handler.elements, content)
      assert_equal(['echo 1 '], handler.texts.grep(/echo/), content)
    end
  end

  def test_load
    (GREATER_THAN + QUESTION_MARK + ONLY_ATTRIBUTES).each do |content|
      assert_equal([" #{content}", {}], load_instruct(content, :strict), content)
    end
    QUESTION_MARK.grep(/\A(a="1"|\?)/).each do |content|
      %i[tolerant auto_define].each do |effort|
        assert_equal([" #{content}", {}], load_instruct(content, effort), "#{effort} #{content}")
      end
    end
  end

  def test_load_value_without_quotes
    assert_equal([' a=x b="1"', {}], load_instruct('a=x b="1"', :strict))
    %i[tolerant auto_define].each do |effort|
      assert_equal([nil, { a: 'x', b: '1' }], load_instruct('a=x b="1"', effort))
    end
  end

  def test_load_single_quotes
    assert_equal([nil, { a: '1', b: '2' }], load_instruct(%(a="1" b='2'), :strict))
  end

  def test_load_without_white_space_after_the_target
    ['<r><?pi??></r>', '<r><?pi?a?></r>', '<r><?pi? <e/>?></r>'].each do |xml|
      %i[strict tolerant auto_define].each do |effort|
        assert_raise(Ox::ParseError, "#{effort} #{xml}") { Ox.load(xml, mode: :generic, effort: effort) }
      end
    end
  end

  # An instruction needs a target in XML.
  def test_load_short_echo_tag
    %i[strict tolerant auto_define].each do |effort|
      assert_raise(Ox::ParseError, effort.to_s) { Ox.load('<r><?= $a ?></r>', mode: :generic, effort: effort) }
    end
  end

  def test_load_hash
    assert_equal({ r: { s: 't' } }, Ox.load('<r><?pi a=x ? b?><s>t</s></r>', mode: :hash, effort: :strict))
  end

  # These two have only attributes.
  def test_declarations_are_refused
    ['<?xml version=1.0?><r/>', '<?xml version="1.0"??><r/>', '<?xml ??><r/>', '<?ox version=1.0?><r/>',
     '<?ox version="1.0"??><r/>'].each do |xml|
      assert_raise(Ox::ParseError, xml) { Ox.load(xml, mode: :generic, effort: :strict) }
    end
    ['<?xml version="1.0"??><p/>', '<?xml version=?><p/>', '<?xml version=1.0> ?><p/>'].each do |xml|
      %i[sax_parse sax_html].each do |method|
        handler = sax(xml, method)
        assert_include(handler.errors, 'Not Terminated: instruction not terminated', xml)
        assert_equal([], handler.texts.grep(/version/), xml)
        assert_equal(%i[p], handler.elements, xml)
      end
    end
  end

  private

  def load_instruct(content, effort)
    nodes = Ox.load("<r><?php #{content}?><s/></r>", mode: :generic, effort: effort).nodes
    assert_equal([Ox::Instruct, Ox::Element], nodes.map(&:class), content)
    [nodes[0].content, nodes[0].attributes]
  end

  # Also reads one character at a time, as the '?' and the '>' can be apart.
  def sax(xml, method = :sax_parse)
    chars = xml.chars
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chars.shift || raise(EOFError) }
    found = [xml, io].map do |input|
      handler = Events.new
      Ox.send(method, handler, input, convert_special: true, skip: :skip_none, symbolize: true)
      handler
    end
    %i[elements texts attrs errors ends].each { |name| assert_equal(*found.map(&name), xml[0, 60]) }
    found.first
  end
end
