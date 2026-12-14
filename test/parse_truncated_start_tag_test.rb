#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'tempfile'
require 'test/unit'
require 'ox'

class ParseTruncatedStartTagTest < ::Test::Unit::TestCase
  def test_load_after_element_name
    assert_unterminated { Ox.load('<a ', mode: :hash, effort: :strict) }
  end

  def test_load_after_quoted_attribute
    [:strict, :tolerant, :auto_define].each do |effort|
      assert_unterminated { Ox.load('<a b="c"', mode: :generic, effort: effort) }
    end
  end

  def test_load_after_attribute_without_value
    assert_unterminated { Ox.load('<a b ', mode: :hash_no_attrs, effort: :tolerant) }
  end

  def test_load_after_unquoted_attribute
    assert_unterminated { Ox.load('<a b=c ', mode: :limited, effort: :auto_define) }
  end

  def test_parse_after_quoted_attribute
    saved = Ox.default_options
    Ox.default_options = {mode: :generic, effort: :strict}
    assert_unterminated { Ox.parse('<a b="c"') }
  ensure
    Ox.default_options = saved
  end

  def test_load_file_after_quoted_attribute
    Tempfile.create('ox-start-tag') do |file|
      file.write('<a b="c"')
      file.close
      assert_unterminated { Ox.load_file(file.path, mode: :object, effort: :strict) }
    end
  end

  private

  def assert_unterminated
    err = assert_raise(Ox::ParseError) { yield }
    assert_match(/invalid format, document not terminated/, err.message)
  end
end
