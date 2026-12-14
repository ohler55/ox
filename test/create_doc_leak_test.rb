#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression test: create_doc() reset the helper stack with helper_stack_init(),
# which only moves head back to base. create_doc() runs whenever a comment,
# DOCTYPE, CDATA, text or instruction node arrives with the helper stack empty,
# and that includes one following a root element. A root element more than 16
# levels deep had already moved the stack to the heap, so every such document
# abandoned that array: about 24 KB per parse at the 1000 level depth limit.
#
# Valgrind is the grader for the leak itself (rake test:valgrind). Here the
# parses must still finish and give the whole document. The root element in
# each node list is trailing_misc_test.rb's subject, not this one's.

$LOAD_PATH << File.join(File.dirname(__FILE__), '../lib')
$LOAD_PATH << File.join(File.dirname(__FILE__), '../ext')

require 'test/unit'
require 'ox'

class CreateDocLeakTest < ::Test::Unit::TestCase
  # Past HELPER_STACK_INC (16), so the helper stack is on the heap.
  DEEP = 40

  def deep_root
    (0...DEEP).map { |i| "<e#{i}>" }.join + (DEEP - 1).downto(0).map { |i| "</e#{i}>" }.join
  end

  def test_trailing_comment_after_deep_root
    xml = deep_root + '<!--c-->'
    20.times do
      doc = Ox.parse(xml)
      assert_equal(Ox::Document, doc.class)
      assert_equal([Ox::Element, Ox::Comment], doc.nodes.map(&:class))
    end
  end

  def test_trailing_doctype_after_deep_root
    xml = deep_root + '<!DOCTYPE x>'
    20.times { assert_equal([Ox::Element, Ox::DocType], Ox.load(xml, mode: :generic).nodes.map(&:class)) }
  end

  def test_trailing_instruction_after_deep_root
    xml = deep_root + '<?pi x="1"?>'
    20.times { assert_equal([Ox::Element, Ox::Instruct], Ox.load(xml, mode: :generic).nodes.map(&:class)) }
  end

  def test_trailing_comment_after_deep_root_in_nomode
    xml = deep_root + '<!--c-->'
    20.times { assert_equal([Ox::Element, Ox::Comment], Ox.load(xml).nodes.map(&:class)) }
  end

  def test_deep_document_with_leading_nodes_unchanged
    doc = Ox.parse('<!--c-->' + deep_root)
    assert_equal([Ox::Comment, Ox::Element], doc.nodes.map(&:class))
    assert_equal('e0', doc.nodes[1].name)
  end
end
