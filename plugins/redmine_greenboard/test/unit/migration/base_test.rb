# frozen_string_literal: true

require File.expand_path('../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationBaseTest < ActiveSupport::TestCase
  Base = RedmineGreenboard::Migration::Sources::Base

  def test_person
    assert_nil Base.person(name: ' ', email: '', login: nil)
    assert_equal({ 'name' => 'Taro', 'email' => 'taro@example.com', 'login' => nil },
                 Base.person(name: ' Taro ', email: 'Taro@Example.COM'))
  end

  def test_date_formats
    assert_equal '2026-11-03', Base.date('2026-11-03')
    assert_equal '2026-11-03', Base.date('2026-11-03T10:00:00Z')
    assert_equal '2026-11-03', Base.date('2026/11/03')
    assert_equal '2026-11-03', Base.date('03/Nov/26')
    assert_equal '2026-11-03', Base.date('11/03/2026')
    assert_equal '2026-11-03', Base.date('03.11.2026')
    assert_equal '2026-11-03', Base.date('03/Nov/26 9:15 AM')
    Time.use_zone('Tokyo') do
      assert_equal '2026-11-03', Base.date('03/Nov/26 8:00 AM'), 'the day as written, not the UTC day'
      assert_equal '2026-11-03', Base.date('2026/11/03 00:30:00')
    end
    assert_nil Base.date('')
    assert_nil Base.date('someday')
    assert_nil Base.date('11/03/26'), 'not the year 11'
  end

  def test_time_without_zone_is_read_in_the_current_zone
    Time.use_zone('Tokyo') do
      assert_equal '2026-10-30T00:15:00Z', Base.time('2026/10/30 09:15:00')
      assert_equal '2026-10-30T00:15:00Z', Base.time('30/Oct/26 9:15 AM')
      assert_equal '2026-10-30T09:15:00Z', Base.time('30/Oct/26 6:15 PM')
      assert_equal '2026-10-29T15:00:00Z', Base.time('2026-10-30')
    end
  end

  def test_time_with_explicit_zone_or_offset
    Time.use_zone('Tokyo') do
      assert_equal '2026-10-30T09:15:00Z', Base.time('2026-10-30 09:15:00', zone: 'UTC')
      assert_equal '2026-10-30T00:15:00Z', Base.time('2026-10-30T09:15:00+09:00')
    end
    assert_nil Base.time('')
    assert_nil Base.time('not a time')
  end

  def test_hours
    assert_in_delta 1.5, Base.hours('1.5')
    assert_in_delta 2.5, Base.hours('２．５')
    assert_nil Base.hours('0')
    assert_nil Base.hours('-1')
    assert_nil Base.hours('abc')
    assert_in_delta 1.5, Base.seconds_to_hours('5400')
    assert_nil Base.seconds_to_hours('')
  end

  def test_issue_defaults
    i = Base.issue('subject' => 'A', 'due_date' => nil)
    assert_equal [], i['comments']
    assert_equal [], i['relations']
    assert_equal false, i['closed']
    assert_not i.key?('due_date')
  end

  def test_relation
    assert_equal({ 'type' => 'blocks', 'key' => 'X-1' }, Base.relation('blocks', key: 'X-1'))
    assert_equal 'relates', Base.relation('whatever', key: 'X-1')['type']
    assert_nil Base.relation('blocks')
  end

  def test_time_entry_uses_the_local_day_of_a_utc_timestamp
    Time.use_zone('Tokyo') do
      e = Base.time_entry(user: nil, spent_on: '2026-11-01T20:00:00Z', hours: 1.234)
      assert_equal '2026-11-02', e['spent_on']
      assert_in_delta 1.23, e['hours']
    end
    assert_nil Base.time_entry(user: nil, spent_on: '2026-11-01', hours: 0)
    assert_nil Base.time_entry(user: nil, spent_on: '', hours: 1)
  end

  def test_time_entry_reads_plus_0000_as_utc
    Time.use_zone('Tokyo') do
      # Jira writes UTC as "+0000": 08:30 in Tokyo is still Nov 1
      assert_equal '2026-11-01', Base.time_entry(user: nil, spent_on: '2026-10-31T23:30:00.000+0000', hours: 1)['spent_on']
      assert_equal '2026-11-01', Base.time_entry(user: nil, spent_on: '2026-10-31T23:30:00+00:00', hours: 1)['spent_on']
      assert_equal '2026-10-31', Base.time_entry(user: nil, spent_on: '2026-10-31T23:30:00-05:00', hours: 1)['spent_on'],
                   'another offset keeps its own local date'
    end
  end

  def test_wiki_page_splits_the_path
    p = Base.wiki_page(path: 'A/B/C', text: 'x')
    assert_equal 'C', p['title']
    assert_equal 'A/B', p['parent_title']
    assert_nil Base.wiki_page(path: '/', text: 'x')
  end
end
