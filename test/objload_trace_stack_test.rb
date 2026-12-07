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

require 'test/unit'
require 'ox'

class ObjLoadTraceStackTest < ::Test::Unit::TestCase
  def test_top_level_attr_trace_does_not_read_before_the_stack
    obj = Ox.load('<o c="Object" a="x"/>', mode: :object, trace: 2)
    assert_instance_of(Object, obj)
  end
end
