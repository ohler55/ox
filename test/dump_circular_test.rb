#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DumpCircularTest < Test::Unit::TestCase
  OPTS = { mode: :object, indent: -1, with_xml: false, with_instructions: false, with_dtd: false, circular: true }.freeze

  def test_ids_follow_the_order_of_the_objects
    str = +'s'
    array = [str, [1], str]
    array << array

    assert_equal('<a i="1"><s i="2">s</s><a i="3"><i>1</i></a><p i="2"/><p i="1"/></a>', Ox.dump(array, OPTS))
  end

  def test_many_objects
    arrays = Array.new(5000) { |i| [i] }
    xml = Ox.dump([arrays, arrays.reverse], OPTS)
    first, second = Ox.load(xml, mode: :object, circular: true)

    assert_equal(arrays, first)
    assert_equal(5000, second.size)
    first.reverse.zip(second) { |a, b| assert_same(a, b) }
  end

  def test_dump_works_after_an_error
    array = ['s']
    3.times do
      assert_raise(Ox::SyntaxError) { Ox.dump([array, array, "bad \x01"], OPTS) }
      assert_equal('<a i="1"><a i="2"><s i="3">s</s></a><p i="2"/></a>', Ox.dump([array, array], OPTS))
    end
  end
end
