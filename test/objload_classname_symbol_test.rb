#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: object mode made an ID of every class name a document gave,
# so unknown names left Symbols the GC could never collect.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class ObjLoadClassnameSymbolTest < ::Test::Unit::TestCase
  COUNT = 200

  module Lazy
    def self.const_missing(name)
      raise TypeError, "const_missing got a #{name.class}" unless name.is_a?(Symbol)

      const_set(name, Class.new)
    end
  end

  def test_unknown_class_names_leave_no_symbols
    omit('only CRuby collects Symbols') unless RUBY_ENGINE == 'ruby'
    tag = "OxSym#{rand(1 << 30)}"
    growth = symbol_growth do
      COUNT.times do |i|
        assert_raise(NameError) { load_strict(%(<o c="#{tag}O#{i}"/>)) }
        assert_nil(Ox.load(%(<o c="#{tag}T#{i}"/>), mode: :object, effort: :tolerant))
        assert_raise(NameError) { load_strict(%(<u c="#{tag}U#{i}"><i>1</i></u>)) }
        assert_raise(NameError) { load_strict(%(<u c="Missing::#{tag}Q#{i}"><i>1</i></u>)) }
      end
    end
    assert_operator(growth, :<, COUNT / 4)
  end

  def test_unknown_class_name_raises_name_error
    name = "OxSymMissing#{rand(1 << 30)}"
    error = assert_raise(NameError) { Ox.load(%(<o c="#{name}"/>), mode: :object, effort: :strict) }
    assert_match(/\Auninitialized constant #{name}$/, error.message)
    assert_kind_of(Symbol, error.name)
    assert_equal(name, error.name.to_s)
    assert_equal(Object, error.receiver)
  end

  def test_const_missing_gets_the_name
    name = "Lazy#{rand(1 << 30)}"
    obj = Ox.load(%(<o c="#{Lazy.name}::#{name}"/>), mode: :object, effort: :strict)
    assert_equal("#{Lazy.name}::#{name}", obj.class.name)
  ensure
    Lazy.send(:remove_const, name) if Lazy.const_defined?(name, false)
  end

  def test_auto_define_defines_the_class
    name = "OxSymAuto#{rand(1 << 30)}"
    obj = Ox.load(%(<o c="#{name}"/>), mode: :object, effort: :auto_define)
    assert_equal(name, obj.class.name)
  ensure
    Object.send(:remove_const, name) if Object.const_defined?(name, false)
  end

  private

  def load_strict(xml)
    Ox.load(xml, mode: :object, effort: :strict)
  end

  def symbol_growth
    3.times { GC.start }
    before = Symbol.all_symbols.size
    yield
    3.times { GC.start }
    Symbol.all_symbols.size - before
  end
end
