# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

# Text colour on a status / tracker colour picked in the settings (refs #22)
class GreenboardColorsTest < ActiveSupport::TestCase
  Colors = RedmineGreenboard::Colors

  def dark_contrast(hex)
    w = Colors.white_contrast(hex)
    wd = Colors.white_contrast(Colors::DARK_TEXT)
    wd / w # (L + 0.05) / (Ld + 0.05)
  end

  def test_crossover_is_where_both_texts_have_the_same_contrast
    assert_in_delta 3.78, Colors::MIN_WHITE_CONTRAST, 0.01
  end

  def test_orange_between_two_and_the_crossover_gets_dark_text
    # white 2.15:1, dark 6.66:1: white text before #22
    assert Colors.light?('#f0a030')
    assert_operator dark_contrast('#f0a030'), :>, Colors.white_contrast('#f0a030')
  end

  def test_picks_the_text_with_the_higher_contrast
    %w[#f0a030 #3fae8a #4488c5 #c85a7c #808080 #e0625b #6aa8e6 #197959 #1f2d2a #ffffff #000000].each do |hex|
      white = Colors.white_contrast(hex)
      expected = dark_contrast(hex) > white
      assert_equal expected, Colors.light?(hex), "#{hex}: white #{white.round(2)}, dark #{dark_contrast(hex).round(2)}"
    end
  end

  def test_either_side_of_the_crossover
    assert Colors.light?('#4488c5')     # white 3.77, dark 3.80
    assert_not Colors.light?('#808080') # white 3.95, dark 3.62
  end

  def test_low_contrast_band
    assert Colors.low_contrast?('#808080')      # best 3.95
    assert_not Colors.low_contrast?('#f0a030')  # dark 6.66
    assert_not Colors.low_contrast?('#197959')  # white 5.36
  end

  def test_theme_colours_keep_white_text
    (Colors::THEME_STATUS.values + Colors::THEME_TRACKER.values +
      [Colors::STATUS_FALLBACK, Colors::TRACKER_FALLBACK]).each do |hex|
      assert_not Colors.light?(hex), "#{hex} should keep white text"
    end
  end

  def test_css_switches_text_for_a_mid_light_pick
    Setting.plugin_redmine_greenboard = { 'status_colors' => { '1' => '#f0a030' } }
    css = Colors.css([1], [])
    assert_includes css, "--gb-st-fg: #{Colors::DARK_TEXT};"
  ensure
    Setting.plugin_redmine_greenboard = {}
  end
end
