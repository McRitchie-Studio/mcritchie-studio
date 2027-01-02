# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# [unit] DeprecationLedger: an expired row with a caller still in the tree fails;
# a live row, or an expired row with no caller, passes. The last two tests read the
# hub's own config/deprecations.yml, so an expired shim turns the hub's CI red.
class DeprecationLedgerTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 12, 20)

  def row(**overrides)
    { "name" => "old_helper", "owner" => "carl", "replacement" => "new_helper",
      "since" => Date.new(2026, 11, 1), "expires_on" => Date.new(2026, 11, 15),
      "callers" => '\bold_helper\b' }.merge(overrides.transform_keys(&:to_s))
  end

  def with_tree(files)
    Dir.mktmpdir do |root|
      files.each do |path, body|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), body)
      end
      yield root, files.keys
    end
  end

  test "a seeded expired row with a caller is red, and green once the caller is gone" do
    with_tree("app/helpers/a.rb" => "def x = old_helper\n", "app/helpers/b.rb" => "new_helper\n") do |root, files|
      ledger = DeprecationLedger.new([row], root: root)
      failing = ledger.expired_with_callers(today: TODAY, files: files)

      assert_equal ["old_helper"], failing.keys.map(&:name)
      assert_equal ["app/helpers/a.rb:1"], failing.values.first

      File.write(File.join(root, "app/helpers/a.rb"), "def x = new_helper\n")
      assert_empty ledger.expired_with_callers(today: TODAY, files: files)
    end
  end

  test "a row before its expiry passes with callers; on its expiry day it still passes" do
    with_tree("lib/a.rb" => "old_helper\n") do |root, files|
      ledger = DeprecationLedger.new([row(expires_on: TODAY)], root: root)

      assert_empty ledger.expired_with_callers(today: TODAY, files: files)
      refute_empty ledger.expired_with_callers(today: TODAY + 1, files: files)
    end
  end

  # A CI runner keeps UTC and a laptop keeps Denver. Between 17:00 and midnight
  # Denver time (winter) UTC is already tomorrow; the ledger reads Denver's day.
  test "today is the Denver date whatever the machine zone" do
    evening_in_denver = Time.utc(2027, 1, 4, 3, 0, 0) # 2027-01-03 20:00 MST
    assert_equal Date.new(2027, 1, 3), DeprecationLedger.today(now: evening_in_denver)
    assert_equal Date.new(2027, 1, 4), DeprecationLedger.today(now: Time.utc(2027, 1, 4, 7, 0, 0))
    summer = Time.utc(2027, 7, 1, 5, 30, 0) # 2027-06-30 23:30 MDT
    assert_equal Date.new(2027, 6, 30), DeprecationLedger.today(now: summer)
  end

  # The urgent date of task engine-deprecation-ledger: every row the hub carried
  # expired on 2027-01-03. On that day and the next, no row may fail.
  test "no hub row is past due with callers on 2027-01-04" do
    assert_empty DeprecationLedger.load(Rails.root.to_s).expired_with_callers(today: Date.new(2027, 1, 4)).keys.map(&:name)
  end

  test "paths narrows the scan to its prefixes" do
    with_tree("app/a.rb" => "old_helper\n", "test/a_test.rb" => "old_helper\n") do |root, files|
      ledger = DeprecationLedger.new([row(paths: ["test/"])], root: root)

      assert_equal ["test/a_test.rb:1"], ledger.expired_with_callers(today: TODAY, files: files).values.first
    end
  end

  test "the scan skips history: migrations, changelogs, the archive and the ledger itself" do
    history = { "db/migrate/1_x.rb" => "old_helper", "CHANGELOG.md" => "old_helper", "docs/CHANGELOG.md" => "old_helper",
                "docs/agents/archive/x.md" => "old_helper", "config/deprecations.yml" => "old_helper",
                "app/a.rb" => "old_helper" }
    with_tree(history) do |root, _|
      system("git", "init", "-q", root, exception: true)
      system("git", "-C", root, "add", ".", exception: true)

      assert_equal ["app/a.rb"], DeprecationLedger.new([], root: root).tracked_files
    end
  end

  test "a malformed row is a problem: a missing field, a bad pattern, a date that is not a date" do
    ledger = DeprecationLedger.new([row(owner: nil), row(name: "bad", callers: "("),
                                    row(name: "undated", expires_on: "soon")], root: Dir.pwd)

    assert_equal 3, ledger.problems.size, ledger.problems.inspect
    assert_match(/missing owner/, ledger.problems[0])
    assert_match(/does not compile/, ledger.problems[1])
    assert_match(/must be dates/, ledger.problems[2])
  end

  # No minimum life (Alex McRitchie's ruling, 2027-01-02, replacing the 14-day
  # floor of 2026-11-06): a shim may expire the day it is deprecated.
  test "a row of any life is well formed" do
    ledger = DeprecationLedger.new([row(name: "same-day", expires_on: Date.new(2026, 11, 1)),
                                    row(name: "one-day", expires_on: Date.new(2026, 11, 2))], root: Dir.pwd)

    assert_empty ledger.problems
  end

  test "the hub's ledger is well formed" do
    ledger = DeprecationLedger.load(Rails.root.to_s)

    assert_operator ledger.entries.size, :>=, 3, "the ledger read too few rows to be the real file"
    assert_empty ledger.problems
  end

  test "no expired row in the hub's ledger has a caller left" do
    failing = DeprecationLedger.load(Rails.root.to_s).expired_with_callers

    message = failing.map do |entry, hits|
      "#{entry.name} expired #{entry.expires_on} (owner #{entry.owner}); move to #{entry.replacement}:\n  " \
        "#{hits.first(10).join("\n  ")}"
    end
    assert failing.empty?, "expired deprecations still have callers (config/deprecations.yml):\n#{message.join("\n")}"
  end
end
