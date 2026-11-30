# frozen_string_literal: true

require File.expand_path('../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationJobTest < ActiveSupport::TestCase
  Run = RedmineGreenboard::Migration::Run

  # stands in for the importer: hands the job's run to +work+ and returns counts
  class FakeImporter
    attr_accessor :run

    def initialize(work)
      @work = work
    end

    def call
      @work.call(run)
      { 'issues' => 1 }
    end
  end

  def setup
    set_tmp_attachments_directory
    @run = Run.create('source' => 'backlog', 'method' => 'csv', 'user_id' => 1)
    @run.write_data('issues' => [])
    @run.claim_import!
    @run.update('status' => 'importing')
  end

  def teardown
    @run.destroy
  end

  def import_with(&work)
    fake = FakeImporter.new(work)
    RedmineGreenboard::Migration::Importer.stubs(:new).with { |r| fake.run = r }.returns(fake)
    GreenboardMigrationJob.perform_now(@run.id, 'import')
  end

  def stall
    old = Time.now - Run::STALL_AFTER - 60
    File.utime(old, old, File.join(@run.dir, 'state.json'))
    Run.find(@run.id).check_stalled!
  end

  def test_import_finishes_as_done
    import_with { |run| run.progress(1, 1) }
    found = Run.find(@run.id)
    assert_equal 'done', found.status
    assert_equal({ 'issues' => 1 }, found['result'])
    assert found.claim_import!, 'the lock is released'
  end

  def test_a_run_marked_failed_during_the_import_stays_failed
    import_with do |run|
      stall
      run.progress(1, 2) # the job notices here and stops
      flunk 'the job should have stopped'
    end
    found = Run.find(@run.id)
    assert_equal 'failed', found.status
    assert_nil found['result']
    assert_match(/job stopped/, found['log'].last['m'])
  end

  def test_a_run_marked_failed_after_the_last_step_is_not_turned_into_done
    import_with { |_run| stall }
    assert_equal 'failed', Run.find(@run.id).status
  end

  def test_a_stopped_job_does_not_release_the_lock_of_a_retry
    import_with do |run|
      stall
      retry_run = Run.find(@run.id)
      assert retry_run.claim_import!, 'check_stalled! released the lock'
      retry_run.update('status' => 'importing')
      retry_run.own!('retry-job')
      run.heartbeat
    end
    found = Run.find(@run.id)
    assert_equal 'importing', found.status, 'the retry is left alone'
    assert_not found.claim_import!, 'the retry still holds the lock'
  end
end
