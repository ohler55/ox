#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: :strip_namespace matched a prefix of the namespace it was
# given instead of the whole of it.
#
# Both parsers strip in read_name_token(), and both compared only as many bytes
# as the document put in front of the ':':
#
#   strncmp(pi->options->strip_ns, start, pi->s - start)
#
# so every shorter namespace that started the same also matched, the empty one
# included:
#
#   Ox.load('<s:one/>', strip_namespace: 'spaced').name        #=> "one"
#   Ox.load('<sp:one/>', strip_namespace: 'spaced').name       #=> "one"
#   Ox.load('<:one/>', strip_namespace: 'spaced').name         #=> "one"
#   Ox.load('<spacedx:one/>', strip_namespace: 'spaced').name  #=> "spacedx:one"
#
# The option is documented as stripping matching namespaces, and a caller that
# names one rather than passing true is using it to tell namespaces apart. An
# element or attribute from any of those other namespaces arrived under the
# stripped name, so a document could present 's:total' or 'sp:href' where only
# 'spaced:total' was being read. A namespace longer than the option was already
# kept, so only the short side disagreed.
#
# Matching now needs the lengths to agree too. The wildcard, '*' or true, and
# the off case are unchanged, and smart mode still compares without case.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class StripNamespaceTest < ::Test::Unit::TestCase
  # The SAX parser hands the name to the callback, so that is where the strip
  # shows up.
  class Handler
    attr_reader :calls

    def initialize
      @calls = []
    end

    def start_element(name)
      @calls << name
    end

    def attr(name, _value)
      @calls << name
    end
  end

  # Namespaces that are not 'spaced' but start the way it does.
  SHORTER = ['s', 'sp', 'spa', 'spac', 'space', ''].freeze

  # The two that were already kept, and the one that only case tells apart.
  OTHER = ['spacedx', 'other', 'SPACED'].freeze

  def setup
    @opts = Ox.default_options
    Ox.default_options = {mode: :generic, strip_namespace: false, smart: false}
  end

  def teardown
    Ox.default_options = @opts
  end

  def dom(ns, strip)
    Ox.load("<#{ns}:one/>", strip_namespace: strip).name
  end

  def sax(ns, strip, smart: false)
    h = Handler.new
    Ox.sax_parse(h, "<#{ns}:one/>", strip_namespace: strip, smart: smart)
    h.calls.first.to_s
  end

  def test_a_shorter_namespace_is_not_the_one_asked_for
    SHORTER.each do |ns|
      assert_equal("#{ns}:one", dom(ns, 'spaced'), "load #{ns.inspect}")
      assert_equal("#{ns}:one", sax(ns, 'spaced'), "sax_parse #{ns.inspect}")
    end
  end

  def test_a_longer_or_unrelated_namespace_is_still_kept
    OTHER.each do |ns|
      assert_equal("#{ns}:one", dom(ns, 'spaced'), "load #{ns.inspect}")
      assert_equal("#{ns}:one", sax(ns, 'spaced'), "sax_parse #{ns.inspect}")
    end
  end

  def test_the_namespace_asked_for_is_still_stripped
    assert_equal('one', dom('spaced', 'spaced'))
    assert_equal('one', sax('spaced', 'spaced'))
  end

  # An attribute name goes through the same reader, and an attribute is the
  # worse half of it: the stripped name lands in the same Hash key, or the same
  # callback, as the one the caller is reading.
  def test_an_attribute_namespace_is_matched_the_same_way
    xml = '<one sp:a="1" spaced:b="2"/>'
    assert_equal({"sp:a": '1', b: '2'}, Ox.load(xml, strip_namespace: 'spaced').attributes)

    h = Handler.new
    Ox.sax_parse(h, xml, strip_namespace: 'spaced')
    assert_equal([:one, :"sp:a", :b], h.calls)
  end

  # Each run in front of a ':' is offered in turn, so the second one was
  # matched against a prefix as well.
  def test_a_second_colon_is_matched_in_full
    assert_equal('s:one', dom('spaced:s', 'spaced'))
    assert_equal('s:one', sax('spaced:s', 'spaced'))
  end

  def test_the_wildcard_still_takes_every_namespace
    ['spaced', 's', ''].each do |ns|
      assert_equal('one', dom(ns, true), "load #{ns.inspect}")
      assert_equal('one', sax(ns, true), "sax_parse #{ns.inspect}")
    end
  end

  def test_off_still_leaves_the_name_whole
    assert_equal('spaced:one', dom('spaced', false))
    assert_equal('spaced:one', sax('spaced', false))
  end

  # Smart mode compares without case and still does. Only the length it
  # compares over changed.
  def test_smart_matching_is_still_case_insensitive
    assert_equal('one', sax('SPACED', 'spaced', smart: true))
    assert_equal('one', sax('spaced', 'SPACED', smart: true))
    assert_equal('S:one', sax('S', 'spaced', smart: true))
  end
end
