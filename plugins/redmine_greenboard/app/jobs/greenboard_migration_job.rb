# frozen_string_literal: true

# Runs the slow halves of a migration outside the request:
#   'collect' — reads a tool's API (the credentials arrive as a job argument, are kept only in
#               memory and are never written to the run or the log)
#   'import'  — writes the collected issues into Redmine
class GreenboardMigrationJob < ApplicationJob
  self.log_arguments = false

  def perform(run_id, phase, credentials = {})
    run = RedmineGreenboard::Migration::Run.find(run_id) or return

    case phase
    when 'collect' then collect(run, credentials.symbolize_keys)
    when 'import' then import(run)
    end
  rescue StandardError => e
    run&.fail!(e)
  ensure
    User.current = nil
  end

  private

  def collect(run, credentials)
    source = RedmineGreenboard::Migration::Sources.klass(run['source']).new(credentials, run)
    # days of work are read in the zone of the admin who started the run
    zone = User.find_by(id: run['user_id'])&.time_zone || Time.zone
    data = Time.use_zone(zone) { source.collect }
    run.write_data(data)
    run.log("collected #{data['issues'].size} issues")
    run.update('status' => 'ready', 'issue_count' => data['issues'].size, 'project_name' => data['project'])
  end

  def import(run)
    counts = RedmineGreenboard::Migration::Importer.new(run).call
    run.purge_files
    run.update('status' => 'done', 'result' => counts, 'finished_at' => Time.now.utc.iso8601)
  ensure
    run.release_import!
  end
end
