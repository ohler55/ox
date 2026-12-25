#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: a newline in an attribute value was lost in other parsers.
#
# An XML parser reads a literal tab, newline, or return in an attribute value
# as a space. Only a character reference keeps it, and ox could not write one.
# See issue #386.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'tempfile'
require 'test/unit'
require 'ox'

class AttrWhitespaceTest < ::Test::Unit::TestCase
  VALUE = "Expected: 1\n\tActual: \"2\"\r\n"
  ESCAPED = 'Expected: 1&#xA;&#x9;Actual: &quot;2&quot;&#xD;&#xA;'
  PRESERVED = "Expected: 1\n\tActual: &quot;2&quot;\r\n"

  def setup
    @defaults = Ox.default_options
  end

  def teardown
    Ox.default_options = @defaults
  end

  def element(text = nil)
    el = Ox::Element.new('failure')
    el[:message] = VALUE
    el << text if text
    el
  end

  def test_preserve_is_the_default
    assert_equal(:preserve, Ox.default_options[:attr_whitespace])
    assert_equal(%(\n<failure message="#{PRESERVED}"/>\n), Ox.dump(element))
  end

  def test_dump_escape
    assert_equal(%(\n<failure message="#{ESCAPED}"/>\n), Ox.dump(element, attr_whitespace: :escape))
  end

  def test_dump_escape_reads_back
    xml = Ox.dump(element, attr_whitespace: :escape)

    assert_equal(VALUE, Ox.parse(xml)[:message])
  end

  def test_text_is_not_changed
    xml = Ox.dump(element("a\n\tb"), attr_whitespace: :escape)

    assert_equal(%(\n<failure message="#{ESCAPED}">a\n\tb</failure>\n), xml)
  end

  def test_default_option
    Ox.default_options = { attr_whitespace: :escape }

    assert_equal(:escape, Ox.default_options[:attr_whitespace])
    assert_equal(%(\n<failure message="#{ESCAPED}"/>\n), Ox.dump(element))
    assert_equal(%(<failure message="#{ESCAPED}"/>\n), build(Ox::Builder.new))
    assert_equal(%(\n<failure message="#{PRESERVED}"/>\n), Ox.dump(element, attr_whitespace: :preserve))
    assert_equal(%(<failure message="#{PRESERVED}"/>\n), build(Ox::Builder.new(attr_whitespace: :preserve)))
  end

  def build(builder)
    builder.element('failure', message: VALUE)
    builder.close
    builder.to_s
  end

  def test_builder
    assert_equal(%(<failure message="#{PRESERVED}"/>\n), build(Ox::Builder.new))
    assert_equal(%(<failure message="#{ESCAPED}"/>\n), build(Ox::Builder.new(attr_whitespace: :escape)))
  end

  # The newline is no longer in the output, so the element stays on one line.
  def test_builder_position
    b = Ox::Builder.new(attr_whitespace: :escape)
    b.element('failure', message: VALUE)

    assert_equal(1, b.line)
    assert_equal(%(<failure message="#{ESCAPED}").length, b.pos)
  end

  def test_builder_file_and_io
    Tempfile.create('ox_attr_whitespace') do |f|
      Ox::Builder.file(f.path, attr_whitespace: :escape) { |b| b.element('failure', message: VALUE) }

      assert_equal(%(<failure message="#{ESCAPED}"/>\n), File.binread(f.path))
    end
    Tempfile.create('ox_attr_whitespace') do |f|
      Ox::Builder.io(f, attr_whitespace: :escape) { |b| b.element('failure', message: VALUE) }

      assert_equal(%(<failure message="#{ESCAPED}"/>\n), File.binread(f.path))
    end
  end

  # Long enough to go through the word at a time copy and to grow the buffer.
  def test_long_value
    value = "0123456789abc\n" * 5000
    el = Ox::Element.new('e')
    el[:a] = value
    escaped = value.gsub("\n", '&#xA;')

    assert_equal(%(\n<e a="#{escaped}"/>\n), Ox.dump(el, attr_whitespace: :escape))
    b = Ox::Builder.new(attr_whitespace: :escape)
    b.element('e', a: value)
    b.close

    assert_equal(%(<e a="#{escaped}"/>\n), b.to_s)
  end

  def test_unknown_value
    assert_raise(Ox::ParseError) { Ox.dump(element, attr_whitespace: :other) }
    assert_raise(Ox::ParseError) { Ox::Builder.new(attr_whitespace: true) }
    assert_raise(Ox::ParseError) { Ox.default_options = { attr_whitespace: 'escape' } }
  end
end
