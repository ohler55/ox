#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox.default_options= keeps the key_mod Procs only in a C global, so GC must
# not collect them once the caller drops its own reference.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DefaultKeyModGcTest < ::Test::Unit::TestCase
  XML = '<top a="1"><b c="2"/></top>'

  def setup
    @opts = Ox.default_options
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_key_mods_survive_gc
    set_key_mods
    3.times { GC.start(full_mark: true, immediate_sweep: true) }
    begin
      GC.compact
    rescue NotImplementedError
      # Not every platform can compact.
    end
    # Fill the slots the Procs would have left.
    Array.new(200_000) { Object.new }

    assert_equal({'e_top' => [{'a_a' => '1'}, {'e_b' => [{'a_c' => '2'}]}]}, Ox.load(XML, mode: :hash))
    assert_equal({'a_a' => '1'}, Ox.load(XML, mode: :generic).attributes)
  end

  # In a method of its own, so no local variable of the test keeps the Procs.
  # The + is for Ruby 2.7, which freezes these interpolated literals.
  def set_key_mods
    Ox.default_options = {element_key_mod: ->(k) { +"e_#{k}" }, attr_key_mod: ->(k) { +"a_#{k}" }}
  end
end
