module RedmineGreenboard
  # Status / tracker colours chosen in Administration → Plugins → Greenboard → Configure.
  #
  # The theme colours everything through two variables: --gb-st-x (status) and --gb-tr-x (tracker), and maps an
  # id to them in ONE place (src/css/10-global.css: ".gb-status-1, .gb-col-st-1, … { --gb-st-x: var(--gb-st-1) }").
  # The theme only knows ids 1–6 / 1–3 (Redmine's Japanese default data), so this module
  #   * repeats that id map for every other status / tracker, and
  #   * sets --gb-st-<id> / --gb-tr-<id> on :root for every colour that differs from the theme's own.
  # Without the plugin the theme keeps its id-based defaults (unknown ids: --gb-st-6 / --gb-tr-default).
  module Colors
    # keep in sync with src/css/00-tokens.css
    THEME_STATUS = { 1 => '#ed8077', 2 => '#4488c5', 3 => '#5eb5a6', 4 => '#f0a24a', 5 => '#a1af2f', 6 => '#a5a5a5' }.freeze
    THEME_TRACKER = { 1 => '#e0625b', 2 => '#7fa32b', 3 => '#e09a2f' }.freeze
    STATUS_FALLBACK = '#a5a5a5'  # --gb-st-6
    TRACKER_FALLBACK = '#6b8fb5' # --gb-tr-default

    # keep in sync with the id map in src/css/10-global.css
    STATUS_SELECTORS = '.gb-status-%<id>d, .gb-col-st-%<id>d, .gb-st-bg-%<id>d, [data-status="%<id>d"], .cal .issue.status-%<id>d'
    TRACKER_SELECTORS = '.gb-tracker-%<id>d, [data-tracker="%<id>d"]'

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

    def css(status_ids = IssueStatus.pluck(:id), tracker_ids = Tracker.pluck(:id))
      vars = []
      rules = []
      # an id the theme does not map and nobody picked a colour for falls back to the theme's grey / blue
      [[status_ids, 'st', THEME_STATUS, saved(:status_colors), STATUS_SELECTORS, 'var(--gb-st-6)'],
       [tracker_ids, 'tr', THEME_TRACKER, saved(:tracker_colors), TRACKER_SELECTORS, 'var(--gb-tr-default)']
      ].each do |ids, key, theme, picked, selectors, fallback|
        ids.map(&:to_i).sort.each do |id|
          c = picked[id]
          vars << "--gb-#{key}-#{id}: #{c};" if c && c != (theme[id] || (key == 'st' ? STATUS_FALLBACK : TRACKER_FALLBACK))
          next if theme.key?(id)

          rules << "#{format(selectors, id: id)} { --gb-#{key}-x: var(--gb-#{key}-#{id}, #{fallback}); }"
        end
      end
      return '' if vars.empty? && rules.empty?

      out = +''
      out << ":root { #{vars.join(' ')} }\n" if vars.any?
      out << rules.join("\n")
      out
    end
  end
end
