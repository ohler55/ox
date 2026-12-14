#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: create_doc() in gen_load.c allocated a fresh Ox::Document
# and put it in pi->obj. A comment, DOCTYPE or processing instruction after
# the root element reaches it with the helper stack empty, and by then nothing
# but pi->obj holds the root, so the root went out with it:
#
#   Ox.parse('<a>x</a><!--c-->').nodes   #=> [#<Ox::Comment>]
#
# Misc after the root element is valid XML, so appending a comment to a
# document emptied the tree the caller went on to read, with no error in any
# effort. The same document behind an <?xml?> prolog kept both nodes, because
# create_prolog_doc() leaves its document on the stack for the whole parse.
#
# create_prolog_doc() had the other half of it: the stack is empty again once
# the root closes, so "Prolog must be the first element in an XML document"
# missed a prolog written there and replaced the document instead.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class TrailingMiscTest < ::Test::Unit::TestCase
  def test_trailing_comment_keeps_the_root
    doc = Ox.parse('<a>x</a><!--c-->')
    assert_equal(Ox::Document, doc.class)
    assert_equal([Ox::Element, Ox::Comment], doc.nodes.map(&:class))
    assert_equal('a', doc.nodes[0].name)
    assert_equal(['x'], doc.nodes[0].nodes)
  end

  def test_trailing_instruction_keeps_the_root
    doc = Ox.parse('<a/><?pi x="1"?>')
    assert_equal([Ox::Element, Ox::Instruct], doc.nodes.map(&:class))
    assert_equal('a', doc.nodes[0].name)
  end

  def test_trailing_doctype_keeps_the_root
    doc = Ox.parse('<a/><!DOCTYPE x>')
    assert_equal([Ox::Element, Ox::DocType], doc.nodes.map(&:class))
    assert_equal('a', doc.nodes[0].name)
  end

  # A prolog answered this way all along, so the two forms agree now.
  def test_a_prolog_document_is_unchanged
    doc = Ox.parse('<?xml version="1.0"?><a/><!--c-->')
    assert_equal([Ox::Element, Ox::Comment], doc.nodes.map(&:class))
  end

  # Nothing to keep before the root, the case create_doc() was written for.
  def test_a_leading_comment_is_unchanged
    doc = Ox.parse('<!--c--><a/>')
    assert_equal([Ox::Comment, Ox::Element], doc.nodes.map(&:class))
    assert_equal('a', doc.nodes[1].name)
  end

  # What is read back is what was parsed.
  def test_the_document_round_trips
    again = Ox.parse(Ox.dump(Ox.parse('<a>x</a><!--c-->'), mode: :generic))
    assert_equal([Ox::Element, Ox::Comment], again.nodes.map(&:class))
    assert_equal('a', again.nodes[0].name)
  end

  # The message the guard already carried is the one for this.
  def test_a_prolog_after_the_root_is_an_error
    e = assert_raise(Ox::SyntaxError) { Ox.parse('<a/><?xml version="1.0"?>') }
    assert_match(/Prolog must be the first element/, e.message)
  end

  # The block form hands each top level entity over on its own and still does.
  def test_the_block_form_still_yields_one_entity_at_a_time
    got = []
    Ox.load('<one>first</one><two>second</two><!--three-->', mode: :generic) { |x| got << x }
    assert_equal([Ox::Element, Ox::Element, Ox::Document], got.map(&:class))
    assert_equal(['one', 'two'], got[0, 2].map(&:name))
    assert_equal([Ox::Comment], got[2].nodes.map(&:class))
  end
end
