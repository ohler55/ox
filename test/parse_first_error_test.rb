#!/usr/bin/env ruby
# frozen_string_literal: true

# Inside an element the parser went on after an error. It rescanned an
# unterminated comment or CDATA for each '<', in time growing with the square
# of the input, and replaced the error with a later one.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class ParseFirstErrorTest < ::Test::Unit::TestCase
  def test_comment_not_terminated
    e = assert_raise(Ox::ParseError) { Ox.parse('<a><!--') }
    assert_match(/comment not terminated at line 1, column 8 /, e.message)
  end

  # Each '<!--' after the first was scanned to the end again.
  def test_many_comments_not_terminated
    e = assert_raise(Ox::ParseError) { Ox.parse("<a>#{'<!--' * 10_000}") }
    assert_match(/comment not terminated at line 1, column 8 /, e.message)
  end

  def test_instruction_not_terminated
    e = assert_raise(Ox::ParseError) { Ox.parse('<a><?x y</a>') }
    assert_match(/processing instruction not terminated/, e.message)
  end

  def test_cdata_not_terminated_in_object_mode
    e = assert_raise(Ox::ParseError) { Ox.load('<a><![CDATA[ <p i="3"/></a>', mode: :object) }
    assert_match(/CDATA not terminated/, e.message)
  end

  # With skip_off the white space before the comment is text, which an Integer
  # does not take.
  def test_refused_text_before_a_comment
    e = assert_raise(Ox::ParseError) { Ox.load('<i> <!-- </i>', mode: :object, skip: :skip_off) }
    assert_match(/bad number format/, e.message)
  end

  def test_no_callbacks_after_the_first_error
    names = []
    mod = lambda { |name|
      names << name
      name
    }
    assert_raise(Ox::ParseError) { Ox.load('<a><!--<b/></a>', mode: :generic, element_key_mod: mod) }
    assert_equal(['a'], names)
  end

  # A child that a tolerant end tag closes can fail as it ends.
  def test_child_closed_by_a_tolerant_end_tag
    e = assert_raise(Ox::ParseError) { Ox.load('<i><s></i>', mode: :object, effort: :tolerant) }
    assert_match(/Corrupt parse stack/, e.message)
  end

  def test_refused_text_before_the_end_tag
    e = assert_raise(Ox::ParseError) { Ox.load('<i> </i>', mode: :object, skip: :skip_none) }
    assert_match(/bad number format/, e.message)
  end

  # The error the same document gives when it is not cut short.
  def test_prolog_inside_an_element_of_a_cut_short_document
    assert_raise(Ox::SyntaxError) { Ox.parse('<a><?xml version="1.0"?>') }
    assert_raise(Ox::SyntaxError) { Ox.parse('<a><?xml version="1.0"?></a>') }
  end
end
