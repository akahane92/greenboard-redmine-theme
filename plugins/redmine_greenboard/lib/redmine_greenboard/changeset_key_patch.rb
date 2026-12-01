# frozen_string_literal: true

module RedmineGreenboard
  # Lets commit messages name issues by the key Greenboard shows ("refs DEMO-21",
  # "fixes MY-PROJECT-21 @1h") as well as Redmine's "#21". A plain "#21" also links to
  # GitHub's issue / pull request #21 (and "fixes #21" closes it there), so the key form
  # keeps the two apart.
  #
  # A key counts only when its prefix is a project identifier and that project owns the
  # issue, so text such as "UTF-8" or "ISO-8601" is left alone. Redmine's own scanner then
  # does the rest (keywords, time logging, status changes) on the rewritten copy; the stored
  # message is not changed.
  module ChangesetKeyPatch
    KEY_RE = /(?<![\w#\/.-])([A-Za-z][A-Za-z0-9_-]*?)-(\d+)\b/

    def scan_comment_for_issue_ids
      original = comments
      rewritten = RedmineGreenboard::ChangesetKeyPatch.rewrite(original)
      return super if rewritten == original

      begin
        self.comments = rewritten
        super
      ensure
        self.comments = original
        clear_attribute_change(:comments)
      end
    end

    def self.rewrite(text)
      return text if text.blank? || text !~ KEY_RE

      text.gsub(KEY_RE) do
        match = Regexp.last_match
        issue_id = issue_for(match[1], match[2].to_i)
        issue_id ? "##{issue_id}" : match[0]
      end
    end

    # KEY_RE takes everything up to the last "-<digits>" as the identifier, so a hyphenated
    # one works too: "MY-PROJECT-21" -> project "my-project", its issue number 21.
    # The number is the issue's number in that project (refs #75), not Redmine's id.
    def self.issue_for(ident, number)
      RedmineGreenboard::IssueKeys.issue_id_in(ident, number)
    end
  end
end
