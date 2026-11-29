# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    # Lists the distinct trackers / statuses / priorities / people found in the collected
    # data and proposes a Redmine counterpart for each (same name, then a known synonym).
    class Mapper
      TRACKER_SYNONYMS = [
        [%w[bug バグ 不具合 defect incident 障害 修正 fix], %w[修正 バグ Bug]],
        [%w[task タスク subtask sub-task サブタスク todo issue 課題 作業], %w[タスク Task 機能 Feature]],
        [%w[story ストーリー feature 機能 要望 improvement 改善 enhancement epic エピック newfeature], %w[タスク 機能 Feature Task]],
        [%w[support サポート question 質問 問い合わせ 問合せ], %w[サポート Support]],
        [%w[other その他], %w[その他 Other]]
      ].freeze

      STATUS_SYNONYMS = [
        [%w[open opened todo backlog 未対応 新規 new 未着手 selectedfordevelopment], %w[未対応 新規 New]],
        [%w[inprogress 処理中 doing 作業中 対応中 進行中 inreview review レビュー中 確認中], %w[処理中 進行中 In\ Progress]],
        [%w[resolved 処理済み 解決 解決済み], %w[処理済み 解決 Resolved]],
        [%w[feedback フィードバック 保留 onhold], %w[フィードバック Feedback]],
        [%w[done closed 完了 completed 終了 complete], %w[完了 終了 Closed]],
        [%w[rejected 却下 wontdo wontfix canceled cancelled キャンセル 対応しない], %w[却下 Rejected]]
      ].freeze

      PRIORITY_SYNONYMS = [
        [%w[highest urgent 緊急 最高 critical blocker immediate 今すぐ], %w[今すぐ 急いで Immediate Urgent]],
        [%w[high 高 major 高め], %w[高め 高 High]],
        [%w[medium 中 normal 通常 標準], %w[通常 Normal]],
        [%w[low 低 lowest trivial minor 低め], %w[低め 低 Low]]
      ].freeze

      def self.norm(s) = s.to_s.unicode_normalize(:nfkc).downcase.gsub(/[\s_\-'’]/, '')

      def self.person_key(p)
        return nil unless p

        p['email'] || (p['login'] && "@#{p['login']}") || p['name']
      end

      def initialize(data)
        @issues = Array(data['issues'])
        @others = Array(data['wiki_pages']) + Array(data['files'])
      end

      def values(field)
        @issues.filter_map { |i| i[field].presence }.tally.sort_by { |_, n| -n }
      end

      def people
        found = {}
        add = ->(p) { (k = self.class.person_key(p)) && (found[k] ||= p) }
        @issues.each do |i|
          add.(i['assignee'])
          add.(i['author'])
          i['comments'].each { |c| add.(c['author']) }
          i['attachments'].each { |a| add.(a['author']) }
          Array(i['time_entries']).each { |t| add.(t['user']) }
        end
        @others.each do |x|
          add.(x['author'])
          Array(x['attachments']).each { |a| add.(a['author']) }
        end
        found
      end

      def self.guess(value, records, synonyms)
        v = norm(value)
        by_name = records.to_h { |r| [norm(r.name), r] }
        return by_name[v] if by_name[v]

        synonyms.each do |from, to|
          next unless from.any? { |f| norm(f) == v }

          to.each { |name| return by_name[norm(name)] if by_name[norm(name)] }
        end
        nil
      end

      def self.guess_tracker(value)
        trackers = Tracker.sorted.to_a
        guess(value, trackers, TRACKER_SYNONYMS) || trackers.find { |t| norm(t.name).in?(%w[その他 other]) } || trackers.first
      end

      def self.guess_status(value)
        guess(value, IssueStatus.sorted.to_a, STATUS_SYNONYMS)
      end

      def self.guess_priority(value)
        guess(value, IssuePriority.active.to_a, PRIORITY_SYNONYMS) || IssuePriority.default
      end

      def self.guess_user(person)
        return nil unless person

        if person['email']
          u = User.active.joins(:email_addresses).where('LOWER(email_addresses.address) = ?', person['email']).first
          return u if u
        end
        if person['login']
          u = User.active.where('LOWER(login) = ?', person['login'].downcase).first
          return u if u
        end
        name = norm(person['name'])
        return nil if name.empty?

        User.active.to_a.find { |x| [norm("#{x.firstname}#{x.lastname}"), norm("#{x.lastname}#{x.firstname}"), norm(x.login)].include?(name) }
      end
    end
  end
end
