#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: a name of no length went out unchecked, and both writers
# then wrote a tag that reads back as something else.
#
#   e = Ox::Element.new('r')
#   e << Ox::Element.new('')
#   e << 'after'
#   Ox.dump(e, indent: -1)   #=> "<r></>after</r>"
#
# "</>" is an end tag with no name, so what came back was not what went in:
# strict parsing of the dumped document fails with "elements overlap" and
# tolerant parsing closes <r> at the child and drops "after" with it. Ox.parse
# accepts "<a>< /></a>" and gives the child an empty name, so a parse and dump
# pass over a document from outside is enough to reach it.
#
# Ox::Builder had the same hole from the other side. b.element('') writes "<>"
# and the matching pop writes "</>", and b.void_element('') writes "<>" on its
# own, so a caller supplied name of "" closed an element the caller never
# closed and everything written after it left that element. An empty attribute
# name wrote ' ="v"', an attribute XML has no name for.
#
# check_name_chars() already refuses any byte that could end a name where it is
# written, the narrow rule issue #469 settled on. No name at all ends it the
# same way, there was just no byte to look at. The SAX parser has reported an
# element with no name as an invalid format all along, so the writers now agree
# with it.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class EmptyNameTest < ::Test::Unit::TestCase
  ELEMENT = {
    'Ox.dump element'            => ->(n) { Ox.dump(Ox::Element.new(n)) },
    'Ox.dump nested element'     => lambda { |n|
      e = Ox::Element.new('r')
      e << Ox::Element.new(n)
      e << 'after'
      Ox.dump(e, indent: -1)
    },
    'Builder#element'            => ->(n) { Ox::Builder.new(indent: -1) { |b| b.element(n) } },
    'Builder#element symbol'     => ->(n) { Ox::Builder.new(indent: -1) { |b| b.element(n.to_sym) } },
    'Builder#void_element'       => ->(n) { Ox::Builder.new(indent: -1) { |b| b.void_element(n) } }
  }.freeze

  ATTRIBUTE = {
    'Ox.dump attribute'          => ->(n) { e = Ox::Element.new('r'); e[n] = '1'; Ox.dump(e) },
    'Ox.dump attribute symbol'   => ->(n) { e = Ox::Element.new('r'); e[n.to_sym] = '1'; Ox.dump(e) },
    'Ox.dump instruct attribute' => lambda { |n|
      i = Ox::Instruct.new('xml')
      i[n] = '1'
      d = Ox::Document.new
      d << i
      d << Ox::Element.new('r')
      Ox.dump(d)
    },
    'Builder#element attribute'  => ->(n) { Ox::Builder.new(indent: -1) { |b| b.element('r', n => '1') } },
    'Builder attribute symbol'   => ->(n) { Ox::Builder.new(indent: -1) { |b| b.element('r', n.to_sym => '1') } }
  }.freeze

  def test_every_writer_refuses_an_empty_name
    ELEMENT.each do |where, w|
      assert_raise(Ox::SyntaxError, where) { w.call('') }
    end
    ATTRIBUTE.each do |where, w|
      assert_raise(Ox::SyntaxError, where) { w.call('') }
    end
  end

  def test_the_message_says_which_kind_of_name_it_was
    e = assert_raise(Ox::SyntaxError) { Ox.dump(Ox::Element.new('')) }
    assert_equal('An element name can not be empty.', e.message)

    e = assert_raise(Ox::SyntaxError) { Ox::Builder.new(indent: -1) { |b| b.element('r', '' => '1') } }
    assert_equal('An attribute name can not be empty.', e.message)
  end

  # The document Ox.parse() hands back for "< />" is what reached the dumper.
  def test_a_parsed_empty_element_is_refused_on_the_way_out
    doc = Ox.parse('<a>x< />y</a>')
    assert_equal('', doc.nodes[1].value)
    assert_raise(Ox::SyntaxError) { Ox.dump(doc) }
  end

  # One byte is the shortest name there is and it is not the bug, so pin that
  # the check did not move the boundary.
  def test_a_one_byte_name_still_goes_out
    assert_equal("\n<a b=\"1\"/>\n".b, Ox.dump(Ox::Element.new('a').tap { |e| e['b'] = '1' }))
    assert_equal('<a b="1"/>', Ox::Builder.new(indent: -1) { |b| b.element('a', 'b' => '1') })
  end

  # The check runs before the '<', so a rescued raise leaves nothing behind.
  def test_a_rescued_element_raise_leaves_nothing_behind
    b = Ox::Builder.new(indent: -1)
    b.element('r')
    assert_raise(Ox::SyntaxError) { b.element('') }
    assert_raise(Ox::SyntaxError) { b.void_element('') }
    b.text('t')
    b.pop
    assert_equal('<r>t</r>', b.to_s)
  end

  # An attribute is written whole or not at all and the element it belongs to is
  # left as it was, the same promise the other attribute name raises keep.
  def test_a_rescued_attribute_raise_writes_no_part_of_it
    b = Ox::Builder.new(indent: -1)
    b.element('r')
    assert_raise(Ox::SyntaxError) { b.element('c', 'ok' => '1', '' => '2') }
    assert_equal('<r><c ok="1"', b.to_s)
  end

  # A processing instruction target is the Instruct's value, and issue #460
  # settled that a value closing its own construct is the caller's business.
  # Both writers leave it alone, so pin that this did not change that.
  def test_an_instruct_target_is_still_left_alone
    d = Ox::Document.new
    d << Ox::Instruct.new('')
    d << Ox::Element.new('r')
    assert_equal("<??>\n<r/>\n".b, Ox.dump(d))
    assert_equal('<??><r/>', Ox::Builder.new(indent: -1) { |b| b.instruct(''); b.element('r') })
  end
end
