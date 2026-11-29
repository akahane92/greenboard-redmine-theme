# frozen_string_literal: true

require 'csv'

module RedmineGreenboard
  module Migration
    # Writes a project's issues as a CSV in the layout each tool's own CSV importer accepts.
    class Exporter
      FORMATS = %w[backlog jira gitlab asana].freeze

      def initialize(project, format, encoding: 'UTF-8')
        @project = project
        @format = FORMATS.include?(format) ? format : raise(ArgumentError, "unknown format #{format}")
        @encoding = encoding == 'CP932' ? 'CP932' : 'UTF-8'
      end

      def filename = "#{@project.identifier}-#{@format}.csv"

      def issues
        @issues ||= @project.issues.includes(:tracker, :status, :priority, :assigned_to, :author,
                                                     :fixed_version, :category, :parent)
                            .reorder(:id).to_a
                            .then { |list| parents_first(list) }
      end

      def to_csv
        rows = send("#{@format}_rows")
        csv = CSV.generate(force_quotes: false) { |out| rows.each { |r| out << r } }
        @encoding == 'CP932' ? csv.encode('CP932', invalid: :replace, undef: :replace, replace: '?') : "﻿#{csv}"
      end

      private

      # an issue's parent always comes before it (Backlog and Jira need that)
      def parents_first(list)
        by_id = list.index_by(&:id)
        seen = {}
        out = []
        visit = lambda do |i|
          return if seen[i.id]

          seen[i.id] = true
          visit.(by_id[i.parent_id]) if i.parent_id && by_id[i.parent_id]
          out << i
        end
        list.each { |i| visit.(i) }
        out
      end

      def email(user) = user.is_a?(User) ? user.mail.to_s : ''

      def d(date) = date&.strftime('%Y-%m-%d').to_s

      def comments(issue)
        issue.journals.where.not(notes: [nil, '']).where(private_notes: false).includes(:user).order(:created_on)
      end

      # Backlog「課題の一括登録」: 親課題は同じ CSV 内の課題の件名で指定する
      def backlog_rows
        header = %w[件名 詳細 種別 担当者 開始日 期限日 予定時間 実働時間 カテゴリー 発生バージョン マイルストーン 優先度 親課題]
        [header] + issues.map do |i|
          [i.subject, i.description.to_s, i.tracker.name, i.assigned_to&.name.to_s, d(i.start_date), d(i.due_date),
           i.estimated_hours&.round(2).to_s, i.spent_hours.positive? ? i.spent_hours.round(2).to_s : '',
           i.category&.name.to_s, '', i.fixed_version&.name.to_s, i.priority.name, i.parent&.subject.to_s]
        end
      end

      # Jira CSV importer (External System Import). Dates: yyyy-MM-dd HH:mm.
      # Comment: "date;author;body". Estimates in seconds.
      def jira_rows
        max = issues.map { |i| comments(i).size }.max.to_i
        header = ['Work item ID', 'Summary', 'Description', 'Work type', 'Status', 'Priority', 'Assignee', 'Reporter',
                  'Created', 'Due date', 'Fix Version', 'Component', 'Parent', 'Original Estimate', 'Time Spent'] + ['Comment'] * max
        [header] + issues.map do |i|
          row = [i.id.to_s, i.subject, i.description.to_s, i.tracker.name, i.status.name, i.priority.name,
                 email(i.assigned_to), email(i.author), i.created_on.strftime('%Y-%m-%d %H:%M'), d(i.due_date),
                 i.fixed_version&.name.to_s, i.category&.name.to_s, i.parent_id.to_s,
                 i.estimated_hours ? (i.estimated_hours * 3600).round.to_s : '',
                 i.spent_hours.positive? ? (i.spent_hours * 3600).round.to_s : '']
          cs = comments(i).map { |j| "#{j.created_on.strftime('%Y-%m-%d %H:%M')};#{email(j.user)};#{j.notes}" }
          row + cs + [''] * (max - cs.size)
        end
      end

      # GitLab issue CSV import: title, description, due_date, milestone (other columns are ignored),
      # so the remaining fields are written at the end of the description.
      def gitlab_rows
        [%w[title description due_date milestone]] + issues.map do |i|
          meta = [
            ['Tracker', i.tracker.name], ['Status', i.status.name], ['Priority', i.priority.name],
            ['Assignee', i.assigned_to&.name], ['Category', i.category&.name], ['Parent', i.parent&.subject],
            ['Redmine', "##{i.id}"]
          ].select { |_, v| v.present? }.map { |k, v| "- #{k}: #{v}" }.join("\n")
          [i.subject, [i.description.to_s.strip.presence, meta].compact.join("\n\n---\n"), d(i.due_date),
           i.fixed_version&.name.to_s]
        end
      end

      # Asana CSV import: columns are mapped in Asana's import screen
      def asana_rows
        header = ['Name', 'Description', 'Assignee Email', 'Start Date', 'Due Date', 'Section/Column', 'Tags', 'Parent task']
        [header] + issues.map do |i|
          [i.subject, i.description.to_s, email(i.assigned_to), d(i.start_date), d(i.due_date), i.status.name,
           [i.tracker.name, i.category&.name].compact.join(','), i.parent&.subject.to_s]
        end
      end
    end
  end
end
