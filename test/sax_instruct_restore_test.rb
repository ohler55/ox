#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: when an instruction has an attribute the SAX parser can not
# read, it goes back to the end of the instruction's content. That position was
# kept relative to the buffer head, so a buffer that slid while the attributes
# were read sent the parser past part of the text that followed.

$: << File.join(File.dirname(__FILE__), '../lib')
$: << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxInstructRestoreTest < ::Test::Unit::TestCase
  class Texts < ::Ox::Sax
    attr_reader :texts

    def initialize
      super
      @texts = []
    end

    def text(value)
      @texts << value
    end
  end

  # Reading the value needs more input and the buffer slides.
  def test_text_after_an_instruction_with_a_bad_attribute_is_kept
    [0, 1000, 2000, 3000, 4000].product([4200, 6000, 20_000]).each do |before, size|
      xml = %(<r>#{'x' * before}<?pi a="#{'y' * size}" b c?>#{'z' * 20_000}</r>)
      [xml, StringIO.new(xml)].each do |input|
        handler = Texts.new
        Ox.sax_parse(handler, input)
        assert_equal('z' * 20_000, handler.texts.last, "#{input.class} #{before} #{size}")
      end
    end
  end
end
