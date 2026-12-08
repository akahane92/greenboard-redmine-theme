# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

# A new project that tracks issues gets the board (redmine_issues_panel) module, so its menu shows ボード (refs #116)
class GreenboardBoardModulePatchTest < ActiveSupport::TestCase
  fixtures :projects, :enabled_modules, :users

  def setup
    User.current = nil
  end

  def with_board_installed(&block)
    modules = Redmine::AccessControl.available_project_modules | [:issues_panel]
    Redmine::AccessControl.stubs(:available_project_modules).returns(modules)
    block.call
  ensure
    Redmine::AccessControl.unstub(:available_project_modules)
  end

  def create_project(identifier, modules)
    Project.create!(name: identifier, identifier: identifier, enabled_module_names: modules)
  end

  def test_a_new_project_that_tracks_issues_gets_the_board
    with_board_installed do
      project = create_project('gb-board-on', %w[issue_tracking wiki])
      assert_includes project.reload.enabled_module_names, 'issues_panel'
      assert_includes project.enabled_module_names, 'wiki'
    end
  end

  def test_a_new_project_with_the_default_modules_gets_the_board
    with_board_installed do
      with_settings default_projects_modules: %w[issue_tracking wiki] do
        project = Project.create!(name: 'gb-board-default', identifier: 'gb-board-default')
        assert_includes project.reload.enabled_module_names, 'issues_panel'
      end
    end
  end

  def test_a_new_project_without_issue_tracking_gets_no_board
    with_board_installed do
      project = create_project('gb-board-off', %w[wiki])
      assert_equal %w[wiki], project.reload.enabled_module_names
    end
  end

  def test_the_board_is_not_added_twice
    with_board_installed do
      project = create_project('gb-board-once', %w[issue_tracking issues_panel])
      assert_equal 1, project.reload.enabled_modules.where(name: 'issues_panel').count
    end
  end

  def test_nothing_is_added_without_redmine_issues_panel
    project = create_project('gb-board-none', %w[issue_tracking])
    assert_equal %w[issue_tracking], project.reload.enabled_module_names
  end

  # the board stays switchable: saving an existing project does not turn it back on
  def test_an_existing_project_keeps_the_board_off
    with_board_installed do
      project = create_project('gb-board-later', %w[issue_tracking])
      project.enabled_module_names = %w[issue_tracking]
      project.save!
      assert_equal %w[issue_tracking], project.reload.enabled_module_names
    end
  end
end
