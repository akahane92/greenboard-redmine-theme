# frozen_string_literal: true

require File.expand_path('../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationTableTest < ActiveSupport::TestCase
  Table = RedmineGreenboard::Migration::Table

  def test_reads_utf8_with_bom
    t = Table.read("\xEF\xBB\xBF件名,状態\nA,完了\n".b)
    assert_equal %w[件名 状態], t.headers
    assert_equal [%w[A 完了]], t.rows
  end

  def test_reads_shift_jis
    t = Table.read("件名,状態\nログインできない,処理中\n".encode('CP932'))
    assert_equal '件名', t.headers.first
    assert_equal 'ログインできない', t.value(t.rows.first, '件名')
  end

  def test_reads_utf16_with_bom
    t = Table.read("﻿Summary\tStatus\nA\tDone\n".encode('UTF-16LE'))
    assert_equal %w[Summary Status], t.headers
    assert_equal 'Done', t.value(t.rows.first, 'Status')
  end

  def test_guesses_tab_and_semicolon_separators
    assert_equal %w[a b], Table.read("a\tb\n1\t2\n").headers
    assert_equal %w[a b], Table.read("a;b\n1;2\n").headers
  end

  def test_skips_leading_and_blank_rows
    t = Table.read("\n,,\nTitle,State\n\nA,Open\n,\n")
    assert_equal %w[Title State], t.headers
    assert_equal 1, t.rows.size
  end

  def test_header_lookup_ignores_case_spaces_and_brackets
    t = Table.read("Created At (UTC),Issue key\n2026-01-01,X-1\n")
    row = t.rows.first
    assert_equal '2026-01-01', t.value(row, 'created at utc')
    assert_equal 'X-1', t.value(row, %w[Key issuekey])
    assert t.has?('ＩＳＳＵＥ ＫＥＹ') # full-width is normalized too
    assert_not t.has?('Summary')
  end

  def test_repeated_headers_return_every_value
    t = Table.read("Summary,Labels,Labels,Labels\nA,ui,,urgent\n")
    assert_equal %w[ui urgent], t.values(t.rows.first, 'Labels')
    assert_equal 'ui', t.value(t.rows.first, 'Labels')
  end

  def test_raw_keeps_surrounding_whitespace
    t = Table.read(%(Summary,Description\nA,"  line1\nline2  "\n))
    assert_equal "  line1\nline2  ", t.raw(t.rows.first, 'Description')
    assert_equal "line1\nline2", t.value(t.rows.first, 'Description')
  end

  def test_empty_input_raises
    assert_raises(Table::Error) { Table.read('') }
    assert_raises(Table::Error) { Table.read("\n\n") }
  end
end
