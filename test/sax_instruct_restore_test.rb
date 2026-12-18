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

  # The content is too long, so the parser goes back to where it got too long.
  # Reading the rest of the value needs more input and the buffer slides.
  def test_text_after_an_instruction_with_a_bad_attribute_is_kept
    xml = %(<r>#{'x' * 2000}<?pi a="#{'y' * 20_000}" b c?></r>)
    [xml, StringIO.new(xml)].each do |input|
      handler = Texts.new
      Ox.sax_parse(handler, input)
      assert_equal(15_907, handler.texts.last.count('y'), input.class.name)
    end
  end
end
