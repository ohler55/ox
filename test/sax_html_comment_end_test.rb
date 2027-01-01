#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: Ox.sax_html only ended a comment at "-->", so three
# sequences that end one in a browser were read as comment content and hid the
# markup after them.
#
# The HTML parsing specification ends a comment at a '>' that abruptly closes
# an empty one, <!--> and <!--->, and at a "--!>", which it reads as a "-->"
# with a parse error. Ox scanned for "-->" alone, so all three ran on to the
# next "-->" in the document:
#
#   <html><body><!--><script>alert(1)</script>--></body></html>
#
# The handler got one comment callback holding the whole script element and no
# start_element for it at all, with no error reported, while a browser ends the
# comment at the <!--> and runs the script after it. So a handler scanning
# untrusted HTML went blind to an element the browser runs, and one of those
# three sequences was enough to do it.
#
# XML has no terminator but "-->" and is unchanged: all three are still an
# unterminated comment there.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'stringio'
require 'test/unit'
require 'ox'

class SaxHtmlCommentEndTest < ::Test::Unit::TestCase
  class Watch < ::Ox::Sax
    attr_reader :starts, :texts, :comments, :errors

    def initialize
      super()
      @starts = []
      @texts = []
      @comments = []
      @errors = []
    end

    def start_element(name)
      @starts << name
    end

    def text(value)
      @texts << value
    end

    def comment(value)
      @comments << value
    end

    def error(message, _line, _column)
      @errors << message
    end
  end

  # Each of the three sequences, as the body of a document that holds a later
  # "-->" for the comment to run on to.
  ENDERS = ['<!-->', '<!--->', '<!--x--!>'].freeze

  # Comments that read correctly before this change, and their data. A "--" or
  # a trailing '-' in the data, a "--!" that no '>' follows, and a second '!'
  # after one.
  UNCHANGED = {
    '<!--a--b-->' => 'a--b',
    '<!--a--->' => 'a-',
    '<!--a---->' => 'a--',
    '<!---->' => '',
    '<!--a--!-->' => 'a--!',
    '<!--a--!b-->' => 'a--!b',
    '<!--a--!!>x-->' => 'a--!!>x',
    '<!--a--!->x-->' => 'a--!->x',
    '<!--a<!--b-->' => 'a<!--b'
  }.freeze

  def html(doc)
    w = Watch.new
    Ox.sax_html(w, doc)
    w
  end

  def xml(doc)
    w = Watch.new
    Ox.sax_parse(w, StringIO.new(doc))
    w
  end

  # The documented case. The script used to end up inside the comment.
  def test_a_closed_comment_does_not_hide_the_script_after_it
    ENDERS.each do |ender|
      w = html("<html><body>#{ender}<script>alert(1)</script>--></body></html>")
      assert_equal([:html, :body, :script], w.starts, ender)
      assert_equal(['alert(1)', '-->'], w.texts, ender)
      assert_equal([], w.errors, ender)
    end
  end

  # The data each one carries. The dashes of an abruptly closed empty comment
  # are not content, and neither is the "--!" of a "--!>".
  def test_the_comment_data
    assert_equal([''], html('<html><body><!--><p>a</p></body></html>').comments)
    assert_equal([''], html('<html><body><!---><p>a</p></body></html>').comments)
    assert_equal(['x'], html('<html><body><!--x--!><p>a</p></body></html>').comments)
  end

  # Only in HTML. XML ends a comment at "-->" and nothing else.
  def test_xml_still_reports_an_unterminated_comment
    [['<a><!--></a>', '', '>'], ['<a><!---></a>', '-', '>'], ['<a><!--x--!></a>', 'x--', '!>']].each do |doc, val, text|
      w = xml(doc)
      assert_equal([val], w.comments, doc)
      assert_equal([text], w.texts, doc)
      assert_equal(['Not Terminated: comment not terminated'], w.errors, doc)
    end
  end

  # Comments that already read correctly still do.
  def test_the_comments_that_were_already_right
    UNCHANGED.each do |comment, value|
      w = html("<html><body>#{comment}<p>after</p></body></html>")
      assert_equal([value], w.comments, comment)
      assert_equal([:html, :body, :p], w.starts, comment)
      assert_equal([], w.errors, comment)
    end
  end

  # A "--!" and an abrupt close still report a comment that the input cuts off.
  def test_an_unterminated_comment_in_html
    ['<html><body><!--a--!', '<html><body><!--a--', '<html><body><!--a'].each do |doc|
      w = html(doc)
      assert(w.errors.include?('Not Terminated: comment not terminated'), doc)
    end
  end
end
