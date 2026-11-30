# frozen_string_literal: true

# Runs the slow halves of a migration outside the request:
#   'collect' — reads a tool's API (the credentials arrive as a job argument, are kept only in
#               memory and are never written to the run or the log)
#   'import'  — writes the collected issues into Redmine
class GreenboardMigrationJob < ApplicationJob
  self.log_arguments = false

  def perform(run_id, phase, credentials = {})
    run = RedmineGreenboard::Migration::Run.find(run_id) or return
    run.own!(job_id, expect: { 'collect' => 'collecting', 'import' => 'importing' }[phase])

    case phase
    when 'collect' then collect(run, credentials.symbolize_keys)
    when 'import' then import(run)
    end
  rescue RedmineGreenboard::Migration::Run::Aborted => e
    # marked failed while it ran (it looked stalled) or retried by a newer job: leave the run as
    # it is, so a failed run does not turn into done and a retry is not overwritten
    run&.log("job stopped: #{e.message}")
  rescue StandardError => e
    if run&.owner?
      run.fail!(e)
    else
      # the run is no longer this job's: keep the error in the server log only
      Rails.logger.warn("GreenboardMigrationJob #{run_id} stopped by #{e.class}: #{e.message}")
    end
  ensure
    User.current = nil
  end

  private

  def collect(run, credentials)
    source = RedmineGreenboard::Migration::Sources.klass(run['source']).new(credentials, run)
    # days of work are read in the zone of the admin who started the run
    zone = User.find_by(id: run['user_id'])&.time_zone || Time.zone
    data = Time.use_zone(zone) { source.collect }
    run.ensure_owner!
    run.write_data(data)
    run.log("collected #{data['issues'].size} issues")
    run.update('status' => 'ready', 'issue_count' => data['issues'].size, 'project_name' => data['project'])
  end

  def import(run)
    counts = RedmineGreenboard::Migration::Importer.new(run).call
    run.ensure_owner!
    run.purge_files
    run.update('status' => 'done', 'result' => counts, 'finished_at' => Time.now.utc.iso8601)
  ensure
    # once the run was marked failed, check_stalled! released the lock and a retry may hold it now
    run.release_import! if run.owner?
  end
end
