#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class LocateTest < Test::Unit::TestCase
  def setup
    @doc = Ox.load(<<~XML, mode: :generic)
      <top>
        <a k="1"><b>x</b><b n="2">y</b></a>
        <a k="2"><b>z</b><a k="3"><b n="4">w</b></a></a>
        <!--note-->
      </top>
    XML
  end

  def texts(path)
    @doc.locate(path).map { |n| n.is_a?(Ox::Element) ? n.text : n }
  end

  def test_each_step_applies_to_every_element
    assert_equal(['x', 'y', 'z'], texts('a/b'))
    assert_equal(['x', 'z'], texts('a/b[0]'))
    assert_equal(['x', 'z'], texts('a/b[+0]'))
    assert_equal(['y'], texts('a/b[1]'))
    assert_equal(['y', 'z'], texts('a/b[-1]'))
    assert_equal(['z'], texts('a[@k=2]/b'))
    assert_equal(['2'], texts('a/b/@n'))
    assert_equal(['x', 'y', 'z'], texts('a/^Element/^Text'))
    assert_equal(['w', 'x', 'y', 'z'], texts('*/b/^Text'))
  end

  def test_an_invalid_step_raises_only_when_it_is_reached
    assert_raise(Ox::InvalidPath) { @doc.locate('a/@k/b') }
    assert_raise(Ox::InvalidPath) { @doc.locate('a/b[0') }
    assert_equal([], @doc.locate('none/@k/b'))
    assert_equal([], @doc.locate('none/b[0'))
  end

  def test_the_error_names_the_rest_of_the_path
    ['b[1x]/c', 'b[0/c', '@k/b'].each do |rest|
      e = assert_raise(Ox::InvalidPath) { @doc.locate("a/#{rest}") }
      assert_equal("#{rest} is not a valid location.", e.message)
    end
  end
end
