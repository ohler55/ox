#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox.default_options= put the new overlay table in place before it set the
# keys, so the to_str of a key could see, free, or leave a half-built table,
# and a key that raised left the other defaults half set.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DefaultOptionsOverlayTest < ::Test::Unit::TestCase
  class Key
    def initialize(name, &on_to_str)
      @name = name
      @on_to_str = on_to_str
    end

    def to_str
      @on_to_str.call
      @name
    end
  end

  def setup
    @saved = Ox.default_options
    Ox.default_options = { overlay: { 'span' => :inactive } }
  end

  def teardown
    Ox.default_options = @saved
  end

  def changed_overlay
    (Ox.default_options[:overlay] || {}).reject { |_, v| :active == v }
  end

  def test_key_sets_the_defaults_again
    key = Key.new('p') { Ox.default_options = { mode: :hash, with_dtd: true, overlay: { 'td' => :block } } }
    Ox.default_options = { overlay: { key => :block, 'td' => :inactive } }
    assert_equal({ 'p' => :block, 'td' => :inactive }, changed_overlay)
    assert_nil(Ox.default_options[:mode])
    assert_nil(Ox.default_options[:with_dtd])
  end

  def test_key_sees_the_previous_overlay
    seen = nil
    key = Key.new('p') { seen = Ox.default_options[:overlay]['span'] }
    Ox.default_options = { overlay: { key => :block } }
    assert_equal(:inactive, seen)
  end

  # rake test:valgrind also checks that the unfinished table is freed.
  def test_key_that_raises_changes_no_default
    assert_raise(TypeError) { Ox.default_options = { mode: :hash, overlay: { 'p' => :block, 1 => :active } } }
    assert_equal({ 'span' => :inactive }, changed_overlay)
    assert_nil(Ox.default_options[:mode])
  end

  def test_later_option_that_raises_keeps_the_previous_overlay
    assert_raise(Ox::ParseError) { Ox.default_options = { mode: :bad, overlay: { 'p' => :block } } }
    assert_equal({ 'span' => :inactive }, changed_overlay)
  end

  def test_empty_overlay_clears_the_default
    Ox.default_options = { overlay: {} }
    assert_nil(Ox.default_options[:overlay])
  end
end
