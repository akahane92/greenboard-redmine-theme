# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

# ダークモード (refs #4): the 配色 choice on My account
class GreenboardUserPreferencePatchTest < ActiveSupport::TestCase
  fixtures :users, :user_preferences

  def setup
    @pref = User.find(2).pref
  end

  def test_defaults_to_auto
    assert_equal 'auto', @pref.gb_theme
  end

  def test_saved_from_the_account_form
    @pref.safe_attributes = { 'gb_theme' => 'dark' }
    @pref.save!
    assert_equal 'dark', User.find(2).pref.gb_theme
  end

  def test_unknown_values_fall_back_to_auto
    @pref.gb_theme = 'sepia'
    assert_equal 'auto', @pref.gb_theme
  end
end
