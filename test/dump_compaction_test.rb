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

  OPTS = { mode: :object, indent: -1, with_xml: false, with_instructions: false, with_dtd: false }.freeze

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

  # Leaves free slots of the same size for the name to move to. The expand_heap
  # option does that too, but on Ruby 3.2 it makes the heap 1.7 times larger on
  # every call.
  def compact
    strings = Array.new(50_000) { |i| "@name_of_the_regexp#{i}" }
    strings.select!.with_index { |_, i| (i % 10).zero? }
    GC.start
    GC.verify_compaction_references(toward: :empty)
  rescue NotImplementedError
    omit('GC compaction is not supported here')
  end
end
