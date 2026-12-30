# frozen_string_literal: true

# [unit] AgentsBackup — which files the nightly agent-state backup copies, and
# how the runner drives rclone. Built against a temp tree that plants every kind
# of token or secret file .agents has held, so an exclusion that stops matching
# fails here, not in the bucket.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require_relative "../../bin/lib/agents_backup"

class AgentsBackupTest < Minitest::Test
  NOW = Time.utc(2026, 11, 7, 9, 41, 0)

  KEPT = %w[
    epics/plan.md
    handoffs/shots/locked-board-dark.png
    sessions/abc.json
    memory-notes/hub-entry-tokens.md
    memory-notes/secret-cache-design.md
  ].freeze

  SECRET = %w[
    atomic-capture/token.json
    harness-key.json
    github-tokens.json.lock
    deploy.token
    .env
    .env.local
    app.env
    handoffs/preship/keys.txt
    certs/server.pem
    certs/server.key
    gcp-credentials.json
    client_secret.json
    desk-ledger-queue.jsonl.lock
    .secret-cache/github-tokens.json
    tooling/abc123/bin/task
    bin.pre-tooling-20260925163609/gh-app-mint-token.rb
    locks/release.lock.json
    op-reads.log
    sessions/abc.admin-login
  ].freeze

  def setup
    @root = Dir.mktmpdir("agents-backup-test")
    (KEPT + SECRET).each do |rel|
      path = File.join(@root, rel)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "x")
    end
    # A symlink into the secret cache, as .agents/github-tokens.json is, and a
    # symlinked folder: neither is followed.
    File.symlink(File.join(@root, ".secret-cache/github-tokens.json"), File.join(@root, "github-tokens.json"))
    File.symlink(File.join(@root, "tooling"), File.join(@root, "bin"))
  end

  def teardown = FileUtils.rm_rf(@root)

  def test_plan_keeps_ordinary_files_and_notes_about_tokens
    assert_equal KEPT.sort, AgentsBackup.plan(@root)
  end

  def test_plan_excludes_every_token_and_secret_file
    planned = AgentsBackup.plan(@root)
    leaked = SECRET.select { |rel| planned.include?(rel) }
    assert_empty leaked, "token or secret files reached the backup plan"
    refute_includes planned, "github-tokens.json", "a symlink into .secret-cache is never followed"
    refute(planned.any? { |p| p.start_with?("bin/") }, "a symlinked folder is never entered")
  end

  def test_plan_of_a_missing_root_is_empty
    assert_equal [], AgentsBackup.plan(File.join(@root, "absent"))
  end

  def defaults_for_every_source
    { "agents" => "/a", "memory" => "/m", "memory-archive" => "/ma", "commercial-welding-llc" => @root,
      "memory-projects" => "/absent/mp", "claude-config" => "/absent/cc", "codex-config" => "/absent/cx",
      "dotfiles" => "/absent/home" }
  end

  def test_sources_take_the_defaults_and_an_env_override
    defaults = defaults_for_every_source
    assert_equal defaults.reject { |_, root| root.start_with?("/absent") }, AgentsBackup.sources(defaults, {})
    assert_equal "/tmp/x", AgentsBackup.sources(defaults, "AGENTS_BACKUP_MEMORY_DIR" => "/tmp/x")["memory"]
    assert_equal "/tmp/y", AgentsBackup.sources(defaults, "AGENTS_BACKUP_MEMORY_ARCHIVE_DIR" => "/tmp/y")["memory-archive"]
  end

  def test_sources_cover_the_memory_archive_and_commercial_welding
    assert_equal %w[agents memory memory-archive commercial-welding-llc], AgentsBackup::SOURCE_NAMES.first(4)
  end

  # --- the sources that lived only on this Mac (task backup-restores-whole-state) ---

  def test_the_mac_only_sources_are_named_and_optional
    added = %w[memory-projects claude-config codex-config dotfiles]
    assert_equal added, AgentsBackup::SOURCE_NAMES.last(4)
    assert_empty added - AgentsBackup::OPTIONAL_SOURCES, "each is backed up only where it exists"
    assert_equal %w[claude-config codex-config dotfiles], AgentsBackup::ONLY.keys.sort
  end

  # ~/.claude and ~/.codex hold transcripts and a login file beside the config.
  def test_an_only_source_plans_its_named_entries_and_never_a_sibling
    home = File.join(@root, "claude-home")
    %w[settings.json disciplines/backend-development.md disciplines/.env projects/x/transcript.jsonl
       auth.json history.jsonl].each do |rel|
      FileUtils.mkdir_p(File.dirname(File.join(home, rel)))
      File.write(File.join(home, rel), "x")
    end
    assert_equal %w[disciplines/backend-development.md settings.json],
                 AgentsBackup.plan(home, only: AgentsBackup::ONLY.fetch("claude-config"))
    assert_equal [], AgentsBackup.plan(home, only: %w[absent.toml])

    defaults = defaults_for_every_source.merge("claude-config" => home, "codex-config" => home)
    picked = AgentsBackup.sources(defaults, {})
    assert picked.key?("claude-config")
    refute picked.key?("codex-config"), "a folder holding none of the named entries is not a source"
  end

  def test_the_runner_copies_an_only_source_by_its_list
    home = File.join(@root, "codex-home")
    FileUtils.mkdir_p(home)
    %w[config.toml auth.json].each { |rel| File.write(File.join(home, rel), "x") }
    shell = FakeShell.new
    receipt = AgentsBackup::Runner.new(env: {}, shell: shell, sources: { "codex-config" => home }).run(now: NOW)
    assert receipt["ok"]
    assert_equal [%w[config.toml]], shell.lists
  end

  def test_an_optional_source_whose_folder_is_absent_is_dropped_not_failed
    defaults = defaults_for_every_source.merge("commercial-welding-llc" => File.join(@root, "absent"))
    picked = AgentsBackup.sources(defaults, {})
    refute picked.key?("commercial-welding-llc"), "commercial-welding-llc is backed up only where its folder exists"
    assert picked.key?("memory-archive"), "memory-archive is required: a missing folder must fail the run"
  end

  def test_expired_stamps_returns_only_old_stamp_shaped_names
    names = ["20261001T093700Z/\n", "20261020T093700Z/\n", "not-a-stamp/\n", "20261107T093700Z/\n"] # rclone lsf lines
    assert_equal ["20261001T093700Z"], AgentsBackup.expired_stamps(names, now: NOW, days: 30)
  end

  def test_rclone_env_encrypts_names_and_points_at_the_private_bucket
    env = AgentsBackup.rclone_env("endpoint" => "https://e", "access-key-id" => "i", "secret-access-key" => "s",
                                  "crypt-password-obscured" => "p", "crypt-salt-obscured" => "q")
    assert_equal "crypt", env["RCLONE_CONFIG_AB_CRYPT_TYPE"]
    assert_equal "ab_r2:mcritchie-agents-backup", env["RCLONE_CONFIG_AB_CRYPT_REMOTE"]
    assert_equal "standard", env["RCLONE_CONFIG_AB_CRYPT_FILENAME_ENCRYPTION"]
    assert_equal "true", env["RCLONE_CONFIG_AB_CRYPT_DIRECTORY_NAME_ENCRYPTION"]
  end

  # --- the runner, against a recording fake rclone ---------------------------------

  class FakeShell
    attr_reader :calls, :lists

    def initialize(lsf: "", copy_rc: 0)
      @calls = []
      @lists = []
      @lsf = lsf
      @copy_rc = copy_rc
    end

    def call(argv, _env)
      @calls << argv
      if argv[1] == "copy"
        @lists << File.read(argv[argv.index("--files-from-raw") + 1]).split("\n")
        return ["", @copy_rc]
      end
      return [@lsf, 0] if argv[1] == "lsf"

      ["", 0]
    end
  end

  def runner(shell) = AgentsBackup::Runner.new(env: {}, shell: shell, sources: { "agents" => @root })

  def test_run_copies_exactly_the_plan_through_the_crypt_remote_never_sync
    shell = FakeShell.new
    receipt = runner(shell).run(now: NOW)
    assert receipt["ok"]
    copy = shell.calls.find { |a| a[1] == "copy" }
    assert_equal "ab_crypt:current/agents", copy[3]
    assert_includes copy, "ab_crypt:archive/20261107T094100Z/agents"
    assert_equal KEPT.sort, shell.lists.first
    refute(shell.calls.any? { |a| a[1] == "sync" }, "a run never syncs: a wiped folder must not wipe its backup")
  end

  def test_run_collects_expired_archive_stamps_only_after_a_good_copy
    shell = FakeShell.new(lsf: "20261001T093700Z/\n20261101T093700Z/\n")
    receipt = runner(shell).run(now: NOW)
    assert_equal ["20261001T093700Z"], receipt["collected"]
    assert_includes shell.calls, ["rclone", "purge", "ab_crypt:archive/20261001T093700Z"]

    failed = FakeShell.new(lsf: "20261001T093700Z/\n", copy_rc: 1)
    receipt = runner(failed).run(now: NOW)
    refute receipt["ok"]
    refute(failed.calls.any? { |a| a[1] == "purge" }, "a failed run collects nothing")
  end

  def test_dry_run_passes_dry_run_and_purges_nothing
    shell = FakeShell.new(lsf: "20261001T093700Z/\n")
    runner(shell).run(now: NOW, dry_run: true)
    assert_includes shell.calls.find { |a| a[1] == "copy" }, "--dry-run"
    refute(shell.calls.any? { |a| a[1] == "purge" })
  end

  def test_an_empty_source_is_not_ok
    FileUtils.rm_rf(Dir.glob(File.join(@root, "*")) + Dir.glob(File.join(@root, ".[a-z]*")))
    refute runner(FakeShell.new).run(now: NOW)["ok"], "an empty plan is a broken source, not a good night"
  end

  def test_restore_copies_one_file_out_of_current_and_refuses_escapes
    shell = FakeShell.new
    target, rc = runner(shell).restore("agents", "epics/plan.md", File.join(@root, "out"))
    assert_equal 0, rc
    assert_equal File.join(@root, "out", "plan.md"), target
    assert_includes shell.calls, ["rclone", "copyto", "ab_crypt:current/agents/epics/plan.md", target]
    assert_raises(ArgumentError) { runner(shell).restore("agents", "../etc/passwd", @root) }
    assert_raises(ArgumentError) { runner(shell).restore("nope", "a", @root) }
  end

  def test_a_failed_copy_names_its_reason_in_the_receipt
    receipt = runner(FakeShell.new(copy_rc: 7)).run(now: NOW)
    refute receipt["ok"]
    assert_equal "agents: rclone exit 7", receipt["reason"]
  end

  # --- receipts and status: a failure is never silent ------------------------------

  def good(stamp) = { "stamp" => stamp, "ok" => true, "sources" => {}, "collected" => [] }

  def test_a_failure_receipt_is_red_and_carries_the_reason
    receipt = AgentsBackup.failure_receipt("could not read crypt-salt from r2.mcritchie-agents-backup", now: NOW)
    refute receipt["ok"]
    assert_equal "20261107T094100Z", receipt["stamp"]
    assert_match(/crypt-salt/, receipt["reason"])
  end

  def test_record_writes_a_failed_receipt_and_keeps_the_last_good_stamp
    AgentsBackup.record_receipt(@root, good("20261106T094100Z"))
    written = AgentsBackup.record_receipt(@root, AgentsBackup.failure_receipt("op read failed", now: NOW))
    on_disk = JSON.parse(File.read(File.join(@root, "last-run.json")))
    assert_equal written, on_disk
    refute on_disk["ok"]
    assert_equal "op read failed", on_disk["reason"]
    assert_equal "20261106T094100Z", on_disk["last_good"], "a red night keeps the last good stamp visible"

    AgentsBackup.record_receipt(@root, AgentsBackup.failure_receipt("again", now: NOW + 86_400))
    assert_equal "20261106T094100Z", JSON.parse(File.read(File.join(@root, "last-run.json")))["last_good"],
                 "the last good stamp survives a run of red nights"
    AgentsBackup.record_receipt(@root, good("20261109T094100Z"))
    assert_equal "20261109T094100Z", JSON.parse(File.read(File.join(@root, "last-run.json")))["last_good"]
  end

  def test_status_reads_a_failed_receipt_as_red
    receipt = AgentsBackup.failure_receipt("could not read endpoint", now: NOW).merge("last_good" => "20261106T094100Z")
    ok, lines = AgentsBackup.verdict(receipt, now: NOW + 60)
    refute ok
    assert_match(/FAILED 20261107T094100Z: could not read endpoint/, lines.join("\n"))
    assert_match(/last good run 20261106T094100Z/, lines.join("\n"))
  end

  def test_status_flags_a_last_good_run_older_than_36_hours
    ok, = AgentsBackup.verdict(good("20261107T094100Z"), now: NOW + (35 * 3600))
    assert ok, "a good run 35 hours old is green"
    ok, lines = AgentsBackup.verdict(good("20261107T094100Z"), now: NOW + (37 * 3600))
    refute ok
    assert_match(/older than 36 hours/, lines.join("\n"))
  end

  def test_status_of_a_legacy_good_receipt_uses_its_own_stamp
    ok, lines = AgentsBackup.verdict(good("20261107T094100Z"), now: NOW + 3600)
    assert ok
    assert_match(/ok 20261107T094100Z/, lines.join("\n"))
  end

  def test_status_with_no_good_run_on_record_is_red
    ok, lines = AgentsBackup.verdict(AgentsBackup.failure_receipt("x", now: NOW), now: NOW)
    refute ok
    assert_match(/no good run on record/, lines.join("\n"))
  end

  # --- the red line at session start (task backup-restores-whole-state) ------------

  def write_receipt(receipt) = File.write(File.join(@root, "last-run.json"), JSON.generate(receipt))

  def test_session_line_is_silent_for_a_good_night_and_red_where_no_backup_ever_ran
    assert_match(/\ARED agents-backup: no backup has ever run on this Mac/, AgentsBackup.session_line(File.join(@root, "absent"), now: NOW))
    write_receipt(good("20261107T094100Z").merge("last_good" => "20261107T094100Z"))
    assert_equal "", AgentsBackup.session_line(@root, now: NOW + (20 * 3600))
  end

  def test_a_failed_night_is_one_red_line_naming_the_reason_and_the_last_good_run
    write_receipt(AgentsBackup.failure_receipt("could not read access-key-id from r2.mcritchie-agents-backup", now: NOW)
                              .merge("last_good" => "20261106T094100Z"))
    line = AgentsBackup.session_line(@root, now: NOW + 3600)
    assert_match(/\ARED agents-backup: the last run FAILED \(20261107T094100Z: could not read access-key-id/, line)
    assert_match(/last good run 20261106T094100Z, 25 h ago/, line)
    assert_match(%r{Check: bin/agents-backup status\z}, line)
    refute_includes line, "\n"
  end

  def test_a_missed_night_is_red_though_the_last_run_was_good
    write_receipt(good("20261107T094100Z"))
    line = AgentsBackup.session_line(@root, now: NOW + (40 * 3600))
    assert_match(/RED agents-backup: no run since 20261107T094100Z \(a night was missed; last good run 20261107T094100Z, 40 h ago\)/, line)
  end

  def test_the_red_line_stays_one_capped_line_whatever_the_receipt_holds
    write_receipt(AgentsBackup.failure_receipt("boom\n## forged header\e[31m " + ("x" * 5_000), now: NOW))
    line = AgentsBackup.session_line(@root, now: NOW)
    assert_operator line.length, :<=, AgentsBackup::SESSION_LINE_MAX
    refute_match(/[\n\e]/, line)
    assert_match(/no good run on record/, line)

    File.write(File.join(@root, "last-run.json"), "{not json")
    assert_match(/RED agents-backup: the receipt .* is unreadable/, AgentsBackup.session_line(@root, now: NOW))
  end

  # --- keys warmed by day -----------------------------------------------------------

  DAY = Time.new(2026, 11, 7, 13, 0, 0) # local early afternoon
  NIGHT = Time.new(2026, 11, 7, 3, 0, 0)

  def write_warm(at:, ok:, left_hours:)
    File.write(File.join(@root, "warm.json"),
               JSON.generate("at" => at.utc.iso8601, "ok" => ok, "keys_expire_at" => (at + (left_hours * 3600)).utc.iso8601))
  end

  def test_a_warm_is_due_by_day_when_the_keys_are_short_of_life
    refute AgentsBackup.warm_due?(File.join(@root, "absent"), now: DAY), "no backup on this Mac: nothing to warm"
    assert AgentsBackup.warm_due?(@root, now: DAY), "no warm on record: take one"
    refute AgentsBackup.warm_due?(@root, now: NIGHT), "never at night: 1Password cannot answer"

    write_warm(at: DAY - (30 * 3600), ok: true, left_hours: 168)
    refute AgentsBackup.warm_due?(@root, now: DAY), "138 hours left"
    write_warm(at: DAY - (100 * 3600), ok: true, left_hours: 168)
    assert AgentsBackup.warm_due?(@root, now: DAY), "68 hours left is under #{AgentsBackup::WARM_UNDER_HOURS}"
    write_warm(at: DAY - 3600, ok: false, left_hours: 10)
    refute AgentsBackup.warm_due?(@root, now: DAY), "an attempt an hour ago is not repeated yet"
  end

  def test_warm_records_each_field_and_the_soonest_expiry
    soon = NOW + 3600
    record = AgentsBackup.warm(@root, now: NOW) do |field|
      field == "endpoint" ? [:refreshed, soon] : [:fresh, NOW + 86_400]
    end
    assert record["ok"]
    assert_equal AgentsBackup::KEY_FIELDS, record["fields"].keys
    assert_equal "refreshed", record["fields"]["endpoint"]
    assert_equal soon.utc.iso8601, record["keys_expire_at"]
    assert_equal record, JSON.parse(File.read(File.join(@root, "warm.json")))
  end

  def test_a_failed_warm_near_expiry_shows_in_the_session_line
    write_receipt(good("20261107T094100Z").merge("last_good" => "20261107T094100Z"))
    AgentsBackup.warm(@root, now: NOW) { |_| [:failed, NOW + (20 * 3600)] }
    line = AgentsBackup.session_line(@root, now: NOW + 3600)
    assert_match(%r{\ARED agents-backup: the keys expire in 19 h and the day refresh failed \(run bin/agents-backup warm\)}, line)

    AgentsBackup.warm(@root, now: NOW) { |_| [:failed, NOW + (100 * 3600)] }
    assert_equal "", AgentsBackup.session_line(@root, now: NOW + 3600), "a failed warm with days of life left is not red yet"
  end

  # --- restore-all and compare ------------------------------------------------------

  # A fake rclone holding a bucket: source => { rel => content }. `copy` out of
  # current/<source> writes those files; anything that would write the bucket
  # is recorded in +writes+.
  class BucketShell
    attr_reader :calls

    def initialize(bucket, lsf_rc: 0)
      @bucket = bucket
      @lsf_rc = lsf_rc
      @calls = []
    end

    def call(argv, _env)
      @calls << argv
      case argv[1]
      when "lsf" then [@bucket.keys.map { |n| "#{n}/\n" }.join, @lsf_rc]
      when "copy"
        source = argv[2].delete_prefix("ab_crypt:current/")
        @bucket.fetch(source).each do |rel, content|
          FileUtils.mkdir_p(File.dirname(File.join(argv[3], rel)))
          File.write(File.join(argv[3], rel), content)
        end
        ["", 0]
      else ["", 0]
      end
    end
  end

  def test_restore_all_restores_every_source_the_bucket_holds_and_only_reads_it
    shell = BucketShell.new({ "agents" => { "epics/plan.md" => "x", "gone/old.md" => "y" }, "memory" => { "MEMORY.md" => "m" },
                              "../evil" => {} })
    out = File.join(Dir.mktmpdir("restore-all"), "state")
    result = AgentsBackup::Runner.new(env: {}, shell: shell, sources: { "agents" => @root }).restore_all(out)
    assert_equal %w[agents memory], result.keys, "every source in the bucket, also one this Mac no longer names"
    assert_equal({ "in_bucket" => true, "rclone_exit" => 0, "files" => 2 }, result["agents"])
    assert_equal "m", File.read(File.join(out, "memory/MEMORY.md"))
    assert_equal %w[lsf copy copy], shell.calls.map { |a| a[1] }, "a listing and one copy per source: nothing writes the bucket"
    shell.calls.select { |a| a[1] == "copy" }.each do |argv|
      assert argv[2].start_with?("ab_crypt:current/"), "the bucket is the copy's source"
      assert argv[3].start_with?(out), "the scratch folder is its destination"
    end
  ensure
    FileUtils.rm_rf(File.dirname(out)) if out
  end

  def test_restore_all_of_named_sources_says_which_the_bucket_does_not_hold
    shell = BucketShell.new({ "agents" => { "a.md" => "x" } })
    out = File.join(@root, "out-named")
    result = AgentsBackup::Runner.new(env: {}, shell: shell, sources: {}).restore_all(out, names: %w[agents dotfiles])
    assert result["agents"]["in_bucket"]
    refute result["dotfiles"]["in_bucket"], "added to the plan, not yet copied by a night run"
    assert_raises(ArgumentError) { AgentsBackup::Runner.new(env: {}, shell: shell, sources: {}).restore_all(File.join(@root, "o2"), names: %w[../x]) }
  end

  def test_restore_all_refuses_a_target_that_is_not_empty_or_touches_a_live_folder
    r = AgentsBackup::Runner.new(env: {}, shell: BucketShell.new({}), sources: { "agents" => @root, "dotfiles" => File.dirname(@root) })
    full = Dir.mktmpdir("restore-full")
    File.write(File.join(full, "a"), "x")
    link = File.join(Dir.mktmpdir("restore-link"), "link") # the live folder by another spelling
    File.symlink(@root, link)
    [full, @root, File.join(@root, "inside"), File.join(link, "inside"), File.dirname(@root), File.join(File.dirname(@root), ".zshrc")].each do |bad|
      error = assert_raises(ArgumentError, bad) { r.restore_all(bad) }
      assert_match(/not empty|overlaps the live folder/, error.message)
    end
    assert_empty r.instance_variable_get(:@shell).calls, "a refused target costs no rclone call"

    listing_down = AgentsBackup::Runner.new(env: {}, shell: BucketShell.new({}, lsf_rc: 3), sources: {})
    assert_raises(ArgumentError) { listing_down.restore_all(File.join(full, "new")) }
  ensure
    FileUtils.rm_rf(full) if full
  end

  def test_compare_matches_by_hash_and_separates_what_changed_after_the_backup
    live = File.join(@root, "live")
    restored = File.join(@root, "restored")
    { "same.md" => "same", "old-differs.md" => "live", "edited-today.md" => "new text", "old-missing.md" => "x",
      "made-today.md" => "x" }.each do |rel, content|
      FileUtils.mkdir_p(live)
      File.write(File.join(live, rel), content)
    end
    { "same.md" => "same", "old-differs.md" => "backup", "edited-today.md" => "old text", "deleted-since.md" => "x" }.each do |rel, content|
      FileUtils.mkdir_p(restored)
      File.write(File.join(restored, rel), content)
    end
    since = Time.now - 3600
    %w[same.md old-differs.md old-missing.md].each { |rel| File.utime(since - 86_400, since - 86_400, File.join(live, rel)) }

    # ctime cannot be set, so "older than the backup" is tested with a since in the future of every ctime.
    result = AgentsBackup.compare(live, restored, since: nil)
    assert_equal 5, result["planned"]
    assert_equal 1, result["match"]
    assert_equal %w[edited-today.md old-differs.md], result["differ"]
    assert_equal %w[made-today.md old-missing.md], result["missing"]
    assert_equal 4, result["restored"]
    assert_equal 1, result["extra"], "a file deleted since stays in current/"
    refute result["ok"]

    all_new = AgentsBackup.compare(live, restored, since: Time.now - 86_400 * 3)
    assert_equal [1, 2, 2], all_new.values_at("match", "changed_since", "new_since")
    assert all_new["ok"], "a file touched after the backup cannot match it and is not a failure"

    File.write(File.join(restored, "old-differs.md"), "live")
    File.write(File.join(restored, "edited-today.md"), "new text")
    %w[old-missing.md made-today.md].each { |rel| File.write(File.join(restored, rel), "x") }
    exact = AgentsBackup.compare(live, restored, since: nil)
    assert_equal 5, exact["match"]
    assert exact["ok"]
  end
end
