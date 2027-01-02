#!/usr/bin/env ruby
# frozen_string_literal: true

# Before Ruby 3.2.4 and in 3.3.0, looking up a name that is not valid in its
# encoding could crash when the GC ran. It depends on what the C stack holds, so
# each test tries many depths. TruffleRuby 40.1 ended the process without a GC.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class LoadBrokenNameTest < Test::Unit::TestCase
  # The second one ends in the middle of a character.
  NAMES = ["#{'q' * 300}\xFF", "\xC3\xA9#{'q' * 300}\xC3"].map(&:b)

  # A load that ends in another thread turns the GC on again like this.
  module TurnGCOn
    def self.const_missing(_name)
      GC.enable
      Object
    end
  end

  NonASCII = const_set("\u00C9", Struct.new(:value))

  def setup
    @opts = Ox.default_options
    Ox.default_options = { encoding: nil, effort: :strict, element_key_mod: nil }
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_hash
    assert_raises_at_any_depth(EncodingError, mode: :hash, symbolize_keys: true) { |name| "<#{name}/>" }
  end

  def test_hash_with_string_keys
    assert_raises_at_any_depth(EncodingError, mode: :hash, symbolize_keys: false) { |name| "<#{name}/>" }
  end

  def test_hash_no_attrs
    assert_raises_at_any_depth(EncodingError, mode: :hash_no_attrs, symbolize_keys: true) { |name| "<#{name}/>" }
  end

  def test_struct_in_object_mode
    n = 0 # Ox keeps the class for a name it has seen
    assert_raises_at_any_depth(NameError, mode: :object) do |name|
      %(<a><o c="#{TurnGCOn}::X#{n += 1}"/><u c="#{name}::NoSuchStruct"/></a>)
    end
  end

  def test_struct_with_a_valid_non_ascii_name
    omit('TruffleRuby keeps the old Struct lookup') unless RUBY_ENGINE == 'ruby'
    value = NonASCII.new(1)

    assert_equal(value, Ox.load(Ox.dump(value, mode: :object), mode: :object))
  end

  def assert_raises_at_any_depth(error, **opts)
    NAMES.product((0..20).to_a) do |name, depth|
      xml = %(<?xml version="1.0" encoding="UTF-8"?>).b + yield(name).b
      assert_raise(error) { at_depth(depth) { load_with_gc_stress(xml, opts) } }
    end
  end

  def at_depth(depth, &block)
    depth.zero? ? yield : [1].each { at_depth(depth - 1, &block) }
  end

  def load_with_gc_stress(xml, opts)
    stress = GC.stress
    GC.stress = true
    Ox.load(xml, opts)
  ensure
    GC.stress = stress
  end
end
