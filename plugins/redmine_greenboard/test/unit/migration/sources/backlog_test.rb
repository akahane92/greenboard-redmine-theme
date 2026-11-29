# frozen_string_literal: true

require File.expand_path('../../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationBacklogSourceTest < ActiveSupport::TestCase
  include GreenboardMigrationTestHelper

  def setup
    @data = from_csv('backlog')
    @issues = @data['issues']
  end

  def test_reads_every_issue_and_drops_rows_without_subject
    assert_equal 'backlog', @data['source']
    assert_equal %w[SHOP-1 SHOP-2], @issues.map { |i| i['key'] }
  end

  def test_fields
    i = @issues.first
    assert_equal 'ログインできない', i['subject']
    assert_equal "再現手順:\n1. ログイン画面を開く", i['description']
    assert_equal 'バグ', i['type']
    assert_equal '処理中', i['status']
    assert_equal false, i['closed']
    assert_equal '高', i['priority']
    assert_equal 'Redmine Admin', i['assignee']['name']
    assert_equal 'John Smith', i['author']['name']
    assert_equal '2026-11-01', i['start_date']
    assert_equal '2026-11-10', i['due_date']
    assert_in_delta 3.0, i['estimated_hours']
    assert_equal 'v1.0', i['milestone']
    assert_equal 'フロント', i['category']
  end

  def test_dates_are_read_in_the_admins_zone
    assert_equal '2026-10-30T00:15:00Z', @issues.first['created_on']
    assert_equal '2026-11-02T09:00:00Z', @issues.first['updated_on']
  end

  def test_comments_parent_and_closed
    assert_equal ['原因を調査します', "修正しました\n確認お願いします"], @issues.first['comments'].map { |c| c['body'] }
    assert_equal 'SHOP-1', @issues.second['parent_key']
    assert @issues.second['closed']
  end

  def test_actual_hours_become_one_time_entry_for_the_assignee
    e = @issues.first['time_entries'].sole
    assert_in_delta 1.5, e['hours']
    assert_equal '2026-11-02', e['spent_on']
    assert_equal 'Redmine Admin', e['user']['name']
    assert_empty @issues.second['time_entries']
  end

  def test_shift_jis_export_reads_the_same
    sjis = migration_csv('backlog').force_encoding('UTF-8').encode('CP932')
    assert_equal @data, from_csv('backlog', sjis)
  end

  def test_csv_without_subject_column_is_rejected
    assert_raises(RedmineGreenboard::Migration::Table::Error) { from_csv('backlog', "キー,状態\nX-1,完了\n") }
  end
end
