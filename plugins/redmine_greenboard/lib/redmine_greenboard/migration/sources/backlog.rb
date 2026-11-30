# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    module Sources
      # Backlog (Nulab): the issue search's CSV export, or API v2.
      class Backlog
        include Base

        CLOSED_NAMES = %w[完了 closed done].freeze

        # Backlog does not document its export headers; accept the names its Japanese and
        # English UIs use.
        H = {
          key: %w[キー 課題キー key issuekey],
          subject: %w[件名 summary subject],
          description: %w[詳細 description],
          type: %w[種別 issuetype type],
          status: %w[状態 ステータス status],
          priority: %w[優先度 priority],
          assignee: %w[担当者 assignee],
          author: %w[登録者 作成者 createduser reporter],
          start: %w[開始日 startdate],
          due: %w[期限日 duedate],
          estimated: %w[予定時間 estimatedhours],
          actual: %w[実績時間 actualhours],
          milestone: %w[マイルストーン milestone],
          category: %w[カテゴリー カテゴリー名 カテゴリ category],
          parent: %w[親課題 親課題キー parentissue parent],
          created: %w[登録日 作成日 created],
          updated: %w[更新日 updated]
        }.freeze

        def self.from_csv(table)
          raise Table::Error, 'missing 件名 column' unless table.has?(H[:subject])

          comment_cols = table.columns_matching(/\Aコメント|\Acomment/)
          issues = table.rows.map do |row|
            status = table.value(row, H[:status])
            Base.issue(
              'key' => table.value(row, H[:key]),
              'subject' => table.value(row, H[:subject]),
              'description' => table.raw(row, H[:description]),
              'type' => table.value(row, H[:type]),
              'status' => status,
              'closed' => CLOSED_NAMES.include?(status.to_s.downcase),
              'priority' => table.value(row, H[:priority]),
              'assignee' => Base.person(name: table.value(row, H[:assignee])),
              'author' => Base.person(name: table.value(row, H[:author])),
              'start_date' => Base.date(table.value(row, H[:start])),
              'due_date' => Base.date(table.value(row, H[:due])),
              'estimated_hours' => Base.hours(table.value(row, H[:estimated])),
              'milestone' => Base.list(table.value(row, H[:milestone])).first,
              'category' => Base.list(table.value(row, H[:category])).first,
              'parent_key' => table.value(row, H[:parent]),
              'created_on' => Base.time(table.value(row, H[:created])),
              'updated_on' => Base.time(table.value(row, H[:updated])),
              'comments' => comment_cols.filter_map { |i| csv_comment(row[i]) },
              'time_entries' => [actual_total(table.value(row, H[:actual]), Base.person(name: table.value(row, H[:assignee])),
                                              table.value(row, H[:updated]) || table.value(row, H[:created]))].compact
            )
          end
          { 'source' => 'backlog', 'issues' => issues.reject { |i| i['subject'].blank? } }
        end

        # Backlog keeps only a total of actual hours per issue, not who logged what when: it
        # becomes one entry for the assignee, on the issue's last update.
        def self.actual_total(hours, person, date)
          h = Base.hours(hours)
          h && Base.time_entry(user: person, spent_on: date, hours: h, comment: 'Backlog の実績時間（合計）')
        end

        # A comment cell is plain text; when it starts with "name date" style metadata we
        # cannot tell reliably, so the whole cell becomes the body.
        def self.csv_comment(cell)
          body = cell.to_s.strip
          body.empty? ? nil : { 'body' => body }
        end

        # --- API v2 ---

        def initialize(params, run)
          host = params[:url].to_s.strip.sub(%r{\Ahttps?://}, '').sub(%r{/.*\z}, '')
          @http = Http.new("https://#{host}/api/v2", headers: { 'Backlog-API-Key' => params[:api_key].to_s.strip })
          @project_key = params[:project].to_s.strip
          @web = "https://#{host}"
          @run = run
          @include = Array(run['include'])
        end

        def collect
          project = @http.get_json("/projects/#{enc(@project_key)}")
          pid = project['id']
          @notation = project['textFormattingRule'] == 'backlog'
          statuses = @http.get_json("/projects/#{pid}/statuses")
          closed_ids = statuses.select { |s| s['id'] == 4 || CLOSED_NAMES.include?(s['name'].to_s.downcase) }.map { |s| s['id'] }
          milestones = @http.get_json("/projects/#{pid}/versions").map do |v|
            { 'name' => v['name'], 'description' => v['description'], 'due_date' => Base.date(v['releaseDueDate']),
              'closed' => v['archived'] ? true : false }
          end

          raw = []
          offset = 0
          loop do
            page = @http.get_json('/issues', 'projectId[]' => pid, 'count' => 100, 'offset' => offset,
                                             'order' => 'asc', 'sort' => 'created')
            raw.concat(page)
            @run.log("Backlog: #{raw.size} issues")
            break if page.size < 100

            offset += 100
          end
          keys = raw.to_h { |i| [i['id'], i['issueKey']] }

          issues = raw.each_with_index.map do |i, n|
            @run.progress(n, raw.size)
            Base.issue(
              'key' => i['issueKey'], 'subject' => i['summary'], 'description' => text(i['description']),
              'type' => i.dig('issueType', 'name'), 'status' => i.dig('status', 'name'),
              'closed' => closed_ids.include?(i.dig('status', 'id')),
              'priority' => i.dig('priority', 'name'),
              'assignee' => api_person(i['assignee']), 'author' => api_person(i['createdUser']),
              'start_date' => Base.date(i['startDate']), 'due_date' => Base.date(i['dueDate']),
              'estimated_hours' => Base.hours(i['estimatedHours']),
              'milestone' => Array(i['milestone']).first&.dig('name'),
              'category' => Array(i['category']).first&.dig('name'),
              'parent_key' => keys[i['parentIssueId']],
              'created_on' => Base.time(i['created']), 'updated_on' => Base.time(i['updated']),
              'url' => "#{@web}/view/#{i['issueKey']}",
              'comments' => comments(i['id']), 'attachments' => attachments(i),
              'time_entries' => [self.class.actual_total(i['actualHours'], api_person(i['assignee']), i['updated'] || i['created'])].compact,
              'relations' => related(i)
            )
          end
          data = { 'source' => 'backlog', 'project' => project['name'], 'issues' => issues, 'milestones' => milestones }
          if @include.include?('wiki')
            data['wiki_pages'] = (project['useWiki'] == false ? [] : optional('wiki') { wiki_pages(pid) }) +
                                 (project['useDocument'] ? optional('documents') { documents(pid) } : [])
          end
          data['files'] = shared_files(pid) if @include.include?('files') && project['useFileSharing'] != false
          data
        end

        private

        def enc(s) = URI.encode_www_form_component(s)

        def text(s) = @notation ? BacklogNotation.to_markdown(s) : s

        # The wiki and documents are extras: a key without access to them (or a server without
        # documents) must not throw away the issues already collected.
        def optional(what)
          yield
        rescue Http::Error => e
          raise unless [400, 403, 404].include?(e.status)

          @run.log("Backlog: #{what} not available (#{e.status})")
          []
        end

        # One page deleted or restricted while collecting skips that page, not the rest
        def refusable(where)
          yield
        rescue Http::Error => e
          raise unless [403, 404].include?(e.status)

          @run.log("Backlog: #{where} skipped (#{e.status})")
          nil
        end

        # Related issues came to Backlog in 2025; an older or restricted server answers 404,
        # and then we stop asking.
        def related(issue)
          return [] if @no_related

          @http.get_json("/issues/#{issue['id']}/relatedIssues").filter_map do |r|
            Base.relation('relates', key: r['issueKey'])
          end
        rescue Http::Error => e
          raise unless [400, 403, 404].include?(e.status)

          @no_related = true
          @run.log("Backlog: related issues not available (#{e.status})")
          []
        end

        def wiki_pages(pid)
          list = @http.get_json('/wikis', 'projectIdOrKey' => pid)
          @run.log("Backlog: #{list.size} wiki pages")
          list.filter_map do |w|
            page = refusable("wiki #{w['name']}") { @http.get_json("/wikis/#{w['id']}") } or next
            files = Array(page['attachments']).filter_map do |a|
              fetch("/api/v2/wikis/#{w['id']}/attachments/#{a['id']}", "blw-#{a['id']}", a, "wiki #{w['name']}")
            end
            Base.wiki_page(path: page['name'], text: text(page['content']), author: api_person(page['createdUser']),
                           created_on: Base.time(page['created']), updated_on: Base.time(page['updated']),
                           attachments: files)
          end
        end

        # Documents (Backlog's newer wiki) are ProseMirror JSON; they sit under one
        # "ドキュメント" page so their titles cannot clash with wiki pages.
        def documents(pid)
          list = []
          offset = 0
          loop do
            page = @http.get_json('/documents', 'projectId[]' => pid, 'offset' => offset, 'count' => 100)
            list.concat(page)
            break if page.size < 100

            offset += 100
          end
          @run.log("Backlog: #{list.size} documents")
          return [] if list.empty?

          paths = document_paths(pid)
          root = Base.wiki_page(path: 'ドキュメント', text: '{{child_pages}}')
          [root] + list.filter_map do |d|
            doc = refusable("document #{d['title'] || d['id']}") { @http.get_json("/documents/#{d['id']}") } or next
            json = parse_json(doc['json'])
            body = json.is_a?(Hash) && json['content'].present? ? Adf.to_markdown(json) : doc['plain'].to_s
            files = Array(doc['attachments']).filter_map do |a|
              fetch("/api/v2/documents/#{d['id']}/attachments/#{a['id']}", "bld-#{a['id']}", a, "document #{doc['title']}")
            end
            title = doc['title'].to_s.tr('/', '／').presence || d['id'].to_s
            Base.wiki_page(path: ['ドキュメント', *paths[d['id'].to_s], title].join('/'), text: body,
                           author: api_person(doc['createdUser']), created_on: Base.time(doc['created']),
                           updated_on: Base.time(doc['updated']), attachments: files)
          end
        end

        def parse_json(value)
          return value unless value.is_a?(String)

          JSON.parse(value)
        rescue JSON::ParserError
          nil
        end

        # id -> titles of its ancestors, from the document tree (empty when unavailable)
        def document_paths(pid)
          tree = @http.get_json('/documents/tree', 'projectIdOrKey' => pid)
          out = {}
          walk = lambda do |nodes, trail|
            Array(nodes).each do |n|
              out[n['id'].to_s] = trail
              walk.(n['children'], trail + [n['name'].to_s.tr('/', '／')]) if Array(n['children']).any?
            end
          end
          walk.(tree.dig('activeTree', 'children'), [])
          out
        rescue Http::Error
          {}
        end

        def shared_files(pid, dir = '/', out = [], depth = 0)
          return out if depth > 20

          offset = 0
          loop do
            # a path segment: spaces as %20 (a "+" would stay a plus)
            page = @http.get_json("/projects/#{pid}/files/metadata#{dir.split('/').map { |p| ERB::Util.url_encode(p) }.join('/')}/",
                                  'offset' => offset, 'count' => 100, 'order' => 'asc')
            page.each do |f|
              if f['type'] == 'directory'
                shared_files(pid, "#{f['dir']}#{f['name']}/", out, depth + 1)
              else
                got = fetch("/api/v2/projects/#{pid}/files/#{f['id']}", "blf-#{f['id']}", f, 'shared file')
                out << got.merge('dir' => f['dir'].to_s) if got
              end
            end
            break if page.size < 100

            offset += 100
          end
          @run.log("Backlog: #{out.size} shared files") if depth.zero?
          out
        rescue Http::Error => e
          @run.log("shared files #{dir}: skipped (#{e.message[0, 120]})")
          out
        end

        def fetch(path, file, a, where)
          # wiki, document and shared file downloads run after the last progress report
          @run.heartbeat
          @http.download(path, File.join(@run.files_dir, file))
          { 'filename' => a['name'], 'file' => file, 'author' => api_person(a['createdUser']),
            'created_on' => Base.time(a['created']) }
        rescue Http::Error => e
          @run.log("#{where}: #{a['name']} skipped (#{e.message})")
          nil
        end

        def api_person(u)
          return nil unless u

          Base.person(name: u['name'], email: u['mailAddress'], login: u['userId'])
        end

        def comments(issue_id)
          all = []
          min_id = nil
          loop do
            params = { 'count' => 100, 'order' => 'asc' }
            params['minId'] = min_id if min_id
            page = @http.get_json("/issues/#{issue_id}/comments", params)
            all.concat(page)
            break if page.size < 100

            min_id = page.last['id']
          end
          all.uniq { |c| c['id'] }.filter_map do |c|
            body = c['content'].to_s
            next if body.strip.empty?

            { 'author' => api_person(c['createdUser']), 'created_on' => Base.time(c['created']), 'body' => text(body) }
          end
        end

        def attachments(issue)
          Array(issue['attachments']).filter_map do |a|
            file = "bl-#{a['id']}"
            @http.download("/api/v2/issues/#{issue['id']}/attachments/#{a['id']}", File.join(@run.files_dir, file))
            { 'filename' => a['name'], 'file' => file, 'author' => api_person(a['createdUser']),
              'created_on' => Base.time(a['created']) }
          rescue Http::Error => e
            @run.log("#{issue['issueKey']}: attachment #{a['name']} skipped (#{e.message})")
            nil
          end
        end
      end
    end
  end
end
