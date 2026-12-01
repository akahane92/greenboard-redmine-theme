# frozen_string_literal: true

module RedmineGreenboard
  # Sends the keys of the issues a page links to along with the page (refs #75), so the theme can
  # show "DEMO-5" without asking the server again: a <script type="application/json"
  # class="gb-issue-keys"> before </body> (or at the end of an HTML fragment), or a
  # GB.addIssueKeys(...) call at the end of a JavaScript response. Only with the Greenboard theme.
  module IssueKeysInjector
    LINK_RE = %r{/issues/(\d+)\b}
    MAX_IDS = 2000

    def self.prepended(base)
      base.after_action :gb_inject_issue_keys
    end

    private

    def gb_inject_issue_keys
      return unless response.status == 200

      kind = gb_issue_keys_kind
      return unless kind
      # send_file / send_data (attachment and repository downloads) are files, not pages: never read
      # them into memory or change them
      return if response.headers['Content-Disposition'].present?
      return unless Hooks.theme_active?(helpers)

      body = response.body
      return unless body.is_a?(String)

      ids = body.scan(LINK_RE).flatten.uniq.first(MAX_IDS)
      return if ids.empty?

      keys = IssueKeys.visible_keys_for(ids)
      return if keys.empty?

      response.body = gb_with_issue_keys(body, kind, ERB::Util.json_escape(keys.to_json))
    rescue StandardError => e
      Rails.logger.warn("[greenboard] issue keys: #{e.message}")
    end

    def gb_issue_keys_kind
      case response.media_type
      when 'text/html' then :html
      when 'text/javascript', 'application/javascript' then :js
      end
    end

    def gb_with_issue_keys(body, kind, json)
      if kind == :js
        "#{body}\n;window.GB&&GB.addIssueKeys&&GB.addIssueKeys(#{json});"
      else
        tag = %(<script type="application/json" class="gb-issue-keys">#{json}</script>)
        at = body.rindex('</body>')
        at ? body.dup.insert(at, tag) : body + tag
      end
    end
  end
end
