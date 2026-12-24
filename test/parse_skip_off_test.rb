#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: with skip: :skip_off, white space before an end tag was added
# twice if the element had no child element before it.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class ParseSkipOffTest < ::Test::Unit::TestCase
  def setup
    @opts = Ox.default_options
    Ox.default_options = {
      encoding: nil, no_empty: false, symbolize_keys: true, convert_special: true, effort: :strict,
      strip_namespace: false, element_key_mod: nil, attr_key_mod: nil, with_cdata: false
    }
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_dump_gives_the_same_document
    [
      '<a> </a>', "<a>\n</a>", "<a>\n  \t</a>", '<a k="v"> </a>',
      '<a> <b/> </a>', '<a> <b> </b> </a>', '<a> x <b/> </a>', '<a> x </a>',
      '<a><!--cc--> </a>', '<a> <!--cc--> </a>', '<a> <![CDATA[x]]> </a>', '<a> <?pi x?> </a>'
    ].each do |xml|
      assert_equal(xml, Ox.dump(load_xml(xml, :generic), indent: -1, with_xml: false))
    end
  end

  def test_limited_mode
    { '<a> </a>' => [' '], '<a><!--cc--> </a>' => [' '], '<a> <!--cc--> </a>' => [' ', ' '] }.each do |xml, nodes|
      assert_equal(nodes, load_xml(xml, :limited).nodes, xml)
    end
  end

  def test_hash_mode
    {
      '<a> </a>' => { a: ' ' },
      '<a k="v"> </a>' => { a: [{ k: 'v' }, ' '] },
      '<a> <b> </b> </a>' => { a: [' ', { b: ' ' }, ' '] },
      '<a> <!-- c --> </a>' => { a: [' ', ' '] }
    }.each { |xml, expected| assert_equal(expected, load_xml(xml, :hash), xml) }
    assert_equal({ a: ' ' }, load_xml('<a k="v"> </a>', :hash_no_attrs))
  end

  def test_other_skip_modes
    { skip_none: ["\r\n"], skip_return: ["\n"], skip_white: [] }.each do |skip, nodes|
      assert_equal(nodes, load_xml("<a>\r\n</a>", :generic, skip).nodes, skip.to_s)
    end
  end

  private

  def load_xml(xml, mode, skip = :skip_off)
    Ox.load(xml, mode: mode, skip: skip)
  end
end
