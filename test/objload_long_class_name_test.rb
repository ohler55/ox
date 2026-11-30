#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: the class cache stores each key as a length byte followed by
# the key, and slot_cache_get() compared that byte against the depth it had
# reached. The byte was read through a plain char, so a name of 128 through 255
# characters came back negative where char is signed (x86-64, Apple) and never
# matched. Every object mode load of such a name missed the cache, re-resolved
# the class, and left the previous key and the two cache nodes holding it
# unreachable: about 550 bytes per parse, growing without bound on a service
# that parses the same document over and over.
#
# A cache hit is observable here: with the class constant removed, only the
# cached class can still answer, so these loads fail if the key does not match.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class ObjLoadLongClassNameTest < ::Test::Unit::TestCase
  # Around the length byte: under it, the 128 to 255 range it could not hold as
  # a signed char, and past the 255 it clamps to.
  LENGTHS = [127, 128, 200, 254, 255, 256, 300].freeze

  def test_long_class_name_stays_cached
    LENGTHS.each do |len|
      name = class_name(len)
      Object.const_set(name, Class.new)
      # The first load caches the class, the second moves the premature key
      # down to its own depth, which is where the comparison happens.
      2.times { assert_equal(name, load_object(name).class.name) }
      Object.send(:remove_const, name)
      GC.start(full_mark: true, immediate_sweep: true)
      assert_equal(name, load_object(name).class.name, "#{len} character class name was not cached")
    end
  end

  def test_long_class_name_keeps_its_own_value
    names = LENGTHS.map do |len|
      name = class_name(len)
      Object.const_set(name, Class.new)
      name
    end
    names.each { |n| 2.times { load_object(n) } }
    names.each { |n| Object.send(:remove_const, n) }
    GC.start(full_mark: true, immediate_sweep: true)
    names.each { |n| assert_equal(n, load_object(n).class.name) }
  end

  private

  def class_name(len)
    "ObjLoadLongName#{len}" + ('X' * (len - "ObjLoadLongName#{len}".length))
  end

  def load_object(name)
    Ox.load(%(<o c="#{name}"/>), mode: :object)
  end
end
