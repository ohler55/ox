#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: the name of an instance variable could move when the GC
# compacted the heap in a method that Ox.dump calls.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DumpCompactionTest < Test::Unit::TestCase
  class Holder; end

  class Compacting < Regexp
    attr_accessor :callback

    def inspect
      callback.call
      '/x/'
    end
  end

  OPTS = { mode: :object, indent: -1, with_xml: false, with_instruct: false, with_dtd: false }.freeze

  def test_instance_variable_names_survive_compaction
    omit('needs GC.verify_compaction_references') unless GC.respond_to?(:verify_compaction_references)
    compacted = 0
    [false, true].product((1..5).to_a) do |circular, depth|
      regexp = Compacting.new('x')
      regexp.callback = lambda do
        compact
        compacted += 1
      end
      holder = Holder.new
      holder.instance_variable_set(:@name_of_the_regexp, regexp)
      xml = Ox.dump((1..depth).reduce(holder) { |obj, _| [{ 1 => obj }] }, OPTS.merge(circular: circular))

      assert_match(%r{ a="@name_of_the_regexp"[^>]*>/x/<}, xml)
    end
    assert_equal(10, compacted)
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
