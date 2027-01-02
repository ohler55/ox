#!/usr/bin/env ruby
# frozen_string_literal: true

# The parser takes text 8 bytes at a time and copies it only when a part of it
# has to change. Try each piece at every offset in those 8 bytes, and around
# the end of the 4096 byte buffer the copy starts in.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class ParseTextRunTest < Test::Unit::TestCase
  PADS = [*0..16, *4078..4098].freeze
  PIECES = [
    '', ' ', '  ', ' !', "\n", "\r", "\r\n", "\t", " \n ", "\n  ", '&amp;', ' &lt; ', "\u007f",
    "\u3042", "\u0080", "\u00a0", "\u00a6", "\u00bc"
  ].freeze
  TAILS = ['', 'b', "b  c\nd"].freeze

  def setup
    @opts = Ox.default_options
    Ox.default_options = {
      encoding: 'UTF-8', no_empty: false, symbolize_keys: true, convert_special: true, effort: :strict,
      strip_namespace: false, element_key_mod: nil, attr_key_mod: nil, with_cdata: false
    }
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_skip_white
    each_text { |text| assert_text(text.gsub(/[ \t\r\n]+/, ' '), text, :skip_white) }
  end

  def test_other_skip_modes
    [:skip_none, :skip_return, :skip_off].each do |skip|
      each_text { |text| assert_text(text.gsub(/\r\n?/, "\n"), text, skip) }
    end
  end

  def test_space_entity
    each_pad do |pad|
      { ' &#32;' => '  ', '&#32;  ' => ' ', "\n&#32; \n " => '  ', '&#13; ' => "\n " }.each do |piece, expected|
        assert_text("#{pad}#{expected}b", "#{pad}#{piece}b", :skip_white)
      end
      assert_text("#{pad}    b", "#{pad} &#32;  b", :skip_none)
    end
  end

  def test_long_text_after_a_change
    [4094, 4095, 9000].product([4090, 4094, 4095, 20_000]).each do |before, after|
      text = "#{'a' * before}\n#{'b' * after}"
      assert_text("#{text.tr("\n", ' ')}&", "#{text}&amp;", :skip_white)
      assert_text("#{text}&", "#{text}&amp;", :skip_none)
    end
  end

  def test_markup_after_text
    each_pad do |pad|
      xml = "<a>#{pad}<b>#{pad}</b>#{pad}<!--c-->#{pad}<c/></a>"
      assert_equal(xml, Ox.dump(Ox.load(xml, mode: :generic, skip: :skip_white), indent: -1, with_xml: false))
    end
  end

  def test_error_position
    each_pad do |pad|
      assert_parse_error("invalid character at line 2, column #{pad.size + 6} ", "<a>\n<b>#{pad}\u001f</b></a>")
      assert_parse_error("document not terminated at line 2, column #{pad.size + 5} ", "<a>\n<b>#{pad}")
      assert_parse_error("Not terminated coded char. at line 2, column #{pad.size + 6} ", "<a>\n<b>#{pad}&</b>")
    end
  end

  def test_object_mode
    each_pad { |pad| assert_equal([pad, 12, 1.5], Ox.load("<a><s>#{pad}</s><i>12</i><f>1.5</f></a>", mode: :object)) }
  end

  def test_text_not_closed
    each_pad { |pad| assert_parse_error('Text not closed', "<a><s>#{pad}<i>12</i></s></a>", :object) }
  end

  private

  def each_pad
    PADS.each { |n| yield("x#{'a' * n}") }
  end

  def each_text
    PIECES.product(TAILS).each do |piece, tail|
      yield("#{piece}b#{tail}")
      each_pad { |pad| yield(pad + piece + tail) }
    end
  end

  def assert_parse_error(message, xml, mode = :generic)
    e = assert_raise(Ox::ParseError) { Ox.load(xml, mode: mode, skip: :skip_white) }
    assert_include(e.message, message)
  end

  def assert_text(expected, text, skip)
    nodes = Ox.load("<a>#{text}</a>", mode: :generic, skip: skip).nodes
    message = "#{skip} #{text.size} #{text[/.{0,12}\z/m].inspect}"
    assert_equal([expected.gsub('&amp;', '&').gsub('&lt;', '<')], nodes, message)
  end
end
