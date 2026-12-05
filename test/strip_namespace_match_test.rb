#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: :strip_namespace with a name compared that name against only
# as many characters as the namespace in the document had, so every prefix of
# it, and an empty namespace, were stripped too. With strip_namespace: 'soap',
# <s:Body> and <:Body> both arrived as Body, just like <soap:Body>, so an
# element or an attribute under a namespace the caller never named reached a
# handler keyed on the local name.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class StripNamespaceMatchTest < ::Test::Unit::TestCase
  STRIP = 'soap'
  # Prefixes of 'soap', an empty namespace, one that shares only a first
  # character, and one that starts with the whole of 'soap'.
  KEPT = ['s', 'so', 'soa', '', 'sx', 'soapenv'].freeze

  class Names < ::Ox::Sax
    attr_reader :calls

    def initialize
      super()
      @calls = []
    end

    def start_element(name)
      @calls << name
    end

    def attr(name, _value)
      @calls << name
    end
  end

  def test_sax_strips_only_the_named_namespace
    assert_equal([:Envelope, :id, :Body], sax_names(STRIP))
    KEPT.each do |ns|
      assert_equal(qualified(ns), sax_names(ns), "the #{ns.inspect} namespace was stripped")
    end
  end

  def test_hash_load_strips_only_the_named_namespace
    assert_equal({ Envelope: [{ id: '1' }, { Body: 'x' }] }, hash_load(STRIP))
    KEPT.each do |ns|
      e, i, b = qualified(ns)
      assert_equal({ e => [{ i => '1' }, { b => 'x' }] }, hash_load(ns),
                   "the #{ns.inspect} namespace was stripped")
    end
  end

  def test_generic_load_strips_only_the_named_namespace
    assert_equal('Envelope', generic_load(STRIP).value)
    assert_equal([:id], generic_load(STRIP).attributes.keys)
    KEPT.each do |ns|
      e, i, = qualified(ns)
      assert_equal(e.to_s, generic_load(ns).value, "the #{ns.inspect} namespace was stripped")
      assert_equal([i], generic_load(ns).attributes.keys)
    end
  end

  def test_wildcard_still_strips_every_namespace
    (KEPT + [STRIP]).each do |ns|
      assert_equal('Envelope', generic_load(ns, true).value)
    end
  end

  private

  def qualified(ns)
    [:"#{ns}:Envelope", :"#{ns}:id", :"#{ns}:Body"]
  end

  def doc(ns)
    %(<#{ns}:Envelope #{ns}:id="1"><#{ns}:Body>x</#{ns}:Body></#{ns}:Envelope>)
  end

  def sax_names(ns)
    handler = Names.new
    Ox.sax_parse(handler, StringIO.new(doc(ns)), strip_namespace: STRIP)
    handler.calls
  end

  def hash_load(ns)
    Ox.load(doc(ns), mode: :hash, strip_namespace: STRIP)
  end

  def generic_load(ns, strip = STRIP)
    Ox.load(doc(ns), mode: :generic, strip_namespace: strip)
  end
end
