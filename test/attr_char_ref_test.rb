#!/usr/bin/env ruby
# frozen_string_literal: true

# An attribute holding an unreadable numeric character reference such as
# &#xG; made collapse_special() give up on the element without setting an
# error, so the parse carried on and the element silently vanished:
# '<auth><deny user="&#xG;"/><allow user="alice"/></auth>' came back as
# <auth>/&gt;<allow user="alice"/></auth>.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class AttrCharRefTest < Test::Unit::TestCase
  BAD_REFS = ['&#xG;', '&#18446744073709551616;', '&#x10000000000000000;'].freeze

  def doc(ref)
    %(<auth><deny user="#{ref}"/><allow user="alice"/></auth>)
  end

  def test_parse_raises
    BAD_REFS.each do |ref|
      assert_raise(Ox::ParseError, ref) { Ox.parse(doc(ref)) }
    end
  end

  def test_hash_load_raises
    BAD_REFS.each do |ref|
      assert_raise(Ox::ParseError, ref) { Ox.load(doc(ref), mode: :hash) }
    end
  end

  def test_tolerant_keeps_the_element
    BAD_REFS.each do |ref|
      root = Ox.load(doc(ref), mode: :generic, effort: :tolerant)
      assert_equal(['deny', 'allow'], root.nodes.map(&:name), ref)
    end
  end

  def test_valid_reference_still_decodes
    assert_equal('A', Ox.parse('<a b="&#x41;"/>')[:b])
  end
end
