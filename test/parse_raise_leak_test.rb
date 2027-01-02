#!/usr/bin/env ruby
# frozen_string_literal: true

# A callback that raises during a parse skipped the code that frees the heap
# copies the parser hands it: a grown attribute stack, a long instruction and a
# grown text buffer. Valgrind memcheck (rake test:valgrind) catches the leak.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class ParseRaiseLeakTest < ::Test::Unit::TestCase
  # More than the 8 attributes kept on the stack, so the rest go to the heap.
  ATTRS = (1..20).map { |i| %(a#{i}="#{i}") }.join(' ')
  # Not valid UTF-8, so interning the name raises.
  BAD_NAME = "\xFF".b

  def assert_still_healthy
    assert_equal('x', Ox.load(%(<r #{ATTRS}>x</r>), mode: :generic).text)
  end

  # Interning the bad name raises only with symbolized keys, and an unknown
  # class only with strict effort, so do not rely on the defaults.
  def assert_raises_each_time(error, xml, mode)
    20.times { assert_raise(error) { Ox.load(xml, mode: mode, symbolize_keys: true, effort: :strict) } }
    assert_still_healthy
  end

  def test_element_closed_with_slash
    assert_raises_each_time(EncodingError, "<r #{ATTRS} #{BAD_NAME}=\"1\"/>".b, :generic)
  end

  def test_element_with_children
    assert_raises_each_time(EncodingError, "<r #{ATTRS} #{BAD_NAME}=\"1\"><c/></r>".b, :generic)
  end

  def test_child_element
    assert_raises_each_time(EncodingError, "<r #{ATTRS}><c #{ATTRS} #{BAD_NAME}=\"1\"/></r>".b, :generic)
  end

  # Longer than the 256 bytes kept on the stack, so the instruction is also
  # copied to the heap.
  def test_instruction
    assert_raises_each_time(EncodingError, "<?p #{ATTRS} #{ATTRS.tr('a', 'b')} #{BAD_NAME}=\"1\"?><r/>".b, :generic)
  end

  def test_object_mode_unknown_class
    assert_raises_each_time(NameError, %(<o c="NoSuchOxParseRaiseLeakClass" #{ATTRS}/>), :object)
  end

  # Longer than the text buffer on the stack, and with an entity because text
  # that needs no change is not copied, so the text goes to the heap.
  def test_object_mode_long_text
    assert_raises_each_time(ArgumentError, "<j>#{'x' * 10_000}&amp;</j>", :object)
  end
end
