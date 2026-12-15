#!/usr/bin/env ruby
# frozen_string_literal: true

# Ruby searches the load path for enc/*.so on every unregistered encoding,
# even when the same name has already failed to load.

require 'test/unit'

begin
  paths = $LOAD_PATH.dup
  $LOAD_PATH << File.join(__dir__, '../lib')
  $LOAD_PATH << File.join(__dir__, '../ext')
  require 'ox'
ensure
  $LOAD_PATH.replace(paths)
end

class EncodingLookupTest < ::Test::Unit::TestCase
  LOAD_OPTIONS = {
    effort: :strict, trace: 0, symbolize_keys: true, element_key_mod: nil, attr_key_mod: nil,
    skip: :skip_white, convert_special: true, strip_namespace: false, with_cdata: false
  }.freeze
  SAX_OPTIONS = {
    symbolize: true, smart: false, skip: :skip_white, convert_special: true, strip_namespace: false
  }.freeze

  class Handler < Ox::Sax
    attr_reader :encoding

    def text(value)
      @encoding = value.encoding
    end
  end

  def setup
    @opts = Ox.default_options
    Ox.default_options = LOAD_OPTIONS.merge(mode: nil, encoding: nil, smart: false, overlay: nil)
  end

  def teardown
    Ox.default_options = @opts
  end

  def assert_no_search
    calls = 0
    path = Object.new
    path.define_singleton_method(:to_path) do
      calls += 1
      __dir__
    end
    begin
      $LOAD_PATH << path
      result = yield
    ensure
      $LOAD_PATH.delete(path)
    end
    assert_equal(0, calls)
    result
  end

  def encodings(xml)
    sax = Handler.new
    html = Handler.new
    Ox.sax_parse(sax, xml, SAX_OPTIONS)
    Ox.sax_html(html, xml, SAX_OPTIONS)
    {
      sax: sax.encoding,
      html: html.encoding,
      limited: Ox.load(xml, LOAD_OPTIONS.merge(mode: :limited)).text.encoding,
      auto_limited: Ox.load('<?ox mode="limited"?>' + xml, LOAD_OPTIONS).text.encoding,
      generic: Ox.load(xml, LOAD_OPTIONS.merge(mode: :generic)).root.text.encoding,
      hash: Ox.load(xml, LOAD_OPTIONS.merge(mode: :hash))[:s].encoding,
      hash_no_attrs: Ox.load(xml, LOAD_OPTIONS.merge(mode: :hash_no_attrs))[:s].encoding,
      object: Ox.load(xml, LOAD_OPTIONS.merge(mode: :object)).encoding
    }
  end

  def test_unknown_names_use_binary_without_searching
    xml = '<?xml version="1.0" encoding="x-ox-unknown"?><s>abc</s>'
    results = assert_no_search { encodings(xml) }
    results.each { |mode, enc| assert_equal(Encoding::BINARY, enc, mode.to_s) }
  end

  def test_names_registered_after_ox_loads
    omit('Encoding#replicate was removed in Ruby 3.3') unless Encoding::UTF_8.respond_to?(:replicate)
    verbose = $VERBOSE
    $VERBOSE = nil
    begin
      late = Encoding::UTF_8.replicate('X-OX-LATE')
    ensure
      $VERBOSE = verbose
    end
    results = assert_no_search { encodings('<?xml version="1.0" encoding="x-ox-late"?><s>abc</s>') }
    results.each { |mode, enc| assert_equal(late, enc, mode.to_s) }
  end

  def test_distinct_names_inside_an_element
    declarations = Array.new(32) { |i| %(<?xml version="1.0" encoding="x-ox-#{i}"?>) }.join
    xml = "<r>#{declarations}<s>abc</s></r>"
    result = assert_no_search { Ox.load(xml, LOAD_OPTIONS.merge(mode: :hash)) }
    assert_equal(Encoding::BINARY, result[:r][:s].encoding)
  end

  # The special names follow the defaults of the moment, not those at load time.
  def test_external_and_internal_follow_the_defaults
    with_default_encodings(Encoding::Windows_31J, Encoding::ISO_8859_1) do
      { 'external' => Encoding::Windows_31J, 'internal' => Encoding::ISO_8859_1 }.each do |name, expected|
        encodings(%(<?xml version="1.0" encoding="#{name}"?><s>abc</s>)).each do |mode, enc|
          assert_equal(expected, enc, "#{name} #{mode}")
        end
      end
    end
  end

  def with_default_encodings(external, internal)
    saved = [Encoding.default_external, Encoding.default_internal]
    set_default_encodings(external, internal)
    yield
  ensure
    set_default_encodings(*saved)
  end

  def set_default_encodings(external, internal)
    verbose = $VERBOSE
    $VERBOSE = nil
    Encoding.default_external = external
    Encoding.default_internal = internal
  ensure
    $VERBOSE = verbose
  end

  def test_duplicate_attributes_and_mixed_case_alias
    xml = '<?xml version="1.0" encoding="x-ox-unknown" encoding="aScIi"?><s>abc</s>'
    results = assert_no_search { encodings(xml) }
    # Limited mode takes the first encoding. The other readers take the last.
    assert_equal(Encoding::BINARY, results.delete(:limited))
    assert_equal(Encoding::BINARY, results.delete(:auto_limited))
    results.each { |mode, enc| assert_equal(Encoding::US_ASCII, enc, mode.to_s) }
  end
end
