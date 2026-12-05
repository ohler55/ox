#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: Ox.sax_html and Ox.default_options read the default overlay
# table while Ox.default_options= in another Ractor freed it, and two Ractors
# setting it at once freed the same table twice.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class DefaultOverlayRactorTest < ::Test::Unit::TestCase
  HTML = '<html><body><p>x</p><span>y</span></body></html>'

  class Handler < Ox::Sax
    attr_accessor :count

    def start_element(_name)
      @count += 1
    end
  end

  def setup
    @saved = Ox.default_options
    Ox.default_options = { overlay: nil }
  end

  def teardown
    Ox.default_options = @saved
  end

  def test_set_while_others_parse_and_set
    omit('needs Ractor') unless defined?(Ractor)
    # ruby_memcheck sets this. Valgrind runs one thread at a time, so the
    # Ractors cannot race there.
    omit('skipped under Valgrind') if ENV['RUBY_MEMCHECK_RUNNING']
    experimental = Warning[:experimental]
    Warning[:experimental] = false
    ractors = Array.new(4) do |k|
      Ractor.new(k) do |id|
        overlay = Ractor.make_shareable({ 'p' => :block })
        handler = Handler.new
        20_000.times do |i|
          if id.even?
            # The p element is reported only when the overlay is not in effect.
            handler.count = 0
            Ox.sax_html(handler, HTML)
            raise "#{handler.count} elements" unless [3, 4].include?(handler.count)
          else
            Ox.default_options = { overlay: i.even? ? overlay : nil }
            got = Ox.default_options[:overlay]
            raise "p is #{got['p'].inspect}" unless got.nil? || :block == got['p']
          end
        end
        id
      end
    end
    # Every Ractor is waited for, so that none still sets the defaults in teardown.
    results = ractors.map do |r|
      r.respond_to?(:value) ? r.value : r.take
    rescue Ractor::RemoteError => e
      e.cause
    end
    assert_equal([0, 1, 2, 3], results)
  ensure
    Warning[:experimental] = experimental unless experimental.nil?
  end
end
