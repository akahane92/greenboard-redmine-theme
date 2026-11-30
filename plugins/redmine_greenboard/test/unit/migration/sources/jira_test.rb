# frozen_string_literal: true

require File.expand_path('../../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationJiraSourceTest < ActiveSupport::TestCase
  include GreenboardMigrationTestHelper

  def setup
    @data = from_csv('jira')
    @issues = @data['issues']
  end

  def test_fields
    assert_equal 'jira', @data['source']
    i = @issues.first
    assert_equal 'SHOP-1', i['key']
    assert_equal 'Login fails', i['subject']
    assert_equal 'Bug', i['type']
    assert_equal 'High', i['priority']
    assert_equal({ 'name' => 'Redmine Admin', 'email' => nil, 'login' => 'admin' }, i['assignee'])
    assert_equal 'jsmith', i['author']['login']
    assert_equal '2026-11-10', i['due_date']
    assert_in_delta 3.0, i['estimated_hours'] # 10800 seconds
    assert_equal 'v1.0', i['milestone']
    assert_equal 'Front', i['category']
    assert_equal %w[ui urgent], i['labels'] # one "Labels" column per value
  end

  def test_jira_dates
    assert_equal '2026-10-30T00:15:00Z', @issues.first['created_on']
    assert_equal '2026-11-02T09:00:00Z', @issues.first['updated_on']
    assert_equal '2026-11-03T08:00:00Z', @issues.second['closed_on']
  end

  def test_status_category_and_resolution_decide_closed
    assert_equal false, @issues.first['closed']
    assert @issues.second['closed']
  end

  def test_comments_keep_author_date_and_semicolons_in_the_body
    c = @issues.first['comments']
    assert_equal ['Looking into it; will report', 'Fixed'], c.map { |x| x['body'] }
    assert_equal 'jsmith', c.first['author']['login']
    assert_equal '2026-11-01T01:00:00Z', c.first['created_on']
  end

  def test_log_work
    e = @issues.first['time_entries'].sole
    assert_in_delta 1.5, e['hours']
    assert_equal '2026-11-01', e['spent_on']
    assert_equal 'Investigated', e['comment']
    assert_equal 'admin', e['user']['login']
  end

  def test_parent_id_and_links_become_keys
    assert_equal 'SHOP-1', @issues.second['parent_key']
    assert_equal [{ 'type' => 'blocks', 'key' => 'SHOP-3' }], @issues.first['relations']
    assert_empty @issues.second['relations']
    assert_equal [{ 'type' => 'blocked', 'key' => 'SHOP-1' }, { 'type' => 'copied_from', 'key' => 'SHOP-2' }],
                 @issues.third['relations']
  end

  def test_link_relation_names
    j = RedmineGreenboard::Migration::Sources::Jira
    assert_equal 'blocked', j.link_relation('Blocks', false, 'X')['type']
    assert_equal 'duplicates', j.link_relation('Duplicate', true, 'X')['type']
    assert_equal 'copied_from', j.link_relation('Cloners', true, 'X')['type']
    assert_equal 'relates', j.link_relation('Relates', true, 'X')['type']
  end

  def test_time_spent_without_log_work
    csv = "Summary,Issue key,Assignee,Time Spent,Updated\nA,X-1,Taro,7200,02/Nov/26 6:00 PM\n"
    e = from_csv('jira', csv)['issues'].first['time_entries'].sole
    assert_in_delta 2.0, e['hours']
    assert_equal '2026-11-02', e['spent_on']
  end
end
