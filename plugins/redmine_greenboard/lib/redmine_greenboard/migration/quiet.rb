# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    # While an import runs in this thread, Redmine sends no notification and does not write
    # "subtask added" entries into the parent's history: the imported history is the source's,
    # not the import's. Other threads (normal requests) are unaffected.
    module Quiet
      KEY = :greenboard_migration_quiet

      def self.run
        before = Thread.current[KEY]
        Thread.current[KEY] = true
        yield
      ensure
        Thread.current[KEY] = before
      end

      def self.active? = Thread.current[KEY] == true

      module IssuePatch
        private

        def send_notification
          super unless Quiet.active?
        end

        def create_parent_issue_journal
          super unless Quiet.active?
        end
      end

      module JournalPatch
        private

        def send_notification
          super unless Quiet.active?
        end
      end

      module WikiContentPatch
        private

        def send_notification_create
          super unless Quiet.active?
        end

        def send_notification_update
          super unless Quiet.active?
        end
      end
    end
  end
end
