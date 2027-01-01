#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: Ox::Sax::Value#as_i returned 0 for a lone sign, and
# #as_f silently accepted text that is not a float at all ("abc" => 0.0,
# "1.5junk" => 1.5), while #as_i already raised Ox::ArgError for a bad digit.

$: << File.join(File.dirname(__FILE__), '../lib')
$: << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxAsInvalidTest < ::Test::Unit::TestCase
  def sax_value(meth, s)
    handler = Class.new(::Ox::Sax) do
      attr_reader :got

      def initialize(meth)
        super()
        @meth = meth
      end

      def attr_value(_name, value)
        @got = value.send(@meth)
      end
    end.new(meth)
    Ox.sax_parse(handler, StringIO.new(%(<top v="#{s}"/>)))
    handler.got
  end

  def test_as_i_rejects_a_lone_sign
    assert_raise(Ox::ArgError) { sax_value(:as_i, '+') }
    assert_raise(Ox::ArgError) { sax_value(:as_i, '-') }
    assert_equal(7, sax_value(:as_i, '7'))
    assert_equal(-7, sax_value(:as_i, '-7'))
    assert_raise(Ox::ArgError) { sax_value(:as_i, '7x') }
  end

  def test_as_f_rejects_invalid_text
    ['abc', '1.5junk', '1.5 2', '+', ' '].each do |s|
      assert_raise(Ox::ArgError, s) { sax_value(:as_f, s) }
    end
  end

  def test_as_f_reads_finite_values
    assert_equal(1.5, sax_value(:as_f, '1.5'))
    assert_equal(-0.25, sax_value(:as_f, '-0.25'))
    assert_equal(1000.0, sax_value(:as_f, '1e3'))
    assert_equal(1.5, sax_value(:as_f, " 1.5 \n"))
    assert_equal(1.5, sax_value(:as_f, '1.5&#xD;'))
    assert_equal(1.5, sax_value(:as_f, '1&#46;5'))
    assert_nil(sax_value(:as_f, ''))
  end

  def test_as_f_reads_non_finite_values
    %w[Inf INF inf Infinity 1e999].each do |s|
      assert_equal(Float::INFINITY, sax_value(:as_f, s), s)
      assert_equal(-Float::INFINITY, sax_value(:as_f, "-#{s}"), s)
    end
    %w[NaN nan].each { |s| assert_predicate(sax_value(:as_f, s), :nan?) }
  end
end
