module RedmineGreenboard
  class Hooks < Redmine::Hook::ViewListener
    render_on :view_projects_show_left, partial: 'greenboard/project_activity'
    render_on :view_projects_show_right, partial: 'greenboard/project_summary'
    render_on :view_my_account_preferences, partial: 'greenboard/theme_preference'

    # Small JSON payload for the theme JS (status / tracker names, timeline wording),
    # so client-side decorations never hard-code ids or Japanese copy.
    # Only while Greenboard is the selected theme (refs #33): another theme has no use for the payload, the status
    # colours or the dark-mode switch, and they would cost a few queries on every page.
    def view_layouts_base_html_head(context = {})
      return '' unless self.class.theme_active?(context[:hook_caller])

      (gb_data_script + gb_theme_script(context)).html_safe
    end

    THEME_ID = 'greenboard'

    # The theme the page is actually rendered with (ApplicationHelper#current_theme, which other plugins may
    # override per user / project); without a view, Setting.ui_theme, which holds the theme's directory name
    # under themes/ (README: themes/greenboard)
    def self.theme_active?(view = nil)
      id = view.respond_to?(:current_theme) ? view.current_theme&.id : Setting.ui_theme
      id.to_s.casecmp?(THEME_ID)
    end

    private

    def gb_data_script
      data = {
        statuses: IssueStatus.sorted.map { |s| { id: s.id, name: s.name, closed: s.is_closed? } },
        trackers: Tracker.sorted.map { |t| { id: t.id, name: t.name } },
        # project name -> identifier, for issue keys (DEMO-21) on cross-project pages
        projects: gb_visible_projects,
        actions: ViewHelper::GB_ACTION_KEYS.transform_values { |k| ::I18n.t(k) },
        noauthor: ViewHelper::GB_TYPE_LABELS.transform_values { |k| ::I18n.t(:gb_act_noauthor, type: ::I18n.t(k)) },
        text: {
          other: ::I18n.t(:gb_act_other), today: ::I18n.t(:label_today), yesterday: ::I18n.t(:label_yesterday),
          total: ::I18n.t(:gb_total_time), show_all: ::I18n.t(:gb_show_all), show_less: ::I18n.t(:gb_show_less),
          see_all: ::I18n.t(:gb_see_all), see_all_count: ::I18n.t(:gb_see_all_count), add_block: ::I18n.t(:gb_add_block), anonymous: ::I18n.t(:label_user_anonymous),
          days_left: ::I18n.t(:gb_days_left), hours_total: ::I18n.t(:gb_hours_total),
          log_time_title: ::I18n.t(:gb_log_time_title), edit_time_title: ::I18n.t(:gb_edit_time_title),
          issue_search_placeholder: ::I18n.t(:gb_issue_search_placeholder), hours_unit: ::I18n.t(:gb_hours_unit),
          roadmap_filtered: ::I18n.t(:gb_roadmap_filtered), roadmap_all_trackers: ::I18n.t(:gb_roadmap_all_trackers),
          roadmap_tracker_heading: ::I18n.t(:gb_roadmap_tracker_heading),
          activity_period: ::I18n.t(:gb_activity_period), show_more: ::I18n.t(:gb_show_more),
          heading_anchor: ::I18n.t(:gb_heading_anchor), actions: ::I18n.t(:button_actions),
          edit_document: ::I18n.t(:gb_edit_document), empty_body: ::I18n.t(:gb_empty_body),
          cal_more: ::I18n.t(:gb_cal_more), cancel: ::I18n.t(:button_cancel),
          report_add: ::I18n.t(:gb_report_add), all_users: ::I18n.t(:gb_all_users),
          year_option: ::I18n.t(:gb_year_option), period_from: ::I18n.t(:gb_period_from),
          # label_version is overridden to マイルストーン; software / page versions still say バージョン
          version_label: ::I18n.t(:field_version), milestone_label: ::I18n.t(:label_version)
        },
        # theme wording overrides for GB.t (js/01-i18n.js): gb_js.<module>.<key> in any locale file
        i18n: gb_js_strings
      }
      json = ERB::Util.json_escape(data.to_json)
      %(<script type="application/json" id="gb-data">#{json}</script>#{gb_colors_style(data)})
    rescue StandardError => e
      Rails.logger.warn("[greenboard] gb-data: #{e.message}")
      ''
    end

    # ダークモード (issue #4): apply the account's 自動 / ライト / ダーク before the first paint and copy it
    # to localStorage, which theme.js reads on pages without a signed-in user (login, lost password).
    def gb_theme_script(context)
      return '' unless User.current.logged?

      theme = User.current.pref.gb_theme
      js = "(function(d,v){try{localStorage.setItem('gb-theme',v)}catch(e){}" \
           "if(v==='auto')d.removeAttribute('data-theme');else d.setAttribute('data-theme',v)})" \
           "(document.documentElement,'#{theme}');"
      view = context[:hook_caller]
      view.respond_to?(:javascript_tag) ? view.javascript_tag(js).to_s : %(<script>#{js}</script>)
    rescue StandardError => e
      Rails.logger.warn("[greenboard] gb-theme: #{e.message}")
      ''
    end

    # status / tracker colours from the plugin settings; Colors#css only emits integer ids and validated hex colours
    # (ids taken from the gb-data payload, so no extra queries on every page)
    def gb_colors_style(data)
      css = Colors.css(data[:statuses].map { |s| s[:id] }, data[:trackers].map { |t| t[:id] })
      css.empty? ? '' : %(<style id="gb-colors">\n#{css}\n</style>)
    rescue StandardError => e
      Rails.logger.warn("[greenboard] gb-colors: #{e.message}")
      ''
    end

    # { gb_js: { wiki: { split: '...' } } } in config/locales/*.yml -> { 'wiki.split' => '...' }.
    # Keys follow src/js/02-i18n-*.js; anything missing falls back to the theme's own ja / en copy.
    def gb_js_strings
      tree = ::I18n.t(:gb_js, default: {})
      tree.is_a?(Hash) ? gb_flatten(tree) : {}
    rescue StandardError
      {}
    end

    def gb_flatten(hash, prefix = nil, out = {})
      hash.each do |key, value|
        path = prefix ? "#{prefix}.#{key}" : key.to_s
        if value.is_a?(Hash)
          gb_flatten(value, path, out)
        elsif value.is_a?(String)
          out[path] = value
        end
      end
      out
    end

    def gb_visible_projects
      return [] unless User.current.logged?

      Project.visible.limit(500).pluck(:name, :identifier).map { |n, i| { name: n, identifier: i } }
    rescue StandardError
      []
    end
  end
end
