#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test for #280: a comment inside a DOCTYPE that contains a quote.
#
# read_delimited() scans the DOCTYPE by matching quotes, brackets and angle
# brackets. A '<' started a scan to the matching '>', so a quote inside a
# comment like <!-- it's --> started a string that never ended, and the parse
# ran to the end of the document and failed with "doctype not terminated".

$: << File.join(File.dirname(__FILE__), '../lib')
$: << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'stringio'
require 'ox'

class DoctypeCommentTest < ::Test::Unit::TestCase
  class Handler < Ox::Sax
    attr_reader :doctype_text, :errors

    def initialize
      super
      @errors = []
    end

    def doctype(str)
      @doctype_text = str
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  def sax(xml)
    h = Handler.new
    Ox.sax_parse(h, StringIO.new(xml))
    h
  end

  [
    ['apostrophe', %q{<!-- it's a comment -->}],
    ['quote', %q{<!-- say "hi -->}],
    ['bracket', %q{<!-- ] -->}],
    ['angle bracket', %q{<!-- < -->}],
    ['arrow', %q{<!-- a -> it's -->}],
  ].each do |name, comment|
    xml = %Q{<!DOCTYPE x [ #{comment} <!ELEMENT x ANY> ]><x/>}

    define_method("test_parse_comment_with_#{name.tr(' ', '_')}") do
      doc = Ox.parse(xml)
      assert_equal([Ox::DocType, Ox::Element], doc.nodes.map(&:class))
      assert_equal(%Q{x [ #{comment} <!ELEMENT x ANY> ]}, doc.nodes[0].value)
    end

    define_method("test_sax_comment_with_#{name.tr(' ', '_')}") do
      h = sax(xml)
      assert_equal([], h.errors)
      assert_equal(%Q{ x [ #{comment} <!ELEMENT x ANY> ]}, h.doctype_text)
    end
  end

  def test_unterminated_comment_still_errors
    xml = %q{<!DOCTYPE x [ <!-- it's never closed ]><x/>}
    assert_raise(Ox::ParseError) { Ox.parse(xml) }
    refute_empty(sax(xml).errors)
  end
end
