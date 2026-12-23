#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox::Builder.io kept writing to the descriptor of an IO the caller had closed.
# The next open could get the same number, and the output went into that file.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'tmpdir'
require 'ox'

class BuilderIoClosedTest < ::Test::Unit::TestCase
  def test_write_after_the_io_is_closed
    Dir.mktmpdir do |dir|
      io = File.open(File.join(dir, 'o.xml'), 'w')
      b = Ox::Builder.io(io, indent: -1)
      b.element('a')
      io.close
      other = File.join(dir, 'other.txt')
      File.open(other, 'w') do
        # Larger than the buffer, so this writes, finds the IO closed and writes
        # nothing. The next call raises.
        b.text('x' * 20_000)
        assert_raise(IOError) { b.text('y') }
        assert_raise(IOError) { b.close }
      end
      assert_equal(0, File.size(other))
    end
  end

  # A wrapper can switch files in to_io, or raise there.
  def test_to_io_is_not_called_without_a_need
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      File.open(path, 'w') do |file|
        wrapper = Object.new
        wrapper.define_singleton_method(:fileno) { file.fileno }
        wrapper.define_singleton_method(:to_io) { raise('called') }
        Ox::Builder.io(wrapper, indent: -1) do |b|
          b.element('a')
          b.text('x' * 20_000)
        end
      end
      assert_equal("<a>#{'x' * 20_000}</a>", File.read(path))
    end
  end

  def test_close_after_a_close_that_could_not_write
    Dir.mktmpdir do |dir|
      io = File.open(File.join(dir, 'o.xml'), 'w')
      b = Ox::Builder.io(io, indent: -1)
      b.element('a')
      io.close
      assert_raise(IOError) { b.close }
      # That close did not finish, so the next one raises too.
      assert_raise(IOError) { b.close }
    end
  end

  # TracePoint and debuggers would see an IOError raised and rescued inside.
  def test_finding_the_io_closed_raises_nothing_inside
    omit('TracePoint has no :raise event') unless RUBY_ENGINE == 'ruby'
    Dir.mktmpdir do |dir|
      io = File.open(File.join(dir, 'o.xml'), 'w')
      b = Ox::Builder.io(io, indent: -1)
      b.element('a')
      io.close
      raised = []
      TracePoint.new(:raise) { |tp| raised << tp.raised_exception }.enable { b.text('x' * 20_000) }
      assert_empty(raised)
    end
  end

  def test_close_with_nothing_left_to_write
    Dir.mktmpdir do |dir|
      io = File.open(File.join(dir, 'o.xml'), 'w')
      b = Ox::Builder.io(io, indent: -1)
      # Larger than the buffer, so it goes out at once and leaves the buffer empty.
      b.raw('x' * 20_000)
      io.close
      assert_raise(IOError) { b.close }
    end
  end

  def test_write_after_the_io_is_closed_and_reopened
    Dir.mktmpdir do |dir|
      io = File.open(File.join(dir, 'o.xml'), 'w')
      fd = io.fileno
      b = Ox::Builder.io(io, indent: -1)
      b.element('a')
      io.close
      other = File.join(dir, 'other.txt')
      File.open(other, 'w') do
        io.reopen(File.join(dir, 'o2.xml'), 'w')
        omit('the IO got its old descriptor back') if io.fileno == fd
        assert_raise(IOError) { b.close }
        io.close
      end
      assert_equal(0, File.size(other))
    end
  end

  # pop frees the copy of a long name, and this end tag does not fit in the
  # buffer. Valgrind memcheck (rake test:valgrind) catches a raise that skips the free.
  def test_pop_after_the_io_is_closed
    Dir.mktmpdir do |dir|
      io = File.open(File.join(dir, 'o.xml'), 'w')
      b = Ox::Builder.io(io, indent: -1)
      b.element('n' * 20_000)
      b.text('x')
      io.close
      b.pop
      assert_raise(IOError) { b.close }
    end
  end

  def test_element_block_after_the_io_is_closed
    Dir.mktmpdir do |dir|
      io = File.open(File.join(dir, 'o.xml'), 'w')
      b = Ox::Builder.io(io, indent: -1)
      io.close
      # The start tag does not fit in the buffer, so the call finds the IO closed.
      # It still finishes, and the next call raises.
      b.element('n' * 20_000) {}
      assert_raise(IOError) { b.close }
    end
  end

  # The check reads the IO itself and calls none of its methods.
  def test_io_with_a_closed_method_that_raises
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      io = File.open(path, 'w')
      def io.closed?
        raise 'called'
      end
      begin
        Ox::Builder.io(io, indent: -1) { |b| b.element('a') }
      ensure
        io.singleton_class.send(:remove_method, :closed?)
        io.close
      end
      assert_equal('<a/>', File.read(path))
    end
  end

  def test_close_inside_the_block_then_close_the_io
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      io = File.open(path, 'w')
      Ox::Builder.io(io, indent: 0) do |b|
        b.element('a')
        b.close
        # Writes nothing, so the block's own close still has nothing to do.
        b.text('')
        io.close
      end
      assert_equal("<a/>\n", File.read(path))
    end
  end

  def test_frozen_io
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      File.open(path, 'w') do |io|
        b = Ox::Builder.io(io, indent: -1)
        io.freeze
        b.element('a')
        b.close
      end
      assert_equal('<a/>', File.read(path))
    end
  end
end
