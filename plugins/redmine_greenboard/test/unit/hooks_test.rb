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

  # gb-data's text block, key for key and in order (refs #56): theme JS reads these names, so the table must not
  # drop, rename or reorder an entry. Checked in Japanese and English so a wrong locale key cannot hide.
  EXPECTED_TEXT_KEYS = {
    other: :gb_act_other, today: :label_today, yesterday: :label_yesterday,
    total: :gb_total_time, show_all: :gb_show_all, show_less: :gb_show_less,
    see_all: :gb_see_all, see_all_count: :gb_see_all_count, add_block: :gb_add_block,
    anonymous: :label_user_anonymous, days_left: :gb_days_left, hours_total: :gb_hours_total,
    log_time_title: :gb_log_time_title, edit_time_title: :gb_edit_time_title,
    issue_search_placeholder: :gb_issue_search_placeholder, hours_unit: :gb_hours_unit,
    roadmap_filtered: :gb_roadmap_filtered, roadmap_all_trackers: :gb_roadmap_all_trackers,
    roadmap_tracker_heading: :gb_roadmap_tracker_heading, activity_period: :gb_activity_period,
    show_more: :gb_show_more, heading_anchor: :gb_heading_anchor, actions: :button_actions,
    edit_document: :gb_edit_document, empty_body: :gb_empty_body, cal_more: :gb_cal_more,
    cancel: :button_cancel, report_add: :gb_report_add, all_users: :gb_all_users,
    year_option: :gb_year_option, period_from: :gb_period_from,
    version_label: :field_version, milestone_label: :label_version
  }.freeze

  def test_text_payload_keeps_every_key_in_order
    %w[ja en].each do |locale|
      ::I18n.with_locale(locale) do
        expected = EXPECTED_TEXT_KEYS.to_h { |name, key| [name.to_s, ::I18n.t(key, raise: true)] }
        text = gb_data['text']
        assert_equal expected.keys, text.keys, "text keys (#{locale})"
        assert_equal expected, text, "text values (#{locale})"
      end
    end
  end

  private

  def gb_data
    with_settings ui_theme: 'greenboard' do
      html = @hooks.view_layouts_base_html_head({})
      json = html[%r{<script type="application/json" id="gb-data">(.*?)</script>}m, 1]
      assert json, 'gb-data script missing (gb_data_script rescued an error? see the log)'
      JSON.parse(json)
    end
  end
end
