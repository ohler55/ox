#!/usr/bin/env ruby
# frozen_string_literal: true

# If a document was cut off, the SAX parser read the IO again after its end. An
# IO that raises then made the parser raise, and a terminal waited for more.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'tempfile'
require 'test/unit'
require 'ox'

class SaxReadAfterEndTest < ::Test::Unit::TestCase
  class Events < ::Ox::Sax
    attr_reader :events

    def initialize
      super
      @events = []
    end

    %i[instruct end_instruct doctype comment cdata text start_element end_element attr error].each do |name|
      define_method(name) { |*args| @events << [name, *args] }
    end
  end

  # Each reader gives the text, then the end, and raises if it is read again.
  class Partial
    def initialize(text)
      @parts = [text, nil]
    end

    def readpartial(_max)
      raise(IOError, 'read after the end') if @parts.empty?

      @parts.shift || raise(EOFError)
    end
  end

  class Read
    def initialize(text)
      @parts = [text, nil]
    end

    def read(_max)
      raise(IOError, 'read after the end') if @parts.empty?

      @parts.shift
    end
  end

  XML = %(<?xml version="1.0"?>\n<!DOCTYPE r SYSTEM "r.dtd">\n<r a="1" b='2'>\n<!-- c --><![CDATA[d]]><?pi e="f" g?>&amp;<s t="u"/>x</r >\n)
  HTML = %(<!DOCTYPE html><html><script src="a">b < c</script><title>d</title><p class=e>x &lt; y</p ><br/></html>)

  def test_cut_off_at_each_place
    {XML => :sax_parse, HTML => :sax_html}.each do |text, method|
      (1..text.size).each do |size|
        cut = text[0, size]
        expected = parse(method, cut)
        [Partial, Read].each do |reader|
          assert_equal(expected, parse(method, reader.new(cut)), cut)
        end
      end
    end
  end

  # A File is read by its descriptor, so text added in a callback shows a second read.
  def test_file
    Tempfile.create('ox') do |file|
      file.write('<!DOCTYPE r')
      file.close
      handler = Events.new
      handler.define_singleton_method(:error) do |*args|
        super(*args)
        File.write(file.path, '><r/>', mode: 'a')
      end
      File.open(file.path) { |io| parse(:sax_parse, io, handler) }
      assert_equal(%i[error doctype], handler.events.map(&:first))
    end
  end

  private

  def parse(method, input, handler = Events.new)
    Ox.send(method, handler, input, convert_special: true, skip: :skip_none, symbolize: true)
    handler.events
  end
end
