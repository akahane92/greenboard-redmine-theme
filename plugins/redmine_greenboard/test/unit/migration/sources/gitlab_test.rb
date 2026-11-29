# frozen_string_literal: true

require File.expand_path('../../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationGitlabSourceTest < ActiveSupport::TestCase
  include GreenboardMigrationTestHelper

  def setup
    @data = from_csv('gitlab')
    @issues = @data['issues']
  end

  def test_fields
    assert_equal 'gitlab', @data['source']
    i = @issues.first
    assert_equal '#1', i['key'] # IID, not the instance-wide Issue ID
    assert_equal 'Login fails', i['subject']
    assert_equal 'Open', i['status']
    assert_equal false, i['closed']
    assert_equal 'admin', i['assignee']['login']
    assert_equal 'jsmith', i['author']['login']
    assert_equal '2026-11-10', i['due_date']
    assert_in_delta 3.0, i['estimated_hours']
    assert_equal 'v1.0', i['milestone']
    assert_equal %w[bug frontend], i['labels']
    assert_equal 'https://gitlab.example.com/g/shop/-/issues/1', i['url']
  end

  def test_a_type_label_becomes_the_type
    assert_equal 'Bug', @issues.first['type']
    assert_equal 'Issue', @issues.second['type']
    assert_equal 'Feature', RedmineGreenboard::Migration::Sources::Gitlab.type_for(['type::feature'], 'Issue')
  end

  def test_times_are_utc_whatever_the_admins_zone
    assert_equal '2026-10-30T00:15:00Z', @issues.first['created_on']
    assert_equal @data, from_csv('gitlab', zone: 'Pacific Time (US & Canada)')
    assert_equal '2026-11-03T08:00:00Z', @issues.second['closed_on']
    assert @issues.second['closed']
  end

  def test_time_spent
    e = @issues.first['time_entries'].sole
    assert_in_delta 1.5, e['hours']
    assert_equal 'admin', e['user']['login']
  end
end
