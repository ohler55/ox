#!/usr/bin/env ruby
# frozen_string_literal: true

# In HTML a '/' in a start tag is the same as white space, unless a '>' follows.
# The SAX parser closed the element there and reported the rest of the tag as
# text. A start tag without its '>' made it lose the rest of the document.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxStartTagTest < ::Test::Unit::TestCase
  class Events < ::Ox::Sax
    attr_reader :events, :errors

    def initialize
      super
      @events = []
      @errors = []
    end

    def start_element(name)
      @events << name
    end

    def end_element(name)
      @events << "/#{name}"
    end

    def attr(name, value)
      @events << "#{name}=#{value}"
    end

    def text(value)
      @events << value
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  NOT_CLOSED = 'Unexpected Character: element not closed'

  def test_attributes_after_a_slash_in_html
    {
      '<img src="x"/alt="y">' => [:img, 'src=x', 'alt=y', '/img'],
      '<img/src="x" / alt="y"/>' => [:img, 'src=x', 'alt=y', '/img'],
      '<img src="x"//alt="y"/ />' => [:img, 'src=x', 'alt=y', '/img'],
      '<div/id="1"/title="2">a</div>' => [:div, 'id=1', 'title=2', 'a', '/div'],
      '<script/src="x">a < b</script>' => [:script, 'src=x', 'a < b', '/script']
    }.each do |tag, events|
      found = parse("<body>#{tag}<p>b</p></body>", :sax_html)
      assert_equal([:body, *events, :p, 'b', '/p', '/body'], found.events, tag)
      assert_equal([], found.errors, tag)
    end
  end

  def test_empty_element
    ['<b/>', '<b />', '<b/ >', '<b a="1"/>', '<b a="1" / >'].each do |tag|
      %i[sax_html sax_parse].each do |method|
        found = parse("<body>#{tag}x</body>", method)
        assert_equal([:body, :b, '/b', 'x', '/body'], found.events - ['a=1'], tag)
        assert_equal([], found.errors, tag)
      end
    end
  end

  def test_slash_in_xml
    [false, true].each do |smart|
      found = parse('<r><b a="1"/c="2">x<d/></r>', :sax_parse, smart: smart)
      assert_equal([:r, :b, 'a=1', '/b', 'c="2">x', :d, '/d', '/r'], found.events)
      assert_equal([NOT_CLOSED], found.errors)
    end
  end

  def test_missing_gt
    {
      '<b a="1" <i>x</i></b>' => [:b, 'a=1', :i, 'x', '/i', '/b'],
      '<b a="1"<i>x</i></b>' => [:b, 'a=1', :i, 'x', '/i', '/b'],
      '<b <i>x</i></b>' => [:b, :i, 'x', '/i', '/b'],
      '<b<i>x</i></b>' => [:b, :i, 'x', '/i', '/b'],
      '<b a="1"/<i>x</i>' => [:b, 'a=1', '/b', :i, 'x', '/i'],
      '<b a="1" </b>' => [:b, 'a=1', '/b']
    }.each do |xml, events|
      %i[sax_html sax_parse].each do |method|
        found = parse("<body>#{xml}<p>y</p></body>", method)
        assert_equal([:body, *events, :p, 'y', '/p', '/body'], found.events - [''], xml)
        assert_equal([NOT_CLOSED], found.errors, xml)
      end
    end
  end

  def test_question_mark
    {
      '<b a="1" ?>x</b>' => [:b, 'a=1', 'x', '/b'],
      '<b?c="1">x</b>' => [:b, 'c=1', 'x', '/b'],
      '<b a="1" c?d="2">x</b>' => [:b, 'a=1', 'c=', 'd=2', 'x', '/b']
    }.each do |xml, events|
      %i[sax_html sax_parse].each do |method|
        found = parse("<body>#{xml}<p>y</p></body>", method)
        assert_equal([:body, *events, :p, 'y', '/p', '/body'], found.events, xml)
        assert_include(found.errors, 'Unexpected Character: attribute name expected', xml)
      end
    end
    found = parse('<body><b a="1"/c?d="2">x</b></body>', :sax_html)
    assert_equal([:body, :b, 'a=1', 'c=', 'd=2', 'x', '/b', '/body'], found.events)
  end

  def test_equals_sign_after_a_slash
    found = parse('<body><br/="><i>"x"</i></body>', :sax_html)
    assert_equal([:body, :br, '/br', '=">', :i, '"x"', '/i', '/body'], found.events)
  end

  def test_equals_sign_after_the_name
    %i[sax_html sax_parse].each do |method|
      found = parse('<body><b="1" c="2">x</b><p>y</p></body>', method)
      assert_equal([:body, :b, '=1', 'c=2', 'x', '/b', :p, 'y', '/p', '/body'], found.events)
      assert_equal([], found.errors)
    end
  end

  def test_no_read_after_the_end
    {'<body><b a="1"/c=' => :b, '<body><b a=' => :b, '<body><script/src="x">' => :script, '<body><title>a' => :title}.each do |xml, name|
      handler = Events.new
      assert_nothing_raised(xml) { Ox.sax_html(handler, reader([xml], after: IOError)) }
      assert_equal([:body, name], handler.events.first(2), xml)
    end
  end

  def test_nul_is_not_the_end
    ["<b a=\0>x</b>", "<textarea>a\0"].each do |xml|
      handler = Events.new
      Ox.sax_html(handler, reader(["<body>#{xml}<p>y</p></body>"]))
      assert_include(handler.events, :p, xml)
    end
  end

  def test_slash_with_an_overlay_or_smart
    xml = '<html><img src="x"/alt="y"></html>'
    events = [:html, :img, 'src=x', 'alt=y', '/img', '/html']
    assert_equal(events, parse(xml, :sax_parse, smart: true).events)
    assert_equal(events, parse(xml, :sax_html, overlay: Ox.sax_html_overlay).events)
  end

  def test_cut_off_after_a_slash
    found = parse('<body><b a="1"/', :sax_html)
    assert_equal([:body, :b, 'a=1', '/b', '/body'], found.events)
    assert_equal([NOT_CLOSED, "Start End Mismatch: element 'body' not closed"], found.errors)
  end

  def test_lt_in_an_instruction
    found = parse('<r><?pi a="1" <b/>?><c/></r>', :sax_parse)
    assert_equal([:r, 'a=1', 'a="1" <b/>', :c, '/c', '/r'], found.events)
  end

  def test_equal_sign_without_a_value
    {
      '<a href=><b>x</b></a>' => [:a, 'href=', :b, 'x', '/b', '/a'],
      "<a href= \n><b>x</b></a>" => [:a, 'href=', :b, 'x', '/b', '/a'],
      '<a id=1 href=>x</a>' => [:a, 'id=1', 'href=', 'x', '/a'],
      '<a href=>x</a>' => [:a, 'href=', 'x', '/a']
    }.each do |tag, events|
      %i[sax_html sax_parse].each do |method|
        found = parse("<body>#{tag}<p>y</p></body>", method)
        assert_equal([:body, *events, :p, 'y', '/p', '/body'], found.events, tag)
        assert_not_include(found.errors.join, 'Mismatch', tag)
        assert_include(found.errors.join, 'attribute value not in quotes', tag)
      end
    end
  end

  def test_equal_sign_without_a_value_in_html
    {
      '<input value=>x' => [:input, 'value=', '/input', 'x'],
      '<script src=>a < b</script>' => [:script, 'src=', 'a < b', '/script']
    }.each do |tag, events|
      [{}, {overlay: Ox.sax_html_overlay}].each do |options|
        found = parse("<body>#{tag}<p>y</p></body>", :sax_html, options)
        assert_equal([:body, *events, :p, 'y', '/p', '/body'], found.events, tag)
      end
    end
  end

  # Only a '>' right after the '=' leaves the value empty.
  def test_value_without_quotes
    { 'a=x' => 'a=x', 'a=/' => 'a=/', 'a==' => 'a==', 'a=<' => 'a=<', 'a=x"' => 'a=x"' }.each do |attr, event|
      found = parse("<r><b #{attr}>y</b></r>", :sax_parse)
      assert_equal([:r, :b, event, 'y', '/b', '/r'], found.events)
    end
  end

  def test_value_without_quotes_in_an_instruction
    found = parse('<r><?pi a=>b c="1"?><b>y</b></r>', :sax_parse)
    assert_equal([:r, 'a=>b', 'c=1', :b, 'y', '/b', '/r'], found.events)
  end

  private

  # Raises EOFError once at the end, and then the error given.
  def reader(chunks, after: EOFError)
    errors = [EOFError]
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chunks.shift || raise(errors.shift || after) }
    io
  end

  def parse(xml, method, options = {})
    options = {convert_special: true, skip: :skip_none, symbolize: true}.merge(options)
    options = {smart: false}.merge(options) if :sax_parse == method
    found = [xml, StringIO.new(xml), reader(xml.scan(/.{1,5}/m))].map do |input|
      handler = Events.new
      Ox.send(method, handler, input, options)
      handler
    end
    found.each { |f| assert_equal([found[0].events, found[0].errors], [f.events, f.errors]) }
    found[0]
  end
end
