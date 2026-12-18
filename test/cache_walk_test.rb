#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: ObjectSpace walks the references of a name cache through its
# mark function, outside a GC. That retired names as a GC does, and a GC that
# started during the walk waited for the lock the walk held.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'objspace'
require 'rbconfig'
require 'ox'

class CacheWalkTest < ::Test::Unit::TestCase
  # The GCs of the walk keep the names loaded 20 times, and would retire the
  # others while the walk hands them out.
  GC_SCRIPT = <<~'RUBY'
    $LOAD_PATH.unshift(*ARGV)
    require 'objspace'
    require 'ox'
    often, once = %w[often once].map do |name|
      "<r #{Array.new(1000) { |i| %(#{name}#{i}="v") }.join(' ')}/>"
    end
    GC.disable
    Ox.load('<r marker="v"/>', mode: :generic, symbolize_keys: false)
    cache = ObjectSpace.each_object(Ox::Cache).find { |c| ObjectSpace.reachable_objects_from(c).include?('marker') }
    20.times { Ox.load(often, mode: :generic, symbolize_keys: false) }
    Ox.load(once, mode: :generic, symbolize_keys: false)
    GC.enable
    GC.stress = true
    walked = ObjectSpace.reachable_objects_from(cache)
    GC.stress = false
    found = walked.count { |o| o.is_a?(String) && o.start_with?('often') }
    abort("found #{found} of 1000 names") unless 1000 == found
  RUBY

  def setup
    omit('needs ObjectSpace.reachable_objects_from') unless RUBY_ENGINE == 'ruby'
    omit('needs the default GC') if GC.respond_to?(:config) && 'default' != GC.config[:implementation]
  end

  def test_walk_keeps_the_names
    was_disabled = GC.disable
    load_names('kept')
    assert_equal([200] * 8, Array.new(8) { count_names('kept') })
  ensure
    GC.enable unless was_disabled
  end

  def test_gc_retires_unused_names
    load_names('unused')
    10.times { GC.start }
    assert_equal(0, count_names('unused'))
  end

  def test_gc_retires_walked_names
    omit('Ruby 2.7 needs the walked names kept') if RUBY_VERSION < '3.0'
    load_names('walked')
    count_names('walked')
    10.times { GC.start }
    assert_equal(0, count_names('walked'))
  end

  def test_gc_during_a_walk
    in_r, in_w = IO.pipe
    in_w.write(GC_SCRIPT)
    in_w.close
    # Only the load path is passed on. A -r in RUBYOPT would run before it is set.
    paths = $LOAD_PATH.map { |d| File.path(d) }
    pid = Process.spawn({ 'RUBYOPT' => nil }, RbConfig.ruby, '-', *paths, in: in_r)
    in_r.close
    waiter = Process.detach(pid)
    finished = waiter.join(60)
    Process.kill(:KILL, pid) unless finished
    assert(finished, 'the walk did not finish')
    assert(waiter.value.success?, waiter.value.to_s)
  end

  private

  def load_names(prefix)
    xml = "<r #{Array.new(200) { |i| %(#{prefix}#{i}="v") }.join(' ')}/>"
    Ox.load(xml, mode: :generic, symbolize_keys: false)
  end

  def count_names(prefix)
    ObjectSpace.each_object(Ox::Cache).sum do |c|
      ObjectSpace.reachable_objects_from(c).count { |o| o.is_a?(String) && o.start_with?(prefix) }
    end
  end
end
