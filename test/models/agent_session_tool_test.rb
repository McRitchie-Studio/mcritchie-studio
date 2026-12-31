require "test_helper"
require_relative "../support/tool_session_helpers"

# [unit] The `tool` tier of AgentSession: what a root key mints, what the row
# refuses, and that the tier reaches nothing else.
class AgentSessionToolTest < ActiveSupport::TestCase
  include ToolSessionHelpers

  test "a mint carries the registry's soul, scope and app, the caller, and one hour" do
    freeze_time do
      session = tool_session(caller: "  lead sweep, Monday  ")

      assert session.tool?
      assert_equal %w[hank email-to-prospect cw:prospect_intake commercial-welding],
                   [ session.soul, session.tool, session.tool_scope, session.tool_app ]
      assert_equal "lead sweep, Monday", session.tool_caller
      assert_equal "root_key", session.issued_by
      assert_equal 1.hour.from_now, session.expires_at
      assert_equal "hank · email-to-prospect · cw:prospect_intake · 1 hour", session.label
      assert_nil session.task_slug
      assert_equal ToolRootKey.live_for("hank"), session.tool_root_key
    end
  end

  test "the token is the signed message the other tiers use and names only the slug" do
    session = tool_session

    assert_equal session, AgentSession.from_token(session.token)
    payload = JSON.parse(Base64.decode64(session.token.split("--").first))
    refute_includes payload.to_s, "hank"
    refute_includes session.tool_summary.to_s, session.token
  end

  test "the row refuses with a code: revoked, expired, wrong scope, wrong app" do
    session = tool_session
    good = { scope: "cw:prospect_intake", app: "commercial-welding" }

    assert_nil session.tool_refusal(**good)
    assert_equal "wrong_scope", session.tool_refusal(**good, scope: "cw:prospecting")
    assert_equal "wrong_scope", session.tool_refusal(**good, scope: nil)
    assert_equal "wrong_app", session.tool_refusal(**good, app: "turf-monster")
    assert_equal "expired", session.tool_refusal(**good, now: 61.minutes.from_now)
    session.revoke!(by: "test")
    assert_equal "revoked", session.tool_refusal(**good)
  end

  test "a tool session needs its root key, its caller and the registry's own scope" do
    key = root_key
    base = { soul: "hank", tier: "tool", issued_by: "root_key", tool: "email-to-prospect",
             tool_scope: "cw:prospect_intake", tool_app: "commercial-welding", tool_caller: "x", tool_root_key: key }

    assert AgentSession.new(base).valid?
    refute AgentSession.new(base.merge(tool_root_key: nil)).valid?
    refute AgentSession.new(base.merge(tool_caller: " ")).valid?
    refute AgentSession.new(base.merge(tool_scope: "cw:prospecting")).valid?, "a session cannot carry another tool's scope"
    refute AgentSession.new(base.merge(tool_app: "turf-monster")).valid?
    refute AgentSession.new(base.merge(soul: "mack")).valid?, "another soul does not own the tool"
    refute AgentSession.new(base.merge(issued_by: "operator_grant")).valid?
    refute AgentSession.new(base.merge(task_slug: tasks(:in_progress_task).slug)).valid?
  end

  test "no other tier carries a tool or is minted by a root key" do
    task = tasks(:in_progress_task)
    studio = { soul: "pokemon", tier: "studio", task_slug: task.slug, issued_by: "task_claim" }

    refute AgentSession.new(studio.merge(tool: "email-to-prospect")).valid?
    refute AgentSession.new(studio.merge(issued_by: "root_key")).valid?
    refute AgentSession.new(soul: "mason", tier: "admin", issued_by: "root_key").valid?
  end

  test "a tool session is no admin, studio or client session and covers no task" do
    session = tool_session

    refute session.admin? || session.studio? || session.client? || session.harness?
    refute session.covers_task?(tasks(:in_progress_task).slug)
    assert_empty AgentSession.live_by_task([ tasks(:in_progress_task) ])
    refute_includes AgentSession.granted_keys, session
  end
end
