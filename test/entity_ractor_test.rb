#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: the entity table was built the first time an entity was
# converted, and Ractors doing that at the same time corrupted it. The table
# is built once per process, so each try runs in a new one.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'etc'
require 'rbconfig'
require 'tempfile'
require 'ox'

class EntityRactorTest < ::Test::Unit::TestCase
  # Each Ractor parses once without an entity and reports that it is ready.
  # Then all of them get the same moment to start, so that they convert their
  # first entity together even when they start slowly or on few CPUs.
  SCRIPT = <<~'RUBY'
    # encoding: UTF-8
    $LOAD_PATH.unshift(*ARGV)
    require 'ox'
    Warning[:experimental] = false
    ractors = Array.new(8) do
      Ractor.new(Ractor.current) do |main|
        Ox.load('<e>x</e>', mode: :generic)
        main.send(:ready)
        at = Ractor.receive
        nil while Process.clock_gettime(Process::CLOCK_MONOTONIC) < at
        Array.new(200) do
          Ox.load('<e>&copy;&eacute;&nbsp;</e>', mode: :generic, convert_special: true, skip: :skip_none).text
        end.uniq
      end
    end
    ractors.size.times { Ractor.receive }
    at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.1
    ractors.each { |r| r.send(at) }
    texts = ractors.flat_map { |r| r.respond_to?(:value) ? r.value : r.take }.uniq
    abort(texts.inspect) unless texts == ["\u00A9\u00E9\u00A0"]
    # A corrupted table may still give these three right. Names that are not in
    # it are looked up to the end of their bucket, where a loop never ends, and
    # these 976 reach every bucket.
    976.times { |i| Ox.load("<e>&x#{i};</e>", mode: :generic, convert_special: true) }
  RUBY

  def test_first_entities_in_ractors
    omit('needs Ractor') unless defined?(Ractor) && RUBY_ENGINE == 'ruby'
    # ruby_memcheck sets this. Valgrind runs one thread at a time, so the
    # Ractors cannot race there.
    omit('skipped under Valgrind') if ENV['RUBY_MEMCHECK_RUNNING']
    # On one CPU the first Ractor builds the table before another one runs. From
    # Ruby 3.4, RUBY_MAX_CPU=1 runs the Ractors one at a time too, and on 3.4 the
    # wait below then never ends.
    max_cpu = Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.4') ? ENV['RUBY_MAX_CPU']&.to_i : nil
    omit('needs two CPUs') if Etc.nprocessors < 2 || max_cpu == 1
    5.times { run_in_new_process }
  end

  def run_in_new_process
    Tempfile.create('entity_ractor', binmode: true) do |err|
      in_r, in_w = IO.pipe
      in_w.write(SCRIPT)
      in_w.close
      # Only the load path is passed on. A -r in RUBYOPT would run before it is set.
      paths = $LOAD_PATH.map { |d| File.path(d) }
      pid = Process.spawn({ 'RUBYOPT' => nil }, RbConfig.ruby, '-', *paths, in: in_r, out: File::NULL, err: err)
      in_r.close
      waiter = Process.detach(pid)
      # A corrupted table loops in C, where even a signal to stop is not seen.
      flunk('the Ractors did not finish') unless waiter.join(30)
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
