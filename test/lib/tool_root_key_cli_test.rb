# frozen_string_literal: true

# [unit] bin/tool-root-key (bin/lib/tool_root_key.rb): create and rotate a soul's
# root key. The key goes to `op` on stdin and to the hub as a digest; it is never
# an argument and never printed. Nothing runs without --yes-alex-approved.
#
# The `op` binary and the hub are both stubbed (ToolSessionSandbox); every value
# here is fake.
#
#   ruby -Itest test/lib/tool_root_key_cli_test.rb

require "minitest/autorun"
require "stringio"
require "digest"
require_relative "../../bin/lib/tool_root_key"
require_relative "../support/tool_session_sandbox"

class ToolRootKeyCliTest < Minitest::Test
  include ToolSessionSandbox

  NEW_KEY = "mtrk_FAKE-new-root-key-not-a-secret"
  ADMIN = "FAKE-ADMIN-SESSION-TOKEN"
  YES = "--yes-alex-approved"

  def setup
    sandbox_setup
    @hub_calls = []
    @hub_digest = nil
    @hub_sessions = 3
    @hub_fails = false
  end

  def teardown = sandbox_teardown

  # A hub that keeps one digest per soul, as Api::V1::ToolRootKeysController does.
  def hub
    lambda do |method, path, body, token|
      @hub_calls << [method, path, body, token]
      next [403, { "error" => "this endpoint needs an admin session" }] unless token == ADMIN
      next [500, { "error" => "boom" }] if @hub_fails && method == "POST"

      case [method, path]
      when ["GET", "/api/v1/tool_root_keys/hank"]
        @hub_digest ? [200, { "data" => { "soul" => "hank", "digest" => @hub_digest } }] : [404, { "error" => "none" }]
      when ["POST", "/api/v1/tool_root_keys"]
        next [409, { "error" => "exists" }] if @hub_digest

        @hub_digest = body["digest"]
        [201, { "data" => { "soul" => "hank", "digest" => @hub_digest } }]
      when ["POST", "/api/v1/tool_root_keys/rotate"]
        @hub_digest = body["digest"]
        [200, { "data" => { "soul" => "hank", "digest" => @hub_digest, "revoked_sessions" => @hub_sessions } }]
      end
    end
  end

  def run_cli(*argv, env: {}, op: stub_op)
    out = StringIO.new
    err = StringIO.new
    code = ToolRootKeyCli.new(argv, env: sandbox_env(op, { "AGENT_ADMIN_SESSION_TOKEN" => ADMIN }.merge(env)),
                                    out: out, err: err, http: hub, key: -> { NEW_KEY }).run
    [code, out.string, err.string]
  end

  def digest(key) = Digest::SHA256.hexdigest(key)

  def assert_no_secret(*texts)
    (texts + [op_calls.join("\n"), every_other_file_text, @hub_calls.map { |c| c[0..2] }.inspect]).each do |text|
      [NEW_KEY, FAKE_ROOT_KEY, FAKE_ACCOUNT_TOKEN, ADMIN].each { |secret| refute_includes text, secret }
    end
  end

  # ---- the approval ----------------------------------------------------------

  def test_unit_without_the_flag_it_prints_the_plan_and_does_nothing
    %w[create rotate].each do |verb|
      code, out, = run_cli(verb, "hank")

      assert_equal 1, code
      assert_includes out, "tool-root-key #{verb} hank will:"
      assert_includes out, "the Commercial Welding 1Password account, vault Dev, item \"CW Studio Tooling Key\", field credential"
      assert_includes out, "https://hub.test"
      assert_includes out, "Nothing was done"
      assert_includes out, "Alex McRitchie's yes"
    end
    assert_empty op_calls, "no 1Password call"
    assert_empty @hub_calls, "no hub call"
    assert_nil filed_key
  end

  # ---- create ------------------------------------------------------------------

  def test_unit_create_files_the_key_on_stdin_records_its_digest_and_reads_it_back
    code, out, err = run_cli("create", "hank", YES)

    assert_equal 0, code, err
    assert_equal NEW_KEY, filed_key, "the stub received the key on stdin"
    assert_equal digest(NEW_KEY), @hub_digest, "the hub holds the digest"
    assert_equal ["POST", "/api/v1/tool_root_keys", { "soul" => "hank", "digest" => digest(NEW_KEY) }, ADMIN], @hub_calls[1]
    create = op_calls.find { |line| line.start_with?("item create") }
    assert_equal "item create --category API Credential --vault Dev --title #{ITEM} - notesPlain=A test note. token=cw-fake", create
    assert_includes out, "tool-root-key create hank will:", "the plan prints first"
    assert_includes out, "check: 1Password and the hub hold the same root key for hank (digest #{digest(NEW_KEY)[0, 12]}…)"
    assert_no_secret(out, err)
  end

  def test_unit_create_refuses_when_either_side_already_holds_a_key
    File.write(@item_file, FAKE_ROOT_KEY)
    code, _, err = run_cli("create", "hank", YES)
    assert_equal 1, code
    assert_includes err, "already in 1Password"
    assert_equal FAKE_ROOT_KEY, filed_key

    File.delete(@item_file)
    @hub_digest = digest(FAKE_ROOT_KEY)
    code, _, err = run_cli("create", "hank", YES)
    assert_equal 1, code
    assert_includes err, "already holds a live root key"
    assert_nil filed_key
    assert_empty @hub_calls.select { |call| call[0] == "POST" }
  end

  # ---- rotate ------------------------------------------------------------------

  def test_unit_rotate_replaces_the_value_and_the_hub_revokes_the_old_key_and_its_sessions
    File.write(@item_file, FAKE_ROOT_KEY)
    @hub_digest = digest(FAKE_ROOT_KEY)

    code, out, err = run_cli("rotate", "hank", YES)

    assert_equal 0, code, err
    assert_equal NEW_KEY, filed_key
    assert_equal digest(NEW_KEY), @hub_digest
    assert_includes @hub_calls.map { |c| c[0..1] }, ["POST", "/api/v1/tool_root_keys/rotate"]
    assert_includes out, "3 live session(s) revoked"
    assert_includes out, "check: 1Password and the hub hold the same root key"
    assert_equal "credential,notesPlain", File.read("#{@item_file}.fields"), "the edit pipes the whole item back, one field changed"
    assert_equal "item edit #{ITEM} --vault Dev token=cw-fake", op_calls.find { |line| line.start_with?("item edit") }
    assert_no_secret(out, err)
  end

  def test_unit_rotate_heals_a_create_the_hub_never_recorded
    @hub_fails = true
    code, _, err = run_cli("create", "hank", YES)
    assert_equal 1, code
    assert_includes err, "1Password now holds a key the hub does not know"
    assert_includes err, "bin/tool-root-key rotate hank #{YES}"
    assert_equal NEW_KEY, filed_key

    @hub_fails = false
    code, out, = run_cli("rotate", "hank", YES)
    assert_equal 0, code
    assert_equal digest(filed_key), @hub_digest
    assert_includes out, "check: 1Password and the hub hold the same root key"
  end

  def test_unit_rotate_with_no_item_to_replace_writes_nothing
    code, _, err = run_cli("rotate", "hank", YES)

    assert_equal 1, code
    assert_includes err, "could not be read from 1Password"
    assert_empty @hub_calls.select { |call| call[0] == "POST" }
  end

  # ---- what stops it before any write ---------------------------------------------

  def test_unit_no_admin_login_stops_before_any_write
    code, _, err = run_cli("create", "hank", YES, env: { "AGENT_ADMIN_SESSION_TOKEN" => nil })

    assert_equal 1, code
    assert_includes err, "no admin login is held"
    assert_empty op_calls
    assert_nil filed_key
  end

  def test_unit_a_refused_1password_write_never_reaches_the_hub
    code, _, err = run_cli("create", "hank", YES, op: stub_op(:refusing))

    assert_equal 1, code
    assert_includes err, "1Password refused"
    assert_empty @hub_calls.select { |call| call[0] == "POST" }
    assert_no_secret(err)
  end

  def test_unit_a_soul_with_no_tool_or_no_key_location_is_refused
    code, _, err = run_cli("create", "mack", YES)

    assert_equal 1, code
    assert_includes err, "names no tool_root_key"
    assert_equal 3, run_cli("create")[0]
    assert_equal 3, run_cli("delete", "hank")[0]
    assert_equal 3, run_cli("create", "hank", YES, "--bogus")[0], "an argument it does not know is refused"
    assert_equal 3, run_cli("rotate", "hank", "--help", YES)[0]
    assert_empty op_calls
    assert_nil filed_key
  end

  # ---- check -------------------------------------------------------------------

  def test_unit_check_is_read_only_and_names_a_mismatch_by_digest_prefix
    File.write(@item_file, FAKE_ROOT_KEY)
    @hub_digest = digest(FAKE_ROOT_KEY)
    code, out, = run_cli("check", "hank")
    assert_equal 0, code
    assert_includes out, "hold the same root key"

    @hub_digest = digest("another")
    code, out, err = run_cli("check", "hank")
    assert_equal 1, code
    assert_includes err, "MISMATCH"
    assert_equal FAKE_ROOT_KEY, filed_key
    assert_empty @hub_calls.select { |call| call[0] == "POST" }
    assert_empty op_calls.grep(/item (create|edit)/)
    assert_no_secret(out, err)
  end

  # ---- the real config ------------------------------------------------------------

  def test_unit_the_real_secret_set_puts_hanks_key_in_the_commercial_welding_dev_vault
    cfg = SoulSecrets.config("MCR_SOUL_SECRET_SETS" => File.expand_path("../../config/soul_secret_sets.yml", __dir__))
    manifest, entry = SoulSecrets.root_key_location("hank", cfg)

    assert_equal ["Dev", "credential"], [entry["vault"], entry["fields"].first]
    assert_equal ["OP_CW_SERVICE_ACCOUNT_TOKEN", "~/.zprofile.cw", "Commercial Welding", true],
                 [manifest.dig("service_account", "token_env"), manifest["profile"], manifest["account"], manifest["own_account"]]
    script = File.read(File.expand_path("../../bin/lib/tool_root_key.rb", __dir__)) + File.read(File.expand_path("../../bin/lib/tool_session.rb", __dir__))
    refute_match(/zprofile\.cw|OP_CW_|"Dev"|Commercial Welding/, script, "the account and the vault are the set's, not a literal in the script")
  end

  def test_unit_a_root_key_location_must_name_a_lane_or_a_vault_with_its_token
    base = { "item" => "x", "field" => "credential" }
    assert_raises(SoulSecrets::ConfigError) { SoulSecrets.validate_root_key!("hank", base.dup) }
    assert_raises(SoulSecrets::ConfigError) { SoulSecrets.validate_root_key!("hank", base.merge("vault" => "Dev")) }
    assert_raises(SoulSecrets::ConfigError) { SoulSecrets.validate_root_key!("hank", base.merge("lane" => "agent", "vault" => "Dev")) }
    assert_raises(SoulSecrets::ConfigError) { SoulSecrets.validate_root_key!("hank", base.merge("lane" => "deployer")) }
    assert_equal OpVaults.lane(:agent)[:default_vault],
                 SoulSecrets.validate_root_key!("mack", base.merge("lane" => "agent"), {})["vault"]
  end
end
