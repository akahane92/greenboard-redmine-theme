# frozen_string_literal: true

require File.expand_path('../../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationAsanaSourceTest < ActiveSupport::TestCase
  include GreenboardMigrationTestHelper

  def setup
    @data = from_csv('asana')
    @issues = @data['issues']
  end

  def test_fields
    assert_equal 'asana', @data['source']
    i = @issues.first
    assert_equal '1200000000000001', i['key']
    assert_equal 'Login fails', i['subject']
    assert_equal 'Task', i['type']
    assert_equal 'In progress', i['status'] # the section
    assert_equal 'admin@somenet.foo', i['assignee']['email'] # lowercased
    assert_equal '2026-11-01', i['start_date']
    assert_equal '2026-11-10', i['due_date']
    assert_equal %w[bug frontend], i['labels']
    assert_equal 'bug', i['category']
  end

  def test_completed_at_decides_closed
    assert_equal false, @issues.first['closed']
    assert @issues.second['closed']
    assert_equal '2026-11-02T15:00:00Z', @issues.second['closed_on'] # 2026-11-03 in Tokyo
  end

  def test_parent_by_name_and_dependencies
    assert_equal 'Login fails', @issues.second['parent_subject']
    assert_equal 'blocks', @issues.first['relations'].sole['type']
    assert_equal '1200000000000003', @issues.first['relations'].sole['key']
    assert_equal 'blocked', @issues.third['relations'].sole['type']
    assert_empty @issues.second['relations']
  end

  def test_project_gid
    a = RedmineGreenboard::Migration::Sources::Asana
    assert_equal '123', a.project_gid('https://app.asana.com/0/123/list')
    assert_equal '456', a.project_gid('https://app.asana.com/1/9/project/456/list')
    assert_equal '789', a.project_gid(' 789 ')
  end
end
