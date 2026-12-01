# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

# Pages carry the keys of the issues they link to; the theme reads them (refs #75)
class GreenboardIssueKeysIntegrationTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :trackers,
           :projects_trackers, :enabled_modules, :issue_statuses, :issues, :enumerations,
           :workflows, :custom_fields, :custom_values, :custom_fields_projects, :custom_fields_trackers

  def setup
    # fixtures skip the callbacks: number project 1's issues 1, 2, 3 by hand
    GreenboardIssueNumber.delete_all
    [[1, 1], [2, 2], [3, 3]].each do |issue_id, number|
      GreenboardIssueNumber.create!(project_id: 1, issue_id: issue_id, number: number)
    end
    # issue 4 is in private project 2
    GreenboardIssueNumber.create!(project_id: 2, issue_id: 4, number: 1)
  end

  def keys_in(body)
    json = body[%r{<script type="application/json" class="gb-issue-keys">(.*?)</script>}m, 1]
    json && JSON.parse(json)
  end

  def test_the_issue_list_carries_the_keys
    # the test tree has no themes/greenboard, so stand in for the theme check
    RedmineGreenboard::Hooks.stubs(:theme_active?).returns(true)
    get '/projects/ecookbook/issues'
    assert_response :success
    keys = keys_in(response.body)
    assert_equal 'ECOOKBOOK-1', keys['1']
    assert_equal 'ECOOKBOOK-3', keys['3']
    assert_nil keys['4'], 'only issues the page links to'
  end

  def test_no_keys_with_another_theme
    RedmineGreenboard::Hooks.stubs(:theme_active?).returns(false)
    get '/projects/ecookbook/issues'
    assert_response :success
    assert_nil keys_in(response.body)
  end

  def test_the_endpoint_answers_only_visible_issues
    get '/greenboard/issue_keys', params: { ids: '1,3,4,abc' }
    assert_response :success
    assert_equal({ '1' => 'ECOOKBOOK-1', '3' => 'ECOOKBOOK-3' }, JSON.parse(response.body))

    log_user('admin', 'admin')
    get '/greenboard/issue_keys', params: { ids: '1,4' }
    assert_equal({ '1' => 'ECOOKBOOK-1', '4' => 'ONLINESTORE-1' }, JSON.parse(response.body))
  end

  def test_the_search_box_jumps_to_a_key
    get '/search', params: { q: ' ecookbook-3 ' }
    assert_redirected_to '/issues/3'
  end

  def test_the_search_box_does_not_jump_to_an_issue_the_user_cannot_see
    get '/search', params: { q: 'ONLINESTORE-1' }
    assert_response :success
  end

  def test_a_key_url_redirects_to_the_issue
    get '/issues/ECOOKBOOK-2'
    assert_redirected_to '/issues/2'
    get '/issues/ECOOKBOOK-99'
    assert_response :not_found
  end

  def test_a_key_url_keeps_the_query_string
    get '/issues/ECOOKBOOK-2', params: { tab: 'history' }
    assert_redirected_to '/issues/2?tab=history'
  end

  def test_a_key_url_does_not_reveal_an_issue_the_user_cannot_see
    get '/issues/ONLINESTORE-1'
    assert_response :redirect
    assert_match %r{/login\?back_url=}, response.location
    assert_no_match %r{/issues/4}, response.location

    log_user('jsmith', 'jsmith')
    get '/issues/ONLINESTORE-1'
    assert_redirected_to '/issues/4'
  end
end
