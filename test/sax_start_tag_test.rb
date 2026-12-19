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
      found = parse('<r><b a="1"/c="2">x<d/></r>', :sax_parse, smart)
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

  def test_no_read_after_the_end
    ['<body><b a="1"/c=', '<body><b a='].each do |xml|
      chunks = [xml]
      errors = [EOFError]
      io = Object.new
      io.define_singleton_method(:readpartial) { |_max| chunks.shift || raise(errors.shift || IOError) }
      handler = Events.new
      assert_nothing_raised(xml) { Ox.sax_html(handler, io) }
      assert_equal(%i[body b], handler.events.first(2), xml)
    end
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

  private

  def parse(xml, method, smart = false)
    chunks = xml.scan(/.{1,5}/m)
    io = Object.new
    io.define_singleton_method(:readpartial) { |_max| chunks.shift || raise(EOFError) }
    options = {convert_special: true, skip: :skip_none, symbolize: true}
    options[:smart] = smart if :sax_parse == method
    found = [xml, StringIO.new(xml), io].map do |input|
      handler = Events.new
      Ox.send(method, handler, input, options)
      handler
    end
    found.each { |f| assert_equal([found[0].events, found[0].errors], [f.events, f.errors]) }
    found[0]
  end
end
