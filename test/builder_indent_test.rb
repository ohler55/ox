#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: a large :indent overflowed the int count of indent spaces in
# Ox::Builder. Depending on the compiler, the Builder then crashed, wrote the
# memory past its table of spaces into its file, or lost the indent.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'tempfile'
require 'ox'

class BuilderIndentTest < ::Test::Unit::TestCase
  NAMES = %w[a b c d e].freeze
  # The Builder writes at most 128 spaces of indent.
  PAD = "\n#{' ' * 128}".freeze
  EXPECTED = "<a>#{PAD}<b>#{PAD}<c>#{PAD}<d>#{PAD}<e/>#{PAD}</d>#{PAD}</c>#{PAD}</b>\n</a>\n".freeze

  def nest(builder)
    NAMES.each { |name| builder.element(name) }
    NAMES.size.times { builder.pop }
    builder
  end

  def test_large_indent_is_capped
    [128, 1000, 2**30, 2**31 - 1].each do |indent|
      assert_equal(EXPECTED, nest(Ox::Builder.new(indent: indent)).to_s, "indent: #{indent}")
    end
  end

  def test_large_indent_set_later_is_capped
    b = Ox::Builder.new(indent: 2)
    b.indent = 2**30
    assert_equal(EXPECTED, nest(b).to_s)
  end

  def test_large_indent_in_a_file_is_capped
    Tempfile.create(['builder_indent', '.xml']) do |f|
      f.close
      b = nest(Ox::Builder.file(f.path, indent: 2**30))
      b.close
      assert_equal(EXPECTED.bytesize, File.size(f.path))
      assert_equal(EXPECTED, File.read(f.path))
      assert_equal(EXPECTED.bytesize, b.pos)
    end
  end
end
