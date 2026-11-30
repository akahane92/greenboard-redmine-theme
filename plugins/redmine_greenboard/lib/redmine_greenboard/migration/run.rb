# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'securerandom'

module RedmineGreenboard
  module Migration
    # One import run, kept as files under <attachments storage>/greenboard_migrate/<id>/:
    #   state.json  status, progress, log (never any credential)
    #   data.json   the collected issues in the normalized shape (see Sources::Base)
    #   files/      attachment bodies downloaded while collecting
    # Files instead of a table keep the plugin migration-free.
    class Run
      STATUSES = %w[collecting ready importing done failed].freeze
      ID_FORMAT = /\A[0-9a-f]{16}\z/
      LOG_LIMIT = 500
      BEAT_EVERY = 30

      # Raised inside a job whose run was marked failed (see check_stalled!) or taken over by a
      # newer job: the job stops and leaves the run as it is.
      class Aborted < StandardError; end

      attr_reader :id, :state

      def self.root
        File.join(Attachment.storage_path, 'greenboard_migrate')
      end

      def self.create(attrs)
        run = new(SecureRandom.hex(8), {})
        FileUtils.mkdir_p(run.files_dir)
        run.state.merge!(
          'status' => 'collecting', 'log' => [], 'progress' => { 'done' => 0, 'total' => 0 },
          'created_at' => Time.now.utc.iso8601
        ).merge!(attrs.transform_keys(&:to_s))
        run.save
        run
      end

      def self.find(id)
        return nil unless id.to_s.match?(ID_FORMAT)

        path = File.join(root, id, 'state.json')
        return nil unless File.file?(path)

        new(id, JSON.parse(File.read(path)))
      rescue JSON::ParserError
        nil
      end

      def self.all
        return [] unless Dir.exist?(root)

        Dir.children(root).filter_map { |id| find(id) }.sort_by { |r| r.state['created_at'].to_s }.reverse
      end

      def initialize(id, state)
        @id = id
        @state = state
      end

      def dir = File.join(self.class.root, id)
      def files_dir = File.join(dir, 'files')
      def data_path = File.join(dir, 'data.json')

      def [](key) = state[key.to_s]

      def status = state['status']

      def finished? = %w[done failed].include?(status)

      def busy? = %w[collecting importing].include?(status)

      # ready, or failed after collecting: the mapping can be (re)submitted
      def importable? = status == 'ready' || (status == 'failed' && File.file?(data_path))

      # Only one import per run: the first request to create the lock file wins
      # (a double click or a second tab must not import everything twice).
      def claim_import!
        File.open(File.join(dir, 'import.lock'), File::WRONLY | File::CREAT | File::EXCL) { |f| f.write(Process.pid) }
        true
      rescue Errno::EEXIST
        false
      end

      def release_import!
        FileUtils.rm_f(File.join(dir, 'import.lock'))
      end

      STALL_AFTER = 30 * 60

      # The job runs inside the Redmine process; after a restart nothing resumes it. A busy run
      # whose state has not moved for a while is marked failed so it can be retried or deleted.
      def check_stalled!
        path = File.join(dir, 'state.json')
        return unless busy? && File.file?(path) && File.mtime(path) < Time.now - STALL_AFTER

        release_import!
        fail!(RuntimeError.new('stopped (Redmine was restarted or the job died) — run it again'))
      end

      # The job that works on this run now. Its id is kept in the state, so a job that was
      # given up on can tell that a newer one (a retry) took over.
      # +expect+ is the status the job's phase needs (a duplicate job on a done run must not
      # import everything again).
      def own!(job_id, expect: nil)
        reload_state
        raise Aborted, 'the run was marked failed' if status == 'failed'
        raise Aborted, "the run is #{status}, not #{expect}" if expect && status != expect

        @owner = job_id.to_s
        state['job'] = @owner
        save
      end

      def owner?
        return true unless @owner

        reload_state
        status != 'failed' && state['job'] == @owner
      end

      def ensure_owner!
        raise Aborted, 'the run was marked failed or taken over by another job' unless owner?
      end

      # Keeps state.json fresh during long stretches that report no progress (walking subtasks,
      # linking relations, importing the wiki), so check_stalled! does not give up on a live job.
      # Writes at most every BEAT_EVERY seconds.
      def heartbeat
        return if @beat_at && Time.now - @beat_at < BEAT_EVERY

        ensure_owner!
        @beat_at = Time.now
        save
      end

      def update(attrs)
        reload_state
        state.merge!(attrs.transform_keys(&:to_s))
        save
      end

      def log(message)
        reload_state
        (state['log'] ||= []) << { 't' => Time.now.utc.iso8601, 'm' => message.to_s }
        state['log'] = state['log'].last(LOG_LIMIT)
        save
      end

      def progress(done, total)
        ensure_owner!
        reload_state
        state['progress'] = { 'done' => done, 'total' => total }
        @beat_at = Time.now
        save
      end

      def fail!(error)
        log("#{error.class}: #{error.message}")
        update('status' => 'failed', 'error' => error.message.to_s[0, 500])
      end

      def write_data(data)
        File.write(data_path, JSON.generate(data))
      end

      def data
        @data ||= File.file?(data_path) ? JSON.parse(File.read(data_path)) : { 'issues' => [] }
      end

      def save
        FileUtils.mkdir_p(dir)
        tmp = File.join(dir, "state.json.#{Process.pid}.#{Thread.current.object_id}")
        File.write(tmp, JSON.generate(state))
        File.rename(tmp, File.join(dir, 'state.json'))
      end

      def destroy
        FileUtils.rm_rf(dir) if id.match?(ID_FORMAT)
      end

      # attachment bodies are only needed until the import has run
      def purge_files
        FileUtils.rm_rf(files_dir)
      end

      private

      def reload_state
        path = File.join(dir, 'state.json')
        @state = JSON.parse(File.read(path)) if File.file?(path)
      rescue JSON::ParserError
        nil
      end
    end
  end
end
