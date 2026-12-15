#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: only <script> was read as raw text, so a comment opened
# inside <style>, <textarea> or <title> hid the markup after the end tag.
#
# The HTML parsing specification reads <style> as raw text and <textarea> and
# <title> as escapable raw text. Nothing inside one of those starts markup, so
# each ends at its own end tag, the same way <script> does. The hint table in
# sax_hint.c set the jump flag on <script> alone, so the other three were read
# as ordinary markup containers and a comment inside one ran to the next -->:
#
#   <style><!--</style><img src="x" onerror="alert(1)">--></style>
#
# The handler got a single comment callback holding the end tag and the whole
# img element and no start_element for img at all, while a browser ends the
# style at that </style> and the img after it is live markup. The same input
# with <script> in place of <style> already reported the img. So a handler
# scanning untrusted HTML went blind to an element a browser runs, and one
# comment opened inside a style, a textarea or a title was enough to do it.
#
# All three are jump elements now. A character reference is still expanded in
# <textarea> and <title>, which the specification calls escapable raw text,
# and left alone in <script> and <style>, which hold raw text.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class SaxRawTextTest < ::Test::Unit::TestCase
  class Watch < ::Ox::Sax
    attr_reader :starts, :ends, :texts, :attrs, :comments

    def initialize
      super()
      @starts = []
      @ends = []
      @texts = []
      @attrs = []
      @comments = []
    end

    def start_element(name)
      @starts << name
    end

    def end_element(name)
      @ends << name
    end

    def text(value)
      @texts << value
    end

    def attr(name, value)
      @attrs << [name, value]
    end

    def comment(value)
      @comments << value
    end
  end

  RAW = %w[script style].freeze
  ESCAPABLE = %w[textarea title].freeze
  ALL = (RAW + ESCAPABLE).freeze

  def setup
    @saved = Ox.default_options
    Ox.default_options = { symbolize_keys: true, skip: :skip_none, convert_special: true, overlay: nil }
  end

  def teardown
    Ox.default_options = @saved
  end

  def parse(html)
    w = Watch.new
    Ox.sax_html(w, html)
    w
  end

  # The documented case. A comment opened inside the element used to swallow
  # the end tag and the img, so neither was ever reported.
  def test_a_comment_does_not_hide_the_markup_after_the_end_tag
    ALL.each do |el|
      w = parse("<html><body><#{el}><!--</#{el}>" \
                '<img src="x" onerror="alert(1)">--></body></html>')
      assert_equal(['<!--'], w.texts.first(1), el)
      assert_equal([], w.comments, el)
      assert(w.starts.include?(:img), "#{el}: img was not reported")
      assert_equal([[:src, 'x'], [:onerror, 'alert(1)']], w.attrs, el)
    end
  end

  # Nothing inside one of these starts an element, however it is spelled.
  def test_the_content_is_one_text_callback
    ALL.each do |el|
      w = parse("<html><body><#{el}>a<b>c</b><!--d--></#{el}><p>after</p></body></html>")
      assert_equal(['a<b>c</b><!--d-->', 'after'], w.texts, el)
      assert_equal(%i[html body] + [el.to_sym] + %i[p], w.starts, el)
      assert_equal([], w.comments, el)
    end
  end

  # Escapable raw text expands a character reference, raw text does not.
  def test_character_references
    ESCAPABLE.each do |el|
      w = parse("<html><body><#{el}>Tom &amp; &#65;</#{el}></body></html>")
      assert_equal(['Tom & A'], w.texts, el)
    end
    RAW.each do |el|
      w = parse("<html><body><#{el}>Tom &amp; &#65;</#{el}></body></html>")
      assert_equal(['Tom &amp; &#65;'], w.texts, el)
    end
  end

  # :convert_special => false leaves the reference alone in all four.
  def test_convert_special_off_leaves_the_reference
    ALL.each do |el|
      w = Watch.new
      Ox.sax_html(w, "<html><body><#{el}>a &amp; b</#{el}></body></html>", convert_special: false)
      assert_equal(['a &amp; b'], w.texts, el)
    end
  end

  # An empty element, a self closed one and one that is never closed all keep
  # reading the way <script> already did.
  def test_the_edges
    ALL.each do |el|
      assert_equal([''], parse("<html><body><#{el}></#{el}></body></html>").texts, el)

      w = parse("<html><body><#{el}/><p>after</p></body></html>")
      assert_equal(%i[html body] + [el.to_sym] + %i[p], w.starts, el)

      errors = []
      h = Watch.new
      h.define_singleton_method(:error) { |message, _line, _column| errors << message }
      Ox.sax_html(h, "<html><body><#{el}>x")
      assert(errors.any? { |e| e.start_with?('Not Terminated: not terminated') },
             "#{el}: an unterminated element should be reported")
    end
  end
end
