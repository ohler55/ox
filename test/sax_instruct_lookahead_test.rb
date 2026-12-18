#!/usr/bin/env ruby
# frozen_string_literal: true

# The SAX parser read up to 4095 characters past the end of an instruction that
# has no content. It reported them as content that is too large, and read them
# again for the next instruction.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxInstructLookaheadTest < ::Test::Unit::TestCase
  TOO_LARGE = 'processing instruction content too large'

  class Events < ::Ox::Sax
    attr_reader :events

    def initialize
      super
      @events = []
    end

    def instruct(target)
      @events << [:instruct, target]
    end

    def end_instruct(target)
      @events << [:end_instruct, target]
    end

    def attr(name, value)
      @events << [:attr, name, value]
    end

    def text(value)
      @events << [:text, value]
    end

    def error(message, _line, _column)
      @events << [:error, message]
    end
  end

  def test_instruction_without_content
    text = 'x' * 5000
    ["<a><?page?>#{text}</a>", "<a><?page ?>#{text}</a>"].each do |xml|
      assert_equal([[:instruct, 'page'], [:end_instruct, 'page'], [:text, text]], events(xml), xml[0, 20])
    end
  end

  # The content is not needed, so nothing may look for its end.
  def test_unterminated_instruction
    ['<?x?', '<?x ?', '<?x a="1"?', "<?x a = '1' ?", '<?x a=1?', '<?x>', '<?x a=1>'].each do |start|
      found = events("#{start}<b/>#{'x' * 5000}")
      assert_not_include(found, [:error, TOO_LARGE], start)
      assert_include(found, [:error, 'Not Terminated: instruction not terminated'], start)
    end
  end

  def test_content_that_is_not_attributes
    { 'b c' => [], 'a/b="1"' => [], 'a<b="1"' => [], 'a="1" b c' => [[:attr, :a, '1']],
      "a= '>' b" => [[:attr, :a, '>']] }.each do |content, attrs|
      assert_equal([[:instruct, 'x'], *attrs, [:text, content], [:end_instruct, 'x']], events("<?x #{content}?>"), content)
    end
  end

  def test_content_cut_off_by_the_end_of_the_input
    ['b ', 'b c', 'a="1" b '].each { |content| assert_include(events("<?x #{content}"), [:text, content]) }
  end

  def test_empty_read_in_the_content
    ['', 'a="1" '].each do |attrs|
      found = parse(io_of(["<?x #{attrs}hello", '', ' world?>']))
      assert_equal([:text, "#{attrs}hello world"], found.assoc(:text))
    end
  end

  def test_empty_read_in_a_valid_instruction
    [['<?x a=', '"1>2"?>'], ['<?x a = ', "'1>2'?>"], ['<?x a="1"?', '>'], ['<?x?', '>']].each do |start, rest|
      found = parse(io_of(["<a>#{start}", '', "#{rest}tail</a>"]))
      assert_equal(events("<a>#{start}#{rest}tail</a>"), found, start)
    end
  end

  def test_long_content_is_still_an_error
    ["a=\"#{'x' * 5000}\"", "a=\"1\"#{' ' * 5000}", "a b#{'x' * 5000}", "a=\"#{'x' * 5000}"].each do |content|
      assert_include(events("<?x #{content}?>"), [:error, TOO_LARGE], content[0, 10])
    end
  end

  # A handler that raises stops the parse, so a long token may not be read first.
  def test_long_content_is_reported_before_the_rest_is_read
    [' ', 'a', 'a="x', 'a=x'].each do |start|
      parts = ["<?x #{start}", *([start[-1] * 4096] * 100)]
      handler = Events.new
      handler.define_singleton_method(:error) { |message, _line, _column| raise(message) }
      assert_raise_message(TOO_LARGE) { Ox.sax_parse(handler, io_of(parts)) }
      assert_operator(parts.size, :>, 90, start)
    end
  end

  private

  def io_of(parts)
    io = Object.new
    io.define_singleton_method(:readpartial) { |max| parts.empty? ? raise(EOFError) : parts.shift[0, max] }
    io
  end

  def parse(input)
    handler = Events.new
    Ox.sax_parse(handler, input, convert_special: true, smart: false, skip: :skip_none)
    handler.events
  end

  def events(xml)
    found = [xml, StringIO.new(xml)].map { |input| parse(input) }
    assert_equal(*found)
    found.first
  end
end
