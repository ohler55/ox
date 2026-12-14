#!/usr/bin/env ruby
# frozen_string_literal: true

$: << File.join(File.dirname(__FILE__), '../lib')
$: << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'tmpdir'
require 'ox'

Struct.new('OxStructCollision', :a) unless Struct.const_defined?(:OxStructCollision, false)
OxStructCollision = Struct.new(:b)
Struct::OxStructCollision.const_set(:Nested, Struct.new(:d))

module OxStructOther
  OxStructCollision = String
end

module OxStructPlain
  class OxStructCollision; end
end

module OxStructModuleTail
  OxStructCollision = Module.new
end

module OxStructValueTail
  OxStructCollision = 1
end

class ObjLoadStructNameResolutionTest < ::Test::Unit::TestCase
  OxStructCollision = ::OxStructCollision
  OxStructZeitwerk = Struct.new(:z)

  module Outer
    Inner = Struct.new(:value)
    Long = const_set('L' * 1050, Struct.new(:value))
    OxStructCollision = Struct.new(:c)
    Span = Class.new(Range)
    Bare = Class.new(Struct)
    Point = Data.define(:x) if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2')
  end

  OPTIONS = {
    mode: :object, effort: :strict, encoding: 'UTF-8', margin: '', indent: 2, trace: 0,
    with_dtd: false, with_xml: false, with_instructions: false, circular: false, xsd_date: false,
    symbolize_keys: true, element_key_mod: nil, attr_key_mod: nil, skip: :skip_white,
    smart: false, convert_special: true, no_empty: false, with_cdata: false,
    invalid_replace: '', strip_namespace: false, overlay: nil
  }.freeze

  def test_struct_in_a_module_round_trips
    value = Outer::Inner.new(7)
    assert_equal(value, Ox.load(Ox.dump(value, OPTIONS), OPTIONS))
  end

  def test_range_and_data_in_a_module_round_trip
    values = [Outer::Span.new(1, 3, true)]
    values << Outer::Point.new(x: 1) if Outer.const_defined?(:Point)
    values.each do |value|
      loaded = Ox.load(Ox.dump(value, OPTIONS), OPTIONS)
      assert_equal(value.class, loaded.class)
      assert_equal(value, loaded)
    end
  end

  def test_long_struct_name_round_trips
    value = Outer::Long.new(9)
    assert_equal(value, Ox.load(Ox.dump(value, OPTIONS), OPTIONS))
  end

  def test_same_name_in_different_namespaces
    [::OxStructCollision, Outer::OxStructCollision, Struct::OxStructCollision].each do |klass|
      value = klass.new(7)
      assert_equal(value, Ox.load(Ox.dump(value, OPTIONS), OPTIONS), klass.name)
    end
  end

  def test_struct_nested_under_a_struct_new_class
    value = Struct::OxStructCollision::Nested.new(5)
    assert_equal(value, Ox.load(Ox.dump(value, OPTIONS), OPTIONS))
  end

  def test_legacy_struct_names_still_load
    names = %w[Missing::OxStructCollision Missing:OxStructCollision RUBY_VERSION::OxStructCollision
               OxStructOther::OxStructCollision OxStructPlain::OxStructCollision
               OxStructModuleTail::OxStructCollision OxStructValueTail::OxStructCollision
               ObjLoadStructNameResolutionTest::OxStructCollision]
    names << "\xFF::OxStructCollision".b
    names.each do |name|
      xml = %(<u c="#{name}"><i a="0">7</i></u>).b
      assert_equal(Struct::OxStructCollision.new(7), Ox.load(xml, OPTIONS), name)
    end
    assert_raise(NameError) { Ox.load(%(<u c="#{Outer.name}::Inner:X"><i a="0">7</i></u>), OPTIONS) }
  end

  def test_struct_class_without_members_keeps_the_old_lookup
    assert_raise(NameError) { Ox.load(%(<u c="#{Outer.name}::Bare"><i a="0">7</i></u>), OPTIONS) }
  end

  # Ox.dump writes a Range as <r>, so <u c="Range"> can only mean Struct::Range.
  # Removed afterwards, as a Struct subclass would otherwise see it as Range.
  def test_range_itself_keeps_the_old_lookup
    Struct.new('Range', :a)
    assert_equal(Struct::Range.new(7), Ox.load('<u c="Range"><i a="0">7</i></u>', OPTIONS))
  ensure
    Struct.send(:remove_const, :Range) if Struct.const_defined?(:Range, false)
  end

  # Zeitwerk registers top-level constants as autoloads on Object.
  def test_autoload_of_the_same_name_on_object_is_not_loaded
    Dir.mktmpdir('ox-struct-name') do |dir|
      path = File.join(dir, 'ox_struct_zeitwerk.rb')
      File.write(path, "$ox_struct_zeitwerk_loaded = true\nOxStructZeitwerk = 1\n")
      $ox_struct_zeitwerk_loaded = false
      Object.autoload(:OxStructZeitwerk, path)
      value = OxStructZeitwerk.new(3)
      assert_equal(value, Ox.load(Ox.dump(value, OPTIONS), OPTIONS))
      assert_false($ox_struct_zeitwerk_loaded)
    end
  ensure
    Object.send(:remove_const, :OxStructZeitwerk) if Object.autoload?(:OxStructZeitwerk, false)
  end

  def test_pending_autoload_is_not_loaded
    Dir.mktmpdir('ox-struct-name') do |dir|
      path = File.join(dir, 'ox_struct_lazy.rb')
      File.write(path, "$ox_struct_lazy_loaded = true\n")
      $ox_struct_lazy_loaded = false
      Outer.autoload(:OxStructLazy, path)
      assert_raise(NameError) do
        Ox.load(%(<u c="#{Outer.name}::OxStructLazy"><i a="0">7</i></u>), OPTIONS)
      end
      assert_false($ox_struct_lazy_loaded)
    end
  ensure
    Outer.send(:remove_const, :OxStructLazy) if Outer.autoload?(:OxStructLazy, false)
  end
end
