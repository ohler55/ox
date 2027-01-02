#!/usr/bin/env ruby
# frozen_string_literal: true

# Ox.load gives element names, attribute values and text the encoding the
# document declares. The values in the XML declaration and the attribute names
# in generic mode do not get it. EUC-JP is used because nothing falls back to it.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class LoadEncodingTest < Test::Unit::TestCase
  EUC = Encoding::EUC_JP
  PROLOG = '<?xml version="1.0" encoding="EUC-JP"?>'

  def setup
    @opts = Ox.default_options
    Ox.default_options = {
      encoding: nil, effort: :strict, skip: :skip_white, symbolize_keys: true, convert_special: true,
      no_empty: false, strip_namespace: false, element_key_mod: nil, attr_key_mod: nil, with_cdata: false
    }
  end

  def teardown
    Ox.default_options = @opts
  end

  def test_generic
    root = load('<根 a="属性"><!--注釈--><![CDATA[区画]]>本文</根>', mode: :generic).root
    comment, cdata, text = root.nodes

    assert_euc('根', root.value)
    assert_euc('属性', root[:a])
    assert_euc('注釈', comment.value)
    assert_euc('区画', cdata.value)
    assert_euc('本文', text)
  end

  def test_generic_outside_the_root
    doctype, attrs, text = load('<!DOCTYPE 型><?処理 a="値"?><?命令 内容 です?><a/>', mode: :generic).nodes

    assert_euc('型', doctype.value)
    assert_euc('処理', attrs.value)
    assert_euc('値', attrs[:a])
    assert_euc('命令', text.value)
    assert_euc(' 内容 です', text.content)
  end

  def test_generic_encoding_of_the_string
    omit('Ox.load takes no encoding from the String on TruffleRuby') unless RUBY_ENGINE == 'ruby'

    root = Ox.load('<根 a="属性">本文</根>'.encode(EUC), mode: :generic)

    assert_euc('根', root.value)
    assert_euc('属性', root[:a])
    assert_euc('本文', root.text)
  end

  def test_generic_element_key_mod
    root = load('<根x/>', mode: :generic, element_key_mod: :upcase.to_proc).root

    assert_euc('根X', root.value)
  end

  def test_wide_encoding_in_the_prolog
    root = Ox.load('<?xml encoding="UTF-16BE"?><ab c="12">xy</ab>', mode: :generic).root

    assert_equal([Encoding::UTF_16BE] * 3, [root.value, root[:c], root.text].map(&:encoding))
  end

  def test_prolog_attribute_name_after_the_encoding
    doc = Ox.load('<?xml encoding="EUC-JP" version="1.0"?><a/>', mode: :generic, symbolize_keys: false)

    assert_euc('version', doc.attributes.keys.last)
  end

  def test_hash
    hash = load('<根 名="属性"><a>本文</a><b><![CDATA[区画]]></b></根>', mode: :hash, symbolize_keys: false, with_cdata: true)
    attrs, a, b = hash['根'.encode(EUC)]

    assert_euc('名', attrs.keys.first)
    assert_euc('属性', attrs.values.first)
    assert_euc('本文', a['a'])
    assert_euc('区画', b['b'])
  end

  def test_object
    assert_euc('本文', load('<s>本文</s>', mode: :object))
  end

  private

  def load(xml, options)
    Ox.load((PROLOG + xml).encode(EUC), options)
  end

  def assert_euc(expected, actual)
    assert_equal(expected.encode(EUC), actual)
    assert_equal(EUC, actual.encoding)
  end
end
