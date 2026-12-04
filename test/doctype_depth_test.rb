#!/usr/bin/env ruby
# frozen_string_literal: true

# Nested '[' and '<' in a DOCTYPE made read_delimited() recurse once per
# byte with only MAX_PROLOG as a bound, so on a small Fiber stack a ~24 KB
# document crashed the process instead of raising Ox::ParseError.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DoctypeDepthTest < Test::Unit::TestCase
  DEEP = 12_000

  def test_deep_angle_brackets_raise_in_fiber
    xml = "<!DOCTYPE #{'<' * DEEP}#{'>' * DEEP}><r/>"
    assert_raise(Ox::ParseError) { Fiber.new { Ox.parse(xml) }.resume }
  end

  def test_deep_square_brackets_raise_in_fiber
    xml = "<!DOCTYPE #{'[' * DEEP}#{']' * DEEP}><r/>"
    assert_raise(Ox::ParseError) { Fiber.new { Ox.load(xml) }.resume }
  end

  def test_shallow_nesting_still_parses
    xml = "<!DOCTYPE #{'[' * 100}#{']' * 100}><r/>"
    assert_equal('r', Fiber.new { Ox.parse(xml) }.resume.root.name)
  end

  def test_internal_subset_still_parses
    xml = %{<!DOCTYPE r [<!ELEMENT r (#PCDATA)><!-- c --><!ATTLIST r a CDATA "x">]><r/>}
    assert_equal('r', Ox.parse(xml).root.name)
  end
end
