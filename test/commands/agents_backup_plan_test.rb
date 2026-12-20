# frozen_string_literal: true

# [integration] bin/agents-backup plan — the dry run an operator reads before a
# night: run as a process against temp source folders, it lists exactly the
# files a run would copy, per source, and reads no credential (there is no `op`
# or rclone call on this path: the fake op on PATH would record one).
#
# And `run` / `status` fail loud (task agent-backup-fails-loud): with a fake op
# that cannot read the item, `run` writes a red receipt and exits 1, and
# `status` exits 1 and says why. HOME is a temp folder, so the receipt and the
# secret cache are the test's own; nothing reaches R2.

require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "json"
require_relative "../support/session_env"

class AgentsBackupPlanTest < Minitest::Test
  SCRIPT = File.expand_path("../../bin/agents-backup", __dir__)

  def setup
    @tmp = Dir.mktmpdir("agents-backup-plan")
    @agents = File.join(@tmp, "agents")
    @memory = File.join(@tmp, "memory")
    @archive = File.join(@tmp, "memory-archive")
    { @agents => %w[epics/plan.md sessions/s.json atomic-capture/token.json harness-key.json .secret-cache/x.json tooling/a/bin/task],
      @memory => %w[MEMORY.md hub-entry-tokens.md .env],
      @archive => %w[2026-11-06/old-note.md github-tokens.json] }.each do |root, rels|
      rels.each do |rel|
        FileUtils.mkdir_p(File.dirname(File.join(root, rel)))
        File.write(File.join(root, rel), "x")
      end
    end
  end

  def teardown = FileUtils.rm_rf(@tmp)

  def env(path_prefix = nil)
    SessionEnv.neutralized(
      "AGENTS_BACKUP_AGENTS_DIR" => @agents, "AGENTS_BACKUP_MEMORY_DIR" => @memory,
      "AGENTS_BACKUP_MEMORY_ARCHIVE_DIR" => @archive,
      "AGENTS_BACKUP_COMMERCIAL_WELDING_LLC_DIR" => File.join(@tmp, "absent"),
      "HOME" => @tmp, "CLAUDE_PROJECTS_DIR" => @tmp, "MCR_OP_READS_LOG" => File.join(@tmp, "op-reads.log"),
      "OP_SERVICE_ACCOUNT_TOKEN" => "", "PATH" => [path_prefix, "/usr/bin:/bin", File.dirname(RbConfig.ruby)].compact.join(":")
    )
  end

  def plan(*args) = Open3.capture3(env, RbConfig.ruby, SCRIPT, "plan", *args)

  def test_plan_lists_the_expected_paths_and_no_secret
    out, err, status = plan
    assert status.success?, err
    listed = out.lines.map(&:strip).reject { |l| l.start_with?("#") }
    assert_equal %w[agents/epics/plan.md agents/sessions/s.json memory/MEMORY.md memory/hub-entry-tokens.md
                    memory-archive/2026-11-06/old-note.md], listed
    refute_match(/commercial-welding-llc/, out, "an absent optional source is not planned")
    assert_match(/# agents #{Regexp.escape(@agents)}: 2 file\(s\)/, out)
    assert_match(/# memory #{Regexp.escape(@memory)}: 2 file\(s\)/, out)
  end

  def test_plan_of_one_source_and_an_unknown_source
    out, _, status = plan("memory")
    assert status.success?
    refute_match(/agents\//, out)
    _, err, status = plan("nope")
    refute status.success?
    assert_match(/unknown source/, err)
  end

  # A fake op that cannot read anything, as on the 2026-11-07 and 12-06 nights.
  def failing_op_dir
    dir = File.join(@tmp, "fakebin")
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "op"), "#!/bin/sh\necho 'op: not signed in' >&2\nexit 1\n")
    File.chmod(0o755, File.join(dir, "op"))
    dir
  end

  def receipt_path = File.join(@tmp, ".agent-state-backup", "last-run.json")

  def test_a_failed_credential_read_leaves_a_red_receipt_and_status_exits_non_zero
    FileUtils.mkdir_p(File.dirname(receipt_path))
    File.write(receipt_path, JSON.generate("stamp" => "20261106T094100Z", "ok" => true, "sources" => {}, "collected" => []))

    _, err, status = Open3.capture3(env(failing_op_dir), RbConfig.ruby, SCRIPT, "run")
    refute status.success?, "a failed credential read exits non-zero"
    assert_match(/FAILED .*could not read access-key-id from r2\.mcritchie-agents-backup/, err)
    receipt = JSON.parse(File.read(receipt_path))
    refute receipt["ok"]
    assert_match(/could not read access-key-id/, receipt["reason"])
    assert_equal "20261106T094100Z", receipt["last_good"], "the last good stamp stays visible"

    out, err, status = Open3.capture3(env, RbConfig.ruby, SCRIPT, "status")
    refute status.success?, "status is red after a failed run"
    assert_match(/"ok": false/, out)
    assert_match(/FAILED .*could not read access-key-id/, err)
    assert_match(/last good run 20261106T094100Z/, err)
  end

  def test_a_dry_run_failure_exits_non_zero_and_writes_no_receipt
    _, err, status = Open3.capture3(env(failing_op_dir), RbConfig.ruby, SCRIPT, "run", "--dry-run")
    refute status.success?
    assert_match(/FAILED .*\(dry run\)/, err)
    refute File.exist?(receipt_path), "a dry run never moves status"
  end

  def test_status_is_green_for_a_fresh_good_run_and_red_when_stale
    FileUtils.mkdir_p(File.dirname(receipt_path))
    fresh = Time.now.utc.strftime("%Y%m%dT%H%M%SZ")
    File.write(receipt_path, JSON.generate("stamp" => fresh, "ok" => true, "sources" => {}, "collected" => []))
    out, err, status = Open3.capture3(env, RbConfig.ruby, SCRIPT, "status")
    assert status.success?, err
    assert_match(/agents-backup: ok #{fresh}/, out)

    old = (Time.now.utc - (40 * 3600)).strftime("%Y%m%dT%H%M%SZ")
    File.write(receipt_path, JSON.generate("stamp" => old, "ok" => true, "sources" => {}, "collected" => []))
    _, err, status = Open3.capture3(env, RbConfig.ruby, SCRIPT, "status")
    refute status.success?
    assert_match(/older than 36 hours/, err)
  end
end
