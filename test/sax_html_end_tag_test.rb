#!/usr/bin/env ruby
# frozen_string_literal: true

# HTML ignores attributes and a '/' in an end tag. The SAX parser did not take
# </script foo> as the end of a script, so the rest of the document became its
# text. For other elements it reported a part of the end tag as text.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxHtmlEndTagTest < ::Test::Unit::TestCase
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

    def attr(name, _value)
      @events << "@#{name}"
    end

    def text(value)
      @events << value
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  RESTS = [' ', ' foo', ' foo="1"', "\nfoo = '1' bar", '/', ' /', '/foo', ' "', ' ="', ' a"b', ' <b'].freeze

  def test_every_element
    %w[script style textarea div b].each do |name|
      RESTS.each do |rest|
        found = html("<body><#{name}>x</#{name}#{rest}><p>a</p></body>")
        assert_equal([:body, name.to_sym, 'x', "/#{name}", :p, 'a', '/p', '/body'], found.events, "</#{name}#{rest}>")
        assert_equal([], found.errors, "</#{name}#{rest}>")
      end
    end
  end

  def test_white_space_before_the_name
    ['</ script>', '</ script >'].each do |tag|
      assert_equal([:body, :script, 'x', '/script', :p, '/p', '/body'], html("<body><script>x#{tag}<p></p></body>").events - [''], tag)
    end
  end

  def test_not_terminated
    ['<script>x</script foo', '<script>x</script ', '<div>x</div foo="a', '<div>x</div/'].each do |xml|
      found = html(xml)
      assert_equal(['x', 'Not Terminated: end tag not terminated'], [found.events[1], *found.errors], xml)
    end
  end

  def test_no_read_after_the_end
    ['<div>x</div foo', '<div>x</div ', '<div>x</div/', '<script>x</script foo'].each do |xml|
      handler = Events.new
      assert_nothing_raised(xml) { Ox.sax_html(handler, reader([xml], after: IOError)) }
      assert_equal(['x', 'Not Terminated: end tag not terminated'], [handler.events[1], *handler.errors], xml)
    end
  end

  def test_nul_is_not_the_end
    handler = Events.new
    Ox.sax_html(handler, reader(["<body><div>x</div \0><p>a</p></body>"]))
    assert_include(handler.events, :p)
  end

  def test_only_in_html
    [false, true].each do |smart|
      assert_equal([:r, :b, 'x', '/b', 'oo>', '/r'], parse('<r><b>x</b foo></r>', :sax_parse, smart: smart).events)
    end
    xml = '<html><b>x</b foo></html>'
    assert_equal([:html, :b, 'x', '/b', '/html'], parse(xml, :sax_parse, smart: true).events)
    assert_equal([:html, :b, 'x', '/b', '/html'], parse(xml, :sax_html, overlay: Ox.sax_html_overlay).events)
  end

  private

  def html(xml)
    parse(xml, :sax_html)
  end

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
