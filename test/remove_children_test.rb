#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class RemoveChildrenTest < Test::Unit::TestCase
  def element(name, *nodes)
    nodes.each_with_object(Ox::Element.new(name)) { |n, e| e << n }
  end

  def test_removes_only_the_nodes_given
    strings = Array.new(3) { +'same' }
    inner = element('same')
    top = element('top', *strings, element('same'), element('mid', inner, element('same')))

    assert_same(top, top.remove_children(strings[1], inner, nil))
    assert_equal(4, top.nodes.size)
    assert_same(strings[0], top.nodes[0])
    assert_same(strings[2], top.nodes[1])
    assert_equal([element('same')], top.nodes[3].nodes)
  end

  def test_removes_a_repeated_node_once
    child = element('child')
    top = element('top', child, element('mid', child), child)

    top.remove_children(child, child)
    assert_equal([element('mid', child), child], top.nodes)
  end

  def test_leaves_frozen_nodes_alone_without_a_child
    top = element('top', 'text')
    top.nodes.freeze

    assert_same(top, top.remove_children)
    assert_same(top, top.remove_children(nil))
  end

  def test_time_is_linear
    small = Array.new(40) { time_to_remove_half(1000) }.sum
    large = Array.new(3) { time_to_remove_half(40_000) }.min

    assert_operator(large, :<, 8 * small)
  end

  def time_to_remove_half(count)
    top = Ox::Element.new('top')
    count.times { top << Ox::Element.new('e') }
    half = top.nodes.last(count / 2)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    top.remove_children(*half)
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  end
end
