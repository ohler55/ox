#!/usr/bin/env ruby
# frozen_string_literal: true

# The SAX parser reports the first 4095 characters of an instruction that is not
# attributes. It read the rest of a longer one as part of the document, so
# elements inside it were reported, and elements after it could be lost.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxInstructLongTest < ::Test::Unit::TestCase
  TOO_LARGE = 'processing instruction content too large'
  NOT_TERMINATED = 'Not Terminated: instruction not terminated'
  LONG = 'x' * 5000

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
      @elements << name
      @positions << [@pos, @line, @column]
    end

    def text(value)
      @texts << value
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_elements
    ["b c #{LONG}<no/>", "b c #{LONG}<!-- ", "a=\"#{LONG}\" b c", "a=\"#{LONG}&lt;\" b <no/>", "a#{LONG} b", "a#{LONG}"].each do |content|
      found = parse("<r><?pi #{content}?><s/>tail</r>")
      assert_equal(%i[r s], found.elements, content[0, 8])
      assert_equal([content[0, 4095].sub('&lt;', '<'), 'tail'], found.texts, content[0, 8])
      assert_equal([TOO_LARGE], found.errors, content[0, 8])
    end
  end

  # The "?>" can be on either side of where the content is cut off.
  def test_around_the_limit
    (4090..4100).each do |size|
      ['x', '?'].each do |last|
        content = "b #{'x' * (size - 3)}#{last}"
        found = parse("<r><?pi #{content}?><s/>tail</r>")
        assert_equal(%i[r s], found.elements, "#{size} #{last}")
        assert_equal([content[0, 4095], 'tail'], found.texts, "#{size} #{last}")
        assert_equal(size < 4095 ? [] : [TOO_LARGE], found.errors, "#{size} #{last}")
      end
    end
  end

  def test_not_terminated
    assert_equal([NOT_TERMINATED], parse('<?pi b c').errors)
    ["b c #{LONG}", "a=\"#{LONG}\" b c"].each do |content|
      found = parse("<r><?pi #{content}<s/></r>")
      assert_equal(%i[r s], found.elements, content[0, 8])
      assert_equal([TOO_LARGE, NOT_TERMINATED], found.errors, content[0, 8])
    end
  end

  # Word writes instructions like this one, without a "?>".
  def test_html_from_word
    xml = "<html><body><?xml:namespace prefix = o ns = \"urn:x\" />#{'<p>text</p>' * 1000}<div>last</div></body></html>"
    assert_include(parse(xml).elements, :div)
    handler = Events.new
    Ox.sax_html(handler, xml)
    assert_include(handler.elements, :div)
  end

  # As in XML, the first "?>" ends it, even if that was written for another one.
  def test_ended_by_a_later_instruction
    found = parse("<r><?pi b c #{LONG}<no/><?z k=\"1\"?><s/></r>")
    assert_equal(%i[r s], found.elements)
    assert_equal([TOO_LARGE], found.errors)
  end

  def test_not_terminated_in_linear_time
    xml = "<r>#{"<?x b c #{LONG}" * 2000}</r>"
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Ox.sax_parse(::Ox::Sax.new, xml)
    assert_operator(Process.clock_gettime(Process::CLOCK_MONOTONIC) - start, :<, 2.0)
  end

  def test_empty_read_before_the_end
    parts = ['<r><?pi b c?', '', '><s/>tail</r>']
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| parts.shift || raise(EOFError) }
    handler = Events.new
    Ox.sax_parse(handler, io)
    assert_equal(%i[r s], handler.elements)
    assert_equal(['b c?', 'tail'], handler.texts)
  end

  def test_position_after_it
    xml = "<?pi b\nc#{LONG}\n?>\n<r/>"
    assert_equal([[xml.index('<r/>') + 1, 4, 1]], parse(xml).positions)
  end

  private

  def parse(xml)
    chunks = xml.scan(/.{1,7}/m)
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chunks.shift || raise(EOFError) }
    found = [xml, StringIO.new(xml), io].map do |input|
      handler = Events.new
      Ox.sax_parse(handler, input, convert_special: true, smart: false, skip: :skip_none)
      handler
    end
    found.each { |f| assert_equal([found[0].elements, found[0].texts, found[0].errors], [f.elements, f.texts, f.errors]) }
    found[0]
  end
end
