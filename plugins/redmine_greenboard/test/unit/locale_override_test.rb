# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

# locales_override/*.yml is loaded after every plugin (LocaleOverride), so its wording wins.
class GreenboardLocaleOverrideTest < ActiveSupport::TestCase
  def test_versions_are_called_milestones_in_both_languages
    assert_equal 'マイルストーン', I18n.t(:field_fixed_version, locale: :ja)
    assert_equal 'Milestone', I18n.t(:field_fixed_version, locale: :en)
    assert_equal 'Milestones', I18n.t(:label_version_plural, locale: :en)
    assert_equal 'No issues for this milestone', I18n.t(:label_roadmap_no_issues, locale: :en)
  end

  def test_english_overrides_cover_the_same_keys_as_japanese
    dir = File.expand_path('../../config/locales_override', File.dirname(__FILE__))
    ja = YAML.load_file(File.join(dir, 'ja.yml'))['ja']
    en = YAML.load_file(File.join(dir, 'en.yml'))['en']
    milestone_keys = ja.select { |_k, v| v.is_a?(String) && v.include?('マイルストーン') }.keys
    assert_equal milestone_keys.sort, en.keys.sort
    assert_equal en, YAML.load_file(File.join(dir, 'en-GB.yml'))['en-GB']
  end
end
