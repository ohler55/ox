#!/usr/bin/env ruby
# frozen_string_literal: true

# The SAX parser dropped a '?' in the content of an instruction, and did not see
# the end of one whose content ends with a '?'.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class SaxInstructQuestionMarkTest < ::Test::Unit::TestCase
  class Events < ::Ox::Sax
    attr_reader :events

    def initialize
      super
      @events = []
    end

    def text(value)
      @events << [:text, value]
    end

    def start_element(name)
      @events << [:start_element, name]
    end

    def error(message, _line, _column)
      @events << [:error, message]
    end
  end

  def test_content_is_kept
    ['echo $x ? 1 : 2;', 'a?b c', 'a="1" b ? c', 'a b?', 'a b??', 'a > b ?x>'].each do |content|
      assert_equal([[:text, content], [:start_element, :s]], events("<?pi #{content}?><s/>"), content)
    end
  end

  def test_input_that_ends_after_a_question_mark
    assert_equal([[:error, 'Not Terminated: document not terminated'], [:text, 'a b?'],
                  [:error, 'Not Terminated: instruction not terminated']], events('<?pi a b?'))
  end

  def test_content_limit
    content = "a #{'?' * 4092}"
    assert_equal([[:text, content]], events("<?pi #{content}?>"))
    assert_include(events("<?pi #{content}??>"), [:error, 'processing instruction content too large'])
  end

  private

  # Also reads one character at a time, as the '?' and the '>' can be apart.
  def events(xml)
    chars = xml.chars
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chars.shift || raise(EOFError) }
    found = [xml, io].map do |input|
      handler = Events.new
      Ox.sax_parse(handler, input, convert_special: true, smart: false, skip: :skip_none)
      handler.events
    end
    assert_equal(*found)
    found.first
  end
end
