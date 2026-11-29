#!/usr/bin/env ruby
# frozen_string_literal: true

# The attribute names of an <?xml ?> prolog were made into Symbols with
# rb_intern, which Ruby never collects, so each new name stayed for good.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

# Ruby 3.1 hangs loading UTF-16 once any Ractor has run (Ruby bug #19562),
# and the Ractor tests run before these, so load it now.
Encoding.find('UTF-16')

class PrologAttrSymbolsTest < ::Test::Unit::TestCase
  COUNT = 1000

  # Ox.parse takes its options from the defaults, which other tests change.
  def setup
    @opts = Ox.default_options
    Ox.default_options = { symbolize_keys: true, attr_key_mod: nil }
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_keys_unchanged
    doc = Ox.parse(%(<?xml version="1.0" encoding="UTF-8" standalone="yes"?><a/>))
    assert_equal({ version: '1.0', encoding: 'UTF-8', standalone: 'yes' }, doc.attributes)
  end

  def test_keys_in_ascii_incompatible_encoding
    doc = Ox.parse(%(<?xml version="1.0" encoding="UTF-16" standalone="yes"?><a/>))
    assert_equal('yes', doc[:standalone])
  end

  def test_name_not_valid_utf8
    doc = Ox.parse(%(<?xml version="1.0" caf\xE9="1"?><a/>).b)
    assert_equal(["caf\xE9".b.to_sym], doc.attributes.keys - [:version])
  end

  def test_non_ascii_name_dumps_and_loads_back
    doc = Ox.load(%(<?xml version="1.0" café="ok"?><r/>))
    key = doc.attributes.keys.last
    assert_equal('ok', Ox.load(Ox.dump(doc, with_xml: true, margin: ''))[key])
  end

  def test_names_can_be_collected
    stamp = "p#{Process.pid}x#{rand(1 << 30)}"
    COUNT.times do |i|
      name = "#{stamp}n#{i}"
      doc = Ox.parse(%(<?xml version="1.0" #{name}="1"?><a/>))
      assert_equal(name.to_sym, doc.attributes.keys.last) if i.zero?
    end
    # Count only after the GCs: counting in between kept the Symbols alive on
    # Ruby 3.3 and later.
    3.times { GC.start(full_mark: true, immediate_sweep: true) }
    left = Symbol.all_symbols.count { |s| s.to_s.b.start_with?(stamp) }
    # A Symbol from rb_intern() is never collected, so all of them would stay.
    assert_operator(left, :<, COUNT / 2)
  end
end
