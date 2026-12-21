#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: Ox::Builder#instruct wrote the :version, :encoding and
# :standalone values raw, so a '"' in one of them closed the attribute and the
# rest of the value went into the document as markup.
#
#   Ox::Builder.new(indent: -1) do |b|
#     b.instruct('xml', encoding: 'UTF-8"?><injected/><?x a="')
#     b.element('r')
#   end
#   #=> "<?xml encoding=\"UTF-8\"?><injected/><?x a=\"\"?><r/>"
#
# That document holds an element the caller never asked for, and Ox.parse reads
# it back as one. These are the only three values the builder writes that it
# does not run through append_string(), so they were the only ones a '"' could
# get out of: every other attribute value, and every name, goes through the
# escape table. check_instruct_value() already asks about them before the "<?"
# and the target are written, but only about a character XML can not write at
# all, which a '"' is not.
#
# The values are attribute values in double quotes, so xml_attr_chars escapes
# them the way append_attr() escapes every other one. Nothing a declaration
# holds in practice has a character in that table, so valid output is unchanged.
# Issue #460 left the raw values of a comment, a DOCTYPE and an instruction in
# Ox.dump alone, and this is not that: none of those three has an escaped form
# to be written in, and an attribute value does.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class BuilderInstructEscapeTest < ::Test::Unit::TestCase
  BREAKOUT = %(v"?><injected/><?x a=")

  def build(&block)
    Ox::Builder.new(indent: -1, &block).force_encoding('UTF-8')
  end

  def test_value_stays_in_the_declaration
    %i[version encoding standalone].each do |key|
      xml = build do |b|
        b.instruct('xml', key => BREAKOUT)
        b.element('r')
      end
      nodes = Ox.parse(xml).nodes
      assert_equal([Ox::Element], nodes.map(&:class), xml)
      assert_equal('r', nodes[0].value.dup.force_encoding('UTF-8'), xml)
    end
  end

  def test_each_value_is_escaped
    {
      version: '<?xml version="a&amp;b&quot;c&lt;d&gt;e"?>',
      encoding: '<?xml encoding="a&amp;b&quot;c&lt;d&gt;e"?>',
      standalone: '<?xml standalone="a&amp;b&quot;c&lt;d&gt;e"?>'
    }.each do |key, want|
      assert_equal(want, build { |b| b.instruct('xml', key => %(a&b"c<d>e)) }, key.to_s)
    end
  end

  # A declaration that needs no escaping is written exactly as it was.
  def test_ordinary_declaration_unchanged
    xml = build { |b| b.instruct('xml', version: '1.0', encoding: 'UTF-8', standalone: 'yes') }
    assert_equal('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>', xml)
  end

  # pos and column report where the next write lands, so the escapes count.
  def test_counters_follow_the_escaped_size
    b = Ox::Builder.new(indent: -1)
    b.instruct('xml', version: '1&0')
    xml = b.to_s
    assert_equal('<?xml version="1&amp;0"?>', xml.dup.force_encoding('UTF-8'))
    assert_equal(xml.size, b.pos)
    assert_equal(xml.size + 1, b.column)
    assert_equal(1, b.line)
  end

  # The value is still asked about before the "<?" and the target are written,
  # so a character XML can not write leaves nothing half open behind it.
  def test_invalid_character_still_raises_first
    %i[version encoding standalone].each do |key|
      b = Ox::Builder.new(indent: -1)
      e = assert_raise(Ox::SyntaxError, key.to_s) { b.instruct('xml', key => "a\x01b") }
      assert_equal("'\\#x01' is not a valid XML character.", e.message, key.to_s)
      assert_equal('', b.to_s, key.to_s)
    end
  end

  # The encoding the builder keeps for to_s is still read from the value.
  def test_encoding_still_taken_from_the_value
    out = Ox::Builder.new(indent: -1) do |b|
      b.instruct('xml', encoding: 'UTF-8')
      b.element('r')
    end
    assert_equal(Encoding::UTF_8, out.encoding)
    assert_equal('<?xml encoding="UTF-8"?><r/>', out)
  end
end
