#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: the object mode class cache keys each entry with a length
# byte followed by the name, and form_key() clamps that byte at 255. The
# on-the-path branch of slot_cache_get() compared the stored buffer from byte 0
# instead of byte 1, so the length byte was lined up with the first character of
# the name and the test could never pass. Up to 255 characters the preceding
# "depth == length byte" test still answered, so from 256 characters on neither
# test fired and the entry was taken for one in the wrong place.
#
# Any later lookup that walked through such an entry then moved it into the
# slots[0]/slots[0] pair, which no name can reach, over whatever the previous
# move had left there, and cleared both the cached class and its key: three
# malloc blocks and about 640 bytes per parse. 200,000 loads of
# <o c="260 characters"/><o c="261 characters"/> grew the process by about
# 126 MB before this change and by 0.3 MB after it.
#
# The cache hit is what is observable here. With the constant removed, only the
# cached class can still answer, so these loads raise NameError if the entry was
# dropped. Valgrind (rake test:valgrind) is the grader for the leak itself.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class ObjLoadPrefixClassNameTest < ::Test::Unit::TestCase
  # Around the 255 the length byte clamps to, where the depth test stops being
  # able to tell a complete name from a misplaced one.
  LENGTHS = [128, 254, 255, 256, 257, 300, 1000].freeze

  def test_name_stays_cached_when_a_longer_name_walks_through_it
    LENGTHS.each do |len|
      short = class_name(len)
      long  = "#{short}Y"
      [short, long].each { |n| Object.const_set(n, Class.new) }
      # The first load of each caches it. Loading the longer name walks through
      # the shorter one's slot, which is where the comparison happens.
      2.times do
        assert_equal(short, load_object(short).class.name)
        assert_equal(long, load_object(long).class.name)
      end
      [short, long].each { |n| Object.send(:remove_const, n) }
      GC.start(full_mark: true, immediate_sweep: true)
      assert_equal(short, load_object(short).class.name, "#{len} character name was dropped from the cache")
      assert_equal(long, load_object(long).class.name, "#{len + 1} character name was dropped from the cache")
    end
  end

  # More than one longer name can share the prefix, so the entry is walked
  # through again on every round.
  def test_name_stays_cached_through_repeated_walks
    base = class_name(260)
    names = [base] + ('A'..'E').map { |s| "#{base}#{s}" }
    names.each { |n| Object.const_set(n, Class.new) }
    2.times { names.each { |n| load_object(n) } }
    names.each { |n| Object.send(:remove_const, n) }
    GC.start(full_mark: true, immediate_sweep: true)
    names.each { |n| assert_equal(n, load_object(n).class.name, "#{n.length} character name was dropped") }
  end

  private

  def class_name(len)
    prefix = "ObjLoadPrefixName#{len}"
    prefix + ('X' * (len - prefix.length))
  end

  def load_object(name)
    Ox.load(%(<o c="#{name}"/>), mode: :object)
  end
end
