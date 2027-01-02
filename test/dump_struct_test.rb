#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DumpStructTest < Test::Unit::TestCase
  Inner = Struct.new(:x)
  Wide = Struct.new(*Array.new(12) { |i| :"m#{i}" })
  class Span < Range; end

  OPTS = {
    mode: :object, indent: -1, with_xml: false, with_instructions: false, with_dtd: false, circular: false
  }.freeze

  def test_members_are_numbered
    members = Array.new(10) { |i| %(<i a="#{i}">#{i * 7}</i>) }.join
    inner = '<u a="10" c="DumpStructTest::Inner"><s a="0">in</s></u>'
    xml = Ox.dump(Wide.new(*Array.new(10) { |i| i * 7 }, Inner.new('in'), nil), OPTS)

    assert_equal(%(<u c="DumpStructTest::Wide">#{members}#{inner}<z a="11"/></u>), xml)
  end

  def test_range_subclass
    omit('a Range is not a Struct here') if RUBY_ENGINE == 'truffleruby'
    xml = Ox.dump(Span.new(1, 3, true), OPTS)

    assert_equal('<u c="DumpStructTest::Span"><i a="0">1</i><i a="1">3</i><y a="2"/></u>', xml)
  end
end
