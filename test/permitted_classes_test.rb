#!/usr/bin/env ruby
# frozen_string_literal: true

# In object mode the document names the classes to allocate. :permitted_classes
# limits them to the ones the caller expects. A name that is not permitted must
# be turned away before it is looked up.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'bigdecimal'
require 'date'
require 'tempfile'
require 'test/unit'
require 'ox'

class PermittedClassesTest < ::Test::Unit::TestCase
  class Order
    attr_accessor :items
  end

  class Item
    attr_accessor :name
  end

  class Oops < StandardError
  end

  Point = Struct.new(:x, :y)

  # Counts the constant lookups that the document causes.
  module Watched
    @missing = []
    class << self
      attr_reader :missing

      def const_missing(name)
        @missing << name
        super
      end
    end
  end

  def setup
    @defaults = Ox.default_options
    Watched.missing.clear
  end

  def teardown
    Ox.default_options = @defaults
  end

  def load(xml, permitted, **options)
    Ox.load(xml, mode: :object, permitted_classes: permitted, **options)
  end

  def assert_not_permitted(name, &block)
    e = assert_raise(Ox::ParseError, &block)
    assert_match(/Class '#{Regexp.escape(name)}' is not permitted/, e.message)
  end

  def order
    item = Item.new
    item.name = 'pen'
    order = Order.new
    order.items = [item]
    order
  end

  def test_any_class_by_default
    assert_nil(Ox.default_options[:permitted_classes])
    xml = Ox.dump(order, mode: :object)
    assert_equal('pen', Ox.load(xml, mode: :object).items[0].name)
    assert_equal('pen', load(xml, nil).items[0].name)
  end

  def test_permitted_as_classes_or_names
    xml = Ox.dump(order, mode: :object)
    assert_equal('pen', load(xml, [Order, Item]).items[0].name)
    assert_equal('pen', load(xml, [Order.name, Item.name]).items[0].name)
  end

  def test_nested_object_is_checked
    assert_not_permitted(Item.name) { load(Ox.dump(order, mode: :object), [Order]) }
  end

  def test_each_element_that_names_a_class
    {
      Order.new => Order,
      Oops.new('x') => Oops,
      Point.new(1, 2) => Point,
      Order => Order
    }.each do |obj, clas|
      xml = Ox.dump(obj, mode: :object)
      assert_not_permitted(clas.name) { load(xml, []) }
      assert_not_permitted(clas.name) { load(xml, [Item]) }
      loaded = load(xml, [clas])
      assert_equal(obj.class, loaded.class)
    end
    assert_equal(Comparable, load('<c c="Comparable"/>', [Comparable]))
  end

  # An earlier load puts the class in a cache by its name.
  def test_class_that_was_loaded_before
    xml = Ox.dump(Order.new, mode: :object)
    assert_instance_of(Order, Ox.load(xml, mode: :object))
    assert_not_permitted(Order.name) { load(xml, []) }
  end

  def test_name_is_not_looked_up
    name = "#{Watched.name}::Gone"
    %i[strict tolerant auto_define].each do |effort|
      %w[o e u c].each do |tag|
        assert_not_permitted(name[0, 60]) { load(%(<#{tag} c="#{name}"/>), [Order], effort: effort) }
      end
    end
    assert_equal([], Watched.missing)
    assert_false(Watched.const_defined?(:Gone))
  end

  def test_file_is_not_autoloaded
    Tempfile.create(['ox_autoload', '.rb']) do |f|
      f.write("$ox_autoloaded = true\nclass OxAutoloaded; end\n")
      f.close
      Object.autoload(:OxAutoloaded, f.path)
      %w[o e u c].each do |tag|
        assert_not_permitted('OxAutoloaded') { load(%(<#{tag} c="OxAutoloaded"/>), []) }
      end
      # This name is permitted, but the lookup in Struct drops its first part.
      assert_not_permitted('OxAutoloaded') { load('<u c="Foo::OxAutoloaded"/>', ['Foo::OxAutoloaded']) }
      assert_not_permitted('OxAutoloaded') { load('<u c="Struct::OxAutoloaded"/>', ['Struct::OxAutoloaded']) }
      assert_false(defined?($ox_autoloaded) ? true : false)
    ensure
      Object.send(:remove_const, :OxAutoloaded)
    end
  end

  # A name that is not found drops its first part and is looked up in Struct,
  # which also finds the constants of Object.
  def test_struct_name_that_finds_another_class
    Object.const_set(:OxPermittedTop, Struct.new(:x))
    xml = '<u c="Foo::OxPermittedTop"/>'
    assert_instance_of(OxPermittedTop, Ox.load(xml, mode: :object))
    assert_not_permitted('OxPermittedTop') { load(xml, ['Foo::OxPermittedTop']) }
    assert_instance_of(OxPermittedTop, load(xml, ['Foo::OxPermittedTop', OxPermittedTop]))
  ensure
    Object.send(:remove_const, :OxPermittedTop)
  end

  def test_core_types_are_always_permitted
    obj = [nil, true, 1, 2**70, 1.5, 'a', "\u0001", :b, { 'k' => [1] }, 1..2, /x/, 3r, 1i,
           Time.at(0), Date.new(2027, 1, 1), BigDecimal('1.5')]
    xml = Ox.dump(obj, mode: :object, invalid_replace: nil)
    assert_equal(Ox.load(xml, mode: :object), load(xml, []))
  end

  def test_auto_define_only_defines_permitted_names
    xml = '<o c="OxPermittedAuto"/>'
    assert_not_permitted('OxPermittedAuto') { load(xml, [], effort: :auto_define) }
    assert_false(Object.const_defined?(:OxPermittedAuto))
    assert_equal('OxPermittedAuto', load(xml, ['OxPermittedAuto'], effort: :auto_define).class.name)
  end

  def test_default_options
    xml = Ox.dump(order, mode: :object)
    Ox.default_options = { permitted_classes: [Order], mode: :object }
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
    assert_not_permitted(Item.name) { Ox.load(xml) }
    assert_not_permitted(Item.name) { Ox.parse_obj(xml) }
    Tempfile.create('ox_permitted') do |f|
      f.write(xml)
      f.close
      assert_not_permitted(Item.name) { Ox.load_file(f.path) }
    end
    # The options of a call win over the defaults.
    assert_equal('pen', Ox.load(xml, permitted_classes: [Order, Item]).items[0].name)
    assert_equal('pen', Ox.load(xml, permitted_classes: nil).items[0].name)
  end

  def test_other_default_options_do_not_lift_the_limit
    Ox.default_options = { permitted_classes: [Order] }
    Ox.default_options = { mode: :object }
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
    options = Ox.default_options
    Ox.default_options = options
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
    Ox.default_options = { permitted_classes: nil }
    assert_nil(Ox.default_options[:permitted_classes])
  end

  # An option after :mode raises. The limit must be the stricter of the two.
  def test_error_in_another_default_option_keeps_the_limit
    xml = Ox.dump(order, mode: :object)
    assert_raise(Ox::ParseError) do
      Ox.default_options = { mode: :object, permitted_classes: [Order], skip: :bogus }
    end
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
    assert_not_permitted(Item.name) { Ox.load(xml) }
    assert_raise(Ox::ParseError) do
      Ox.default_options = { mode: :object, permitted_classes: nil, skip: :bogus }
    end
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
    assert_not_permitted(Item.name) { Ox.load(xml) }
  end

  # The to_str of an overlay key runs while the defaults are being set.
  def test_list_set_by_an_overlay_key_is_kept
    key = Object.new
    def key.to_str
      Ox.default_options = { permitted_classes: [Order] }
      'table'
    end
    Ox.default_options = { mode: :object, overlay: { key => :active } }
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
  end

  def test_later_changes_to_the_array_are_ignored
    names = [Order.name.dup]
    Ox.default_options = { permitted_classes: names }
    names[0].replace(Item.name)
    names << Item.name
    GC.start
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
  end

  def test_invalid_values
    Ox.default_options = { permitted_classes: [Order] }
    [[1], [nil], [:Order], [Class.new]].each do |v|
      assert_raise(Ox::ParseError) { load('<n/>', v) }
      assert_raise(Ox::ParseError) { Ox.default_options = { permitted_classes: v, mode: :object } }
    end
    assert_raise(TypeError) { load('<n/>', Order) }
    assert_equal([Order.name], Ox.default_options[:permitted_classes])
    assert_nil(Ox.default_options[:mode])
  end

  def test_other_modes_are_not_affected
    xml = '<o c="Nope"/>'
    assert_instance_of(Ox::Element, Ox.load(xml, mode: :generic, permitted_classes: []))
    assert_instance_of(Hash, Ox.load(xml, mode: :hash, permitted_classes: []))
  end
end
