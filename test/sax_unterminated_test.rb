#!/usr/bin/env ruby
# frozen_string_literal: true

# Each comment or CDATA that was not terminated scanned to the end of the
# document before it backed up, so a run of them took time growing with the
# square of the input. A later one now stops early, with the same events.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class SaxUnterminatedTest < ::Test::Unit::TestCase
  class Recorder < ::Ox::Sax
    attr_reader :events

    def initialize
      super
      @events = []
      @pos = nil
      @line = nil
      @column = nil
    end

    def at
      [@pos, @line, @column]
    end

    def start_element(name)
      @events << [:start, name, *at]
    end

    def end_element(name)
      @events << [:end, name, *at]
    end

    def attr(name, value)
      @events << [:attr, name, value, *at]
    end

    def attrs_done
      @events << [:attrs_done, *at]
    end

    def instruct(target)
      @events << [:instruct, target, *at]
    end

    def end_instruct(target)
      @events << [:end_instruct, target, *at]
    end

    def comment(value)
      @events << [:comment, value, *at]
    end

    def cdata(value)
      @events << [:cdata, value, *at]
    end

    def text(value)
      @events << [:text, value, *at]
    end

    def error(message, line, column)
      @events << [:error, message, line, column]
    end
  end

  class Chunks
    def initialize(chunks)
      @chunks = chunks
    end

    def readpartial(_max)
      @chunks.shift
    end
  end

  LATER_ONES = [[:start, :a, 1, 1, 1],
                [:attrs_done, 1, 1, 1],
                [:error, 'Not Terminated: comment not terminated', 1, 9],
                [:comment, 'x', 4, 1, 4],
                [:start, :b, 9, 1, 9],
                [:attrs_done, 9, 1, 9],
                [:end, :b, 12, 1, 12],
                [:error, 'Not Terminated: comment not terminated', 1, 18],
                [:comment, 'y', 13, 1, 13],
                [:text, '>z', 18, 1, 17],
                [:error, 'Not Terminated: CDATA not terminated', 1, 30],
                [:cdata, 'c', 20, 1, 20],
                [:start, :d, 30, 1, 30],
                [:attrs_done, 30, 1, 30],
                [:end, :d, 33, 1, 33],
                [:error, 'Not Terminated: CDATA not terminated', 1, 44],
                [:cdata, 'e', 34, 1, 34],
                [:text, '>f', 44, 1, 43],
                [:end, :a, 46, 1, 46]].freeze

  ACROSS_LINES = [[:start, :a, 1, 1, 1],
                  [:attrs_done, 1, 1, 1],
                  [:error, 'Not Terminated: comment not terminated', 3, 1],
                  [:comment, "x\n", 5, 2, 1],
                  [:start, :b, 11, 3, 1],
                  [:attrs_done, 11, 3, 1],
                  [:end, :b, 14, 3, 4],
                  [:error, 'Not Terminated: comment not terminated', 5, 1],
                  [:comment, "y\n", 16, 4, 1],
                  [:text, '>z ', 22, 5, 0],
                  [:end, :a, 25, 5, 1]].freeze

  READ_AGAIN = [[:start, :a, 1, 1, 1],
                [:attrs_done, 1, 1, 1],
                [:error, 'Not Terminated: comment not terminated', 1, 8],
                [:comment, '', 4, 1, 4],
                [:instruct, 'x', 8, 1, 8],
                [:attr, :a, '?><!--<-->', 14, 1, 14],
                [:attrs_done, 14, 1, 14],
                [:text, %(a="), 11, 1, 11],
                [:end_instruct, 'x', 11, 1, 11],
                [:comment, '<', 41, 1, 41],
                [:error, "Start End Mismatch: element 'a' not closed", 1, 49],
                [:end, :a, 49, 1, 49]].freeze

  EMPTY_READ = [[:start, :a, 1, 1, 1],
                [:attrs_done, 1, 1, 1],
                [:error, 'Not Terminated: comment not terminated', 1, 8],
                [:comment, '', 4, 1, 4],
                [:comment, '<x', 8, 1, 8],
                [:text, '', 18, 1, 18],
                [:end, :a, 17, 1, 17]].freeze

  def events(io)
    h = Recorder.new
    Ox.sax_parse(h, io)
    h.events
  end

  # Ox::Sax itself has no active callbacks, so only the parse is timed.
  def seconds(io)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Ox.sax_parse(::Ox::Sax.new, io)
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  end

  def test_later_ones_stop_where_they_did
    assert_equal(LATER_ONES, events('<a><!--x<b/><!--y>z<![CDATA[c<d/><![CDATA[e>f</a>'))
    assert_equal(ACROSS_LINES, events("<a>\n<!--x\n<b/>\n<!--y\n>z\n</a>"))
  end

  # The bad attribute sends the instruction back to be read as text, and the
  # value it was converted to put a "-->" where the first scan saw none.
  def test_instruction_read_again_as_text
    assert_equal(READ_AGAIN, events('<a><!--<?x a="?><!--<&#45;&#45;&gt;" b ?></a>'))
  end

  # An empty read is not the end, so the rest still ends the second comment.
  def test_empty_read
    assert_equal(EMPTY_READ, events(Chunks.new(['<a><!--<!--<x', '', '--></a>'])))
  end

  def test_comments_not_terminated_in_linear_time
    assert_operator(seconds("<a>#{'<!--' * 100_000}</a>"), :<, 2.0)
  end

  def test_cdata_not_terminated_in_linear_time
    assert_operator(seconds("<a>#{'<![CDATA[' * 50_000}</a>"), :<, 2.0)
  end

  def test_with_instructions_read_again_in_linear_time
    assert_operator(seconds("<a>#{'<!--<?x b ?>' * 40_000}</a>"), :<, 2.0)
  end

  # A NUL byte stops the scan short of the end, which a String never has.
  def test_before_a_nul_byte_in_linear_time
    xml = "<a>#{'<!--' * 100_000}\0</a>"
    assert_operator(seconds(Chunks.new(xml.scan(/.{1,4096}/m))), :<, 2.0)
  end
end
