#!/usr/bin/env ruby
# frozen_string_literal: true

# A callback that raised, or stack_push() at the depth limit, skipped the code
# that frees the copy of an element name of 128 bytes or more. Valgrind
# memcheck (rake test:valgrind) catches the leak.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class SaxRaiseLeakTest < ::Test::Unit::TestCase
  # Long enough for the copy to go on the heap rather than the stack.
  LONG = 'n' * 2000

  class Raiser < ::Ox::Sax
    def initialize(at)
      super()
      @at = at
    end

    def start_element(_name)
      raise 'stop' if @at == :start_element
    end

    def attr(_name, _value)
      raise 'stop' if @at == :attr
    end

    def attrs_done
      raise 'stop' if @at == :attrs_done
    end

    def end_element(_name)
      raise 'stop' if @at == :end_element
    end
  end

  def assert_raises_each_time(error, at, xml)
    5.times { assert_raise(error) { Ox.sax_parse(Raiser.new(at), xml) } }
    assert_nothing_raised { Ox.sax_parse(Raiser.new(nil), "<#{LONG}/>") }
  end

  def test_start_element_raises
    assert_raises_each_time(RuntimeError, :start_element, "<#{LONG}/>")
  end

  def test_attr_raises
    assert_raises_each_time(RuntimeError, :attr, "<#{LONG} a=\"1\"/>")
  end

  def test_attrs_done_raises
    assert_raises_each_time(RuntimeError, :attrs_done, "<#{LONG} a=\"1\"/>")
  end

  def test_end_element_raises
    assert_raises_each_time(RuntimeError, :end_element, "<#{LONG}/>")
  end

  def test_depth_limit_raises
    assert_raises_each_time(Ox::ParseError, nil, "<#{LONG}>" * 1100)
  end
end
