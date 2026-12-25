#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox::Builder.io writes to the descriptor, so the XML came out before anything
# the caller had written to the IO that was still in its buffer.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'delegate'
require 'tempfile'
require 'ox'

class BuilderIoFlushTest < ::Test::Unit::TestCase
  def test_file
    Tempfile.create('ox_flush', binmode: true) { |file| assert_in_order(file) }
  end

  # These are not an IO, but have fileno and flush.
  def test_delegators
    Tempfile.create('ox_flush', binmode: true) { |file| assert_in_order(SimpleDelegator.new(file)) }
    tempfile = Tempfile.new('ox_flush', binmode: true)
    assert_in_order(tempfile)
  ensure
    tempfile&.close!
  end

  def test_object_with_only_a_fileno
    Tempfile.create('ox_flush', binmode: true) do |file|
      Ox::Builder.io(Struct.new(:fileno).new(file.fileno), indent: -1) { |b| b.element('a') }
      assert_equal('<a/>', File.binread(file.path))
    end
  end

  # A frozen IO cannot be flushed, and a wrapper passes its FrozenError on.
  def test_frozen_io
    Tempfile.create('ox_flush', binmode: true) do |file|
      io = IO.for_fd(file.fileno, 'wb', autoclose: false).freeze
      [io, SimpleDelegator.new(io)].each do |target|
        Ox::Builder.io(target, indent: -1) { |b| b.element('a') }
      end
      assert_equal('<a/><a/>', File.binread(file.path))
    end
  end

  def test_frozen_wrapper
    wrapper = Struct.new(:io) do
      def fileno
        io.fileno
      end

      def flush
        io.flush
      end
    end
    Tempfile.create('ox_flush', binmode: true) do |file|
      file.write('head')
      Ox::Builder.io(wrapper.new(file).freeze, indent: -1) { |b| b.element('a') }
      assert_equal('head<a/>', File.binread(file.path))
    end
  end

  def test_bad_option_is_refused_before_the_flush
    io = Struct.new(:fileno) do
      def flush
        raise('flushed')
      end
    end
    assert_raise(Ox::ParseError) { Ox::Builder.io(io.new(1), indent: 'x') }
    assert_raise(Ox::ParseError) { Ox::Builder.io(io.new(1), attr_whitespace: :bad) }
  end

  def test_flush_that_opens_another_file
    log = Struct.new(:io, :following) do
      def fileno
        io.fileno
      end

      def flush
        self.io = following
      end
    end
    Tempfile.create('ox_flush', binmode: true) do |first|
      Tempfile.create('ox_flush', binmode: true) do |second|
        Ox::Builder.io(log.new(first, second), indent: -1) { |b| b.element('a') }
        assert_equal(['', '<a/>'], [first, second].map { |f| File.binread(f.path) })
      end
    end
  end

  # Flushing an IO that was never opened raises.
  def test_io_that_was_never_opened
    unopened = Class.new(IO) do
      attr_reader :fileno

      def initialize(fileno)
        @fileno = fileno
      end
    end
    Tempfile.create('ox_flush', binmode: true) do |file|
      Ox::Builder.io(unopened.new(file.fileno), indent: -1) { |b| b.element('a') }
      assert_equal('<a/>', File.binread(file.path))
    end
  end

  private

  def assert_in_order(io)
    io.write("head\n")
    Ox::Builder.io(io, indent: -1) { |b| b.element('a') }
    io.write("\ntail")
    io.flush
    assert_equal("head\n<a/>\ntail", File.binread(io.path))
  end
end
