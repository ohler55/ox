#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: Ox::Node/Element/Instruct/Bag define value-based
# eql?/== but no hash, so equal objects did not work as Hash keys
# and did not dedupe with uniq/Set.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class HashEqlTest < ::Test::Unit::TestCase
  def test_equal_elements_hash_equally
    a = Ox::Element.new('Kid')
    a['age'] = '32'
    a << 'Pete'
    b = Ox::Element.new('Kid')
    b['age'] = '32'
    b << 'Pete'
    assert_equal(a, b)
    assert_equal(a.hash, b.hash)
    assert_equal('found', { a => 'found' }[b])
    assert_equal(1, [a, b].uniq.size)
  end

  def test_equal_nodes_and_bags_hash_equally
    assert_equal(Ox::Comment.new('hi').hash, Ox::Comment.new('hi').hash)
    assert_equal(Ox::Bag.new(:@x => 42).hash, Ox::Bag.new(:@x => 42).hash)
    assert_equal(Ox::Instruct.new('xml').hash, Ox::Instruct.new('xml').hash)
  end
end
