#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: after a "<!" that is not a DOCTYPE, a CDATA or a comment, the
# SAX parser took part of the next tag as the declaration, or stopped reading.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'tmpdir'
require 'ox'

class SaxDeclarationTest < ::Test::Unit::TestCase
  class Handler
    attr_reader :seen

    def initialize
      @seen = []
    end

    def start_element(name)
      @seen << [:start, name]
    end

    def end_element(name)
      @seen << [:end, name]
    end

    def text(value)
      @seen << [:text, value]
    end

    def doctype(value)
      @seen << [:doctype, value]
    end

    def cdata(value)
      @seen << [:cdata, value]
    end

    def error(message, line, column)
      @seen << [:error, message, line, column]
    end
  end

  # A String and a StringIO are read in another way than any other IO.
  class ChunkIO
    attr_reader :largest

    def initialize(doc, size)
      @doc = doc
      @size = size
      @pos = 0
      @largest = 0
    end

    def readpartial(max)
      raise EOFError if @doc.bytesize <= @pos

      @largest = [@largest, max].max
      chunk = @doc.byteslice(@pos, [@size, max].min)
      @pos += chunk.bytesize
      chunk
    end
  end

  UNEXPECTED = 'Unexpected Character: DOCTYPE, CDATA, or comment expected'
  NOT_TERMINATED = 'Not Terminated: document not terminated'
  OPTIONS = {symbolize: true, convert_special: true, skip: :skip_none, strip_namespace: false}.freeze

  # Around the 8 characters the parser reads to look for a keyword, and with what
  # used to end the declaration early.
  UNKNOWN = [
    '<!>', '<! >', '<!a>', '<!abcdef>', '<!abcdefg>', '<!abcdefgh>', '<!abcdefghi>',
    '<!foo bar baz qux>', '<!foobarbaz=qux>', '<!foobarbaz/>', '<!foobarbaz?>', '<!foo <i>', '<!foobarbaz <i>',
    "<!foo\nbar baz qux\n>", '<!ELEMENT br EMPTY>', '<!DOCTYP html>', '<![CDATA>', '<![if !IE]>', '<![endif]>'
  ].freeze

  def test_elements_after_an_unknown_declaration
    UNKNOWN.each do |decl|
      each_parse("<div>#{decl}<b>x</b>y</div>") do |seen, how|
        assert_equal([[:start, :div], [:error, UNEXPECTED, 1, 9],
                      [:start, :b], [:text, 'x'], [:end, :b], [:text, 'y'], [:end, :div]], seen, "#{decl} #{how}")
      end
    end
  end

  def test_text_after_an_unknown_declaration
    each_parse('<div><!abcdefg>text</div>') do |seen, how|
      assert_equal([[:start, :div], [:error, UNEXPECTED, 1, 9], [:text, 'text'], [:end, :div]], seen, how)
    end
  end

  def test_unknown_declaration_at_the_end
    each_parse('<br/><!>') do |seen, how|
      assert_equal([[:start, :br], [:end, :br], [:error, UNEXPECTED, 1, 9]], seen, how)
    end
  end

  def test_declaration_across_a_buffer_refill
    (4080..4100).each do |cnt|
      text = 'x' * cnt
      each_parse("<div>#{text}<!foo bar baz qux><b>y</b></div>") do |seen, how|
        assert_equal([[:start, :div], [:text, text], [:error, UNEXPECTED, 1, cnt + 9],
                      [:start, :b], [:text, 'y'], [:end, :b], [:end, :div]], seen, "#{cnt} #{how}")
      end
    end
  end

  def test_long_declaration_does_not_grow_the_buffer
    input = ChunkIO.new("<div><!foo#{' bar' * 25_000}><b>x</b></div>", 4096)
    assert_equal([[:start, :b], [:text, 'x'], [:end, :b], [:end, :div]], parse(:sax_parse, input, OPTIONS)[2..-1])
    assert_operator(input.largest, :<, 10_000)
  end

  def test_nul_in_a_declaration
    ["<!foo\0>", "<!foo bar b\0z>", "<!foo bar b\0\0>"].each do |decl|
      [7, 4096].each do |size|
        seen = parse(:sax_parse, ChunkIO.new("<div>#{decl}<b>x</b></div>", size), OPTIONS)
        assert_equal([[:start, :div], [:error, UNEXPECTED, 1, 9],
                      [:start, :b], [:text, 'x'], [:end, :b], [:end, :div]], seen, "#{decl.inspect} #{size}")
      end
    end
  end

  # A FIFO without data fails to read as long as it is open for writing.
  def test_failed_read_in_a_declaration
    omit('needs File.mkfifo') unless File.respond_to?(:mkfifo)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'fifo')
      File.mkfifo(path)
      File.open(path, File::RDONLY | File::NONBLOCK) do |input|
        File.open(path, 'w') do |output|
          output.write("<div><!foo bar b\0z")
          output.flush
          handler = Handler.new
          handler.define_singleton_method(:error) do |*args|
            raise 'the parser does not stop' if 100 < @seen.size

            super(*args)
          end
          Ox.sax_parse(handler, input, OPTIONS)
          assert_equal([:end, :div], handler.seen.last)
        end
      end
    end
  end

  def test_position_after_an_unknown_declaration
    each_parse("<div><!foo bar\nbaz qux><b>x</b></i></div>") do |seen, how|
      assert_equal([:error, "Start End Mismatch: element 'i' closed but not opened", 2, 17], seen[5], how)
    end
  end

  def test_declaration_without_an_end
    ['<!a', '<!foo bar', '<!foo bar baz qux'].each do |decl|
      each_parse("<br/>#{decl}") do |seen, how|
        assert_equal([[:start, :br], [:end, :br], [:error, UNEXPECTED, 1, 9]], seen[0, 3], "#{decl} #{how}")
        assert_equal([[:error, NOT_TERMINATED]], seen[3..-1].map { |e| e[0, 2] }, "#{decl} #{how}")
      end
    end
  end

  def test_doctype_and_cdata
    each_parse('<!DOCTYPE html><div><![CDATA[a>b]]><b>x</b></div>') do |seen, how|
      assert_equal([[:doctype, ' html'], [:start, :div], [:cdata, 'a>b'],
                    [:start, :b], [:text, 'x'], [:end, :b], [:end, :div]], seen, how)
    end
  end

  private

  def each_parse(doc)
    [nil, 7, 4096].each do |size|
      [
        [:sax_html, {overlay: Ox.sax_html_overlay}],
        [:sax_parse, {smart: false}],
        [:sax_parse, {smart: true}]
      ].each do |name, opts|
        input = size ? ChunkIO.new(doc, size) : doc
        yield(parse(name, input, OPTIONS.merge(opts)), "#{name} #{opts[:smart]} #{size}")
      end
    end
  end

  def parse(name, input, opts)
    handler = Handler.new
    Ox.public_send(name, handler, input, opts)
    handler.seen
  end
end
