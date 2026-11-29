# frozen_string_literal: true

module RedmineGreenboard
  module Migration
    module Sources
      # Every supported tool, with the inputs its API connection needs and what besides issues
      # it can bring (wiki pages, shared files). Adding a tool means adding a class with
      # .from_csv(table) and #collect, and a line here.
      LIST = {
        'backlog' => { name: 'Backlog', klass: 'Backlog', api: %i[url api_key project], include: %w[wiki files] },
        'jira' => { name: 'Jira', klass: 'Jira', api: %i[url email api_key project], include: [] },
        'gitlab' => { name: 'GitLab', klass: 'Gitlab', api: %i[url api_key project], include: %w[wiki] },
        'asana' => { name: 'Asana', klass: 'Asana', api: %i[api_key project], include: [] }
      }.freeze

      def self.keys = LIST.keys

      def self.name_of(key) = LIST.dig(key, :name) || key.to_s

      def self.klass(key)
        entry = LIST[key.to_s] or raise ArgumentError, "unknown source #{key}"
        const_get(entry[:klass])
      end

      def self.api_fields(key) = LIST.dig(key.to_s, :api) || []

      def self.includes(key) = LIST.dig(key.to_s, :include) || []
    end
  end
end
