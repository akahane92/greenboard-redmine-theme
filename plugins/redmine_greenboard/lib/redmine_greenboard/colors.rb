module RedmineGreenboard
  # Status / tracker colours chosen in Administration → Plugins → Greenboard → Configure.
  #
  # The theme colours everything through two variables: --gb-st-x (status) and --gb-tr-x (tracker), with the text
  # on them in --gb-st-fg / --gb-tr-fg, and maps an id to them in ONE place
  # (src/css/10-global.css: ".gb-status-1, .gb-col-st-1, … { --gb-st-x: var(--gb-st-1) }").
  # The theme only knows ids 1–6 / 1–3 (Redmine's Japanese default data), so this module
  #   * repeats that id map for every other status / tracker,
  #   * sets --gb-st-<id> / --gb-tr-<id> for every colour that differs from the theme's own and for every id the
  #     theme does not map (the report chart and other scripts read these tokens), and
  #   * switches the text to dark on colours where dark text has the higher contrast (refs #22).
  # Without the plugin the theme keeps its id-based defaults (unknown ids: --gb-st-6 / --gb-tr-default).
  module Colors
    # keep in sync with src/css/00-tokens.css
    THEME_STATUS = { 1 => '#bc544e', 2 => '#3579b5', 3 => '#258275', 4 => '#b45309', 5 => '#6f7b00', 6 => '#757575' }.freeze
    THEME_TRACKER = { 1 => '#c74b46', 2 => '#5e8000', 3 => '#a86500' }.freeze
    STATUS_FALLBACK = '#757575'  # --gb-st-6
    TRACKER_FALLBACK = '#55789d' # --gb-tr-default

    # keep in sync with the id map in src/css/10-global.css
    STATUS_SELECTORS = '.gb-status-%<id>d, .gb-col-st-%<id>d, .gb-st-bg-%<id>d, p[data-status="%<id>d"], .cal .issue.status-%<id>d'
    TRACKER_SELECTORS = '.gb-tracker-%<id>d, :is(p, h2, .gb-bulk-tracker)[data-tracker="%<id>d"]'

    DARK_TEXT = '#1f2d2a'
    # Text on a colour turns dark when dark text has the higher contrast (refs #22). Contrast with white is
    # 1.05 / (L + 0.05) and with DARK_TEXT (L + 0.05) / (Ld + 0.05); they are equal where contrast with white is
    # sqrt(1.05 / (Ld + 0.05)), about 3.78:1. Below that, dark text wins. The theme's own colours are >= 4.6:1, so
    # they keep white text.
    MIN_WHITE_CONTRAST = begin
      ld = DARK_TEXT.delete('#').scan(/../).map do |c|
        v = c.to_i(16) / 255.0
        v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055)**2.4
      end
      Math.sqrt(1.05 / ((0.2126 * ld[0]) + (0.7152 * ld[1]) + (0.0722 * ld[2]) + 0.05))
    end

    HEX = /\A#\h{6}\z/

    module_function

    def settings
      Setting.plugin_redmine_greenboard || {}
    rescue StandardError
      {}
    end

    # '#ABC123' -> '#abc123'; anything else -> nil (the value ends up inside a <style>, so nothing but a hex colour)
    def normalize(value)
      v = value.to_s.strip.downcase
      v = "##{v}" if v.match?(/\A\h{6}\z/)
      v.match?(HEX) ? v : nil
    end

    def theme_status(id) = THEME_STATUS[id] || STATUS_FALLBACK
    def theme_tracker(id) = THEME_TRACKER[id] || TRACKER_FALLBACK

    # { id => '#hex' } for the colours saved in the settings (valid ones only)
    def saved(kind)
      raw = settings[kind.to_s]
      return {} unless raw.respond_to?(:each_pair)

      raw.each_pair.with_object({}) do |(id, hex), h|
        i = id.to_s.to_i
        c = normalize(hex)
        h[i] = c if i.positive? && c
      end
    end

    def status_color(id) = saved(:status_colors)[id] || theme_status(id)
    def tracker_color(id) = saved(:tracker_colors)[id] || theme_tracker(id)

    # contrast ratio of '#rrggbb' against white (WCAG 2 relative luminance)
    def white_contrast(hex)
      l = hex.delete('#').scan(/../).map do |c|
        v = c.to_i(16) / 255.0
        v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055)**2.4
      end
      lum = (0.2126 * l[0]) + (0.7152 * l[1]) + (0.0722 * l[2])
      1.05 / (lum + 0.05)
    end

    def light?(hex) = white_contrast(hex) < MIN_WHITE_CONTRAST

    # contrast of the text the badge gets (white or DARK_TEXT, whichever is higher)
    def text_contrast(hex)
      w = white_contrast(hex)
      [w, white_contrast(DARK_TEXT) / w].max
    end

    # Colours whose contrast with white is between about 3.18 and 4.5 stay below 4.5:1 with either text. The
    # settings page warns about them; the colour is the administrator's choice, so it is not changed.
    def low_contrast?(hex) = text_contrast(hex) < 4.5

    def css(status_ids = IssueStatus.pluck(:id), tracker_ids = Tracker.pluck(:id))
      vars = []
      rules = []
      # an id the theme does not map always gets its own token (the report chart reads --gb-st-<id>), set to the
      # theme's grey / blue unless a colour was picked: the literal colour, not var(--gb-st-6), so it never follows a
      # colour picked for 却下 and matches what the settings page shows
      [[status_ids, 'st', THEME_STATUS, saved(:status_colors), STATUS_SELECTORS, STATUS_FALLBACK],
       [tracker_ids, 'tr', THEME_TRACKER, saved(:tracker_colors), TRACKER_SELECTORS, TRACKER_FALLBACK]
      ].each do |ids, key, theme, picked, selectors, fallback|
        ids.map(&:to_i).sort.each do |id|
          mapped = theme.key?(id)
          c = picked[id]
          c = nil if c == (theme[id] || fallback)
          vars << "--gb-#{key}-#{id}: #{c || fallback};" if c || !mapped
          decl = []
          decl << "--gb-#{key}-x: var(--gb-#{key}-#{id});" unless mapped
          decl << "--gb-#{key}-fg: #{DARK_TEXT};" if c && light?(c)
          rules << "#{format(selectors, id: id)} { #{decl.join(' ')} }" if decl.any?
        end
      end
      return '' if vars.empty? && rules.empty?

      out = +''
      # :root[data-theme] and :root:not([data-theme="light"]) too, so the dark tokens (explicit or 自動, refs #4) do not
      # undo the chosen colours
      out << ":root, :root[data-theme], :root:not([data-theme=\"light\"]) { #{vars.join(' ')} }\n" if vars.any?
      out << rules.join("\n")
      out
    end
  end
end
