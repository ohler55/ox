#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: the class name cache of object mode was changed by Ractors
# at the same time, so a name could come back as another class. On Ruby 4.1 a
# class that a Ractor other than the main one cached was also collected.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'etc'
require 'rbconfig'
require 'tempfile'
require 'ox'

class ObjLoadClassCacheRactorTest < ::Test::Unit::TestCase
  # Ruby 4.1 did not keep a class that a Ractor other than the main one cached,
  # once its constant was gone. 1100 fill more than one chunk of the cache. A
  # NameError for the removed constant would be fine too.
  GC_SCRIPT = <<~'RUBY'
    $LOAD_PATH.unshift(*ARGV)
    require 'ox'
    Warning[:experimental] = false
    names = Array.new(1100) { |i| "RemovedLater#{i}" }
    names.each { |n| Object.const_set(n, Class.new) }
    r = Ractor.new(Ractor.make_shareable(names)) do |ns|
      ns.map { |n| Ox.load(%(<o c="#{n}"/>), mode: :object).class.name }
    end
    r.respond_to?(:value) ? r.value : r.take
    names.each { |n| Object.send(:remove_const, n) }
    3.times { GC.start(full_mark: true, immediate_sweep: true) }
    names.each do |n|
      got = Ox.load(%(<c c="#{n}"/>), mode: :object)
      abort(got.inspect) unless got.is_a?(Class) && n == got.name
    rescue NameError
      nil
    end
  RUBY

  # A Ractor stops in const_missing while it resolves Qx, and the main Ractor
  # loads Q meanwhile. That moved the node the Ractor then stored Qx's class in.
  ORDER_SCRIPT = <<~'RUBY'
    $LOAD_PATH.unshift(*ARGV)
    require 'ox'
    Warning[:experimental] = false
    class Q; end
    QxClass = Class.new
    def Object.const_missing(name)
      return super unless :Qx == name

      Ractor.main.send(:resolving)
      Ractor.receive
      QxClass
    end
    r = Ractor.new { Ox.load('<o c="Qx"/>', mode: :object).class }
    Ractor.receive
    got = [Ox.load('<o c="Q"/>', mode: :object).class]
    r.send(:go)
    got << (r.respond_to?(:value) ? r.value : r.take)
    got << Ox.load('<o c="Q"/>', mode: :object).class << Ox.load('<o c="Qx"/>', mode: :object).class
    abort(got.inspect) unless got == [Q, QxClass, Q, QxClass]
  RUBY

  # Within a round the names are prefixes of each other, like Order and
  # OrderItem, so adding one moves the keys of the others. Every round starts
  # at the same moment in all the Ractors.
  RACE_SCRIPT = <<~'RUBY'
    $LOAD_PATH.unshift(*ARGV)
    require 'ox'
    Warning[:experimental] = false
    module ClassCacheRactor; end
    names = Array.new(60) do |r|
      Array.new(8) { |i| Array.new(12) { |k| "ClassCacheRactor::K#{r}X#{k}Y#{'a' * i}" } }
    end
    names.flatten.each { |n| ClassCacheRactor.const_set(n.split('::').last, Class.new) }
    names = Ractor.make_shareable(names)
    ractors = Array.new(8) do |i|
      Ractor.new(Ractor.current, i, names) do |main, id, all|
        wrong = []
        all.each do |round|
          at = Ractor.receive
          nil while Process.clock_gettime(Process::CLOCK_MONOTONIC) < at
          round[id].each do |n|
            got = Ox.load(%(<o c="#{n}"/>), mode: :object).class.name
            wrong << "#{n} gave #{got}" unless got == n
          end
          main.send(:done)
        end
        wrong
      end
    end
    names.size.times do
      at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.002
      ractors.each { |r| r.send(at) }
      ractors.size.times { Ractor.receive }
    end
    wrong = ractors.flat_map { |r| r.respond_to?(:value) ? r.value : r.take }
    names.flatten.each do |n|
      got = Ox.load(%(<o c="#{n}"/>), mode: :object).class.name
      wrong << "#{n} gave #{got} later" unless got == n
    end
    abort("#{wrong.size} wrong, first #{wrong.first}") unless wrong.empty?
  RUBY

  def test_class_cached_in_another_ractor_survives_gc
    omit_unless_ractors_finish
    run_in_new_process(GC_SCRIPT)
  end

  def test_name_loaded_while_another_resolves
    omit_unless_ractors_finish
    run_in_new_process(ORDER_SCRIPT)
  end

  def test_class_names_in_ractors
    omit('needs Ractor') unless defined?(Ractor) && RUBY_ENGINE == 'ruby'
    # ruby_memcheck sets this. Valgrind runs one thread at a time, so the
    # Ractors cannot race there.
    omit('skipped under Valgrind') if ENV['RUBY_MEMCHECK_RUNNING']
    # From Ruby 3.4, RUBY_MAX_CPU=1 runs the Ractors one at a time, and on 3.4
    # the wait for the start never ends then.
    max_cpu = Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.4') ? ENV['RUBY_MAX_CPU']&.to_i : nil
    omit('needs two CPUs') if Etc.nprocessors < 2 || max_cpu == 1
    run_in_new_process(RACE_SCRIPT)
  end

  def omit_unless_ractors_finish
    omit('needs Ractor') unless defined?(Ractor) && RUBY_ENGINE == 'ruby'
    # ruby_memcheck sets this. Valgrind follows the child too, and reports
    # reads in Ruby's own cleanup of the Ractors at exit.
    omit('skipped under Valgrind') if ENV['RUBY_MEMCHECK_RUNNING']
    # Ruby 3.4 does not finish the Ractors with RUBY_MAX_CPU=1, here or in the
    # other Ractor tests.
    omit('Ruby 3.4 with RUBY_MAX_CPU=1') if RUBY_VERSION.start_with?('3.4.') && 1 == ENV['RUBY_MAX_CPU']&.to_i
  end

  # A process that has run Ractors can hang later on old Rubies, so they run in
  # a new one. A broken cache can also crash it.
  def run_in_new_process(script)
    Tempfile.create('class_cache_ractor', binmode: true) do |err|
      in_r, in_w = IO.pipe
      in_w.write(script)
      in_w.close
      # Only the load path is passed on. A -r in RUBYOPT would run before it is set.
      paths = $LOAD_PATH.map { |d| File.path(d) }
      pid = Process.spawn({ 'RUBYOPT' => nil }, RbConfig.ruby, '-', *paths, in: in_r, out: File::NULL, err: err)
      in_r.close
      waiter = Process.detach(pid)
      flunk('the Ractors did not finish') unless waiter.join(60)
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
