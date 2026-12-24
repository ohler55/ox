#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: each misplaced element in an HTML document took time for the
# whole name of the element around it, to put that name into the error message.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'stringio'
require 'ox'

class SaxLongNameTest < ::Test::Unit::TestCase
  class Errors < Ox::Sax
    attr_reader :errors

    def initialize
      super
      @errors = []
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  # An error message has at most 254 characters.
  def test_name_in_the_error
    [*1..300, 5000].each do |size|
      name    = 'n' * size
      handler = Errors.new
      Ox.sax_html(handler, StringIO.new("<#{name}><col></#{name}>"), overlay: {})
      expected = "Invalid Element: col can not be a child of a #{name} in a HTML document."
      assert_equal(expected[0, 254], handler.errors[1], size.to_s)
    end
  end

  def test_misplaced_elements_in_linear_time
    html  = "<#{'n' * 6_000_000}>#{'<col>' * 40_000}"
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Ox.sax_html(::Ox::Sax.new, StringIO.new(html), overlay: {})
    assert_operator(Process.clock_gettime(Process::CLOCK_MONOTONIC) - start, :<, 2.0)
  end
end
