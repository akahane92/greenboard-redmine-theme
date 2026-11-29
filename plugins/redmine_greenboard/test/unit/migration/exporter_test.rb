# frozen_string_literal: true

require File.expand_path('../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationExporterTest < ActiveSupport::TestCase
  include GreenboardMigrationTestHelper

  fixtures :users, :email_addresses, :roles, :trackers, :issue_statuses, :enumerations

  Exporter = RedmineGreenboard::Migration::Exporter
  Table = RedmineGreenboard::Migration::Table

  def setup
    @project = Project.generate!(tracker_ids: Tracker.ids)
    # the child is created first, so its id is lower than its parent's
    @child = Issue.generate!(project: @project, subject: '子課題', tracker_id: 1, due_date: Date.new(2026, 12, 1),
                             estimated_hours: 2)
    @parent = Issue.generate!(project: @project, subject: '親課題', tracker_id: 1)
    @child.update!(parent_issue_id: @parent.id)
    Journal.create!(journalized: @parent, user: User.find(2), notes: 'メモ')
  end

  def csv(format, **opts)
    Table.read(Exporter.new(@project, format, **opts).to_csv)
  end

  def test_unknown_format
    assert_raises(ArgumentError) { Exporter.new(@project, 'excel') }
  end

  def test_parents_come_first
    assert_equal [@parent.id, @child.id], Exporter.new(@project, 'backlog').issues.map(&:id)
  end

  def test_backlog
    t = csv('backlog')
    assert_equal '件名', t.headers.first
    assert_equal %w[親課題 子課題], t.rows.map { |r| t.value(r, '件名') }
    assert_equal '親課題', t.value(t.rows.second, '親課題')
    assert_equal '2026-12-01', t.value(t.rows.second, '期限日')
  end

  def test_jira
    t = csv('jira')
    assert_equal '7200', t.value(t.rows.second, 'Original Estimate')
    assert_match(/;jsmith@somenet.foo;メモ\z/, t.value(t.rows.first, 'Comment'))
    assert_equal @parent.id.to_s, t.value(t.rows.second, 'Parent')
  end

  def test_gitlab_puts_extra_fields_in_the_description
    t = csv('gitlab')
    assert_equal %w[title description due_date milestone], t.headers
    assert_includes t.value(t.rows.second, 'description'), '- Parent: 親課題'
  end

  def test_asana
    t = csv('asana')
    assert_equal '親課題', t.value(t.rows.second, 'Parent task')
  end

  def test_encodings
    utf8 = Exporter.new(@project, 'backlog').to_csv
    assert utf8.start_with?("﻿")
    sjis = Exporter.new(@project, 'backlog', encoding: 'CP932').to_csv
    assert_equal Encoding::CP932, sjis.encoding
    assert_equal '親課題', Table.read(sjis.b).value(Table.read(sjis.b).rows.first, '件名')
  end

  def test_exported_csv_reads_back_with_the_importers_parser
    data = from_csv('backlog', Exporter.new(@project, 'backlog').to_csv.b)
    assert_equal %w[親課題 子課題], data['issues'].map { |i| i['subject'] }
    assert_equal '親課題', data['issues'].second['parent_key']
  end
end
