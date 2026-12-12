#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: a named character reference was looked up with its case
# folded away, so every capitalized name in the entity table decoded to the
# character of its small twin.
#
#   Ox.load('<a>&Auml;</a>')   => "\u00E4" instead of "\u00C4"
#   Ox.load('<a>&Omega;</a>')  => "\u03C9" instead of "\u03A9"
#   Ox.load('<a>&dArr;</a>')   => "\u2193" instead of "\u21D3"
#
# calc_hash() in special.c maps 'A' and 'a' to the same byte, so the two forms
# of a name share a bucket and a hash, and the strcasecmp() in cache_get()
# answered with whichever of them ox_entity_init() left at the front of the
# chain. That is the small form for all 64 pairs, since the table is sorted and
# capitals come first. The same went for Ox.sax_parse with :convert_special.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class EntityCaseTest < ::Test::Unit::TestCase
  # Names the entity table holds in both forms, each with the character it names.
  PAIRS = {
    'Auml' => "\u00C4", 'auml' => "\u00E4",
    'Eacute' => "\u00C9", 'eacute' => "\u00E9",
    'Omega' => "\u03A9", 'omega' => "\u03C9",
    'THORN' => "\u00DE", 'thorn' => "\u00FE",
    'ETH' => "\u00D0", 'eth' => "\u00F0",
    'Yuml' => "\u0178", 'yuml' => "\u00FF",
    'OElig' => "\u0152", 'oelig' => "\u0153",
    'Scaron' => "\u0160", 'scaron' => "\u0161",
    'Prime' => "\u2033", 'prime' => "\u2032",
    'Dagger' => "\u2021", 'dagger' => "\u2020",
    'dArr' => "\u21D3", 'darr' => "\u2193",
    'rArr' => "\u21D2", 'rarr' => "\u2192"
  }.freeze

  class Collector < ::Ox::Sax
    attr_reader :texts, :attrs, :errors

    def initialize
      super
      @texts = []
      @attrs = []
      @errors = []
    end

    def text(value)
      @texts << value
    end

    def attr(_name, value)
      @attrs << value
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def test_load_text
    PAIRS.each do |name, char|
      doc = Ox.load(%(<a>&#{name};</a>), mode: :generic)
      assert_equal(char, doc.nodes[0], name)
    end
  end

  def test_load_attr
    PAIRS.each do |name, char|
      doc = Ox.load(%(<a b="&#{name};"/>), mode: :generic)
      assert_equal(char, doc[:b], name)
    end
  end

  def test_sax
    PAIRS.each do |name, char|
      handler = Collector.new
      Ox.sax_parse(handler, StringIO.new(%(<a b="&#{name};">&#{name};</a>)), convert_special: true)
      assert_equal([], handler.errors, name)
      assert_equal([char], handler.attrs, name)
      assert_equal([char], handler.texts, name)
    end
  end

  # A name with only one form in the table still resolves whatever its case,
  # which is what the fallback in cache_get() keeps.
  def test_single_form_name_still_folds
    ['nbsp', 'NBSP', 'Nbsp', 'nBsP'].each do |name|
      doc = Ox.load(%(<a>&#{name};</a>), mode: :generic)
      assert_equal("\u00A0", doc.nodes[0], name)
    end
  end

  # A spelling that matches both names of a pair only after case folding
  # resolves to the all-lowercase name, as it did before.
  def test_paired_name_other_spelling_keeps_old_answer
    { 'AUML' => "\u00E4", 'Thorn' => "\u00FE", 'DARR' => "\u2193" }.each do |name, char|
      doc = Ox.load(%(<a>&#{name};</a>), mode: :generic)
      assert_equal(char, doc.nodes[0], name)
    end
  end
end
