# frozen_string_literal: true

module RedmineGreenboard
  # The board (redmine_issues_panel) is a project module of its own, and Redmine's default
  # "modules enabled for new projects" list does not include it, so a project created from the
  # form, the REST API or a copy got no ボード entry in its menu (refs #116). A new project that
  # tracks issues gets the board too; it can still be switched off in the project settings.
  module BoardModulePatch
    MODULE = 'issues_panel'

    def self.prepended(base)
      base.before_create :gb_enable_board_module
    end

    # redmine_issues_panel is installed (its project module is registered)
    def self.board_available?
      Redmine::AccessControl.available_project_modules.include?(MODULE.to_sym)
    end

    private

    def gb_enable_board_module
      return unless BoardModulePatch.board_available?
      return unless module_enabled?(:issue_tracking)

      enable_module!(MODULE) unless module_enabled?(MODULE)
    end
  end
end
