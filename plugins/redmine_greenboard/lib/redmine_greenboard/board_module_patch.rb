# frozen_string_literal: true

module RedmineGreenboard
  # The board (redmine_issues_panel) is a project module of its own, and Redmine's default
  # "modules enabled for new projects" list does not include it, so new projects got no ボード
  # entry in their menu (refs #116). A new project that starts from the default modules and tracks
  # issues starts with the board too: the new project form shows it checked, and a list of modules
  # given explicitly (an unchecked box, the REST API, a copy) is kept as given.
  module BoardModulePatch
    MODULE = 'issues_panel'

    # redmine_issues_panel is installed (its project module is registered)
    def self.board_available?
      Redmine::AccessControl.available_project_modules.include?(MODULE.to_sym)
    end

    def initialize(attributes = nil, *args)
      super
      return if (attributes || {}).stringify_keys.key?('enabled_module_names')
      return unless BoardModulePatch.board_available? && module_enabled?(:issue_tracking)

      enable_module!(MODULE)
    end
  end
end
