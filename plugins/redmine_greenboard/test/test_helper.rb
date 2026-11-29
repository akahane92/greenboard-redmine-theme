# frozen_string_literal: true

# Run from the Redmine root:
#   bin/rails redmine:plugins:test NAME=redmine_greenboard
# __FILE__ (not __dir__) so a plugin linked into plugins/ still finds Redmine's helper.
require File.expand_path('../../../test/test_helper', File.dirname(__FILE__))

module GreenboardMigrationTestHelper
  Migration = RedmineGreenboard::Migration

  FIXTURES = File.expand_path('fixtures/migration', File.dirname(__FILE__))

  def migration_csv(name)
    File.binread(File.join(FIXTURES, "#{name}.csv"))
  end

  # The CSV read the way the admin screen reads it: local times in +zone+
  def from_csv(source, csv = migration_csv(source), zone: 'Tokyo')
    Time.use_zone(zone) { Migration::Sources.klass(source).from_csv(Migration::Table.read(csv)) }
  end
end
