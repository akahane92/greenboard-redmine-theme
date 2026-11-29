# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    module Sources
      # GitLab: the issue list's CSV export, or REST API v4 (personal / project access token).
      class Gitlab
        H = {
          iid: ['IID', 'Issue ID'],
          subject: ['Title'],
          description: ['Description'],
          type: ['Type'],
          state: ['State'],
          milestone: ['Milestone'],
          labels: ['Labels'],
          author: ['Author'],
          author_login: ['Author Username'],
          assignee: ['Assignee'],
          assignee_login: ['Assignee Username'],
          created: ['Created At (UTC)', 'Created At'],
          updated: ['Updated At (UTC)', 'Updated At'],
          closed: ['Closed At (UTC)', 'Closed At'],
          due: ['Due Date'],
          start: ['Start Date'],
          parent_iid: ['Parent IID'],
          estimate: ['Time Estimate'],
          spent: ['Time Spent'],
          url: ['URL']
        }.freeze

        # GitLab has one issue type; teams say "bug" / "feature" with labels, so a label that
        # names a kind of work becomes the type the tracker mapping sees
        TYPE_LABEL = /\A(?:type::?)?(bug|defect|feature|enhancement|improvement|task|support|question|バグ|不具合|機能|要望|タスク|サポート|質問)\z/i

        def self.type_for(labels, fallback)
          labels.each { |l| m = l.to_s.strip.match(TYPE_LABEL) and return m[1].capitalize }
          fallback
        end

        UPLOAD_LINK = %r{\]\((/uploads/([0-9a-f]{32})/([^)\s]+))\)}

        def self.from_csv(table)
          raise Table::Error, 'missing Title column' unless table.has?(H[:subject])

          issues = table.rows.map do |row|
            iid = table.value(row, H[:iid])
            labels = Base.list(table.value(row, H[:labels]))
            Base.issue(
              'key' => iid && "##{iid}",
              'subject' => table.value(row, H[:subject]),
              'description' => table.raw(row, H[:description]),
              'type' => type_for(labels, table.value(row, H[:type]) || 'Issue'),
              'status' => table.value(row, H[:state]),
              'closed' => table.value(row, H[:state]).to_s.casecmp?('closed'),
              'assignee' => Base.person(name: table.value(row, H[:assignee]), login: table.value(row, H[:assignee_login])),
              'author' => Base.person(name: table.value(row, H[:author]), login: table.value(row, H[:author_login])),
              'start_date' => Base.date(table.value(row, H[:start])),
              'due_date' => Base.date(table.value(row, H[:due])),
              'estimated_hours' => Base.seconds_to_hours(table.value(row, H[:estimate])),
              'milestone' => table.value(row, H[:milestone]),
              'category' => labels.first,
              'labels' => labels,
              'parent_key' => (p = table.value(row, H[:parent_iid])) && "##{p}",
              'created_on' => Base.time(table.value(row, H[:created]), zone: 'UTC'),
              'updated_on' => Base.time(table.value(row, H[:updated]), zone: 'UTC'),
              'closed_on' => Base.time(table.value(row, H[:closed]), zone: 'UTC'),
              'url' => table.value(row, H[:url]),
              'time_entries' => [total_spent(table.value(row, H[:spent]),
                                             Base.person(name: table.value(row, H[:assignee]), login: table.value(row, H[:assignee_login])),
                                             table.value(row, H[:closed]) || table.value(row, H[:updated]))].compact
            )
          end
          { 'source' => 'gitlab', 'issues' => issues.reject { |i| i['subject'].blank? } }
        end

        def self.total_spent(seconds, person, date)
          h = Base.seconds_to_hours(seconds)
          h && Base.time_entry(user: person, spent_on: date, hours: h, comment: 'GitLab の作業時間（合計）')
        end

        # --- REST API v4 ---

        def initialize(params, run)
          url = params[:url].to_s.strip.presence || 'https://gitlab.com'
          url = "https://#{url}" unless url.match?(%r{\Ahttps?://})
          @root = url.sub(%r{/+\z}, '')
          token = params[:api_key].to_s.strip
          # REST reads PRIVATE-TOKEN, GraphQL (time logs) the bearer header
          @http = Http.new("#{@root}/api/v4", headers: { 'PRIVATE-TOKEN' => token, 'Authorization' => "Bearer #{token}" })
          @path = params[:project].to_s.strip.sub(%r{\A#{Regexp.escape(@root)}/}, '').sub(%r{/+\z}, '')
          @run = run
          @include = Array(run['include'])
        end

        def collect
          project = @http.get_json("/projects/#{URI.encode_www_form_component(@path)}")
          pid = project['id']
          # GraphQL needs the full path even when a numeric ID was typed in
          @full_path = project['path_with_namespace'].presence || @path
          milestones = paged("/projects/#{pid}/milestones", {}).map do |m|
            { 'name' => m['title'], 'description' => m['description'], 'due_date' => Base.date(m['due_date']),
              'closed' => m['state'] == 'closed' }
          end
          raw = paged("/projects/#{pid}/issues", 'state' => 'all', 'order_by' => 'created_at', 'sort' => 'asc') do |n|
            @run.log("GitLab: #{n} issues")
          end

          issues = raw.each_with_index.map do |i, n|
            @run.progress(n, raw.size)
            issue(pid, project['web_url'], i)
          end
          data = { 'source' => 'gitlab', 'project' => project['name_with_namespace'] || project['name'],
                   'issues' => issues, 'milestones' => milestones }
          data['wiki_pages'] = wiki_pages(pid) if @include.include?('wiki') && project['wiki_enabled'] != false
          data
        end

        private

        def paged(path, params)
          all = []
          page = 1
          loop do
            res = @http.get(path, params.merge('per_page' => 100, 'page' => page))
            list = res.json
            all.concat(Array(list))
            yield all.size if block_given?
            nxt = Array(res.headers['x-next-page']).first.to_s
            break if nxt.empty? || Array(list).empty?

            page = nxt.to_i
          end
          all
        end

        def issue(pid, web_url, i)
          labels = Array(i['labels'])
          attachments = []
          description = uploads(pid, web_url, i['iid'], i['description'], attachments)
          comments = paged("/projects/#{pid}/issues/#{i['iid']}/notes",
                           'sort' => 'asc', 'order_by' => 'created_at', 'activity_filter' => 'only_comments').filter_map do |n|
            next if n['system']

            { 'author' => api_person(n['author']), 'created_on' => Base.time(n['created_at']),
              'body' => uploads(pid, web_url, i['iid'], n['body'], attachments) }
          end
          Base.issue(
            'key' => "##{i['iid']}", 'subject' => i['title'], 'description' => description,
            'type' => self.class.type_for(labels, (i['type'] || i['issue_type'] || 'issue').to_s.capitalize),
            'status' => i['state'], 'closed' => i['state'] == 'closed',
            'assignee' => api_person(Array(i['assignees']).first || i['assignee']), 'author' => api_person(i['author']),
            'due_date' => Base.date(i['due_date']),
            'estimated_hours' => Base.seconds_to_hours(i.dig('time_stats', 'time_estimate')),
            'milestone' => i.dig('milestone', 'title'),
            'category' => labels.first, 'labels' => labels,
            'created_on' => Base.time(i['created_at']), 'updated_on' => Base.time(i['updated_at']),
            'closed_on' => Base.time(i['closed_at']),
            'url' => i['web_url'], 'comments' => comments, 'attachments' => attachments,
            'time_entries' => timelogs(i), 'relations' => links(pid, i['iid'])
          )
        end

        # Per-entry time logs only exist in GraphQL; without it (old server, no access) the
        # issue's total becomes one entry.
        TIMELOGS = <<~GQL
          query($path: ID!, $iid: String!, $after: String) {
            project(fullPath: $path) { issue(iid: $iid) { timelogs(first: 100, after: $after) {
              nodes { timeSpent spentAt summary user { name username publicEmail } }
              pageInfo { hasNextPage endCursor } } } }
          }
        GQL

        def timelogs(i)
          return [] unless i.dig('time_stats', 'total_time_spent').to_i.positive?

          unless @no_graphql
            begin
              logs = graphql_timelogs(i['iid'])
              return logs if logs
            rescue Http::Error => e
              @no_graphql = true
              @run.log("GitLab: time log details not available (#{e.message[0, 80]}), using totals")
            end
          end
          [self.class.total_spent(i.dig('time_stats', 'total_time_spent'), api_person(Array(i['assignees']).first || i['assignee']),
                                  i['closed_at'] || i['updated_at'])].compact
        end

        # nil when this issue's logs include removals ("/spend -1h"): Redmine has no negative
        # time, so the issue's total is used instead
        def graphql_timelogs(iid)
          nodes = []
          after = nil
          loop do
            res = @http.post_json("#{@root}/api/graphql",
                                  'query' => TIMELOGS, 'variables' => { 'path' => @full_path, 'iid' => iid.to_s, 'after' => after })
            raise Http::Error, res['errors'].map { |e| e['message'] }.join(', ') if res['errors'].present?

            logs = res.dig('data', 'project', 'issue', 'timelogs')
            raise Http::Error, 'project or issue not visible to GraphQL' unless logs

            nodes.concat(Array(logs['nodes']))
            break unless logs.dig('pageInfo', 'hasNextPage')

            after = logs.dig('pageInfo', 'endCursor')
          end
          return nil if nodes.any? { |t| t['timeSpent'].to_i.negative? }

          nodes.filter_map do |t|
            u = t['user'] || {}
            Base.time_entry(user: Base.person(name: u['name'], login: u['username'], email: u['publicEmail']),
                            spent_on: t['spentAt'], hours: Base.seconds_to_hours(t['timeSpent']),
                            comment: t['summary'], created_on: Base.time(t['spentAt']))
          end
        end

        # "blocks" / "is_blocked_by" need GitLab Premium; links to other projects are left out
        def links(pid, iid)
          @http.get_json("/projects/#{pid}/issues/#{iid}/links").filter_map do |l|
            next unless l['project_id'] == pid

            type = { 'blocks' => 'blocks', 'is_blocked_by' => 'blocked' }[l['link_type']] || 'relates'
            Base.relation(type, key: "##{l['iid']}")
          end
        rescue Http::Error => e
          @run.log("##{iid}: links skipped (#{e.message[0, 80]})")
          []
        end

        # Wiki pages: "a/b" slugs make the hierarchy. Files uploaded to the wiki live in its
        # git repository, which the API does not serve; they are left as links.
        def wiki_pages(pid)
          list = @http.get_json("/projects/#{pid}/wikis", 'with_content' => 1)
          @run.log("GitLab: #{list.size} wiki pages")
          list.filter_map do |w|
            text = w['content'].to_s
            text = "```#{w['format']}\n#{text}\n```" unless w['format'].to_s.in?(['', 'markdown'])
            # the slug ("dir/my-page") links parents and children; the title is what readers see
            Base.wiki_page(path: w['slug'], title: w['title'].to_s.split('/').last, text: text)
          end
        rescue Http::Error => e
          raise unless [403, 404].include?(e.status)

          @run.log("GitLab: wiki not available (#{e.status})")
          []
        end

        # Downloads /uploads/<secret>/<name> files referenced in +text+ and points the links at
        # the Redmine attachment of the same name.
        def uploads(pid, web_url, iid, text, attachments)
          text.to_s.gsub(UPLOAD_LINK) do
            path = Regexp.last_match(1)
            secret = Regexp.last_match(2)
            raw_name = Regexp.last_match(3)
            name = URI.decode_www_form_component(raw_name)
            unless attachments.any? { |a| a['secret'] == secret }
              file = "gl-#{secret}"
              begin
                fetch_upload(pid, web_url, path, secret, name, file)
                attachments << { 'filename' => name, 'file' => file, 'secret' => secret }
              rescue Http::Error => e
                @run.log("##{iid}: attachment #{name} skipped (#{e.message})")
              end
            end
            "](#{raw_name})"
          end
        end

        # API download exists from GitLab 17.4; older servers serve the file at the project URL.
        def fetch_upload(pid, web_url, path, secret, name, file)
          dest = File.join(@run.files_dir, file)
          @http.download("/api/v4/projects/#{pid}/uploads/#{secret}/#{URI.encode_www_form_component(name)}", dest)
        rescue Http::Error => e
          raise unless e.status == 404

          @http.download("#{web_url}#{path}", dest)
        end

        def api_person(u)
          return nil unless u

          Base.person(name: u['name'], email: u['email'] || u['public_email'], login: u['username'])
        end
      end
    end
  end
end
