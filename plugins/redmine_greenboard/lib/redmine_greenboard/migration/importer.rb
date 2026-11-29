# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    # Writes a run's normalized issues into a Redmine project, following the mapping the
    # admin confirmed. No e-mail is sent; original dates are kept.
    class Importer
      KEY_FIELD_NAME = '移行元キー'

      def initialize(run)
        @run = run
        @m = run['mapping'] || {}
        @opt = @m['options'] || {}
        @project = Project.find(@m['project_id'])
        @admin = User.find(run['user_id'])
        @versions = {}
        @categories = {}
        @counts = Hash.new(0)
      end

      def call
        Quiet.run { import_all }
      end

      private

      def import_all
        User.current = @admin
        issues = Array(@run.data['issues'])
        enable_trackers
        key_field = @opt['record_key'] ? key_custom_field : nil
        done_keys = key_field ? existing_keys(key_field) : Set.new
        created = {}
        by_subject = {}

        issues.each_with_index do |src, n|
          @run.progress(n, issues.size)
          if src['key'].present? && done_keys.include?(src['key'])
            @counts['skipped'] += 1
            next
          end
          issue = create_issue(src, key_field)
          next unless issue

          (@created ||= []) << [issue, src]
          if src['key'].present?
            created[src['key']] = issue
            done_keys << src['key']
          end
          by_subject[src['subject']] ||= issue
          src['comments'].each { |c| add_comment(issue, src, c) }
          src['attachments'].each { |a| add_attachment(issue, src, a) }
        rescue StandardError => e
          @counts['failed'] += 1
          @run.log("#{src['key'] || src['subject']}: #{e.class} #{e.message}")
        end

        link_parents(created, by_subject)
        restore_dates
        @run.progress(issues.size, issues.size)
        @counts.to_h
      end

      def mapped(kind, value)
        id = @m.dig(kind, value.to_s)
        id.presence&.to_i
      end

      def user_for(person)
        key = Mapper.person_key(person)
        id = key && @m.dig('user', key).presence
        id && User.find_by(id: id)
      end

      def enable_trackers
        ids = (@m['tracker'] || {}).values.map(&:to_i).uniq
        missing = Tracker.where(id: ids).to_a - @project.trackers.to_a
        @project.trackers << missing if missing.any?
      end

      def key_custom_field
        cf = IssueCustomField.find_by(name: KEY_FIELD_NAME)
        unless cf
          cf = IssueCustomField.create!(name: KEY_FIELD_NAME, field_format: 'string', is_for_all: false,
                                        searchable: true, is_filter: true, visible: true, editable: false,
                                        description: 'Greenboard の移行機能が、移行元の課題キーを記録します。')
          cf.trackers = Tracker.all.to_a
        end
        cf.trackers << (Tracker.all.to_a - cf.trackers.to_a)
        cf.projects << @project unless cf.is_for_all? || cf.projects.include?(@project)
        cf
      end

      def existing_keys(cf)
        CustomValue.where(custom_field_id: cf.id, customized_type: 'Issue',
                          customized_id: @project.issues.select(:id)).pluck(:value).compact.to_set
      end

      def version(name)
        return nil if name.blank? || !@opt['create_versions']

        @versions[name] ||= @project.shared_versions.find { |v| v.name == name } || begin
          meta = Array(@run.data['milestones']).find { |x| x['name'] == name } || {}
          v = @project.versions.create!(name: name.to_s[0, 60], description: meta['description'].to_s[0, 255],
                                        effective_date: meta['due_date'], sharing: 'none')
          @counts['versions'] += 1
          v
        end
      end

      def category(name)
        return nil if name.blank? || !@opt['create_categories']

        @categories[name] ||= @project.issue_categories.find_by(name: name.to_s[0, 60]) ||
                              @project.issue_categories.create!(name: name.to_s[0, 60]).tap { @counts['categories'] += 1 }
      end

      def assignee(person)
        u = user_for(person)
        return nil unless u
        return u if @project.assignable_users.include?(u)

        role = @opt['member_role_id'].present? && Role.find_by(id: @opt['member_role_id'])
        if role
          Member.create!(project: @project, principal: u, role_ids: [role.id])
          @project.reload
          @counts['members'] += 1
          return u if @project.assignable_users.include?(u)
        end
        @run.log("#{u.name}: not assignable in #{@project.identifier}, left unassigned")
        nil
      end

      def body_with_origin(text, person, mapped_user, label)
        return text.to_s if mapped_user || person.nil?

        who = person['name'] || person['login'] || person['email']
        "*#{label}: #{who}*\n\n#{text}"
      end

      def create_issue(src, key_field)
        tracker = Tracker.find_by(id: mapped('tracker', src['type'])) || @project.trackers.first || Tracker.first
        author = user_for(src['author'])
        description = body_with_origin(src['description'], src['author'], author, '元の作成者')
        if @opt['append_source'] && src['url'].present?
          description = "#{description}\n\n---\n移行元: [#{src['key'] || src['url']}](#{src['url']})".lstrip
        end
        start_date = src['start_date']
        due_date = src['due_date']
        start_date = nil if start_date && due_date && start_date > due_date

        issue = Issue.new(project: @project, tracker: tracker, author: author || @admin)
        issue.subject = src['subject'].to_s.gsub(/\s+/, ' ').strip[0, 255]
        issue.description = description
        issue.priority = IssuePriority.find_by(id: mapped('priority', src['priority'])) || IssuePriority.default
        issue.assigned_to = assignee(src['assignee'])
        issue.start_date = start_date
        issue.due_date = due_date
        issue.estimated_hours = src['estimated_hours']
        issue.fixed_version = version(src['milestone'])
        issue.category = category(src['category'])
        issue.custom_field_values = { key_field.id.to_s => src['key'] } if key_field && src['key'].present?
        issue.notify = false
        unless issue.save
          @run.log("#{src['key'] || issue.subject}: #{issue.errors.full_messages.join(', ')} — saved without validation")
          issue.save(validate: false) or raise ActiveRecord::RecordInvalid, issue
        end
        apply_status(issue, src)
        @counts['issues'] += 1
        issue
      end

      def apply_status(issue, src)
        status = IssueStatus.find_by(id: mapped('status', src['status']))
        if src['closed'] && @opt['force_closed'] && !status&.is_closed?
          status = IssueStatus.sorted.find { |s| s.is_closed? && s.name == '完了' } || IssueStatus.sorted.find(&:is_closed?)
        end
        return unless status && status.id != issue.status_id

        closed_on = status.is_closed? ? (src['closed_on'] || src['updated_on'] || Time.now.utc.iso8601) : nil
        # update_all: update_columns adds the stale lock_version to its WHERE and would match nothing
        Issue.where(id: issue.id).update_all(status_id: status.id, closed_on: closed_on)
      end

      def add_comment(issue, src, c)
        user = user_for(c['author'])
        notes = body_with_origin(c['body'], c['author'], user, '元の投稿者')
        return if notes.strip.empty?

        j = Journal.new(journalized: issue, user: user || @admin, notes: notes)
        j.created_on = c['created_on'] if c['created_on']
        j.notify = false
        j.save!
        @counts['comments'] += 1
      rescue ActiveRecord::RecordInvalid => e
        @run.log("#{src['key'] || issue.subject}: comment skipped (#{e.record.errors.full_messages.join(', ')})")
      end

      def add_attachment(issue, src, a)
        path = File.join(@run.files_dir, File.basename(a['file'].to_s))
        return unless a['file'].present? && File.file?(path)

        File.open(path, 'rb') do |io|
          att = Attachment.new(container: issue, file: io, author: user_for(a['author']) || @admin)
          att.filename = a['filename'].presence || File.basename(path)
          att.content_type = Redmine::MimeType.of(att.filename).to_s
          att.save!
          att.update_column(:created_on, a['created_on']) if a['created_on']
        end
        @counts['attachments'] += 1
      rescue ActiveRecord::RecordInvalid => e
        # e.g. larger than Redmine's maximum attachment size, or a blocked extension
        @run.log("#{src['key'] || issue.subject}: attachment #{a['filename']} skipped (#{e.record.errors.full_messages.join(', ')})")
      end

      def link_parents(created, by_subject)
        Array(@created).each do |issue, src|
          parent = created[src['parent_key']] if src['parent_key'].present?
          parent ||= by_subject[src['parent_subject']] if src['parent_subject'].present?
          next unless parent && parent != issue

          issue.reload
          if parent.reload.self_and_ancestors.include?(issue)
            @run.log("#{src['key'] || issue.subject}: parent not set (would make a loop)")
            next
          end
          issue.parent_issue_id = parent.id
          issue.notify = false
          issue.save(validate: false)
        rescue StandardError => e
          @run.log("#{src['key']}: parent not set (#{e.message})")
        end
      end

      def restore_dates
        Array(@created).each do |issue, src|
          cols = {}
          cols[:created_on] = src['created_on'] if src['created_on']
          cols[:updated_on] = src['updated_on'] || src['created_on'] if src['updated_on'] || src['created_on']
          Issue.where(id: issue.id).update_all(cols) if cols.any?
        end
      end
    end
  end
end
