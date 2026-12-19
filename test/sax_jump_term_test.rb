#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: the <script> scan walked past the end tag that followed a
# near miss.
#
# read_jump_term() reads ahead from a '<' to tell whether it starts </script>,
# but it only put the buffer back when it matched. On a near miss the bytes it
# read were gone from read_jump()'s scan, and the last of them is a '<'
# whenever the near miss ends where the real end tag begins:
#
#   <html><body><script>x</s</script><p>after</p></body></html>
#
# The look ahead for the first '<' wants a 'c' and reads the '<' of </script>
# instead, so the scan never gets to try that one. Everything to the end of the
# document was then collected as the script's text and the parse finished with
# "not terminated", with no callback for any element after the script. A
# handler watching markup went blind for the rest of the document, while a
# browser ends the script at the same </script> and reads on from there.
#
# Every proper prefix of "</script" does it, white space is allowed where
# </ script > allows it, and the match is case insensitive, so all of those are
# here. The scan now restores the buffer on a match, or when a near miss stops
# at a '<'.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class SaxJumpTermTest < ::Test::Unit::TestCase
  class Watch < ::Ox::Sax
    attr_reader :starts, :ends, :texts, :errors

    def initialize
      super()
      @starts = []
      @ends = []
      @texts = []
      @errors = []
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

    def error(message, line, column)
      @errors << "#{message} @#{line}:#{column}"
    end
  end

  # Script bodies whose tail is a near miss ending where </script> begins.
  NEAR_MISSES = ['x<', 'x</', 'x</ ', 'x</s', 'x</sc', 'x</scr', 'x</scri', 'x</scrip', 'x</script',
                 'x</SCRIPT', 'x</Scrip'].freeze

  # Bodies that were already read correctly, so nothing about them may change.
  UNCHANGED = ['x', 'a<b', 'a << b', 'a</s<b', 'a</x', 'a</p>', '</s ', "a\nb",
               'a</s >b', 'a</scriptx>b', 'a</script-x >b',
               'if (0 < /script/.exec(a)) b', 'a</ script b'].freeze

  def setup
    @saved = Ox.default_options
    Ox.default_options = { symbolize_keys: true, skip: :skip_none, convert_special: true, overlay: nil }
  end

  def teardown
    Ox.default_options = @saved
  end

  def parse(body)
    w = Watch.new
    Ox.sax_html(w, "<html><body><script>#{body}</script><p>after</p></body></html>")
    w
  end

  def assert_whole_document(body)
    w = parse(body)
    assert_equal(%i[html body script p], w.starts, body.inspect)
    assert_equal(%i[script p body html], w.ends, body.inspect)
    assert_equal([body, 'after'], w.texts, body.inspect)
    assert_empty(w.errors, body.inspect)
  end

  def test_the_end_tag_is_found_after_a_near_miss
    NEAR_MISSES.each { |body| assert_whole_document(body) }
  end

  def test_bodies_without_a_near_miss_are_unchanged
    UNCHANGED.each { |body| assert_whole_document(body) }
  end

  # The case above, spelled out: the near miss stays in the script's text and
  # the <p> after it is markup again.
  def test_the_documented_case
    w = Watch.new
    Ox.sax_html(w, '<html><body><script>x</s</script><p>after</p></body></html>')
    assert_equal(%i[html body script p], w.starts)
    assert_equal(%i[script p body html], w.ends)
    assert_equal(['x</s', 'after'], w.texts)
    assert_empty(w.errors)
  end

  # A script that really has no end tag is still an error.
  def test_an_unterminated_script_is_still_reported
    w = Watch.new
    Ox.sax_html(w, '<html><body><script>x</s')
    assert(w.errors.any? { |e| e.start_with?('Not Terminated: not terminated') },
           'an unterminated script should be reported')
  end

  # A NUL read from an IO after a '<' must not end the scan there. The markup
  # after the script is still reported, as before.
  def test_a_nul_after_a_lt_in_an_io
    r, w = IO.pipe
    w.write("<html><body><script>x<\0z</script><p>after</p></body></html>")
    w.close
    h = Watch.new
    Ox.sax_html(h, r)
    r.close
    assert_equal(%i[html body script p], h.starts)
  end
end
