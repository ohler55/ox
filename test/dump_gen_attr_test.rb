#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: dump_gen_attr() writing an attribute name from freed memory.
#
# The name pointer and length were taken from the key before rb_String() ran
# the value's to_s. That is Ruby code, and it can replace the key String: the
# key can be an object whose to_s returns one, or a String the attributes Hash
# did not copy because it compares by identity. The old buffer was then copied
# into the XML, 100,000 bytes of freed heap here.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DumpGenAttrTest < ::Test::Unit::TestCase
  # Called through rb_String() from dump_gen_attr, so from inside the dump.
  class Shrinker
    def initialize(str)
      @str = str
    end

    def to_s
      @str.replace('k')
      'v'
    end
  end

  # The key is long enough to be heap allocated rather than embedded in the
  # RVALUE, so replacing it frees the buffer the name was read from.
  def test_key_from_to_s_shrunk_by_the_value
    str = 'k' * 100_000
    key = Object.new
    key.define_singleton_method(:to_s) { str }
    el = Ox::Element.new('e')
    el.attributes[key] = Shrinker.new(str)

    assert_equal(%(\n<e k="v"/>\n), Ox.dump(el))
  end

  # Same with a String key, kept as is by a Hash that compares by identity, and
  # through the instruction writer.
  def test_identity_key_shrunk_by_the_value
    str = 'k' * 100_000
    root = Ox::Element.new('root')
    pi = Ox::Instruct.new('pi')
    pi.attributes.compare_by_identity
    pi.attributes[str] = Shrinker.new(str)
    root << pi

    assert_equal(%(\n<root><?pi k="v"?></root>\n), Ox.dump(root))
  end
end
