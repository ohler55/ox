#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: object mode :trace debug output reading before the helper
# stack base.
#
# debug_stack() in obj_load.c prints every helper on the parse stack. For a
# helper whose var is an instance variable name it confirmed the parent was an
# object-like container by reading (h - 1)->type. The bottom helper has no
# parent, so (h - 1) read one _helper before the stack, an out of bounds read.
# A top level element with an a attribute, loaded in object mode at the DEBUG
# trace level, reaches it:
#
#   Ox.load('<o c="Object" a="x"/>', mode: :object, trace: 2)
#
# The read is caught by valgrind and AddressSanitizer.

$: << File.join(File.dirname(__FILE__), '../lib')
$: << File.join(File.dirname(__FILE__), '../ext')

require 'open3'
require 'rbconfig'
require 'test/unit'
require 'ox'

class ObjLoadTraceStackTest < ::Test::Unit::TestCase
  def test_top_level_attr_trace_does_not_read_before_the_stack
    obj = Ox.load('<o c="Object" a="x"/>', mode: :object, trace: 2)
    assert_instance_of(Object, obj)
  end

  # Nesting past HELPER_STACK_INC (16) moves the helpers to the heap, so the
  # stray read is an invalid read that the valgrind job reports.
  def test_deep_top_level_attr_trace_does_not_read_before_the_stack
    xml = %(<a a="x">#{'<a>' * 16}#{'</a>' * 16}</a>)
    obj = Ox.load(xml, mode: :object, trace: 2)
    assert_instance_of(Array, obj)
  end

  # The other side of the guard: a helper that does have a parent still gets
  # its key printed.
  def test_nested_attr_trace_prints_the_key
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(
      RbConfig.ruby, "-I#{lib}", "-I#{ext}", '-rox', '-e',
      %(Ox.load('<o c="Object"><s a="@x">hi</s></o>', mode: :object, trace: 2))
    )
    assert(status.success?, err)
    assert_include(out, '[s] String : @x')
    assert_not_include(out, '*** corrupt stack ***')
  end
end
