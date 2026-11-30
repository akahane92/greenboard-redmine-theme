# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

# The <head> payload (gb-data JSON, status colours, dark-mode switch) only goes out with the Greenboard theme (refs #33)
class GreenboardHooksTest < ActiveSupport::TestCase
  fixtures :users, :user_preferences, :issue_statuses, :trackers, :projects

  def setup
    @hooks = RedmineGreenboard::Hooks.instance
    User.current = User.find(2)
  end

  def teardown
    User.current = nil
  end

  def test_outputs_the_payload_with_the_greenboard_theme
    with_settings ui_theme: 'greenboard' do
      html = @hooks.view_layouts_base_html_head({})
      assert_includes html, 'id="gb-data"'
      assert_includes html, 'gb-theme'
    end
  end

  def test_outputs_nothing_with_another_theme
    with_settings ui_theme: 'alternate' do
      assert_equal '', @hooks.view_layouts_base_html_head({})
    end
  end

  # the page's own theme wins over the setting (a per-user / per-project theme plugin overrides current_theme)
  def test_follows_the_theme_the_page_is_rendered_with
    greenboard = Struct.new(:current_theme).new(Struct.new(:id).new('greenboard'))
    with_settings ui_theme: 'alternate' do
      assert RedmineGreenboard::Hooks.theme_active?(greenboard)
      assert_not RedmineGreenboard::Hooks.theme_active?(Struct.new(:current_theme).new(nil))
    end
  end

  def test_outputs_nothing_with_the_default_theme
    with_settings ui_theme: '' do
      assert_equal '', @hooks.view_layouts_base_html_head({})
    end
  end
end
