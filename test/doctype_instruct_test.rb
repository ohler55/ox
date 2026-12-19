#!/usr/bin/env ruby
# frozen_string_literal: true

# Quotes and brackets mean nothing in a processing instruction, but inside a
# DOCTYPE they started a scan for the closing one. A valid document was refused,
# or its first elements were taken as part of the DOCTYPE.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DoctypeInstructTest < ::Test::Unit::TestCase
  class Handler < ::Ox::Sax
    attr_reader :doctypes, :elements, :errors

    def initialize
      super
      @doctypes = []
      @elements = []
      @errors = []
    end

    def doctype(value)
      @doctypes << value
    end

    def start_element(name)
      @elements << name
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_content_is_skipped
    ["it's ok", 'a="', 'a ] b', 'a [ b', 'a < b', 'a > b', 'a ]> b', "a ? b > it's", 'a?', '<!--'].each do |content|
      doctype = "x [ <?pi #{content}?> <!ELEMENT x ANY> ]"
      xml = "<!DOCTYPE #{doctype}><x/>"
      nodes = Ox.parse(xml).nodes
      assert_equal([Ox::DocType, Ox::Element], nodes.map(&:class), content)
      assert_equal(doctype, nodes[0].value, content)
      handler = sax(xml)
      assert_equal([[" #{doctype}"], [:x], []], [handler.doctypes, handler.elements, handler.errors], content)
    end
  end

  def test_elements_are_not_hidden
    xml = '<!DOCTYPE d [<?pi a="?>]><d><admin/><!-- "> ]><d> --></d>'
    assert_equal('admin', Ox.parse(xml).root.nodes[0].value)
    assert_equal(%i[d admin], sax(xml).elements)
  end

  def test_not_terminated
    ['<?pi a', '<?pi a?', '<?>', '<?'].each do |start|
      xml = "<!DOCTYPE x [ #{start} ]><x/>"
      assert_raise(Ox::ParseError, xml) { Ox.parse(xml) }
      assert_include(sax(xml).errors, 'Not Terminated: doctype not terminated', xml)
    end
  end

  private

  # One character at a time, as the '?' and the '>' can be apart.
  def sax(xml)
    chars = xml.chars
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chars.shift || raise(EOFError) }
    handler = Handler.new
    Ox.sax_parse(handler, io)
    handler
  end
end
