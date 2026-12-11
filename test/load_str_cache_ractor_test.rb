#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: on Ruby 4.1 the cache of String names kept Strings that a
# Ractor other than the main one made. The GC of that Ractor freed them, and
# later loads returned the freed Strings.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'rbconfig'
require 'tempfile'
require 'ox'

class LoadStrCacheRactorTest < ::Test::Unit::TestCase
  # The Ractor allocates after it adds the names so that its own GC runs, while
  # the main Ractor gets the same names back from the cache.
  SCRIPT = <<~'RUBY'
    $LOAD_PATH.unshift(*ARGV)
    require 'ox'
    Warning[:experimental] = false
    n = 3000
    # 34 bytes, the longest name the cache keeps.
    name = ->(k) { format('a%033d', k) }
    load_key = ->(k) { Ox.load(%(<e #{name.call(k)}="1"/>), mode: :generic, symbolize_keys: false).attributes.keys.first }
    r = Ractor.new(Ractor.current, n) do |main, count|
      count.times { |k| Ox.load(%(<e #{format('a%033d', k)}="1"/>), mode: :generic, symbolize_keys: false) }
      main.send(:ready)
      300.times { 10_000.times { |i| "x#{i}" } }
    end
    Ractor.receive
    kept = Array.new(5) { Array.new(n) { |k| load_key.call(k) } }
    r.respond_to?(:value) ? r.value : r.take
    3.times { GC.start(full_mark: true, immediate_sweep: true) }
    kept << Array.new(n) { |k| load_key.call(k) }
    kept.each do |keys|
      keys.each_with_index { |key, k| abort("#{key.inspect} for #{name.call(k)}") unless name.call(k) == key }
    end
  RUBY

  def test_names_cached_by_another_ractor_survive_its_gc
    omit('needs Ractor') unless defined?(Ractor) && RUBY_ENGINE == 'ruby'
    # ruby_memcheck sets this. Valgrind follows the child too, and reports
    # reads in Ruby's own cleanup of the Ractors at exit.
    omit('skipped under Valgrind') if ENV['RUBY_MEMCHECK_RUNNING']
    # Ruby 3.4 does not finish the Ractors with RUBY_MAX_CPU=1, here or in the
    # other Ractor tests.
    omit('Ruby 3.4 with RUBY_MAX_CPU=1') if RUBY_VERSION.start_with?('3.4.') && 1 == ENV['RUBY_MAX_CPU']&.to_i
    run_in_new_process(SCRIPT)
  end

  # A broken cache crashes the process, so the script runs in a new one.
  def run_in_new_process(script)
    Tempfile.create('str_cache_ractor', binmode: true) do |err|
      in_r, in_w = IO.pipe
      in_w.write(script)
      in_w.close
      # Only the load path is passed on. A -r in RUBYOPT would run before it is set.
      paths = $LOAD_PATH.map { |d| File.path(d) }
      pid = Process.spawn({ 'RUBYOPT' => nil }, RbConfig.ruby, '-', *paths, in: in_r, out: File::NULL, err: err)
      in_r.close
      waiter = Process.detach(pid)
      flunk('the Ractor did not finish') unless waiter.join(60)
      err.rewind
      assert(waiter.value.success?, "#{waiter.value}\n#{err.read.force_encoding(Encoding::UTF_8).scrub}")
    ensure
      if waiter&.alive?
        begin
          Process.kill(:KILL, pid)
        rescue Errno::ESRCH
          nil
        end
        waiter.join
      end
      [in_r, in_w].compact.each { |io| io.close unless io.closed? }
    end
  end
end
