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
      #       'attachments' => [{ 'filename', 'file' (name under run/files), 'author' => person, 'created_on' }]
      #     }],
      #     'milestones' => [{ 'name', 'due_date', 'description', 'closed' }] }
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

          plain_date(v) || time(v)&.slice(0, 10)
        end

        def plain_date(v)
          DATE_FORMATS.each do |f|
            return Date.strptime(v, f).iso8601
          rescue ArgumentError
            next
          end
          nil
        end

        # ISO 8601 or nil. Strings without a zone are read in +zone+ (GitLab's CSV is UTC,
        # the other exports use the exporting user's zone, which we take to be the server's).
        def time(value, zone: nil)
          v = value.to_s.strip
          return nil if v.empty?
          return Time.iso8601(v).utc.iso8601 if v.match?(/\A\d{4}-\d{2}-\d{2}T/)

          tz = zone ? ActiveSupport::TimeZone[zone] : Time.zone
          TIME_FORMATS.each do |f|
            t = DateTime.strptime(v, f)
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
            'comments' => [], 'attachments' => [], 'labels' => [], 'closed' => false
          }.merge(attrs.compact.transform_keys(&:to_s))
        end

        # Splits "a, b ,c" into ["a", "b", "c"]
        def list(value, sep = ',')
          value.to_s.split(sep).map(&:strip).reject(&:empty?)
        end
      end
    end
  end
end
