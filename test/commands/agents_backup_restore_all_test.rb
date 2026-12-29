# frozen_string_literal: true

# [integration] bin/agents-backup restore-all, compare and warm as processes
# (task backup-restores-whole-state). rclone and op are stand-ins on PATH: the
# fake rclone serves a "bucket" that is a plain folder and logs every call, so
# the tests can show that a restore only READS the bucket. HOME, the projects
# folder, the receipt and the secret cache are temp folders; nothing reaches R2
# or 1Password.

require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "json"
require "time"
require_relative "../support/session_env"

class AgentsBackupRestoreAllTest < Minitest::Test
  SCRIPT = File.expand_path("../../bin/agents-backup", __dir__)
  FAKE = "fake-backup-key-not-a-secret"

  def setup
    @tmp = Dir.mktmpdir("agents-backup-restore-all")
    @live = { "agents" => File.join(@tmp, "agents"), "memory" => File.join(@tmp, "memory"),
              "memory-archive" => File.join(@tmp, "memory-archive") }
    @bucket = File.join(@tmp, "bucket")
    { "agents" => %w[epics/plan.md sessions/s.json], "memory" => %w[MEMORY.md], "memory-archive" => %w[2026-11-06/old.md] }.each do |name, rels|
      rels.each do |rel|
        [File.join(@live[name], rel), File.join(@bucket, name, rel)].each do |path|
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, "#{name}/#{rel}")
        end
      end
    end
    # A file deleted on the Mac since: current/ still holds it.
    File.write(File.join(@bucket, "agents", "deleted-since.md"), "x")
    @bin = File.join(@tmp, "fakebin")
    FileUtils.mkdir_p(@bin)
    @rclone_log = File.join(@tmp, "rclone.log")
    @op_log = File.join(@tmp, "op.log")
    script("rclone", <<~SH)
      #!/bin/sh
      echo "$@" >> #{@rclone_log}
      case "$1" in
        obscure) echo obscured ;;
        lsf) case "$3" in ab_crypt:current/) ls #{@bucket} | sed 's|$|/|' ;; esac ;;
        copy) case "$2" in
                ab_crypt:current/*) mkdir -p "$3" && cp -R "#{@bucket}/${2#ab_crypt:current/}/." "$3" ;;
              esac ;;
      esac
      exit 0
    SH
    op_answers!
  end

  def teardown = FileUtils.rm_rf(@tmp)

  def script(name, body)
    File.write(File.join(@bin, name), body)
    File.chmod(0o755, File.join(@bin, name))
  end

  def op_answers! = script("op", "#!/bin/sh\necho \"$1 $2\" >> #{@op_log}\nprintf '%s' '#{FAKE}'\n")
  def op_fails! = script("op", "#!/bin/sh\necho \"$1 $2\" >> #{@op_log}\nexit 1\n")
  def op_calls = File.exist?(@op_log) ? File.readlines(@op_log).size : 0
  def rclone_calls = File.exist?(@rclone_log) ? File.readlines(@rclone_log).map(&:split) : []
  def receipts = File.join(@tmp, ".agent-state-backup")
  def cache = File.join(@tmp, ".secret-cache")

  def env
    absent = File.join(@tmp, "absent")
    optional = %w[COMMERCIAL_WELDING_LLC MEMORY_PROJECTS CLAUDE_CONFIG CODEX_CONFIG MSAA_NOTES DOTFILES]
    SessionEnv.neutralized(
      optional.to_h { |n| ["AGENTS_BACKUP_#{n}_DIR", absent] }.merge(
        "AGENTS_BACKUP_AGENTS_DIR" => @live["agents"], "AGENTS_BACKUP_MEMORY_DIR" => @live["memory"],
        "AGENTS_BACKUP_MEMORY_ARCHIVE_DIR" => @live["memory-archive"],
        "HOME" => @tmp, "CLAUDE_PROJECTS_DIR" => @tmp, "MCR_OP_READS_LOG" => File.join(@tmp, "op-reads.log"),
        "MCR_SECRET_CACHE_DIR" => nil, "MCR_SHARED_SECRET_ITEMS" => nil, "AGENTS_BACKUP_RECEIPT_DIR" => nil,
        "MCR_OP_DEADLINE" => "5", "OP_SERVICE_ACCOUNT_TOKEN" => "",
        "PATH" => [@bin, "/usr/bin:/bin", File.dirname(RbConfig.ruby)].join(":")
      )
    )
  end

  def cli(*args)
    out, err, status = Open3.capture3(env, RbConfig.ruby, SCRIPT, *args)
    refute_includes out + err, FAKE, "a key value reached the output"
    [out, err, status]
  end

  # ── restore-all ────────────────────────────────────────────────────────────

  def test_restore_all_into_an_empty_folder_matches_the_source_and_only_reads_the_bucket
    out_dir = File.join(@tmp, "scratch", "state")
    out, err, status = cli("restore-all", "--to", out_dir, "--verify")
    assert status.success?, err + out
    assert_match(/restored 3 source\(s\), 5 file\(s\), to #{Regexp.escape(out_dir)}/, out)
    assert_equal "agents/epics/plan.md", File.read(File.join(out_dir, "agents/epics/plan.md"))
    assert_match(/agents: ok: 2 live, 3 restored, 2 match by SHA-256, .* 0 differ, 0 missing, 1 kept in the backup/, out)
    assert_match(/compare ok: .*"planned":4,"match":4/, out)
    assert_match(%r{belongs at #{Regexp.escape(@live['memory'])}}, out, "the report says where each source goes")

    verbs = rclone_calls.map(&:first)
    assert_equal %w[copy copy copy lsf obscure obscure], verbs.sort
    rclone_calls.select { |a| a.first == "copy" }.each do |argv|
      assert argv[1].start_with?("ab_crypt:current/"), "the bucket is only ever the source: #{argv.join(' ')}"
      assert argv[2].start_with?(out_dir)
    end
    assert_equal "memory/MEMORY.md", File.read(File.join(@live["memory"], "MEMORY.md")), "the live folders are untouched"
  end

  def test_restore_all_refuses_a_used_or_live_target_before_any_credential_read
    used = File.join(@tmp, "used")
    FileUtils.mkdir_p(used)
    File.write(File.join(used, "keep.md"), "mine")
    [used, @live["agents"], File.join(@live["memory"], "sub")].each do |bad|
      _, err, status = cli("restore-all", "--to", bad)
      refute status.success?
      assert_match(/(not empty|overlaps the live folder).* NOTHING was restored/, err)
    end
    assert_equal "mine", File.read(File.join(used, "keep.md"))
    assert_equal 0, op_calls, "a refused target reads no credential"
    assert_empty rclone_calls
  end

  def test_restore_all_of_a_source_no_run_has_copied_yet_fails_and_says_so
    out, err, status = cli("restore-all", "memory", "dotfiles", "--to", File.join(@tmp, "partial"))
    refute status.success?
    assert_match(/dotfiles: NOT in the bucket/, out)
    assert_match(/memory: restored 1 file/, out)
    assert_match(/restore-all FAILED for dotfiles/, err)
  end

  # ── compare ────────────────────────────────────────────────────────────────

  def test_compare_fails_on_a_file_that_differs_and_passes_one_touched_after_the_backup
    out_dir = File.join(@tmp, "state")
    cli("restore-all", "--to", out_dir)
    File.write(File.join(out_dir, "memory/MEMORY.md"), "rotted in the bucket")
    out, _, status = cli("compare", "--to", out_dir)
    refute status.success?, "with no good run on record every difference counts"
    assert_match(/memory: MISMATCH: .* 1 differ/, out)
    assert_match(/differs: MEMORY.md/, out)

    # The same difference, on a file touched after the last good run: expected.
    FileUtils.mkdir_p(receipts)
    stamp = (Time.now.utc - 86_400).strftime("%Y%m%dT%H%M%SZ")
    File.write(File.join(receipts, "last-run.json"), JSON.generate("stamp" => stamp, "ok" => true, "last_good" => stamp))
    out, err, status = cli("compare", "--to", out_dir)
    assert status.success?, err + out
    assert_match(/memory: ok: .* 1 changed and 0 new since the backup, 0 differ/, out)
  end

  # ── warm, and the night run it protects ───────────────────────────────────

  def expire_cached_keys!
    Dir.glob(File.join(cache, "item.r2.mcritchie-agents-backup.*.json")).each do |path|
      data = JSON.parse(File.read(path))
      File.write(path, JSON.generate(data.merge("expires_at" => (Time.now.utc - 3600).iso8601)))
    end
  end

  def test_warm_reads_each_key_once_then_costs_nothing_until_they_are_short
    out, err, status = cli("warm")
    assert status.success?, err
    assert_match(/keys warm \(access-key-id refreshed, .*crypt-salt refreshed\)/, out)
    assert_equal 5, op_calls
    warm = JSON.parse(File.read(File.join(receipts, "warm.json")))
    assert warm["ok"]
    assert_operator Time.iso8601(warm["keys_expire_at"]), :>, Time.now + (6 * 86_400)
    refute_includes File.read(File.join(receipts, "warm.json")), FAKE

    out, = cli("warm")
    assert_match(/access-key-id fresh/, out)
    assert_equal 5, op_calls, "seven days of life: a second warm reads nothing"
  end

  def test_a_failed_warm_keeps_the_copies_and_the_night_run_still_backs_up
    cli("warm")
    expire_cached_keys!
    op_fails!
    _, err, status = cli("warm")
    refute status.success?
    assert_match(/warm FAILED \(access-key-id failed.*the old copies stay/, err)
    refute JSON.parse(File.read(File.join(receipts, "warm.json")))["ok"]
    assert_equal 5, Dir.glob(File.join(cache, "item.r2.mcritchie-agents-backup.*.json")).size, "no copy was dropped"

    # 03:41, the Mac just woke, 1Password does not answer, the copies are past their date.
    out, err, status = cli("run")
    assert status.success?, "the run uses the copies on disk: #{err}"
    assert_match(/agents-backup: ok /, out)
    assert JSON.parse(File.read(File.join(receipts, "last-run.json")))["ok"]
  end

  def test_a_night_run_with_no_copy_at_all_and_no_1password_is_still_red
    op_fails!
    _, err, status = cli("run")
    refute status.success?
    assert_match(/could not read access-key-id/, err)
  end
end
