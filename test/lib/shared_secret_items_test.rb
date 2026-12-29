# frozen_string_literal: true

# [unit] config/shared_secret_items.yml and SecretCache.read_ref: shared items
# are served from the secret cache; 1Password is read on a miss or an expiry.
# A tmpdir cache and read log under the armed sandbox; a stub `op` that prints
# FAKE values and logs argv words, never env; every *_TOKEN leaves ENV.
#
#   ruby -Itest test/lib/shared_secret_items_test.rb

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "yaml"
require_relative "../../bin/lib/secret_cache"

class SharedSecretItemsTest < Minitest::Test
  REAL_CONFIG = File.expand_path("../../config/shared_secret_items.yml", __dir__)
  SECRET_BIN = File.expand_path("../../bin/secret", __dir__)
  FAKE = "fake-shared-value-not-a-secret"
  WEBHOOK = "op://studio-agents/discord.webhooks/release-notes-webhook"

  def setup
    OpMeter.reset_hang!
    @saved_tokens = ENV.to_h.select { |k, _| k.include?("TOKEN") }
    @saved_tokens.each_key { |k| ENV.delete(k) }
    @root = Dir.mktmpdir("shared-secret-items")
    @op_log = File.join(@root, "op-calls.log")
    @reads_log = File.join(@root, "op-reads.log")
    @op = File.join(@root, "op")
    File.write(@op, "#!/bin/sh\necho \"$1 $2\" >> #{@op_log}\nprintf '%s' '#{FAKE}'\n")
    File.chmod(0o755, @op)
  end

  def teardown
    FileUtils.rm_rf(@root)
    @saved_tokens.each { |k, v| ENV[k] = v }
  end

  def env(extra = {})
    { "CLAUDE_PROJECTS_DIR" => @root, "TASK_USAGE_SANDBOX" => "1", "MCR_SECRET_CACHE_DIR" => nil,
      "MCR_OP_READS_LOG" => @reads_log, "MCR_OP_DEADLINE" => "5", "SECRET_OP_BIN" => @op,
      "MCR_SHARED_SECRET_ITEMS" => nil, "MCR_OP_VAULT_AGENT" => nil, "MCR_OP_VAULT_ADMIN" => nil,
      "OP_SERVICE_ACCOUNT_TOKEN" => nil }.merge(extra)
  end

  def op_calls
    File.exist?(@op_log) ? File.readlines(@op_log) : []
  end

  def refute_leaks(*texts)
    blob = (texts + [File.exist?(@reads_log) ? File.read(@reads_log) : ""]).join("\n")
    refute_includes blob, FAKE, "a value reached output or the read log"
  end

  # ── the config ─────────────────────────────────────────────────────────────

  def test_unit_the_real_config_loads_and_names_no_admin_vault
    entries = SecretCache.shared_item_entries!(env)
    refute_empty entries
    entries.each do |name, meta|
      assert_equal "#{meta['item']}.#{meta['field']}", name, "an entry is named <item>.<field>"
      assert_equal "op-item", meta["kind"]
      refute SecretCache.admin_entry?(meta, env), "#{name} is fed from an admin vault"
      assert_operator meta["lifetime_seconds"], :>, meta["refresh_window_seconds"]
    end
    %w[discord.webhooks r2.mcritchie-agents-backup].each do |item|
      assert(entries.values.any? { |m| m["item"] == item }, "#{item} is a shared item")
    end
    # The Google service-account keys stay off disk until Alex McRitchie approves.
    %w[google.industries.agents gmail.studio.agents].each do |item|
      refute(entries.values.any? { |m| m["item"] == item }, "#{item} must not be cached")
    end
  end

  def test_unit_an_admin_vault_item_is_refused_at_load
    bad = File.join(@root, "bad.yml")
    File.write(bad, YAML.dump("items" => { "x.y" => { "item" => "x", "field" => "y", "lane" => "deployer",
                                                       "lifetime" => "1d" } }))
    error = assert_raises(SecretCache::ConfigError) { SecretCache.shared_item_entries!(env("MCR_SHARED_SECRET_ITEMS" => bad)) }
    assert_match(/admin vault/, error.message)
    assert_empty SecretCache.shared_item_entries(env("MCR_SHARED_SECRET_ITEMS" => bad)), "the lenient read caches nothing"
  end

  # ── read_ref ───────────────────────────────────────────────────────────────

  def test_unit_a_shared_item_is_read_once_then_served_from_the_cache
    e = env
    3.times { assert_equal FAKE, SecretCache.read_ref(WEBHOOK, via: "test", env: e) }

    assert_equal 1, op_calls.size, "one read fills the cache; the rest cost 1Password nothing"
    assert_equal ["read op://studio-agents/discord.webhooks/release-notes-webhook\n"], op_calls
    rows = OpMeter.records(env: e)
    assert_equal 2, rows.count { |r| r["action"] == "cache-hit" }
    assert File.file?(File.join(@root, ".secret-cache", "item.discord.webhooks.release-notes-webhook.json"))
    refute_leaks(rows.to_s)
  end

  def test_unit_an_expired_copy_reads_1password_again
    e = env
    SecretCache.read_ref(WEBHOOK, via: "test", env: e, now: Time.now - (8 * 86_400))
    assert_equal FAKE, SecretCache.read_ref(WEBHOOK, via: "test", env: e)
    assert_equal 2, op_calls.size
  end

  def test_unit_a_ref_no_entry_names_is_read_every_time_and_never_stored
    e = env
    2.times { SecretCache.read_ref("op://studio-agents/x.studio.agents/api-key", via: "test", env: e) }
    assert_equal 2, op_calls.size
    refute(Dir.glob(File.join(@root, ".secret-cache", "item.*")).any?, "nothing stored")
  end

  def test_unit_an_armed_run_with_no_pinned_folder_reads_without_the_cache
    e = env("CLAUDE_PROJECTS_DIR" => nil)
    assert_equal FAKE, SecretCache.read_ref(WEBHOOK, via: "test", env: e.merge("MCR_OP_READS_LOG" => @reads_log))
    assert_equal 1, op_calls.size
    refute File.exist?(File.join(@root, ".secret-cache")), "the operator's folder is never reached from a test"
  end

  # ── stale_ok and warm_item (task backup-restores-whole-state) ──────────────

  def fail_op! = File.write(@op, "#!/bin/sh\necho \"$1 $2\" >> #{@op_log}\nexit 1\n")

  NAME = "discord.webhooks.release-notes-webhook"

  # The night run: 1Password does not answer and the copy is past its date.
  def test_unit_stale_ok_serves_the_expired_copy_only_when_1password_fails
    e = env
    SecretCache.read_ref(WEBHOOK, via: "test", env: e, now: Time.now - (8 * 86_400))
    fail_op!
    assert_nil SecretCache.read_ref(WEBHOOK, via: "test", env: e), "the default read never serves an expired copy"
    assert_equal FAKE, SecretCache.read_ref(WEBHOOK, via: "test", env: e, stale_ok: true)
    assert_equal 1, OpMeter.records(env: e).count { |r| r["action"] == "cache-stale" }
    refute_leaks(OpMeter.records(env: e).to_s)

    SecretCache.delete(SecretCache.value_file(NAME), env: e) # a rotation's `forget`
    assert_nil SecretCache.read_ref(WEBHOOK, via: "test", env: e, stale_ok: true), "a forgotten copy is gone"
  end

  def test_unit_warm_item_reads_only_when_the_copy_is_short_of_life
    e = env
    now = Time.now
    SecretCache.read_ref(WEBHOOK, via: "test", env: e, now: now) # 7 days of life
    state, expires = SecretCache.warm_item(NAME, under: 72 * 3600, via: "test", env: e, now: now + 86_400)
    assert_equal :fresh, state
    assert_in_delta (now + (7 * 86_400)).to_f, expires.to_f, 2
    assert_equal 1, op_calls.size, "a copy with life left costs no read"

    state, expires = SecretCache.warm_item(NAME, under: 72 * 3600, via: "test", env: e, now: now + (5 * 86_400))
    assert_equal :refreshed, state
    assert_in_delta (now + (12 * 86_400)).to_f, expires.to_f, 2
    assert_equal 2, op_calls.size
    assert_equal [:unknown, nil], SecretCache.warm_item("no.such.entry", under: 1, via: "test", env: e)
  end

  def test_unit_a_failed_warm_keeps_the_old_copy_and_records_the_failure
    e = env
    now = Time.now
    SecretCache.read_ref(WEBHOOK, via: "test", env: e, now: now)
    fail_op!
    state, expires = SecretCache.warm_item(NAME, under: 72 * 3600, via: "test", env: e, now: now + (5 * 86_400))
    assert_equal :failed, state
    assert_in_delta (now + (7 * 86_400)).to_f, expires.to_f, 2, "the old expiry is reported"
    assert_equal FAKE, SecretCache.cached_item(NAME, env: e, now: now + (5 * 86_400)), "the copy that still works stays"
    assert SecretCache.entry(NAME, e)["last_refresh_failed_at"]
  end

  def test_unit_a_failed_read_is_nil_and_stores_nothing
    File.write(@op, "#!/bin/sh\necho \"$1 $2\" >> #{@op_log}\nexit 1\n")
    assert_nil SecretCache.read_ref(WEBHOOK, via: "test", env: env)
    refute(Dir.glob(File.join(@root, ".secret-cache", "item.*")).any?)
  end

  def test_unit_a_hung_read_is_killed_at_the_deadline_once
    File.write(@op, "#!/bin/sh\necho \"$1 $2\" >> #{@op_log}\nexec sleep 30\n")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_nil SecretCache.read_ref(WEBHOOK, via: "test", env: env, deadline: 0.5)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
    assert_equal 1, op_calls.size, "one attempt: the read already bypasses the op cache"
  end

  # ── bin/secret: the Discord webhooks by hand ───────────────────────────────

  def secret_process(*args, e)
    scrub = ENV.keys.select { |k| k.include?("TOKEN") }.to_h { |k| [k, nil] }
    Open3.capture3(scrub.merge(e).merge("MCR_SOUL" => nil), SECRET_BIN, *args)
  end

  def test_unit_bin_secret_serves_a_discord_webhook_from_the_cache
    e = env
    2.times do
      out, err, status = secret_process("studio-agents", "discord.webhooks", "release-notes-webhook", e)
      assert status.success?, err
      assert_equal FAKE, out
      refute_includes err, FAKE
    end
    assert_equal 1, op_calls.size, "the second read is a cache hit (and no whoami is spent)"
    refute_leaks
  end
end
