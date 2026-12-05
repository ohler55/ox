#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox::Builder.file kept its file open when the block raised or exited early,
# when the builder was collected without close, and when an option was bad.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'fileutils'
require 'tmpdir'
require 'ox'

class BuilderFileLeakTest < ::Test::Unit::TestCase
  FD_DIR = ['/proc/self/fd', '/dev/fd'].find { |d| File.directory?(d) }

  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, 'out.xml')
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  # The GC before the first count collects what earlier tests left, so that
  # their descriptors do not close in the middle and hide new ones.
  def open_fds(gc: false)
    omit('no directory lists the open descriptors') if FD_DIR.nil?
    3.times { GC.start } if gc
    Dir.children(FD_DIR).size
  end

  def assert_no_fd_left(&block)
    before = open_fds(gc: true)
    20.times(&block)
    assert_equal(before, open_fds)
  end

  def test_block_that_raises
    assert_no_fd_left do
      assert_raise(RuntimeError) { Ox::Builder.file(@path) { |b| b.element('a'); raise 'stop' } }
    end
  end

  def test_block_that_throws
    assert_no_fd_left { catch(:out) { Ox::Builder.file(@path) { |b| b.element('a'); throw :out } } }
  end

  def test_block_that_breaks
    assert_no_fd_left do
      assert_equal(:done, Ox::Builder.file(@path) { |b| b.element('a'); break :done })
    end
  end

  def test_bad_option
    assert_no_fd_left { assert_raise(Ox::ParseError) { Ox::Builder.file(@path, indent: 'x') } }
  end

  def test_builder_collected_without_close
    omit('only CRuby frees the builder at GC') unless RUBY_ENGINE == 'ruby'
    before = open_fds(gc: true)
    # A thread keeps the builders off this stack, which the GC scans.
    Thread.new { 20.times { |i| Ox::Builder.file(File.join(@dir, "#{i}.xml")) } }.join
    assert_equal(before, open_fds(gc: true))
  end

  # Windows cannot remove a file that is still open, and the descriptor count
  # above is not available there.
  def test_file_can_be_removed_after_a_raise
    assert_raise(RuntimeError) { Ox::Builder.file(@path) { |b| b.element('a'); raise 'stop' } }
    File.delete(@path)
    assert_false(File.exist?(@path))
  end

  def test_bad_option_leaves_the_file_alone
    File.write(@path, 'keep')
    assert_raise(Ox::ParseError) { Ox::Builder.file(@path, size: 'x') }
    assert_raise(TypeError) { Ox::Builder.file(@path, 1) }
    assert_equal('keep', File.read(@path))
  end

  # The size is larger than the inline buffer, so the buffer is allocated before
  # the open fails. Valgrind sees whether it is freed.
  def test_large_size_and_a_path_that_cannot_be_opened
    path = File.join(@dir, 'none', 'out.xml')
    assert_no_fd_left { assert_raise(IOError) { Ox::Builder.file(path, size: 32_768) } }
  end

  # The names are longer than the inline buffer of an element, so Valgrind
  # sees whether the early exit frees them.
  def test_close_after_an_early_exit
    written = nil
    b = Ox::Builder.file(@path) do |x|
      128.times { x.element('r' * 100) }
      written = File.binread(@path)
      break x
    end
    assert_equal(written, File.binread(@path))
    b.close
    assert_equal(written, File.binread(@path))
    assert_nil(b.element('next'))
  end

  def test_write_after_an_early_exit
    other = File.join(@dir, 'other.txt')
    fd = File.open(File::NULL, &:fileno)
    b = Ox::Builder.file(@path) { |x| break x }
    File.open(other, 'w') do |f|
      omit('the descriptor the builder closed was not reused') unless f.fileno == fd
      # Larger than the buffer, so the text goes straight to the descriptor.
      b.text('x' * 20_000)
      b.close
    end
    assert_equal('', File.read(other))
  end
end
