#!/usr/bin/env ruby
# frozen_string_literal: true

# The first "?>" ends an instruction, even inside quotes. Ox looked for the
# closing quote instead, so it saw other elements than other parsers do.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class InstructTerminatorTest < ::Test::Unit::TestCase
  HIDDEN = '<doc><?pi a="?> <!-- "?><admin>true</admin><?x b=" --> "?></doc>'
  SHOWN = '<doc><?pi a="?><admin>true</admin><?x b="?></doc>'
  ELEMENTS = {
    HIDDEN => %w[doc],
    HIDDEN.tr('"', "'") => %w[doc],
    HIDDEN.sub('a="', "a=\"#{'x' * 5000}") => %w[doc],
    SHOWN => %w[doc admin],
    '<doc><?pi a="?><admin>true</admin></doc>' => %w[doc admin],
    '<doc><?pi a="1" b = \'?><admin>true</admin></doc>' => %w[doc admin],
    '<doc><?pi a="?>b="<admin/>"?></doc>' => %w[doc admin],
    HIDDEN.sub('?>', '??>') => %w[doc],
    SHOWN.sub('?>', '??>') => %w[doc admin]
  }.freeze

  class Events < ::Ox::Sax
    attr_reader :elements, :texts, :errors, :positions

    def initialize
      super
      @elements = []
      @texts = []
      @errors = []
      @positions = []
      @pos = @line = @column = nil
    end

    def start_element(name)
      @elements << name.to_s
      @positions << [@pos, @line, @column]
    end

    def text(value)
      @texts << value
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_load
    ELEMENTS.each do |xml, elements|
      %i[strict tolerant auto_define].each do |effort|
        assert_equal(elements, names(Ox.load(xml, mode: :generic, effort: effort)), "#{effort} #{xml[0, 60]}")
      end
    end
  end

  def test_load_hash
    assert_equal({ doc: { admin: 'true' } }, Ox.load(SHOWN, mode: :hash))
  end

  def test_sax_parse
    ELEMENTS.each do |xml, elements|
      [xml, StringIO.new(xml)].each { |input| assert_equal(elements, sax(input).elements, xml[0, 60]) }
    end
  end

  def test_content_is_text
    xml = '<doc><?pi a="1" b="?><s/></doc>'
    assert_equal(' a="1" b="', Ox.load(xml, mode: :generic).nodes[0].content)
    assert_equal(['a="1" b="'], sax(xml).texts)
    assert_equal([], sax(xml).errors)
    assert_equal(['a="', '"?>'], sax('<doc><?pi a="?><s/>"?></doc>').texts)
  end

  # Without quotes the value went on to the next white space.
  def test_load_value_without_quotes
    xml = '<doc><?pi a=b?><admin>true</admin> </doc>'
    assert_equal(%w[doc admin], names(Ox.load(xml, mode: :generic, effort: :auto_define)))
  end

  def test_load_tolerant_value_without_quotes
    inst = Ox.load('<doc><?pi a=b?></doc>', mode: :generic, effort: :tolerant).nodes[0]
    assert_equal({ a: 'b' }, inst.attributes)
  end

  def test_xml_declaration_is_refused
    xml = '<?xml version="1.0?><doc a="1"/>'
    e = assert_raise(Ox::ParseError) { Ox.load(xml, mode: :generic) }
    assert_match(/processing instruction not terminated/, e.message)
    handler = sax(xml)
    assert_equal(['Not Terminated: quoted value not terminated'], handler.errors)
    assert_equal([], handler.texts)
    assert_equal(%w[doc], handler.elements)
  end

  def test_xml_declaration_with_text
    handler = sax('<?xml foo?><doc/>')
    assert_equal(['foo'], handler.texts)
    assert_equal([], handler.errors)
  end

  # An empty read is taken as the end of the input, so content can be lost, but
  # it must not be read as elements.
  def test_sax_parse_empty_reads
    assert_equal(%w[doc], sax(io_of(['<doc><?pi a="1"', '', ' b="', '', ' <e/>?></doc>'])).elements)
    assert_not_equal([], sax(io_of(['<doc><?pi a="', '', 'x', '', 'y', '', '?><admin/><?x b="?></doc>'])).errors)
  end

  def test_positions_after_text
    assert_equal([[16, 4, 1]], sax("<?pi a b\nc\nd?>\n<r/>").positions)
    assert_equal([[12, 2, 1]], sax("<?pi a=\"?>\n<r/>").positions)
    assert_equal([[13, 3, 1]], sax("<?pi \na=\"?>\n<r/>").positions)
  end

  # The closing quote that is not there was looked for in the whole document.
  def test_sax_parse_does_not_read_ahead
    parts = ['<doc><?pi a="?><s/>', *(['x' * 4096] * 100), '</doc>']
    left = 0
    handler = Events.new
    handler.define_singleton_method(:start_element) { |name| left = parts.size if :s == name }
    Ox.sax_parse(handler, io_of(parts))
    assert_operator(left, :>, 90)
  end

  private

  def io_of(parts)
    io = Object.new
    io.define_singleton_method(:readpartial) { |max| parts.empty? ? raise(EOFError) : parts.shift[0, max] }
    io
  end

  def names(node, found = [])
    found << node.value if node.instance_of?(Ox::Element)
    node.nodes.each { |n| names(n, found) } if node.is_a?(Ox::Element)
    found
  end

  def sax(input)
    handler = Events.new
    Ox.sax_parse(handler, input, convert_special: true, smart: false, skip: :skip_none)
    handler
  end
end
