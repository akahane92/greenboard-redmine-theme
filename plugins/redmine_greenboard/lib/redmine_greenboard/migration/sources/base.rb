# frozen_string_literal: true

require 'date'
require 'time'

module RedmineGreenboard
  module Migration
    module Sources
      # Every source turns its data into one normalized shape, so the importer knows
      # nothing about Backlog / Jira / GitLab / Asana:
      #
      #   { 'source' => 'backlog', 'project' => 'name',
      #     'issues' => [{
      #       'key' => 'SHOP-5', 'subject', 'description' (Markdown), 'type', 'status',
      #       'closed' => bool, 'priority', 'assignee' => person, 'author' => person,
      #       'start_date' / 'due_date' => 'YYYY-MM-DD', 'estimated_hours' => Float,
      #       'milestone', 'category', 'labels' => [], 'parent_key',
      #       'created_on' / 'updated_on' / 'closed_on' => ISO 8601,
      #       'url', 'comments' => [{ 'author' => person, 'created_on', 'body' }],
      #       'attachments' => [{ 'filename', 'file' (name under run/files), 'author' => person, 'created_on' }],
      #       'time_entries' => [{ 'user' => person, 'spent_on' => 'YYYY-MM-DD', 'hours' => Float, 'comment',
      #                            'created_on' }],
      #       'relations' => [{ 'type' => one of RELATION_TYPES, 'key' => other issue's key,
      #                         'subject' => its subject when the key is unknown (CSV) }]
      #     }],
      #     'milestones' => [{ 'name', 'due_date', 'description', 'closed' }],
      #     'wiki_pages' => [{ 'title', 'parent_title', 'text' (Markdown), 'author' => person,
      #                       'created_on', 'updated_on', 'attachments' => [...] }],
      #     'files' => [{ 'filename', 'file', 'dir', 'author' => person, 'created_on' }] }
      #
      #   person = { 'name', 'email', 'login' } (any may be nil)
      module Base
        module_function

        def person(name: nil, email: nil, login: nil)
          name = name.to_s.strip.presence
          email = email.to_s.strip.downcase.presence
          login = login.to_s.strip.presence
          return nil unless name || email || login

          { 'name' => name, 'email' => email, 'login' => login }
        end

        DATE_FORMATS = [
          '%Y-%m-%d', '%Y/%m/%d', '%d/%b/%y', '%d/%b/%Y', '%m/%d/%Y', '%d.%m.%Y', '%Y%m%d'
        ].freeze

        TIME_FORMATS = [
          '%d/%b/%y %l:%M %p', '%d/%b/%Y %l:%M %p', '%d/%b/%y %H:%M', '%Y/%m/%d %H:%M:%S', '%Y/%m/%d %H:%M',
          '%Y-%m-%d %H:%M:%S', '%Y-%m-%d %H:%M', '%m/%d/%Y %H:%M:%S', '%m/%d/%Y %l:%M %p'
        ].freeze

        # 'YYYY-MM-DD' or nil
        def date(value)
          v = value.to_s.strip
          return nil if v.empty?
          return v[0, 10] if v.match?(/\A\d{4}-\d{2}-\d{2}/)

          plain_date(v) || local_time_date(v)
        end

        # The calendar day of a date-time string as written ("01/Nov/26 8:00 AM" -> 2026-11-01),
        # not converted to UTC first, which would move early-morning or late-evening times a day
        def local_time_date(v)
          TIME_FORMATS.each do |f|
            return strptime(DateTime, v, f).to_date.iso8601
          rescue ArgumentError
            next
          end
          nil
        end

        def plain_date(v)
          DATE_FORMATS.each do |f|
            return strptime(Date, v, f).iso8601
          rescue ArgumentError
            next
          end
          nil
        end

        # strptime that refuses text left over and short %Y years: Date.strptime('11/03/2026',
        # '%Y/%m/%d') would otherwise read year 11, day 20 and ignore the trailing "26"
        def strptime(klass, v, format)
          parsed = Date._strptime(v, format)
          raise ArgumentError, 'invalid date' if parsed.nil? || parsed.key?(:leftover)
          raise ArgumentError, 'invalid year' if format.include?('%Y') && parsed[:year].to_i < 1000

          klass.strptime(v, format)
        end

        # ISO 8601 or nil. Strings without a zone are read in +zone+ (GitLab's CSV is UTC,
        # the other exports use the exporting user's zone, which we take to be the server's).
        def time(value, zone: nil)
          v = value.to_s.strip
          return nil if v.empty?
          return Time.iso8601(v).utc.iso8601 if v.match?(/\A\d{4}-\d{2}-\d{2}T/)

          tz = zone ? ActiveSupport::TimeZone[zone] : Time.zone
          TIME_FORMATS.each do |f|
            t = strptime(DateTime, v, f)
            return tz.local(t.year, t.month, t.day, t.hour, t.min, t.sec).utc.iso8601
          rescue ArgumentError
            next
          end
          d = plain_date(v)
          d && tz.local(*d.split('-').map(&:to_i)).utc.iso8601
        rescue ArgumentError
          nil
        end

        def hours(value)
          v = value.to_s.strip.tr('０-９．', '0-9.')
          return nil if v.empty?

          f = Float(v, exception: false)
          f&.positive? ? f : nil
        end

        def seconds_to_hours(value)
          s = value.to_s.strip
          return nil if s.empty?

          f = Float(s, exception: false)
          f&.positive? ? (f / 3600.0).round(2) : nil
        end

        def issue(attrs)
          {
            'comments' => [], 'attachments' => [], 'labels' => [], 'closed' => false,
            'time_entries' => [], 'relations' => []
          }.merge(attrs.compact.transform_keys(&:to_s))
        end

        # Redmine's own relation names, read from the issue that carries the relation
        RELATION_TYPES = %w[relates blocks blocked duplicates duplicated copied_to copied_from].freeze

        def relation(type, key: nil, subject: nil)
          type = 'relates' unless RELATION_TYPES.include?(type)
          key = key.to_s.strip.presence
          subject = subject.to_s.strip.presence
          return nil unless key || subject

          { 'type' => type, 'key' => key, 'subject' => subject }.compact
        end

        def time_entry(user:, spent_on:, hours:, comment: nil, created_on: nil)
          hours = hours.to_f.round(2)
          spent_on = local_date(spent_on)
          return nil unless hours.positive? && spent_on

          { 'user' => user, 'spent_on' => spent_on, 'hours' => hours,
            'comment' => comment.to_s.strip.presence&.slice(0, 1000), 'created_on' => created_on }.compact
        end

        # The day work was done: a UTC timestamp ("…Z") is read in the importing admin's zone
        # (09:00 JST is still the same day); one with its own offset keeps its local date.
        def local_date(value)
          v = value.to_s.strip
          # Jira writes UTC as "+0000" rather than "Z"
          return Time.iso8601(v).in_time_zone(Time.zone).to_date.iso8601 if v.match?(/\A\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]00:?00)\z/)

          date(v)
        rescue ArgumentError
          date(v)
        end

        # "A/B/C" (Backlog, GitLab) -> ["C", "A/B"]
        def wiki_page(path:, text:, title: nil, author: nil, created_on: nil, updated_on: nil, attachments: [])
          parts = path.to_s.split('/').map(&:strip).reject(&:empty?)
          return nil if parts.empty?

          { 'title' => title.presence || parts.last, 'parent_title' => parts[0..-2].join('/').presence, 'path' => parts.join('/'),
            'text' => text.to_s, 'author' => author, 'created_on' => created_on, 'updated_on' => updated_on,
            'attachments' => attachments }.compact
        end

        # Splits "a, b ,c" into ["a", "b", "c"]
        def list(value, sep = ',')
          value.to_s.split(sep).map(&:strip).reject(&:empty?)
        end
      end
    end
  end
end
