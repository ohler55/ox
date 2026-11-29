#!/usr/bin/env ruby
# frozen_string_literal: true

# The block form of Ox::Builder.file closes the builder again when the block
# returns, so a close inside the block is a second close. That one wrote to the
# closed descriptor and called fclose() on the same FILE again.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'tmpdir'
require 'ox'

class BuilderCloseTest < ::Test::Unit::TestCase
  def test_closed_inside_its_block
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      Ox::Builder.file(path, indent: 0) { |b| b.element('a'); b.close }
      assert_equal("<a/>\n", File.read(path))
    end
  end

  def test_closed_twice
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      other = File.join(dir, 'other.txt')
      fd = lowest_free_fd
      b = Ox::Builder.file(path, indent: 0)
      b.element('a')
      b.close
      pos = b.pos
      File.open(other, 'w') do |f|
        omit('the descriptor the builder closed was not reused') unless f.fileno == fd
        b.close
      end
      assert_equal("<a/>\n", File.read(path))
      assert_equal('', File.read(other))
      assert_equal(pos, b.pos)
    end
  end

  def test_write_after_close
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'o.xml')
      other = File.join(dir, 'other.txt')
      fd = lowest_free_fd
      b = Ox::Builder.file(path, indent: 0)
      b.element('a')
      b.close
      File.open(other, 'w') do |f|
        omit('the descriptor the builder closed was not reused') unless f.fileno == fd
        # Larger than the buffer, so the text goes straight to the descriptor.
        b.text('x' * 20_000)
      end
      assert_equal("<a/>\n", File.read(path))
      assert_equal('', File.read(other))
    end
  end

  # The builder opens its file on this one, and an open after its close gets it
  # back.
  def lowest_free_fd
    File.open(File::NULL, &:fileno)
  end
end
