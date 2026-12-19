#!/usr/bin/env ruby
# frozen_string_literal: true

# Each attribute name at the start of a line made the line one too small, for
# the attribute and for everything after it.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxLineTest < ::Test::Unit::TestCase
  class Lines < ::Ox::Sax
    attr_reader :lines, :contents, :errors

    def initialize
      super
      @lines = []
      @contents = []
      @errors = []
      @line = @column = nil
    end

    def start_element(name)
      @lines << [name, @line, @column]
    end

    def attr(name, _value)
      @lines << [name, @line, @column]
    end

    %i[text comment cdata doctype].each do |kind|
      define_method(kind) { |_value| @contents << [kind, @line] }
    end

    def error(_message, line, column)
      @errors << [line, column]
    end
  end

  def test_attributes_at_the_start_of_a_line
    assert_equal([[:r, 1, 1], [:a, 2, 3], [:b, 3, 3], [:s, 5, 2], [:c, 6, 3], [:d, 6, 9], [:t, 7, 1]],
                 parse(%(<r\na="1"\nb="2"\n>\n <s\nc="3" d="4"/>\n<t/></r>)).lines)
  end

  def test_instruction_attributes_at_the_start_of_a_line
    assert_equal([[:version, 2, 9], [:encoding, 3, 10], [:r, 5, 1]],
                 parse(%(<?xml\nversion="1.0"\nencoding="UTF-8"\n?>\n<r/>)).lines)
  end

  def test_error_after_them
    assert_equal([[5, 1]], parse(%(<r\na="1"\nb="2">\n\n</x></r>)).errors.first(1))
  end

  def test_content_that_starts_with_a_newline
    {text: "\nx", comment: "<!--\nx-->", cdata: "<![CDATA[\nx]]>"}.each do |kind, content|
      assert_equal([[kind, 1]], parse(%(<r a="1">#{content}</r>)).contents.first(1))
      assert_equal([[kind, 2]], parse(%(<r\na="1">#{content}</r>)).contents.first(1))
    end
    assert_equal([[:doctype, 2]], parse(%(<?xml version="1.0"?>\n<!DOCTYPE\nr>\n<r/>), :skip_white).contents.first(1))
  end

  def test_error_in_text_that_starts_with_a_newline
    assert_equal([2], parse("<r>\n&bad;</r>").errors.map(&:first))
  end

  private

  def parse(xml, skip = :skip_none)
    chunks = xml.scan(/.{1,3}/m)
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chunks.shift || raise(EOFError) }
    found = [xml, StringIO.new(xml), io].map do |input|
      handler = Lines.new
      Ox.sax_parse(handler, input, skip: skip, convert_special: true, smart: false, symbolize: true)
      handler
    end
    found.each { |f| assert_equal([found[0].lines, found[0].contents, found[0].errors], [f.lines, f.contents, f.errors]) }
    found[0]
  end
end
