#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: with skip: :skip_off, the SAX parser reported white space
# before an end tag twice if the element had no child element or text before it.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'stringio'
require 'ox'

class SaxSkipOffTest < ::Test::Unit::TestCase
  class Texts < Ox::Sax
    attr_reader :seen

    def initialize
      super
      @seen = []
    end

    def text(value)
      @seen << value
    end
  end

  class Values < Ox::Sax
    attr_reader :seen

    def initialize
      super
      @seen = []
    end

    def value(value)
      @seen << value.as_s
    end
  end

  class Both < Values
    def text(value)
      @seen << [:text, value]
    end
  end

  OPTIONS = { convert_special: true, symbolize: true, smart: false, strip_namespace: false }.freeze

  def setup
    @opts = Ox.default_options
    Ox.default_options = { encoding: nil }
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_white_space_is_reported_once
    {
      '<a> </a>' => [' '],
      "<a>\n  </a>" => ["\n  "],
      "<a>\r\n</a>" => ["\r\n"],
      "<a>\r</a>" => ["\r"],
      "<a>\r\n<b/>\r\n</a>" => ["\r\n", "\r\n"],
      '<a k="v"> </a>' => [' '],
      '<a> <!-- c --> </a>' => [' ', ' '],
      '<a> <b/> </a>' => [' ', ' '],
      '<a> <b> </b> </a>' => [' ', ' ', ' '],
      '<a> x </a>' => [' x '],
      "<a>\r\nx &amp; </a>" => ["\nx & "]
    }.each { |xml, expected| assert_equal(expected, parse(Texts, xml), xml) }
  end

  def test_value
    assert_equal([' '], parse(Values, '<a> </a>'))
    assert_equal([' '], parse(Both, '<a> </a>'))
    assert_equal(['x'], parse(Both, '<a>x</a>'))
  end

  def test_blocked_and_off_elements
    %i[block off].each do |state|
      handler = Texts.new
      overlay = Ox.sax_html_overlay.merge('p' => state)
      Ox.sax_html(handler, StringIO.new('<div><p> </p>x</div>'),
                  convert_special: true, symbolize: true, skip: :skip_off, overlay: overlay)
      assert_equal(['x'], handler.seen, state.to_s)
    end
  end

  def test_other_skip_modes
    { skip_none: "\n \n", skip_return: "\n \n", skip_white: ' ' }.each do |skip, expected|
      assert_equal([expected], parse(Texts, "<a>\r\n \n</a>", skip), skip.to_s)
    end
    { skip_none: [' '], skip_return: [], skip_white: [] }.each do |skip, expected|
      assert_equal(expected, parse(Texts, '<a> <b/> </a>', skip), skip.to_s)
    end
  end

  private

  def parse(handler_class, xml, skip = :skip_off)
    handler = handler_class.new
    Ox.sax_parse(handler, StringIO.new(xml), OPTIONS.merge(skip: skip))
    handler.seen
  end
end
