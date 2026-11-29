# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    # Backlog's own wiki notation ("Backlog 記法", used by projects whose text formatting rule
    # is "backlog" rather than "markdown") -> Markdown. Covers the common syntax; anything
    # else is left as it is, so no text is lost.
    module BacklogNotation
      module_function

      def to_markdown(text)
        out = [] # [kind, markdown]
        block = nil # [:code, lines] / [:quote, lines]
        table = []
        close_block = lambda do
          out << [block[0], block[0] == :code ? "```\n#{block[1].join("\n")}\n```" : block[1].map { |l| "> #{inline(l)}" }.join("\n")]
          block = nil
        end

        text.to_s.gsub("\r\n", "\n").split("\n", -1).each do |line|
          if block
            closing = "{/#{block[0]}}"
            if line.rstrip.end_with?(closing)
              rest = line.rstrip.delete_suffix(closing)
              block[1] << rest unless rest.strip.empty?
              close_block.()
            else
              block[1] << line
            end
            next
          end
          if line.strip.start_with?('{code}', '{quote}')
            flush_table(table, out)
            tag = line.strip.start_with?('{code}') ? :code : :quote
            rest = line.strip.delete_prefix("{#{tag}}")
            block = [tag, []]
            if rest.end_with?("{/#{tag}}")
              block[1] << rest.delete_suffix("{/#{tag}}")
              close_block.()
            elsif !rest.empty?
              block[1] << rest
            end
            next
          end
          if line.start_with?('|')
            table << line
            next
          end
          flush_table(table, out)
          out << line_to_markdown(line)
        end
        flush_table(table, out)
        close_block.() if block
        join(out)
      end

      # Markdown lets a plain line continue the quote or list above it ("lazy continuation"),
      # and a table cannot interrupt a paragraph: keep blocks apart with an empty line.
      def join(items)
        lines = []
        prev = nil
        items.each do |kind, md|
          gap = (%i[list quote table].include?(prev) && %i[text hr table].include?(kind) && prev != kind) ||
                (prev == :text && %i[table hr].include?(kind)) ||
                (prev == :quote && kind == :list)
          lines << '' if gap && !md.empty? && lines.last != ''
          lines << md
          prev = md.empty? ? :blank : kind
        end
        lines.join("\n")
      end

      def line_to_markdown(line)
        case line
        when /\A(\*{1,6})\s*(.*)\z/ then [:heading, "#{'#' * Regexp.last_match(1).size} #{inline(Regexp.last_match(2))}"]
        when /\A-{3,}\s*\z/ then [:hr, '---']
        when /\A(-+)\s+(.*)\z/ then [:list, "#{'  ' * (Regexp.last_match(1).size - 1)}- #{inline(Regexp.last_match(2))}"]
        when /\A(\++)\s+(.*)\z/ then [:list, "#{'   ' * (Regexp.last_match(1).size - 1)}1. #{inline(Regexp.last_match(2))}"]
        when /\A>\s?(.*)\z/ then [:quote, "> #{inline(Regexp.last_match(1))}"]
        else [:text, inline(line)]
        end
      end

      def flush_table(rows, out)
        return if rows.empty?

        lines = rows.map do |r|
          header = r.rstrip.end_with?('|h')
          cells = r.rstrip.sub(/\|h\z/, '|').delete_prefix('|').delete_suffix('|').split('|', -1)
          [header, "| #{cells.map { |c| inline(c.strip) }.join(' | ')} |", cells.size]
        end
        rows.clear
        cols = lines.map(&:last).max
        body = lines.map { |l| l[1] }
        # Markdown tables need a header row; a Backlog table without one gets an empty header
        head = lines.first[0] ? [body.shift] : ["|#{' |' * cols}"]
        out << [:table, (head + ["|#{' --- |' * cols}"] + body).join("\n")]
      end

      def inline(s)
        s = s.gsub('&br;', '<br>')
        s = s.gsub(/'''(.+?)'''/, '*\1*')
        s = s.gsub(/''(.+?)''/, '**\1**')
        s = s.gsub(/%%(.+?)%%/, '~~\1~~')
        s = s.gsub(/\[\[([^\]>:]+?)[>:]((?:https?|ftp|mailto):[^\]]+)\]\]/, '[\1](\2)')
        s = s.gsub(/#(?:image|thumbnail)\(([^)]+)\)/) { "![#{Regexp.last_match(1)}](#{Regexp.last_match(1).gsub(' ', '%20')})" }
        s = s.gsub(/#attach\(([^:)]+)(?::[^)]*)?\)/, 'attachment:"\1"')
        s.gsub(/&color\([^)]*\)\s*\{\s*(.*?)\s*\}/, '\1')
      end
    end
  end
end
