# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    module Sources
      # Asana: the project's "Export → CSV", or the REST API (personal access token).
      # Sections become statuses, subtasks become child issues.
      class Asana
        H = {
          id: ['Task ID'],
          subject: ['Name'],
          description: ['Notes'],
          section: ['Section/Column', 'Section'],
          assignee: ['Assignee'],
          assignee_email: ['Assignee Email'],
          start: ['Start Date'],
          due: ['Due Date'],
          tags: ['Tags'],
          created: ['Created At'],
          updated: ['Last Modified'],
          completed: ['Completed At'],
          parent: ['Parent task', 'Parent Task']
        }.freeze

        TASK_FIELDS = %w[
          name notes completed completed_at assignee.name assignee.email due_on start_on created_at modified_at
          tags.name memberships.project.gid memberships.section.name permalink_url created_by.name num_subtasks parent.gid
        ].join(',')

        def self.from_csv(table)
          raise Table::Error, 'missing Name column' unless table.has?(H[:subject])

          issues = table.rows.map do |row|
            tags = Base.list(table.value(row, H[:tags]))
            completed = Base.time(table.value(row, H[:completed]))
            Base.issue(
              'key' => table.value(row, H[:id]),
              'subject' => table.value(row, H[:subject]),
              'description' => table.raw(row, H[:description]),
              'type' => 'Task',
              'status' => table.value(row, H[:section]),
              'closed' => !completed.nil?,
              'assignee' => Base.person(name: table.value(row, H[:assignee]), email: table.value(row, H[:assignee_email])),
              'start_date' => Base.date(table.value(row, H[:start])),
              'due_date' => Base.date(table.value(row, H[:due])),
              'category' => tags.first, 'labels' => tags,
              'parent_subject' => table.value(row, H[:parent]),
              'created_on' => Base.time(table.value(row, H[:created])),
              'updated_on' => Base.time(table.value(row, H[:updated])),
              'closed_on' => completed
            )
          end
          { 'source' => 'asana', 'issues' => issues.reject { |i| i['subject'].blank? } }
        end

        # --- REST API ---

        def initialize(params, run)
          @http = Http.new('https://app.asana.com/api/1.0', headers: { 'Authorization' => "Bearer #{params[:api_key].to_s.strip}" })
          @project = self.class.project_gid(params[:project])
          @run = run
        end

        # accepts a gid or a project URL (…/0/<gid>/… or …/project/<gid>/…)
        def self.project_gid(value)
          v = value.to_s.strip
          v[%r{/project/(\d+)}, 1] || v[%r{/0/(\d+)}, 1] || v[/\A\d+\z/] || v
        end

        def collect
          project = @http.get_json("/projects/#{@project}", 'opt_fields' => 'name')['data']
          top = paged('/tasks', 'project' => @project)
          @run.log("Asana: #{top.size} tasks")
          raw = []
          top.each { |t| walk(t, t.dig('parent', 'gid'), raw) }

          issues = raw.each_with_index.map do |(t, parent_gid), n|
            @run.progress(n, raw.size)
            issue(t, parent_gid)
          end
          { 'source' => 'asana', 'project' => project['name'], 'issues' => issues }
        end

        private

        def paged(path, params)
          all = []
          offset = nil
          loop do
            q = params.merge('opt_fields' => TASK_FIELDS, 'limit' => 100)
            q['offset'] = offset if offset
            res = @http.get_json(path, q)
            all.concat(Array(res['data']))
            offset = res.dig('next_page', 'offset')
            break unless offset
          end
          all
        end

        # a subtask that is also in the project comes back from both lists; keep its first visit
        def walk(task, parent_gid, out)
          @seen ||= {}
          return if @seen[task['gid']]

          @seen[task['gid']] = true
          out << [task, parent_gid]
          return unless task['num_subtasks'].to_i.positive?

          paged("/tasks/#{task['gid']}/subtasks", {}).each { |s| walk(s, task['gid'], out) }
        end

        def issue(t, parent_gid)
          section = Array(t['memberships']).find { |m| m.dig('project', 'gid') == @project }&.dig('section', 'name')
          tags = Array(t['tags']).map { |x| x['name'] }
          Base.issue(
            'key' => t['gid'], 'subject' => t['name'], 'description' => t['notes'],
            'type' => parent_gid ? 'Subtask' : 'Task',
            'status' => section || (t['completed'] ? 'Completed' : 'Open'),
            'closed' => t['completed'] ? true : false,
            'assignee' => person(t['assignee']), 'author' => person(t['created_by']),
            'start_date' => Base.date(t['start_on']), 'due_date' => Base.date(t['due_on']),
            'category' => tags.first, 'labels' => tags,
            'parent_key' => parent_gid,
            'created_on' => Base.time(t['created_at']), 'updated_on' => Base.time(t['modified_at']),
            'closed_on' => Base.time(t['completed_at']),
            'url' => t['permalink_url'],
            'comments' => comments(t['gid']), 'attachments' => attachments(t['gid'])
          )
        end

        def person(u)
          u && Base.person(name: u['name'], email: u['email'])
        end

        def comments(gid)
          stories = []
          offset = nil
          loop do
            q = { 'opt_fields' => 'resource_subtype,text,created_at,created_by.name,created_by.email', 'limit' => 100 }
            q['offset'] = offset if offset
            res = @http.get_json("/tasks/#{gid}/stories", q)
            stories.concat(Array(res['data']))
            offset = res.dig('next_page', 'offset')
            break unless offset
          end
          stories.select { |s| s['resource_subtype'] == 'comment_added' && s['text'].to_s.strip != '' }.map do |s|
            { 'author' => person(s['created_by']), 'created_on' => Base.time(s['created_at']), 'body' => s['text'] }
          end
        end

        # Files stored in Asana come with a short-lived signed download_url (no token needed);
        # links to Google Drive / Dropbox etc. have none and are left out.
        def attachments(gid)
          list = Array(@http.get_json('/attachments', 'parent' => gid, 'opt_fields' => 'name,download_url,host,created_at')['data'])
          list.filter_map do |a|
            next if a['download_url'].to_s.empty?

            file = "asana-#{a['gid']}"
            @http.download(a['download_url'], File.join(@run.files_dir, file))
            { 'filename' => a['name'], 'file' => file, 'created_on' => Base.time(a['created_at']) }
          rescue Http::Error => e
            @run.log("#{gid}: attachment #{a['name']} skipped (#{e.message})")
            nil
          end
        end
      end
    end
  end
end
