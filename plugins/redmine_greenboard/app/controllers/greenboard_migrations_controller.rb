# frozen_string_literal: true

# Administration → 移行: import issues from Backlog / Jira / GitLab / Asana (CSV or API) and
# export a project's issues as CSV for those tools.
class GreenboardMigrationsController < ApplicationController
  layout 'admin'
  self.main_menu = false
  menu_item :greenboard_migrations

  before_action :require_admin
  before_action :find_run, only: %i[show run destroy]

  Migration = RedmineGreenboard::Migration
  MAX_CSV = 50 * 1024 * 1024

  def index
    @runs = Migration::Run.all.first(20).each(&:check_stalled!)
    @projects = Project.active.sorted.to_a
  end

  def create
    source = params[:source].to_s
    return redirect_with_error(l(:gb_mig_error_source)) unless Migration::Sources.keys.include?(source)

    params[:via] == 'api' ? create_from_api(source) : create_from_csv(source)
  end

  def show
    @mapper = Migration::Mapper.new(@run.data) if @run.importable?
    @projects = Project.active.sorted.to_a
    @roles = Role.givable.sorted.to_a
    @activities = TimeEntryActivity.shared.active.sorted.to_a
  end

  def run
    return redirect_to(greenboard_migration_path(@run.id)) unless @run.importable?

    project = Project.active.find_by(id: params[:project_id])
    unless project
      flash[:error] = l(:gb_mig_error_project)
      return redirect_to(greenboard_migration_path(@run.id))
    end
    return redirect_to(greenboard_migration_path(@run.id)) unless @run.claim_import!

    # 'job' => nil: a job given up on earlier (check_stalled!) must not take this retry for its own
    @run.update('status' => 'importing', 'job' => nil, 'mapping' => mapping_params(project),
                'project_identifier' => project.identifier)
    @run.log("import into #{project.identifier} started")
    GreenboardMigrationJob.perform_later(@run.id, 'import')
    redirect_to greenboard_migration_path(@run.id)
  end

  def destroy
    if @run.busy?
      flash[:error] = l(:gb_mig_error_busy)
    else
      @run.destroy
      flash[:notice] = l(:notice_successful_delete)
    end
    redirect_to greenboard_migrations_path
  end

  def export
    project = Project.find_by(id: params[:project_id])
    format = params[:format_name].to_s
    unless project && Migration::Exporter::FORMATS.include?(format)
      return redirect_with_error(l(:gb_mig_error_project))
    end

    exporter = Migration::Exporter.new(project, format, encoding: params[:encoding].to_s)
    send_data exporter.to_csv, type: 'text/csv; header=present', filename: exporter.filename
  end

  private

  def find_run
    @run = Migration::Run.find(params[:id]) or return render_404
    @run.check_stalled!
  end

  def redirect_with_error(message)
    flash[:error] = message
    redirect_to greenboard_migrations_path
  end

  def create_from_csv(source)
    file = params[:file]
    return redirect_with_error(l(:gb_mig_error_file)) unless file.respond_to?(:read) && file.size.positive?
    return redirect_with_error(l(:gb_mig_error_too_large)) if file.size > MAX_CSV

    # exports write local times without a zone; read them in the admin's zone
    data = Time.use_zone(User.current.time_zone || Time.zone) do
      Migration::Sources.klass(source).from_csv(Migration::Table.read(file))
    end
    return redirect_with_error(l(:gb_mig_error_no_issues)) if data['issues'].empty?

    run = Migration::Run.create('source' => source, 'method' => 'csv', 'user_id' => User.current.id,
                                'origin' => file.original_filename.to_s[0, 200])
    run.write_data(data)
    run.update('status' => 'ready', 'issue_count' => data['issues'].size)
    redirect_to greenboard_migration_path(run.id)
  rescue Migration::Table::Error => e
    redirect_with_error(l(:gb_mig_error_csv, message: e.message))
  end

  def create_from_api(source)
    # the credentials travel as a job argument: only allow queues that keep jobs in memory
    unless GreenboardMigrationJob.queue_adapter.is_a?(ActiveJob::QueueAdapters::AsyncAdapter) ||
           GreenboardMigrationJob.queue_adapter.is_a?(ActiveJob::QueueAdapters::InlineAdapter)
      return redirect_with_error(l(:gb_mig_error_queue))
    end

    fields = Migration::Sources.api_fields(source)
    creds = params.fetch(:api, {}).permit(*fields).to_h.transform_values { |v| v.to_s.strip }
    missing = fields.reject { |f| f == :url && source == 'gitlab' }.select { |f| creds[f.to_s].blank? }
    return redirect_with_error(l(:gb_mig_error_api_fields)) if missing.any?

    # only the non-secret parts are kept on the run
    origin = [creds['url'], creds['project']].compact_blank.join(' / ')
    include = Array(params[:include]).map(&:to_s) & Migration::Sources.includes(source)
    run = Migration::Run.create('source' => source, 'method' => 'api', 'user_id' => User.current.id,
                                'origin' => origin[0, 200], 'include' => include)
    run.log("collecting from #{Migration::Sources.name_of(source)}")
    GreenboardMigrationJob.perform_later(run.id, 'collect', creds)
    redirect_to greenboard_migration_path(run.id)
  end

  def mapping_params(project)
    pairs = lambda do |kind|
      params.dig(:map, kind)&.to_unsafe_h&.values.to_a.to_h { |h| [h['from'].to_s, h['to'].to_s] }
    end
    options = params.fetch(:options, {})
    {
      'project_id' => project.id,
      'tracker' => pairs.(:tracker) || {},
      'status' => pairs.(:status) || {},
      'priority' => pairs.(:priority) || {},
      'user' => pairs.(:user) || {},
      'options' => {
        'record_key' => options[:record_key] == '1',
        'create_versions' => options[:create_versions] == '1',
        'create_categories' => options[:create_categories] == '1',
        'force_closed' => options[:force_closed] == '1',
        'append_source' => options[:append_source] == '1',
        'import_time' => options[:import_time] == '1',
        'activity_id' => options[:activity_id].presence,
        'import_relations' => options[:import_relations] == '1',
        'import_wiki' => options[:import_wiki] == '1',
        'import_files' => options[:import_files] == '1',
        'member_role_id' => options[:member_role_id].presence
      }
    }
  end
end
