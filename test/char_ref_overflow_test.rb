#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: a character reference with more digits than fit in 64 bits
# decoded as a different character instead of being refused.
#
# read_hex_uint64() and read_10_uint64() accumulated the digits into a uint64_t
# with no check, so the value wrapped modulo 2**64 and the reference decoded as
# whatever was left. Any character could be written that way, markup included,
# in text and in attribute values, with :strict effort as well:
#
#   Ox.load('<a b="&#x1000000000000003C;">&#18446744073709551676;</a>')
#   #=> b: "<", text "<"
#
# The same went for Ox.sax_parse with :convert_special. Those references are
# now treated like any other reference ox can not read.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class CharRefOverflowTest < ::Test::Unit::TestCase
  # 2**64 plus the code of a character, so each one used to come out as that
  # character. The last pair needs two wraps, the last one is hex over 16
  # digits reaching the byte for byte copy.
  REFS = ['&#x1000000000000003C;',   # <
          '&#x10000000000000026;',   # &
          '&#x10000000000000022;',   # "
          '&#18446744073709551676;', # <
          '&#36893488147419103292;', # <
          '&#x1FFFFFFFFFFFFFFFF;'].freeze

  class Collector < ::Ox::Sax
    attr_reader :texts, :attrs, :errors

    def initialize
      super
      @texts = []
      @attrs = []
      @errors = []
    end

    def text(value)
      @texts << value
    end

    def attr(_name, value)
      @attrs << value
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_load_text_keeps_the_reference
    REFS.each do |ref|
      [:strict, :tolerant].each do |effort|
        doc = Ox.load(%(<a>x#{ref}tail</a>), mode: :generic, effort: effort)
        assert_equal("x#{ref}tail", doc.nodes[0], "#{ref} #{effort}")
      end
    end
  end

  def test_load_attr_tolerant_keeps_the_reference
    REFS.each do |ref|
      doc = Ox.load(%(<a b="x#{ref}tail"/>), mode: :generic, effort: :tolerant)
      assert_equal("x#{ref}tail", doc[:b], ref)
    end
  end

  def test_load_attr_strict_raises
    REFS.each do |ref|
      assert_raise(Ox::ParseError, ref) do
        Ox.load(%(<a b="x#{ref}tail"/>), mode: :generic, effort: :strict)
      end
    end
  end

  def test_sax_keeps_the_reference
    REFS.each do |ref|
      handler = Collector.new
      Ox.sax_parse(handler, StringIO.new(%(<a b="x#{ref}tail">x#{ref}tail</a>)), convert_special: true)
      assert_equal(["x#{ref}tail"], handler.attrs, ref)
      assert_equal(["x#{ref}tail"], handler.texts, ref)
      assert_equal(2, handler.errors.size, ref)
    end
  end

  # Everything that does fit is unchanged, leading zeros and the 16 digit
  # maximum included.
  def test_references_that_fit_are_unchanged
    doc = Ox.load(%(<a b="&#x41;&#x0000000000000042;&#xE282AC;">&#65;&#x10FFFF;&#xD8A7;</a>), mode: :generic)
    assert_equal('AB€', doc[:b])
    assert_equal("A\u{10FFFF}ا", doc.nodes[0])
    assert_equal(("\xFF" * 8).b, Ox.load('<a>&#xFFFFFFFFFFFFFFFF;</a>', mode: :generic).nodes[0].b)
  end
end
