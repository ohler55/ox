#!/usr/bin/env ruby
# frozen_string_literal: true

# The SAX parser bounded DOCTYPE nesting only by MAX_PROLOG (32767), far more
# native frames than a Fiber stack holds, so a ~12 KB document of nested '['
# or '<' crashed the process instead of raising Ox::ParseError.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxDoctypeDepthTest < Test::Unit::TestCase
  DEEP = 12_000

  class Handler < ::Ox::Sax
    attr_reader :doctypes

    def initialize
      super
      @doctypes = []
    end

    def doctype(value)
      @doctypes << value
    end
  end

  def parse_in_fiber(xml)
    handler = Handler.new
    Fiber.new { Ox.sax_parse(handler, StringIO.new(xml)) }.resume
    handler
  end

  def test_deep_square_brackets_raise_in_fiber
    assert_raise(Ox::ParseError) { parse_in_fiber("<!DOCTYPE x #{'[' * DEEP}>") }
  end

  def test_deep_angle_brackets_raise_in_fiber
    assert_raise(Ox::ParseError) { parse_in_fiber("<!DOCTYPE x #{'<' * DEEP}>") }
  end

  def test_shallow_nesting_still_parses
    xml = "<!DOCTYPE x #{'[' * 100}#{']' * 100}><r/>"
    assert_equal([" x #{'[' * 100}#{']' * 100}"], parse_in_fiber(xml).doctypes)
  end
end
