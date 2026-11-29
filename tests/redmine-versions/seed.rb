# Sample data for the multi-version smoke test. Run inside the container:
#   rails runner /usr/src/greenboard-test/seed.rb
# Idempotent: running it twice leaves the same data.

# keep the output short: no mail jobs, no job logs
ActiveJob::Base.logger = Logger.new(nil)
Setting.notified_events = []

Redmine::DefaultData::Loader.load('ja') if Redmine::DefaultData::Loader.no_data?

Setting.ui_theme = 'greenboard'
Setting.default_language = 'ja'
Setting.text_formatting = 'common_mark'
Setting.rest_api_enabled = '1'

admin = User.find_by!(login: 'admin')
admin.password = admin.password_confirmation = ENV.fetch('GB_ADMIN_PASSWORD', 'greenboard-test')
admin.must_change_passwd = false
admin.language = 'ja'
admin.save!

project = Project.find_by(identifier: 'demo') || Project.new(identifier: 'demo')
project.name = 'デモ'
project.description = 'Greenboard の動作確認用プロジェクトです。'
project.is_public = true
project.trackers = Tracker.all
modules = %w[issue_tracking time_tracking news documents files wiki repository boards calendar gantt]
modules << 'issues_panel' if Redmine::AccessControl.available_project_modules.include?(:issues_panel)
project.enabled_module_names = modules
project.save!

version = project.versions.find_or_create_by!(name: 'v1.0') { |v| v.effective_date = Date.today + 30 }
category = project.issue_categories.find_or_create_by!(name: 'UI')

statuses = IssueStatus.sorted.to_a
priority = IssuePriority.default || IssuePriority.first
subjects = [
  'トップページの表示を速くする',
  'ログイン画面のレイアウトを直す',
  '課題一覧で並べ替えができない',
  'ボードのカードに担当者を表示する',
  'Wiki の目次を追加する',
  'CSV の書き出しで文字化けする'
]
subjects.each_with_index do |subject, i|
  next if project.issues.exists?(subject: subject)

  issue = project.issues.new(
    tracker: project.trackers[i % project.trackers.size],
    subject: subject,
    description: "#{subject}。\n\n- 手順 1\n- 手順 2",
    author: admin,
    assigned_to: i.even? ? admin : nil,
    priority: priority,
    fixed_version: version,
    category: category,
    start_date: Date.today - i,
    due_date: Date.today + 7 + i,
    estimated_hours: 2 + i
  )
  issue.status = statuses[i % statuses.size]
  issue.save!
  issue.init_journal(admin, 'コメントを追加しました。').save!
end

first_issue = project.issues.order(:id).first
unless TimeEntry.exists?(project: project)
  TimeEntry.create!(project: project, issue: first_issue, user: admin, author: admin, hours: 1.5,
                    spent_on: Date.today, activity: TimeEntryActivity.first, comments: '調査')
end

unless project.wiki
  project.create_wiki!(start_page: 'Wiki')
  project.reload
end
unless project.wiki.find_page('Wiki')
  page = project.wiki.pages.new(title: 'Wiki')
  page.content = WikiContent.new(page: page, author: admin,
                                 text: "# ようこそ\n\n動作確認用のページです。\n\n## 手順\n\n1. 課題を作る\n2. ボードで動かす")
  page.save!
end

unless project.news.exists?
  News.create!(project: project, author: admin, title: 'リリースのお知らせ',
               summary: 'v1.0 をリリースしました。', description: '詳しくはロードマップをご覧ください。')
end

unless project.boards.exists?
  board = project.boards.create!(name: '雑談', description: '何でも書いてください')
  Message.create!(board: board, author: admin, subject: 'はじめまして', content: 'よろしくお願いします。')
end

puts "seeded: #{project.issues.count} issues, theme=#{Setting.ui_theme}, " \
     "issues_panel=#{project.module_enabled?(:issues_panel) ? 'on' : 'off'}"
