#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox::Builder.io writes to the IO's descriptor and kept no reference to the IO.
# Once the caller dropped its own, GC closed the descriptor, the next open got
# the same number, and the builder wrote into that file instead.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'tmpdir'
require 'ox'

class BuilderIoGcTest < ::Test::Unit::TestCase
  def test_io_outlives_the_callers_reference
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      other = File.join(dir, 'other.txt')
      ios = ObjectSpace::WeakMap.new
      begin
        # Made on another thread, so nothing left on this thread's stack can
        # keep the IO alive.
        b = Thread.new { builder_over(path, ios) }.value
        b.element('a')
        3.times { GC.start(full_mark: true, immediate_sweep: true) }
        File.open(other, 'w') do
          # Larger than the buffer, so the text goes straight to the descriptor.
          b.text('x' * 20_000)
          b.close
        end
      ensure
        # Closed here so the directory can be removed on Windows.
        ios.each_key(&:close)
      end
      assert_equal(0, File.size(other), 'the builder wrote into another file')
      assert_equal("<a>#{'x' * 20_000}</a>", File.read(path))
    end
  end

  # Only the builder holds the IO once this returns.
  def builder_over(path, ios)
    io = File.open(path, 'w')
    ios[io] = true
    Ox::Builder.io(io, indent: -1)
  end
end
