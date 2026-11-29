# frozen_string_literal: true

require File.expand_path('../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationMapperTest < ActiveSupport::TestCase
  include GreenboardMigrationTestHelper

  fixtures :users, :email_addresses, :trackers, :issue_statuses, :enumerations

  Mapper = RedmineGreenboard::Migration::Mapper

  def test_values_are_counted_most_frequent_first
    m = Mapper.new('issues' => [{ 'type' => 'Bug' }, { 'type' => 'Task' }, { 'type' => 'Task' }, { 'type' => '' }])
    assert_equal [['Task', 2], ['Bug', 1]], m.values('type')
  end

  def test_people_are_collected_once_from_every_place
    data = from_csv('jira')
    data['wiki_pages'] = [{ 'author' => { 'name' => 'Wiki Writer', 'email' => nil, 'login' => nil } }]
    keys = Mapper.new(data).people.keys
    assert_equal ['@admin', '@jsmith', '@ext-1', 'Wiki Writer'], keys
  end

  def test_person_key_prefers_email_then_login_then_name
    assert_equal 'a@example.com', Mapper.person_key('email' => 'a@example.com', 'login' => 'a', 'name' => 'A')
    assert_equal '@a', Mapper.person_key('login' => 'a', 'name' => 'A')
    assert_equal 'A', Mapper.person_key('name' => 'A')
    assert_nil Mapper.person_key(nil)
  end

  def test_guess_tracker_by_name_then_synonym_then_fallback
    assert_equal 'Bug', Mapper.guess_tracker('bug').name
    assert_equal 'Bug', Mapper.guess_tracker('バグ').name
    assert_equal 'Support request', Mapper.guess_tracker('Support request').name
    assert_equal Tracker.sorted.first, Mapper.guess_tracker('Something else')
  end

  def test_guess_status
    assert_equal 'New', Mapper.guess_status('Open').name
    assert_equal 'Closed', Mapper.guess_status('Done').name
    assert_equal 'Closed', Mapper.guess_status('完了').name
    assert_equal 'Rejected', Mapper.guess_status("Won't Do").name
    assert_equal 'Feedback', Mapper.guess_status('On Hold').name
    assert_nil Mapper.guess_status('Waiting for the moon')
  end

  def test_guess_priority
    assert_equal 'High', Mapper.guess_priority('高').name
    assert_equal 'Normal', Mapper.guess_priority('Medium').name
    assert_equal 'Immediate', Mapper.guess_priority('Highest').name
    assert_equal IssuePriority.default, Mapper.guess_priority('???')
  end

  def test_guess_user_by_email_login_and_name
    assert_equal 1, Mapper.guess_user('email' => 'admin@somenet.foo').id
    assert_equal 2, Mapper.guess_user('login' => 'JSmith').id
    assert_equal 2, Mapper.guess_user('name' => 'John Smith').id
    assert_equal 2, Mapper.guess_user('name' => 'Smith John').id
    assert_nil Mapper.guess_user('name' => 'Nobody Here')
    assert_nil Mapper.guess_user(nil)
  end
end
