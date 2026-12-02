#!/usr/bin/env ruby
# frozen_string_literal: true

# A raise, or a Fiber abandoned mid-parse, leaked the copy of the hint table
# that Ox.sax_html makes for an :overlay. Valgrind memcheck
# (rake test:valgrind) catches the leak.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class SaxHtmlOverlayLeakTest < ::Test::Unit::TestCase
  HTML = '<html><body/></html>'

  class Raiser < ::Ox::Sax
    def start_element(_name)
      raise 'stop'
    end
  end

  class Yielder < ::Ox::Sax
    def initialize(yielder)
      super()
      @yielder = yielder
    end

    def start_element(name)
      @yielder << name
    end
  end

  class BrokenIO
    def readpartial(*)
      raise IOError, 'broken'
    end
  end

  # Every key of the built-in table, so a default overlay that another test
  # file left behind does not change the parse.
  def overlay(changes = {})
    Ox.sax_html_overlay.merge(changes)
  end

  def assert_raises_each_time(error, &block)
    5.times { assert_raise(error, &block) }
    assert_nothing_raised { Ox.sax_html(Ox::Sax.new, HTML, overlay: overlay) }
  end

  def test_callback_raises
    assert_raises_each_time(RuntimeError) { Ox.sax_html(Raiser.new, HTML, overlay: overlay) }
  end

  def test_input_raises
    assert_raises_each_time(IOError) { Ox.sax_html(Ox::Sax.new, BrokenIO.new, overlay: overlay) }
  end

  def test_overlay_key_raises
    assert_raises_each_time(TypeError) { Ox.sax_html(Ox::Sax.new, HTML, overlay: overlay(1 => :active)) }
  end

  def test_enumerator_abandoned_mid_parse
    omit('only CRuby runs under Valgrind') unless RUBY_ENGINE == 'ruby'
    5.times do
      # Collects the Fiber abandoned last round, so this round reuses its stack.
      # Otherwise Valgrind finds the old pointer there and reports no leak.
      GC.start
      names = Enumerator.new { |y| Ox.sax_html(Yielder.new(y), HTML, overlay: overlay) }
      begin
        assert_not_nil(names.next)
      rescue FiberError
        omit('a SAX callback cannot switch Fibers on this Ruby')
      end
    end
  end
end
