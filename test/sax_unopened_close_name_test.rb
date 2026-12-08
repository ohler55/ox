#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: the element name reported for a close tag that was never
# opened.
#
# read_element_end() measured that name as a distance from the read position,
# but by the time it does so buf_next_non_white() and buf_get() have already
# moved that position past the white space between the name and the '>'. The
# length was therefore the name plus its own terminator plus that white space,
# so "</b   >" reached start_element and end_element as :"b\u0000  " instead of
# :b and a handler matching on names did not recognise the element.
#
# The name is NUL terminated in the parse buffer by then, which the lines
# around it already count on (the error message formats it with %s, and
# nv_same_name() and ox_hint_find() both take it as a C string), so strlen() is
# what measures it.

$: << File.join(File.dirname(__FILE__), '../lib')
$: << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxUnopenedCloseNameTest < ::Test::Unit::TestCase
  class Names < ::Ox::Sax
    attr_reader :names, :errors

    def initialize
      super
      @names = []
      @errors = []
    end

    def start_element(name)
      @names << [:start, name]
    end

    def end_element(name)
      @names << [:end, name]
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def parse(xml, opts = {})
    handler = Names.new
    Ox.sax_parse(handler, StringIO.new(xml), opts)
    handler
  end

  # The gate: on develop these come back as :"b\u0000", :"b\u0000     " and
  # :"b\u0000".
  def test_space_before_close
    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]], parse('<a></b ></a>').names)
  end

  def test_spaces_before_close
    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]], parse('<a></b      ></a>').names)
  end

  def test_newline_before_close
    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]], parse("<a></b\n></a>").names)
  end

  def test_not_symbolized
    assert_equal([[:start, 'a'], [:start, 'b'], [:end, 'b'], [:end, 'a']],
                 parse('<a></b   ></a>', symbolize: false).names)
  end

  def test_html
    handler = Names.new
    Ox.sax_html(handler, StringIO.new('<div></span   ></div>'))

    assert_equal([[:start, :div], [:start, :span], [:end, :span], [:end, :div]], handler.names)
  end

  # The byte after the close tag is the last one read, or there is none.
  def test_close_at_the_end_of_the_input
    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]], parse("<a></b>\n").names)
    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]], parse('<a></b   >').names)
  end

  # Everything below must keep working.

  def test_no_white_before_close
    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]], parse('<a></b></a>').names)
  end

  def test_the_mismatch_is_still_reported
    errors = parse('<a></b   ></a>').errors

    assert_equal(1, errors.length)
    assert(errors.first.include?("element 'b' closed but not opened"), errors.first)
  end

  def test_matching_close_is_unchanged
    handler = parse('<a><b></b   ></a>')

    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]], handler.names)
    assert_equal([], handler.errors)
  end

  def test_namespace_stripped_close
    assert_equal([[:start, :a], [:start, :b], [:end, :b], [:end, :a]],
                 parse('<a></ns:b   ></a>', strip_namespace: '*').names)
  end
end
