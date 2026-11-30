#!/usr/bin/env ruby
# frozen_string_literal: true

# Hash mode made every element name, and every attribute name when keys are
# symbolized, an ID with rb_intern, which Ruby never collects, so each new name
# stayed for good.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class HashModeSymbolsTest < ::Test::Unit::TestCase
  COUNT = 1000

  # The keys depend on the default encoding and key modifiers, which other
  # tests change.
  def setup
    @opts = Ox.default_options
    Ox.default_options = { encoding: nil, element_key_mod: nil, attr_key_mod: nil }
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_keys_unchanged
    xml = %(<a><b x="1">t</b><b>u</b><c/></a>)
    assert_equal({ a: { b: [[{ x: '1' }, 't'], 'u'], c: nil } }, Ox.load(xml, mode: :hash, symbolize_keys: true))
    assert_equal({ 'a' => { 'b' => [[{ 'x' => '1' }, 't'], 'u'], 'c' => nil } },
                 Ox.load(xml, mode: :hash, symbolize_keys: false))
    assert_equal({ a: { b: %w[t u], c: nil } }, Ox.load(xml, mode: :hash_no_attrs, symbolize_keys: true))
  end

  def test_non_ascii_names_in_binary
    h = Ox.load(%(<r\xC3\xA9 k\xC3\xA9="1"/>).b, mode: :hash, symbolize_keys: true)
    assert_equal(["r\xC3\xA9".b.to_sym], h.keys)
    assert_equal(["k\xC3\xA9".b.to_sym], h.values.first.first.keys)
  end

  def test_non_ascii_names_in_utf8
    omit('Ox.load takes no encoding from the String on TruffleRuby') unless RUBY_ENGINE == 'ruby'
    h = Ox.load(%(<r\xC3\xA9 k\xC3\xA9="1"/>), mode: :hash, symbolize_keys: true)
    assert_equal(["r\xC3\xA9".to_sym], h.keys)
    assert_equal(["k\xC3\xA9".to_sym], h.values.first.first.keys)
  end

  # An <?xml?> inside the element changes the encoding, but not that of its key.
  def test_key_takes_the_encoding_of_its_start_tag
    xml = %(<r\xC3\xA9><?xml version="1.0" encoding="UTF-8"?></r\xC3\xA9>).b
    assert_equal(["r\xC3\xA9".b.to_sym], Ox.load(xml, mode: :hash, symbolize_keys: true).keys)
  end

  # Not valid in the declared encoding, but loaded instead of raising.
  def test_name_with_other_bytes_in_us_ascii
    omit('TruffleRuby raises on these bytes') unless RUBY_ENGINE == 'ruby'
    xml = %(<?xml version="1.0" encoding="US-ASCII"?><r\xC3\xA9/>).b
    assert_equal(["r\xC3\xA9".b], Ox.load(xml, mode: :hash, symbolize_keys: false).keys.map(&:b))
  end

  # String keys are made without a Symbol, but a name not valid in the declared
  # encoding still raises before element_key_mod sees it.
  def test_invalid_name_raises_with_string_keys
    xml = %(<?xml version="1.0" encoding="UTF-8"?><q\xFF/>).b
    seen = []
    mod = lambda { |k|
      seen << k
      k
    }
    [:hash, :hash_no_attrs].each do |mode|
      assert_raise(EncodingError) { Ox.load(xml, mode: mode, symbolize_keys: false) }
      assert_raise(EncodingError) { Ox.load(xml, mode: mode, element_key_mod: mod) }
    end
    assert_empty(seen)
  end

  def test_element_names_can_be_collected
    assert_collected { |name| Ox.load(%(<a><#{name}/></a>), mode: :hash, symbolize_keys: true) }
  end

  def test_element_names_can_be_collected_with_string_keys
    assert_collected { |name| Ox.load(%(<a><#{name}/></a>), mode: :hash, symbolize_keys: false) }
  end

  def test_element_names_can_be_collected_without_attrs
    assert_collected { |name| Ox.load(%(<a><#{name}/></a>), mode: :hash_no_attrs, symbolize_keys: true) }
  end

  def test_attribute_names_can_be_collected
    assert_collected { |name| Ox.load(%(<a #{name}="1"/>), mode: :hash, symbolize_keys: true) }
  end

  def assert_collected
    stamp = "h#{Process.pid}x#{rand(1 << 30)}"
    COUNT.times { |i| yield("#{stamp}n#{i}") }
    # Count only after the GCs: counting in between kept the Symbols alive on
    # Ruby 3.3 and later.
    3.times { GC.start(full_mark: true, immediate_sweep: true) }
    left = Symbol.all_symbols.count { |s| s.to_s.b.start_with?(stamp) }
    # An ID from rb_intern is never collected, so all of them would stay.
    assert_operator(left, :<, COUNT / 2)
  end
end
