#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: generic mode did not mark the nodes Array of an open element.
# Once more than 16 are open the helper stack is on the heap, so compaction could
# move an Array while the parser still used its old address.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class GenLoadGcTest < ::Test::Unit::TestCase
  DEPTH = 40
  # An old copy of the address on the C stack can pin the Array. Which of these
  # leave one depends on the build of Ruby and Ox.
  ATTR_COUNTS = [6, 12, 18, 24, 30].freeze

  def test_nodes_of_open_elements_survive_compaction
    omit('needs GC.verify_compaction_references') unless GC.respond_to?(:verify_compaction_references)
    compacted = 0
    mod = lambda do |name|
      if 'compact' == name
        compact
        compacted += 1
      end
      name
    end
    ATTR_COUNTS.product(%i[generic limited]) do |cnt, mode|
      xml = deep_document(cnt)
      expected = Ox.dump(Ox.load(xml, mode: mode, element_key_mod: nil), indent: -1)
      assert_equal(expected, Ox.dump(Ox.load(xml, mode: mode, element_key_mod: mod), indent: -1), "#{cnt} #{mode}")
    end
    assert_equal(ATTR_COUNTS.size * 2, compacted)
  end

  private

  def deep_document(attr_count)
    attrs = (1..attr_count).map { |i| %( a#{i}="v") }.join
    "#{"<n#{attrs}>text" * DEPTH}<compact/>#{'<leaf/>text</n>' * DEPTH}"
  end

  def compact
    # Ruby 3.2 renamed double_heap to expand_heap.
    if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2')
      GC.verify_compaction_references(expand_heap: true, toward: :empty)
    else
      GC.verify_compaction_references(double_heap: true, toward: :empty)
    end
  rescue NotImplementedError
    omit('GC compaction is not supported here')
  end
end
