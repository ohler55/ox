#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox::Builder.new allocated the builder before it checked the options, so a bad
# option left the builder allocated. rake test:valgrind sees whether it is freed.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class BuilderOptionLeakTest < ::Test::Unit::TestCase
  def test_bad_option
    assert_raise(Ox::ParseError) { Ox::Builder.new(indent: 'x') }
    assert_raise(Ox::ParseError) { Ox::Builder.new(size: 'x') }
    assert_raise(TypeError) { Ox::Builder.new(1) }
    assert_raise(RangeError) { Ox::Builder.new(indent: 2**40) }
    assert_raise(RangeError) { Ox::Builder.new(size: 2**70) }
  end
end
