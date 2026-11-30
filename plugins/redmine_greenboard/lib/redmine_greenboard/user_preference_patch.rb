module RedmineGreenboard
  # ダークモード (issue #4): the account's colour scheme, kept in UserPreference#others
  # (no migration). 'auto' follows the OS; 'light' / 'dark' force one scheme.
  module UserPreferencePatch
    GB_THEMES = %w[auto light dark].freeze

    def self.prepended(base)
      base.safe_attributes 'gb_theme'
    end

    def gb_theme
      value = self[:gb_theme].to_s
      GB_THEMES.include?(value) ? value : 'auto'
    end

    def gb_theme=(value)
      value = value.to_s
      self[:gb_theme] = GB_THEMES.include?(value) ? value : 'auto'
    end
  end
end
