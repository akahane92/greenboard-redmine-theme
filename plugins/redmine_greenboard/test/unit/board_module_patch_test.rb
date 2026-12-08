# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

# A new project that starts from the default modules and tracks issues gets the board
# (redmine_issues_panel) too, so its menu shows ボード; modules given explicitly are kept (refs #116)
class GreenboardBoardModulePatchTest < ActiveSupport::TestCase
  fixtures :projects, :enabled_modules, :users

  def setup
    User.current = nil
  end

  def teardown
    User.current = nil
  end

  def with_board_installed(&block)
    with_project_modules(Redmine::AccessControl.available_project_modules | [:issues_panel], &block)
  end

  # the same without the board, even where redmine_issues_panel is installed next to Greenboard
  def without_board_installed(&block)
    with_project_modules(Redmine::AccessControl.available_project_modules - [:issues_panel], &block)
  end

  def with_project_modules(modules, &block)
    Redmine::AccessControl.stubs(:available_project_modules).returns(modules)
    block.call
  ensure
    Redmine::AccessControl.unstub(:available_project_modules)
  end

  def test_the_default_modules_include_the_board
    with_board_installed do
      with_settings default_projects_modules: %w[issue_tracking wiki] do
        project = Project.create!(name: 'gb-board-default', identifier: 'gb-board-default')
        assert_equal %w[issue_tracking issues_panel wiki], project.reload.enabled_module_names.sort
      end
    end
  end

  # the new project form: Project.new shows the board checked, the submitted checkboxes win
  def test_the_new_project_form_starts_with_the_board_checked_and_keeps_an_unchecked_box
    with_board_installed do
      with_settings default_projects_modules: %w[issue_tracking wiki] do
        assert_includes Project.new.enabled_module_names, 'issues_panel'

        User.current = User.find(1) # an admin may create top-level projects
        project = Project.new
        project.safe_attributes = { 'name' => 'gb-board-unchecked', 'identifier' => 'gb-board-unchecked',
                                    'enabled_module_names' => %w[issue_tracking wiki] }
        project.save!
        assert_equal %w[issue_tracking wiki], project.reload.enabled_module_names.sort
      end
    end
  end

  # the REST API and copies pass the modules explicitly
  def test_modules_given_explicitly_are_kept
    with_board_installed do
      project = Project.create!(name: 'gb-board-explicit', identifier: 'gb-board-explicit',
                                enabled_module_names: %w[issue_tracking])
      assert_equal %w[issue_tracking], project.reload.enabled_module_names
    end
  end

  def test_no_board_without_issue_tracking
    with_board_installed do
      with_settings default_projects_modules: %w[wiki] do
        assert_equal %w[wiki], Project.new.enabled_module_names
      end
    end
  end

  def test_nothing_is_added_without_redmine_issues_panel
    without_board_installed do
      with_settings default_projects_modules: %w[issue_tracking] do
        assert_equal %w[issue_tracking], Project.new.enabled_module_names
      end
    end
  end

  # the board stays switchable: saving an existing project does not turn it back on
  def test_an_existing_project_keeps_the_board_off
    with_board_installed do
      with_settings default_projects_modules: %w[issue_tracking] do
        project = Project.create!(name: 'gb-board-later', identifier: 'gb-board-later')
        project = Project.find(project.id)
        project.enabled_module_names = %w[issue_tracking]
        project.save!
        assert_equal %w[issue_tracking], Project.find(project.id).enabled_module_names
      end
    end
  end
end
