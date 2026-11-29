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
              'comments' => comment_cols.filter_map { |i| csv_comment(row[i]) }
            )
          end
          { 'source' => 'backlog', 'issues' => issues.reject { |i| i['subject'].blank? } }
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
        end

        def collect
          project = @http.get_json("/projects/#{enc(@project_key)}")
          pid = project['id']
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
              'key' => i['issueKey'], 'subject' => i['summary'], 'description' => i['description'],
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
              'comments' => comments(i['id']), 'attachments' => attachments(i)
            )
          end
          { 'source' => 'backlog', 'project' => project['name'], 'issues' => issues, 'milestones' => milestones }
        end

        private

        def enc(s) = URI.encode_www_form_component(s)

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

            { 'author' => api_person(c['createdUser']), 'created_on' => Base.time(c['created']), 'body' => body }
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
