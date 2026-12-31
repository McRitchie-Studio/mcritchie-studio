# frozen_string_literal: true

# [unit] bin/lib/tool_session.rb and bin/tool-session: a tool mints a session with
# its soul's root key, keeps it until it expires, and on a refusal either mints
# again and retries ONCE or stops with the fix. No token and no key is printed.
#
# A tmpdir cache, a stub `op` with FAKE values and a stub hub (ToolSessionSandbox).
#
#   ruby -Itest test/lib/tool_session_client_test.rb

require "minitest/autorun"
require "stringio"
require "time"
require_relative "../../bin/lib/tool_session"
require_relative "../support/tool_session_sandbox"
load File.expand_path("../../bin/tool-session", __dir__)

class ToolSessionClientTest < Minitest::Test
  include ToolSessionSandbox

  Answer = Struct.new(:code, :body)
  NOW = Time.utc(2026, 12, 30, 18, 0, 0)

  def setup
    sandbox_setup
    @mints = []
    @now = NOW
  end

  def teardown = sandbox_teardown

  # A hub that mints: each call records the headers it saw and answers a new token.
  def minting_hub
    lambda do |url, headers, body|
      @mints << { url: url, headers: headers, body: body }
      n = @mints.size
      [201, JSON.generate("token" => "FAKE-SESSION-TOKEN-#{n}",
                          "session" => { "slug" => "sess-#{n}", "soul" => "hank", "tool" => body["tool"],
                                         "scope" => "cw:prospect_intake", "app" => "commercial-welding",
                                         "caller" => body["caller"], "expires_at" => (@now + 3600).iso8601,
                                         "label" => "hank · #{body['tool']} · cw:prospect_intake · 1 hour" })]
    end
  end

  def refusing_hub(status, code)
    ->(*) { [status, JSON.generate("error" => "no", "code" => code)] }
  end

  def client(post: minting_hub, env: sandbox_env, tool: "email-to-prospect", caller: "the test")
    ToolSession::Client.new(soul: "hank", tool: tool, caller: caller, env: env, post: post, now: -> { @now })
  end

  def refusal(code, status = 401) = Answer.new(status.to_s, JSON.generate("error" => "refused", "code" => code))

  def filed!(key = FAKE_ROOT_KEY) = File.write(@item_file, key)

  # ---- the mint ---------------------------------------------------------------

  def test_unit_a_mint_presents_the_root_key_read_with_the_souls_own_account_and_keeps_the_session
    filed!
    token = client.token

    assert_equal "FAKE-SESSION-TOKEN-1", token
    mint = @mints.fetch(0)
    assert_equal "https://hub.test/api/v1/tool_sessions", mint[:url]
    assert_equal "Bearer #{FAKE_ROOT_KEY}", mint[:headers]["Authorization"]
    assert_equal({ "tool" => "email-to-prospect", "caller" => "the test" }, mint[:body])
    assert_equal ["item get #{ITEM} --vault Dev --format json token=cw-fake"], op_calls,
                 "the vault and the account's token come from the soul's secret set"

    kept = Dir.glob(File.join(@root, ".secret-cache", "hank", "tool-session.*.json"))
    assert_equal 1, kept.size
    assert_equal 0o600, File.stat(kept.first).mode & 0o777
    assert_equal 0o700, File.stat(File.dirname(kept.first)).mode & 0o777
    refute_includes File.read(kept.first), FAKE_ROOT_KEY, "the root key is never kept"
  end

  def test_unit_a_kept_session_is_reused_until_a_minute_before_it_expires
    filed!
    subject = client
    subject.token
    @now = NOW + 3600 - 61
    assert_equal "FAKE-SESSION-TOKEN-1", subject.token
    assert_equal 1, @mints.size
    assert_equal 1, op_calls.size, "a kept session costs no 1Password read"

    @now = NOW + 3600 - 59
    assert_equal "FAKE-SESSION-TOKEN-2", subject.token
    assert_equal 2, @mints.size
  end

  def test_unit_a_kept_session_is_not_served_to_another_tool_or_another_hub
    filed!
    client.token

    assert_nil client(tool: "lead-validation-sweep").kept
    assert_nil client(env: sandbox_env(stub_op, "TOOL_SESSION_HUB_URL" => "https://other.test")).kept
    refute_nil client.kept
  end

  def test_unit_the_accounts_token_in_the_environment_wins_over_the_profile_file
    filed!
    File.write(@profile, "export OP_CW_SERVICE_ACCOUNT_TOKEN=stale-token-in-file\n")
    client(env: sandbox_env(stub_op, "OP_CW_SERVICE_ACCOUNT_TOKEN" => FAKE_ACCOUNT_TOKEN)).token

    assert_equal 1, @mints.size
  end

  def test_unit_without_the_accounts_token_it_stops_and_never_falls_back_to_the_shared_one
    filed!
    File.write(@profile, "export SOMETHING_ELSE=1\n")
    error = assert_raises(ToolSession::Refused) do
      client(env: sandbox_env(stub_op, "OP_SERVICE_ACCOUNT_TOKEN" => "the-shared-agent-token")).token
    end

    assert_equal "root_key_unreadable", error.code
    assert_includes error.message, "OP_CW_SERVICE_ACCOUNT_TOKEN"
    assert_includes error.message, "Commercial Welding"
    assert_empty op_calls
    assert_empty @mints
  end

  def test_unit_each_mint_refusal_stops_with_its_code_and_the_fix
    filed!
    { [401, "bad_root_key"] => "tool-root-key", [403, "tool_not_registered"] => "config/tools.yml" }.each do |(status, code), fix|
      error = assert_raises(ToolSession::Refused) { client(post: refusing_hub(status, code)).token }
      assert_equal code, error.code
      assert_includes error.message, fix
    end
  end

  def test_unit_an_unreachable_hub_stops_and_says_so
    filed!
    down = ->(*) { raise Errno::ECONNREFUSED }
    [down, ->(*) { [503, "<html>"] }].each do |post|
      error = assert_raises(ToolSession::Refused) { client(post: post).token }
      assert_equal "hub_unreachable", error.code
      assert_includes error.message, "could not be reached"
    end
  end

  # ---- #call: retry once, or stop -----------------------------------------------

  def test_unit_a_session_that_ended_is_forgotten_minted_again_and_retried_once
    filed!
    %w[expired revoked unknown missing].each_with_index do |code, i|
      seen = []
      answer = client.call do |token|
        seen << token
        seen.size == 1 ? refusal(code) : Answer.new("201", "{}")
      end

      assert_equal "201", answer.code, code
      assert_equal 2, seen.size, "#{code}: exactly one retry"
      refute_equal seen[0], seen[1], "#{code}: the retry carries a NEW session"
      assert_equal seen[1], client.kept["token"], "#{code}: the new session is the one kept"
      assert_equal (i * 1) + 2, @mints.size if i.zero?
    end
  end

  def test_unit_a_second_refusal_is_not_retried_again
    filed!
    calls = 0
    error = assert_raises(ToolSession::Refused) do
      client.call do |_token|
        calls += 1
        refusal("revoked")
      end
    end

    assert_equal 2, calls, "one retry, never a second"
    assert_equal 2, @mints.size
    assert_equal "revoked", error.code
    assert_includes error.message, "after one new mint"
  end

  def test_unit_a_refusal_a_retry_cannot_cure_stops_at_once_with_the_fix
    filed!
    { "wrong_scope" => "cw:prospect_intake", "wrong_app" => "commercial-welding",
      "tool_not_registered" => "config/tools.yml", "hub_unreachable" => "could not be reached" }.each do |code, fix|
      calls = 0
      error = assert_raises(ToolSession::Refused) do
        client.call do |_token|
          calls += 1
          refusal(code, code == "hub_unreachable" ? 503 : 401)
        end
      end

      assert_equal 1, calls, "#{code}: no retry"
      assert_equal code, error.code
      assert_includes error.message, fix
    end
    assert_equal 1, @mints.size, "no refusal here minted again"
  end

  def test_unit_any_other_answer_is_returned_as_it_came
    filed!
    [Answer.new("200", "{}"), Answer.new("422", JSON.generate("error" => "bad draft")),
     Answer.new("401", "not json"), Answer.new("404", "")].each do |answer|
      assert_same answer, client.call { |_token| answer }
    end
    assert_equal 1, @mints.size
  end

  # ---- bin/tool-session ----------------------------------------------------------

  def cli(*argv, subject: client)
    out = StringIO.new
    err = StringIO.new
    ran = []
    code = ToolSessionCli.new(argv, env: sandbox_env, out: out, err: err, client: subject,
                                    runner: ->(env, command) { ran << [env, command]; 0 }).run
    [code, out.string, err.string, ran]
  end

  def test_unit_run_puts_the_token_in_the_commands_environment_only_and_prints_none
    filed!
    code, out, err, ran = cli("run", "hank", "email-to-prospect", "--", "bin/email-to-prospect", "draft", "--out", "x.json")

    assert_equal 0, code
    env, command = ran.fetch(0)
    assert_equal "FAKE-SESSION-TOKEN-1", env["TOOL_SESSION_TOKEN"]
    assert_equal ["bin/email-to-prospect", "draft", "--out", "x.json"], command, "the command's own flags pass through"
    assert_nil ENV["TOOL_SESSION_TOKEN"], "this process's own environment never holds it"
    assert_includes err, "hank · email-to-prospect · cw:prospect_intake · 1 hour · sess-1"
    assert_includes err, "(minted)"
    [out, err, every_other_file_text].each do |text|
      refute_includes text, "FAKE-SESSION-TOKEN"
      refute_includes text, FAKE_ROOT_KEY
      refute_includes text, FAKE_ACCOUNT_TOKEN
    end
    refute op_calls.join.include?(FAKE_ROOT_KEY)
  end

  def test_unit_a_second_run_reuses_the_kept_session_and_fresh_mints_anew
    filed!
    cli("run", "hank", "email-to-prospect", "--", "true")
    _, _, err, ran = cli("run", "hank", "email-to-prospect", "--", "true")
    assert_includes err, "(kept)"
    assert_equal "FAKE-SESSION-TOKEN-1", ran[0][0]["TOOL_SESSION_TOKEN"]

    _, _, err, ran = cli("run", "hank", "email-to-prospect", "--fresh", "--", "true")
    assert_includes err, "(minted)"
    assert_equal "FAKE-SESSION-TOKEN-2", ran[0][0]["TOOL_SESSION_TOKEN"]
  end

  def test_unit_a_refused_mint_runs_nothing_and_prints_the_code_and_the_fix
    filed!
    code, _, err, ran = cli("run", "hank", "email-to-prospect", "--", "true", subject: client(post: refusing_hub(401, "bad_root_key")))

    assert_equal 1, code
    assert_empty ran
    assert_includes err, "refused (bad_root_key)"
    assert_includes err, "bin/sop tool-root-key"
  end

  def test_unit_status_and_forget_name_the_session_and_never_its_token
    filed!
    assert_includes cli("status", "hank", "email-to-prospect")[1], "no session is kept"
    client.token
    code, out, = cli("status", "hank", "email-to-prospect")
    assert_equal 0, code
    assert_includes out, "sess-1"
    refute_includes out, "FAKE-SESSION-TOKEN"

    cli("forget", "hank", "email-to-prospect")
    assert_nil client.kept
  end

  def test_unit_usage_run_needs_a_command_and_the_others_take_none
    assert_equal 3, cli("run", "hank", "email-to-prospect")[0]
    assert_equal 3, cli("status", "hank", "email-to-prospect", "--", "true")[0]
    assert_equal 3, cli("mint", "hank", "email-to-prospect")[0]
    assert_equal 3, cli("run", "hank")[0]
  end
end
