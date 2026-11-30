# frozen_string_literal: true

require File.expand_path('../../../test_helper', File.dirname(__FILE__))

# Collecting through API v2, with the HTTP answers stubbed
class GreenboardMigrationBacklogApiTest < ActiveSupport::TestCase
  Migration = RedmineGreenboard::Migration

  def setup
    @run = GreenboardFakeRun.new(include: %w[wiki])
  end

  def teardown
    @run.destroy
  end

  def collect(wikis:, documents:, extra: {})
    routes = {
      '/projects/PRJ' => { 'id' => 1, 'name' => 'Project', 'useWiki' => true, 'useDocument' => true },
      '/projects/1/statuses' => [],
      '/projects/1/versions' => [],
      '/issues' => [{ 'id' => 10, 'issueKey' => 'PRJ-1', 'summary' => 'Kept issue' }],
      '/issues/10/comments' => [],
      '/issues/10/relatedIssues' => [],
      '/wikis' => wikis,
      '/documents' => documents
    }.merge(extra)
    source = Migration::Sources::Backlog.new({ url: 'example.backlog.jp', api_key: 'k', project: 'PRJ' }, @run)
    source.instance_variable_set(:@http, GreenboardFakeHttp.new(routes))
    source.collect
  end

  def error(status) = Migration::Http::Error.new("HTTP #{status}", status)

  def test_wiki_and_documents_without_access_keep_the_issues
    [400, 403, 404].each do |status|
      data = collect(wikis: error(status), documents: error(status))
      assert_equal ['Kept issue'], data['issues'].map { |i| i['subject'] }
      assert_equal [], data['wiki_pages']
      assert_includes @run.logs, "Backlog: wiki not available (#{status})"
      assert_includes @run.logs, "Backlog: documents not available (#{status})"
    end
  end

  def test_wiki_pages_are_kept_when_only_documents_are_missing
    data = collect(wikis: [], documents: error(404))
    assert_equal ['Kept issue'], data['issues'].map { |i| i['subject'] }
    assert_includes @run.logs, 'Backlog: documents not available (404)'
  end

  def test_a_page_deleted_while_collecting_skips_only_that_page
    data = collect(wikis: [{ 'id' => 1, 'name' => 'Gone' }, { 'id' => 2, 'name' => 'Home' }], documents: [],
                   extra: { '/wikis/1' => error(404), '/wikis/2' => { 'name' => 'Home', 'content' => 'hello' } })
    assert_equal ['Home'], data['wiki_pages'].map { |p| p['path'] }
    assert_includes @run.logs, 'Backlog: wiki Gone skipped (404)'
  end

  def test_other_errors_still_fail_the_collection
    assert_raises(Migration::Http::Error) { collect(wikis: error(500), documents: []) }
  end
end
