#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: ox_parse_body() reads one top level entity after another and
# never looked at what was already parsed. A second root element reaches
# add_element() with the helper stack empty, the branch that writes pi->obj, so
# the root that was already parsed went out with it:
#
#   Ox.parse('<a>first</a><b>second</b>').name   #=> "b"
#   Ox.load('<i>1</i><i>2</i>', mode: :object)   #=> 2
#
# The earlier root was dropped with no error in any effort, while Ox.sax_parse
# reported "multiple top level elements" for the same bytes all along, so one
# document read two ways came back as two different documents. It is a syntax
# error now.
#
# An empty helper stack is what marks the case. A prolog, comment or DOCTYPE
# leaves its Ox::Document on the stack for the rest of the parse, hash mode
# leaves its top there, and the block form hands each top level entity over on
# its own, so those three collect every root and are untouched.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class MultiRootTest < ::Test::Unit::TestCase
  XML = '<a>first</a><b>second</b>'

  class Collector < ::Ox::Sax
    attr_reader :errors

    def initialize
      super
      @errors = []
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_a_second_root_is_an_error
    e = assert_raise(Ox::ParseError) { Ox.parse(XML) }
    assert_match(/multiple top level elements/, e.message)
  end

  # pi->obj is written the same way in object mode.
  def test_object_mode_answers_the_same_way
    e = assert_raise(Ox::ParseError) { Ox.load('<i>1</i><i>2</i>', mode: :object) }
    assert_match(/multiple top level elements/, e.message)
  end

  # What the sax parser said about it all along.
  def test_the_sax_parser_agrees
    handler = Collector.new
    Ox.sax_parse(handler, StringIO.new(XML))
    assert_equal(1, handler.errors.grep(/multiple top level elements/).size, handler.errors.inspect)
  end

  # The document is on the stack for the whole parse and every root goes into
  # it, so there is nothing to drop and nothing to refuse.
  def test_a_document_that_holds_them_all_is_unchanged
    assert_equal([Ox::Element, Ox::Element], Ox.parse(%(<?xml version="1.0"?>#{XML})).nodes.map(&:class))
    assert_equal([Ox::Comment, Ox::Element, Ox::Element], Ox.parse("<!--c-->#{XML}").nodes.map(&:class))
    doc = Ox.parse("<!DOCTYPE x>#{XML}")
    assert_equal([Ox::DocType, Ox::Element, Ox::Element], doc.nodes.map(&:class))
    assert_equal(%w[a b], doc.nodes[1, 2].map(&:name))
  end

  # test_tolerant in tests.rb reads an HTML page with a trailing element this
  # way, behind a doctype.
  def test_a_tolerant_html_page_is_unchanged
    xml = "<!doctype HTML>\n<html><body>x</body></html>\n<ps>after thought</ps>\n"
    doc = Ox.load(xml, mode: :generic, effort: :tolerant)
    assert_equal([Ox::DocType, Ox::Element, Ox::Element], doc.nodes.map(&:class))
  end

  # Hash mode merges every top level entity into the one Hash it returns, so
  # none of them is replaced.
  def test_hash_mode_is_unchanged
    assert_equal({a: [{x: '1'}], b: [{y: '2'}]}, Ox.load('<a x="1"/><b y="2"/>', mode: :hash))
    assert_equal({a: %w[one two]}, Ox.load('<a>one</a><a>two</a>', mode: :hash_no_attrs))
  end

  # One root, with anything valid before or after it, is untouched.
  def test_one_root_is_unchanged
    assert_equal('a', Ox.parse('<a>first</a>').name)
    assert_equal([Ox::Element, Ox::Comment], Ox.parse('<a/><!--c-->').nodes.map(&:class))
    assert_equal('a', Ox.parse('<!--c--><a/>').nodes[1].name)
  end

  # The block form reads a stream of top level entities and still does.
  def test_the_block_form_still_reads_them_all
    got = []
    Ox.load(XML, mode: :generic) { |x| got << x }
    assert_equal(%w[a b], got.map(&:name))
  end

  # The first Hash has a key and no value, so it is still open.
  def test_block_in_object_mode_keeps_an_open_hash
    got = []
    Ox.load('<h i="1"><i>1</i></h><i>2</i><p i="1"/>', mode: :object) { |x| got << x }
    assert_equal([1, 2, {1 => 2}], got)
  end

  # A declaration starts a document, and the block gets that each time.
  def test_block_with_a_declaration_gets_one_document
    got = []
    Ox.load(%(<?xml version="1.0"?><a/><b/>), mode: :generic) { |x| got << x }
    assert_equal([Ox::Document], got.map(&:class).uniq)
    assert_equal(%w[a b], got.last.nodes.map(&:value))
    assert_same(got.first, got.last)
  end

  # Ox.parse and Ox.parse_obj do not follow the default mode.
  def test_block_of_parse_and_parse_obj_with_a_hash_default_mode
    defaults = Ox.default_options
    %i[hash hash_no_attrs].each do |mode|
      Ox.default_options = {mode: mode}
      doc = Ox.parse(%(<?xml version="1.0"?><a/><b/>)) { |_| nil }
      assert_equal(%w[a b], doc.nodes.map(&:value), mode)
      got = []
      Ox.parse_obj('<h i="1"><i>1</i></h><i>2</i><p i="1"/>') { |x| got << x }
      assert_equal([1, 2, {1 => 2}], got, mode)
    end
  ensure
    Ox.default_options = defaults
  end
end
