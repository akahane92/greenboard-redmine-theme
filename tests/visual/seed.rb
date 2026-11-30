# Fixed demo data for the screenshot tests. Run inside the visual-test Redmine container:
#   bundle exec rails runner /greenboard-visual/seed.rb   (run.sh does this)
# The clock is faked through RUBYOPT and fake_clock.rb (see compose.yaml), so the timestamps below always read the same on screen.
# All names and text are fictional.

ADMIN_PASSWORD = 'visual-test-admin'

Rails.logger.level = :warn
ActionMailer::Base.perform_deliveries = false

ActiveRecord::Base.transaction do
  Redmine::DefaultData::Loader.load('ja') if Redmine::DefaultData::Loader.no_data?

  Setting.ui_theme = 'greenboard'
  Setting.default_language = 'ja'
  Setting.force_default_language_for_anonymous = '1'
  Setting.force_default_language_for_loggedin = '1'
  Setting.user_format = 'lastname_firstname'
  Setting.gravatar_enabled = '0'
  Setting.text_formatting = 'common_mark'
  Setting.app_title = 'Greenboard'
  Setting.welcome_text = 'Greenboard の画面テスト用のデータです。'
  Setting.rest_api_enabled = '1'
  Setting.notified_events = []

  # Times are written in Japan time (the users' time zone) relative to the fake "now".
  now = Time.current.in_time_zone('Tokyo')
  at = ->(days_ago, hour = 10) { (now - days_ago.days).change(hour: hour, min: 0) }
  # Plain SQL update: Issue#update_columns right after create does not stick inside this transaction.
  set_columns = ->(record, **attrs) { record.class.where(id: record.id).update_all(attrs) }

  admin = User.find_by!(login: 'admin')
  admin.password = admin.password_confirmation = ADMIN_PASSWORD
  admin.must_change_passwd = false
  admin.firstname = '太郎'
  admin.lastname = '田中'
  admin.mail = 'admin@example.test'
  admin.language = 'ja'
  admin.save!
  admin.pref.update!(time_zone: 'Tokyo')

  people = [%w[hanako 花子 佐藤], %w[ichiro 一郎 鈴木], %w[misaki 美咲 高橋]].map do |login, first, last|
    u = User.new(firstname: first, lastname: last, mail: "#{login}@example.test", language: 'ja')
    u.login = login
    u.password = u.password_confirmation = "#{login}-visual-test"
    u.save!
    u.pref.update!(time_zone: 'Tokyo')
    u
  end
  hanako, ichiro, misaki = people

  project = Project.new(name: 'デモプロジェクト', identifier: 'demo', is_public: true,
                        description: '画面テスト用の架空のプロジェクトです。')
  project.enabled_module_names = %w[issue_tracking time_tracking news documents files wiki boards calendar gantt issues_panel]
  project.trackers = Tracker.sorted.to_a
  project.save!

  manager, developer = Role.givable.sorted.first(2)
  Member.create!(project: project, principal: admin, roles: [manager])
  people.each { |u| Member.create!(project: project, principal: u, roles: [developer]) }

  v1 = project.versions.create!(name: 'v1.0', effective_date: Date.new(2026, 6, 30), status: 'open')
  project.versions.create!(name: 'v1.1', effective_date: Date.new(2026, 7, 31), status: 'open')

  tracker = ->(position) { Tracker.sorted.to_a[position] || Tracker.sorted.first }
  status = ->(position) { IssueStatus.sorted.to_a[position] || IssueStatus.sorted.first }
  priority = ->(position) { IssuePriority.active.sorted.to_a[position] || IssuePriority.default }

  rows = [
    # subject, tracker, status, priority, author, assignee, start(days ago), due, done, created(days ago)
    ['トップページの初回表示が遅い', 0, 1, 2, hanako, ichiro, 6, Date.new(2026, 6, 19), 40, 9],
    ['課題一覧の並び順を保存できるようにする', 1, 0, 1, admin, hanako, 2, Date.new(2026, 6, 26), 0, 7],
    ['[UIテスト] 履歴表示の日付がずれる', 0, 2, 1, misaki, misaki, 4, Date.new(2026, 6, 17), 80, 6],
    ['ログイン画面の文言を見直す', 2, 3, 1, ichiro, admin, 10, Date.new(2026, 6, 12), 100, 12],
    ['添付ファイルのプレビューを追加する', 1, 1, 3, admin, ichiro, 3, Date.new(2026, 6, 29), 20, 5],
    ['スマホでボードを横にスクロールできない', 0, 0, 2, hanako, nil, nil, nil, 0, 2],
    ['リリースノートを書く', 2, 0, 1, admin, hanako, nil, Date.new(2026, 6, 30), 0, 1],
    ['メール通知の件名に課題キーを入れる', 1, 4, 0, ichiro, misaki, 20, Date.new(2026, 6, 5), 100, 25],
  ]
  issues = rows.map do |subject, tr, st, pr, author, assignee, start_ago, due, done, created_ago|
    issue = Issue.new(project: project, tracker: tracker.(tr), subject: subject, author: author,
                      priority: priority.(pr), fixed_version: v1, assigned_to: assignee,
                      start_date: start_ago && (Date.new(2026, 6, 15) - start_ago),
                      due_date: due, done_ratio: done,
                      description: "#{subject}。\n\n- 再現手順を確認する\n- 対応方針を決める")
    issue.save!
    set_columns.(issue, status_id: status.(st).id, created_on: at.(created_ago), updated_on: at.(created_ago))
    issue
  end
  issues.each(&:reload)

  first = issues.first
  [[hanako, 'スマホ回線で 4 秒ほどかかっています。画像の読み込みが多いようです。', 3, 14],
   [ichiro, "画像を遅延読み込みにして、1.8 秒まで短くなりました。\n\n確認をお願いします。", 1, 16]].each do |user, notes, days_ago, hour|
    j = Journal.create!(journalized: first, user: user, notes: notes)
    set_columns.(j, created_on: at.(days_ago, hour), updated_on: at.(days_ago, hour))
  end
  set_columns.(first, updated_on: at.(1, 16))

  TimeEntry.create!(project: project, issue: first, user: ichiro, hours: 2.5, spent_on: Date.new(2026, 6, 14),
                    activity: TimeEntryActivity.active.first, comments: '調査')

  wiki = project.wiki || project.create_wiki!(start_page: 'Wiki')
  page = WikiPage.new(wiki: wiki, title: 'Wiki')
  page.content = WikiContent.new(author: admin, text: <<~MD)
    # デモプロジェクト

    画面テスト用の Wiki です。

    ## 開発の流れ

    1. 課題を作る
    2. ブランチを切って実装する
    3. レビューを受けてマージする

    ## 決まりごと

    - 課題のキーはコミットに書く
    - リリース前に `v1.0` のチケットをすべて閉じる

    | 環境 | URL |
    |---|---|
    | 本番 | https://example.test |
    | 検証 | https://staging.example.test |
  MD
  page.save!
  set_columns.(page.content, updated_on: at.(4, 11))

  news = News.create!(project: project, author: admin, title: 'v1.0 のリリース日を決めました',
                      summary: '6 月 30 日にリリースします。', description: '詳しくは Wiki をご覧ください。')
  set_columns.(news, created_on: at.(2, 9))
end

puts "seeded: #{Project.count} project(s), #{Issue.count} issues"
