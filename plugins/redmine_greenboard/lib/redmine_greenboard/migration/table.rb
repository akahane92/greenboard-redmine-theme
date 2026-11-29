# frozen_string_literal: true

require 'csv'

module RedmineGreenboard
  module Migration
    # A CSV file read as a header row plus data rows. Header names repeat in some exports
    # (Jira writes one "Comment" / "Labels" column per value), so cells are looked up by a
    # list of accepted header names and may return every matching column.
    class Table
      class Error < StandardError; end

      attr_reader :headers, :rows

      def self.read(io_or_string)
        raw = io_or_string.respond_to?(:read) ? io_or_string.read : io_or_string.to_s
        text = decode(raw.b)
        sep = guess_separator(text)
        all = CSV.parse(text, col_sep: sep, liberal_parsing: true)
        all.shift while all.first && all.first.compact.all? { |c| c.strip.empty? }
        raise Error, 'empty' if all.empty?

        new(all.shift, all.reject { |r| r.compact.all? { |c| c.strip.empty? } })
      rescue CSV::MalformedCSVError => e
        raise Error, e.message
      end

      # UTF-8 (with or without BOM) first; Japanese tools still write Shift_JIS (CP932)
      def self.decode(bytes)
        bytes = bytes.byteslice(3..) if bytes.start_with?("\xEF\xBB\xBF".b)
        if bytes.start_with?("\xFF\xFE".b) || bytes.start_with?("\xFE\xFF".b)
          enc = bytes.start_with?("\xFF\xFE".b) ? 'UTF-16LE' : 'UTF-16BE'
          return bytes.byteslice(2..).force_encoding(enc).encode('UTF-8', invalid: :replace, undef: :replace)
        end
        utf8 = bytes.dup.force_encoding('UTF-8')
        return utf8 if utf8.valid_encoding?

        bytes.dup.force_encoding('CP932').encode('UTF-8', invalid: :replace, undef: :replace)
      end

      def self.guess_separator(text)
        head = text.each_line.first.to_s
        [",", "\t", ";"].max_by { |s| head.count(s) }
      end

      def self.normalize(name)
        name.to_s.unicode_normalize(:nfkc).downcase.gsub(/[\s_\-()（）]/, '')
      end

      def initialize(headers, rows)
        @headers = headers.map { |h| h.to_s.strip }
        @rows = rows
        @index = Hash.new { |h, k| h[k] = [] }
        @headers.each_with_index { |h, i| @index[self.class.normalize(h)] << i }
      end

      def columns(*names)
        names.flatten.flat_map { |n| @index.fetch(self.class.normalize(n), []) }.uniq
      end

      def has?(*names) = columns(*names).any?

      # indexes of the columns whose normalized header matches +pattern+
      def columns_matching(pattern)
        @headers.each_index.select { |i| self.class.normalize(@headers[i]).match?(pattern) }
      end

      # first non-blank value among the columns of the given names
      def value(row, *names)
        columns(*names).each do |i|
          v = row[i].to_s.strip
          return v unless v.empty?
        end
        nil
      end

      # every non-blank value among the columns of the given names (repeated headers)
      def values(row, *names)
        columns(*names).filter_map { |i| v = row[i].to_s; v unless v.strip.empty? }
      end

      def raw(row, *names)
        columns(*names).each do |i|
          return row[i].to_s unless row[i].to_s.strip.empty?
        end
        nil
      end
    end
  end
end
