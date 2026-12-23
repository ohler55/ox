#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox::Builder.io dropped what a full pipe or socket did not take, without an
# error. IO.pipe and sockets are nonblocking by default from Ruby 3.0, except on
# Windows.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'delegate'
require 'socket'
require 'test/unit'
require 'timeout'
require 'tmpdir'
require 'ox'

class BuilderIoNonblockTest < ::Test::Unit::TestCase
  # More than a pipe or a socket holds.
  LARGE = 'x' * 1_000_000

  def test_slow_reader
    check_slow_reader(*IO.pipe)
  end

  def test_slow_reader_of_a_socket
    begin
      pair = UNIXSocket.pair
    rescue NameError, NotImplementedError, SystemCallError
      omit('no socket pair')
    end
    check_slow_reader(*pair)
  end

  def test_large_text
    r, w = IO.pipe
    out = read_all(r, w) do
      Ox::Builder.io(w, indent: -1) do |b|
        b.element('a')
        b.text(LARGE)
      end
    end
    assert_equal("<a>#{LARGE}</a>", out)
  end

  # The buffer grows while the pipe is full, but only until it is written.
  def test_small_texts_after_a_large_text
    r, w = IO.pipe
    nonblock(w)
    b = Ox::Builder.io(w, indent: -1)
    b.element('a')
    b.text(LARGE)
    received = 0
    reader = Thread.new do
      loop { received += r.readpartial(65_536).size }
    rescue EOFError
      r.close
    end
    100.times { b.text('y' * 1000) }
    Timeout.timeout(20) { sleep(0.01) until b.pos - received < 20_000 }
  ensure
    w&.close
    reader&.join
  end

  def test_every_call_waits
    calls = {
      element: ['b'], void_element: ['b'], comment: ['c'], doctype: ['d'], text: ['t'],
      cdata: ['c'], raw: ['r'], instruct: ['i'], pop: [], close: []
    }
    calls.each do |name, args|
      r, w = IO.pipe
      nonblock(w)
      b = Ox::Builder.io(w, indent: -1)
      b.element('a')
      b.text(LARGE)
      assert_raise(Timeout::Error, name.to_s) { Timeout.timeout(0.05) { b.public_send(name, *args) } }
      [r, w].each(&:close)
    end
  end

  def test_go_on_after_a_timeout
    r, w = IO.pipe
    nonblock(w)
    b = Ox::Builder.io(w, indent: -1)
    b.element('a')
    b.text(LARGE)
    assert_raise(Timeout::Error) { Timeout.timeout(0.1) { b.text('not written') } }
    out = read_all(r, w) do
      b.text('end')
      b.close
    end
    assert_equal("<a>#{LARGE}end</a>", out)
  end

  def test_close_again_after_a_timeout
    r, w = IO.pipe
    nonblock(w)
    b = Ox::Builder.io(w, indent: 0)
    b.element('a')
    b.text(LARGE)
    assert_raise(Timeout::Error) { Timeout.timeout(0.1) { b.close } }
    assert_equal("<a>#{LARGE}</a>\n", read_all(r, w) { b.close })
  end

  # Here only the end of the document is left for close to write.
  def test_close_again_after_a_timeout_at_its_end
    r, w = IO.pipe
    nonblock(w)
    filled = fill(w)
    b = Ox::Builder.io(w, indent: 0)
    b.element('a')
    assert_raise(Timeout::Error) { Timeout.timeout(0.1) { b.close } }
    assert_equal("<a/>\n", read_all(r, w) { b.close }[filled..-1])
  end

  def test_write_after_a_timeout_in_close
    r, w = IO.pipe
    nonblock(w)
    filled = fill(w)
    b = Ox::Builder.io(w, indent: 0)
    b.element('a')
    assert_raise(Timeout::Error) { Timeout.timeout(0.1) { b.close } }
    out = read_all(r, w) do
      b.element('b')
      b.close
    end
    assert_equal("<a/>\n<b/>\n", out[filled..-1])
  end

  def test_closed_after_a_timeout_in_close
    r, w = IO.pipe
    nonblock(w)
    fill(w)
    b = Ox::Builder.io(w, indent: 0)
    b.element('a')
    assert_raise(Timeout::Error) { Timeout.timeout(0.1) { b.close } }
    w.close
    assert_raise(IOError) { b.close }
  ensure
    r&.close
  end

  def test_closed_while_waiting
    [->(io) { io }, ->(io) { SimpleDelegator.new(io) }, ->(io) { io.freeze }].each do |wrap|
      r, w = IO.pipe
      nonblock(w)
      b = Ox::Builder.io(wrap.call(w), indent: -1)
      b.element('a')
      b.text(LARGE)
      closer = Thread.new do
        sleep(0.1)
        w.close
      end
      Timeout.timeout(20) { assert_raise(IOError) { b.text('y') } }
      closer.join
      r.close
    end
  end

  def test_closed_before_the_next_call
    [->(io) { io }, ->(io) { SimpleDelegator.new(io) }].each do |wrap|
      r, w = IO.pipe
      nonblock(w)
      fd = w.fileno
      b = Ox::Builder.io(wrap.call(w), indent: -1)
      b.element('a')
      b.text(LARGE)
      w.close
      assert_equal(0, size_of_file_with(fd) { assert_raise(IOError) { b.text('y') } })
      r.close
    end
  end

  def test_io_timeout
    omit('no IO#timeout') unless IO.method_defined?(:timeout=)
    r, w = IO.pipe
    nonblock(w)
    w.timeout = 0.1
    b = Ox::Builder.io(w, indent: -1)
    b.element('a')
    b.text(LARGE)
    Timeout.timeout(20) { assert_raise(IO::TimeoutError) { b.text('y') } }
  ensure
    [r, w].compact.each(&:close)
  end

  # Only the builder refers to the IO that to_io makes here.
  def test_to_io_that_makes_a_new_io
    r, w = IO.pipe
    nonblock(w)
    wrapper = Struct.new(:fileno) { define_method(:to_io) { IO.for_fd(fileno, 'w', autoclose: false) } }.new(w.fileno)
    b = Ox::Builder.io(wrapper, indent: -1)
    b.element('a')
    4.times { GC.start }
    b.text(LARGE)
    out = read_all(r, w) do
      b.text('y')
      5.times do
        Array.new(3000) { Object.new }
        GC.start(full_mark: false)
      end
      b.text(LARGE)
      b.close
    end
    assert_equal("<a>#{LARGE}y#{LARGE}</a>", out)
  end

  # What is left must not go to a file that gets the same descriptor.
  def test_object_without_to_io
    r, w = IO.pipe
    nonblock(w)
    fd = w.fileno
    b = Ox::Builder.io(Struct.new(:fileno).new(fd), indent: -1)
    b.element('a')
    b.text(LARGE)
    w.close
    assert_equal(0, size_of_file_with(fd) { b.close })
  ensure
    r&.close
  end

  def test_file_after_its_block_raised
    omit('no mkfifo') unless File.respond_to?(:mkfifo)
    Dir.mktmpdir do |dir|
      fifo = File.join(dir, 'fifo')
      begin
        File.mkfifo(fifo)
      rescue NotImplementedError
        omit('no mkfifo')
      end
      r = File.open(fifo, File::RDONLY | File::NONBLOCK)
      fd = File.open(File::NULL, &:fileno)
      b = nil
      assert_raise(RuntimeError) do
        Ox::Builder.file(fifo, indent: -1) do |builder|
          b = builder
          nonblock(IO.for_fd(fd, 'w', autoclose: false))
          b.element('a')
          b.text(LARGE)
          raise('stop')
        end
      end
      assert_equal(0, size_of_file_with(fd) { b.text('y') })
      r.close
    end
  end

  def test_frozen_io
    r, w = IO.pipe
    nonblock(w)
    frozen = IO.for_fd(w.fileno, 'w', autoclose: false).freeze
    out = read_all(r, w) do
      Ox::Builder.io(frozen, indent: -1) do |b|
        b.element('a')
        b.text(LARGE)
      end
    end
    assert_equal("<a>#{LARGE}</a>", out)
  end

  private

  def nonblock(io)
    omit('Windows is not covered') if RUBY_PLATFORM.match?(/mswin|mingw/)
    require 'io/nonblock'
    io.nonblock = true
  rescue LoadError, NotImplementedError
    omit('no nonblocking IO')
  end

  def fill(io)
    size = 0
    loop { size += io.write_nonblock('.' * 4096) }
  rescue IO::WaitWritable
    size
  end

  def size_of_file_with(descriptor)
    Dir.mktmpdir do |dir|
      File.open(File.join(dir, 'other'), 'w') do |file|
        omit('got another descriptor') unless file.fileno == descriptor
        Timeout.timeout(20) { yield }
        file.size
      end
    end
  end

  def check_slow_reader(reader, writer)
    builder = Ox::Builder.new(indent: 2)
    write(builder)
    assert_equal(builder.to_s, read_all(reader, writer) { write(Ox::Builder.io(writer, indent: 2)) })
  end

  def write(builder)
    builder.element('top')
    2000.times do |i|
      builder.element("e#{i % 7}", 'i' => i.to_s, 'v' => '<&>')
      builder.text("text #{i} <&> " * 20)
      builder.pop
    end
    builder.close
  end

  # The reader starts late, so the writer finds the pipe or the socket full.
  def read_all(reader, writer)
    nonblock(writer)
    thread = Thread.new do
      sleep(0.05)
      reader.read
    end
    Timeout.timeout(20) { yield }
    writer.close unless writer.closed?
    thread.value
  ensure
    reader.close
  end
end
