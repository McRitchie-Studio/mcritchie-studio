require "test_helper"
require_relative "../support/tool_session_helpers"

# [unit] ToolRootKey: the digest is all the hub stores, a soul has one live key,
# and a rotation revokes the old key with every live session it minted.
class ToolRootKeyTest < ActiveSupport::TestCase
  include ToolSessionHelpers

  test "the hub stores the digest and finds the key by it" do
    key = root_key

    assert_equal Digest::SHA256.hexdigest(ROOT_KEY), key.key_digest
    refute_includes key.attributes.values.map(&:to_s), ROOT_KEY
    assert_equal key, ToolRootKey.authenticate(ROOT_KEY)
    assert_nil ToolRootKey.authenticate("not-the-key")
    assert_nil ToolRootKey.authenticate("")
  end

  test "a key belongs to a roster soul that owns a tool" do
    stranger = ToolRootKey.new(soul: "nobody", key_digest: "a" * 64)
    toolless = ToolRootKey.new(soul: "carl", key_digest: "a" * 64)

    refute stranger.valid?
    refute toolless.valid?
    assert_includes toolless.errors[:soul].join, "owns no tool"
  end

  test "anything but a SHA-256 hex digest is refused" do
    refute ToolRootKey.new(soul: "hank", key_digest: ROOT_KEY).valid?
  end

  test "a soul with a live key registers no second one" do
    root_key

    assert_raises(ToolRootKey::Exists) { root_key(key: "another") }
  end

  test "rotating revokes the old key and every live session it minted" do
    old = root_key
    live = tool_session(key: old)
    other = tool_session(key: old, tool: "lead-validation-sweep")
    ended = tool_session(key: old)
    ended.revoke!(by: "test")

    fresh, count = ToolRootKey.rotate!(soul: "hank", digest: ToolRootKey.digest("new-key"), by: "steffon")

    assert_equal 2, count
    assert old.reload.revoked?
    assert old.rotated_at.present?
    assert_equal "steffon", old.revoked_by
    assert_equal "revoked", live.reload.tool_refusal(scope: live.tool_scope, app: live.tool_app)
    assert other.reload.revoked?
    assert_equal "test", ended.reload.revoked_by, "a session already ended keeps its own record"
    assert_nil ToolRootKey.authenticate(ROOT_KEY)
    assert_equal fresh, ToolRootKey.authenticate("new-key")
    assert_equal fresh, ToolRootKey.live_for("hank")
  end

  test "a rotation with a bad digest changes nothing" do
    old = root_key
    session = tool_session(key: old)

    assert_raises(ActiveRecord::RecordInvalid) { ToolRootKey.rotate!(soul: "hank", digest: "short") }
    refute old.reload.revoked?
    refute session.reload.revoked?
  end

  test "rotating a soul with no key records its first" do
    fresh, count = ToolRootKey.rotate!(soul: "hank", digest: ToolRootKey.digest(ROOT_KEY))

    assert_equal 0, count
    assert_equal fresh, ToolRootKey.live_for("hank")
  end
end
