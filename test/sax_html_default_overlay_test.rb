#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox.default_options= freed the default overlay table while an Ox.sax_html
# without its own :overlay was still reading it.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class SaxHtmlDefaultOverlayTest < ::Test::Unit::TestCase
  HTML = '<html><body><span>a</span><p>b</p><span>c</span><table><tr><td>d</td></tr></table></body></html>'
  EXPECTED = %i[html body p table tr td].freeze

  class Names < ::Ox::Sax
    attr_reader :names

    def initialize(&on_start)
      super()
      @names = []
      @on_start = on_start
    end

    def start_element(name)
      @names << name
      @on_start&.call(name)
    end
  end

  class Raiser < ::Ox::Sax
    def start_element(_name)
      raise 'stop'
    end
  end

  def setup
    @saved = Ox.default_options
    Ox.default_options = { overlay: Ox.sax_html_overlay.merge('span' => :inactive) }
  end

  def teardown
    Ox.default_options = @saved
  end

  def test_callback_changes_default_overlay
    handler = Names.new { |name| Ox.default_options = { overlay: nil } if name == :p }
    Ox.sax_html(handler, HTML)
    assert_equal(EXPECTED, handler.names)
  end

  def test_default_overlay_changes_while_enumerator_waits
    names = Enumerator.new { |y| Ox.sax_html(Names.new { |name| y << name }, HTML) }
    begin
      got = [names.next]
    rescue FiberError
      omit('a SAX callback cannot switch Fibers on this Ruby')
    end
    Ox.default_options = { overlay: nil }
    loop { got << names.next }
    assert_equal(EXPECTED, got)
  end

  def test_empty_call_overlay_uses_the_built_in_table
    handler = Names.new
    Ox.sax_html(handler, HTML, overlay: {})
    assert_equal(%i[html body span p span table tr td], handler.names)
  end

  def test_call_overlay_applies_over_the_default
    handler = Names.new
    Ox.sax_html(handler, HTML, overlay: { 'p' => :inactive })
    assert_equal(%i[html body table tr td], handler.names)
  end

  # Valgrind memcheck (rake test:valgrind) catches a copy that is never freed.
  def test_callback_raises
    5.times { assert_raise(RuntimeError) { Ox.sax_html(Raiser.new, HTML) } }
  end
end
