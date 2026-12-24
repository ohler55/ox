#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: Ox.dump(:indent) integer overflow -> output buffer overflow.
#
# :indent was taken as an unbounded int. For a nested element the indent size
# arithmetic (depth * indent, then + overhead) overflowed int, causing the
# output buffer grow() to be skipped and fill_indent() to write past it.
# Oversized indents must now be rejected; valid ones must still work.

$: << File.join(File.dirname(__FILE__), '../lib')
$: << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DumpIndentTest < ::Test::Unit::TestCase
  def test_oversized_indent_raises
    [2**20 + 1, 2**30, 2**31 - 1].each do |ind|
      assert_raise(Ox::ParseError) do
        Ox.dump([[1]], indent: ind)
      end
    end
  end

  def test_valid_indent_still_works
    assert_nothing_raised do
      Ox.dump([[1]], indent: 4)
      Ox.dump([1], indent: 16_384) # OX_MAX_INDENT, the maximum allowed
      Ox.dump([[1]], indent: -1)   # negative == tight (no newlines)
    end
  end

  def test_indent_actually_indents
    out = Ox.dump([[1]], indent: 2)
    assert(out.include?("\n"), 'indented dump should contain newlines')
  end

  def test_indent_of_elements_stops_at_128
    doc = Ox.parse("#{'<n>' * 70}<a/><!-- c -->#{'</n>' * 70}")
    opening = (0..69).map { |depth| [depth * 2, 128].min }

    assert_equal(opening + [128, 128] + opening.reverse, indents(Ox.dump(doc, indent: 2)))
    assert_equal([0] * 142, indents(Ox.dump(doc, indent: 0)))
  end

  def test_indent_of_objects_stops_at_128
    obj = nil
    40.times { obj = [obj] }
    opening = (0..39).map { |depth| [depth * 4, 128].min }

    assert_equal(opening + [128] + opening.reverse, indents(Ox.dump(obj, indent: 4)))
    assert_equal(obj, Ox.parse_obj(Ox.dump(obj, indent: 4)))
  end

  def test_indent_over_128_is_used_for_one_level
    assert_equal([0, 200, 200, 200, 0], indents(Ox.dump([[nil]], indent: 200)))
  end

  private

  def indents(xml)
    xml.delete_prefix("\n").each_line.map { |line| line[/\A */].size }
  end
end
