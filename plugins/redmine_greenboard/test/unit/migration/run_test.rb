# frozen_string_literal: true

require File.expand_path('../../test_helper', File.dirname(__FILE__))

class GreenboardMigrationRunTest < ActiveSupport::TestCase
  Run = RedmineGreenboard::Migration::Run

  def setup
    set_tmp_attachments_directory
    @run = Run.create('source' => 'backlog', 'user_id' => 1)
  end

  def teardown
    @run.destroy
  end

  def test_create_and_find
    assert_match Run::ID_FORMAT, @run.id
    found = Run.find(@run.id)
    assert_equal 'collecting', found.status
    assert_equal 'backlog', found['source']
    assert found.busy?
  end

  def test_find_rejects_ids_that_are_not_run_ids
    assert_nil Run.find('../../etc')
    assert_nil Run.find('0123456789abcdef')
  end

  def test_only_the_first_claim_wins
    assert @run.claim_import!
    assert_not Run.find(@run.id).claim_import!
    @run.release_import!
    assert @run.claim_import!
  end

  def test_importable_after_collecting
    assert_not @run.importable?
    @run.write_data('issues' => [{ 'subject' => 'A' }])
    @run.update('status' => 'ready')
    assert Run.find(@run.id).importable?
    @run.update('status' => 'failed')
    assert Run.find(@run.id).importable?, 'a failed import can be submitted again'
    assert_equal 'A', Run.find(@run.id).data['issues'].first['subject']
  end

  def test_log_is_capped
    other = Run.find(@run.id)
    (Run::LOG_LIMIT + 3).times { |n| other.log("line #{n}") }
    log = Run.find(@run.id)['log']
    assert_equal Run::LOG_LIMIT, log.size
    assert_equal "line #{Run::LOG_LIMIT + 2}", log.last['m']
  end

  def test_stalled_run_is_marked_failed
    @run.claim_import!
    File.utime(Time.now - Run::STALL_AFTER - 60, Time.now - Run::STALL_AFTER - 60, File.join(@run.dir, 'state.json'))
    @run.check_stalled!
    found = Run.find(@run.id)
    assert_equal 'failed', found.status
    assert found.claim_import!, 'the lock is released'
  end

  def stall(run)
    old = Time.now - Run::STALL_AFTER - 60
    File.utime(old, old, File.join(run.dir, 'state.json'))
  end

  def test_heartbeat_keeps_a_busy_run_from_looking_stalled
    job = Run.find(@run.id)
    job.own!('job-1')
    stall(@run)
    job.heartbeat
    @run.check_stalled!
    assert_equal 'collecting', Run.find(@run.id).status
  end

  def test_heartbeat_writes_at_most_every_beat_interval
    job = Run.find(@run.id)
    job.own!('job-1')
    job.heartbeat
    stall(@run)
    job.heartbeat
    assert File.mtime(File.join(@run.dir, 'state.json')) < Time.now - Run::STALL_AFTER, 'second beat within BEAT_EVERY is skipped'
  end

  def test_a_job_stops_once_its_run_was_marked_failed
    job = Run.find(@run.id)
    job.own!('job-1')
    stall(@run)
    @run.check_stalled!
    assert_raises(Run::Aborted) { job.progress(1, 2) }
    assert_raises(Run::Aborted) { Run.find(@run.id).own!('job-2') }
    assert_equal 'failed', Run.find(@run.id).status
  end

  def test_an_older_job_stops_when_a_newer_one_took_over
    old = Run.find(@run.id)
    old.own!('job-1')
    Run.find(@run.id).own!('job-2')
    assert_not old.owner?
    assert_raises(Run::Aborted) { old.progress(1, 2) }
  end

  def test_a_job_only_takes_a_run_in_the_status_of_its_phase
    @run.update('status' => 'done')
    assert_raises(Run::Aborted) { Run.find(@run.id).own!('dup-job', expect: 'importing') }
    assert_nil Run.find(@run.id)['job']
  end
end
