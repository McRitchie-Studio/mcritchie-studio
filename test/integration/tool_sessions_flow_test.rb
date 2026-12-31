require "test_helper"
require_relative "../support/throttle_clock"
require_relative "../support/tool_session_helpers"

# [integration] A tooling session end to end over HTTP: an admin records a root
# key's digest, the key mints, the app checks, a rotation ends the session, and
# the new key mints again. Then the two doors' throttles
# (config/initializers/rack_attack.rb), switched on for these requests only.
class ToolSessionsFlowTest < ActionDispatch::IntegrationTest
  include ThrottleClock
  include ToolSessionHelpers

  NEW_KEY = "mtrk_test_#{"b" * 64}".freeze
  CHECK = { scope: "cw:prospecting", app: "commercial-welding", endpoint: "POST /_studio/lead_validation" }.freeze

  def json = JSON.parse(response.body)

  def mint(key, ip: "203.0.113.7")
    post "/api/v1/tool_sessions", params: { tool: "lead-validation-sweep", caller: "weekly sweep" },
                                  headers: { "Authorization" => "Bearer #{key}", "REMOTE_ADDR" => ip }, as: :json
  end

  def check(token, ip: "203.0.113.7", headers: {})
    post "/api/v1/tool_sessions/verify", params: CHECK.merge(token: token), headers: headers.merge("REMOTE_ADDR" => ip), as: :json
  end

  test "record, mint, check, rotate, refuse, mint again" do
    admin = { "Authorization" => "Bearer #{AgentSession.grant_admin!(soul: "steffon").token}" }
    post "/api/v1/tool_root_keys", params: { soul: "hank", digest: ToolRootKey.digest(ROOT_KEY) }, headers: admin, as: :json
    assert_response :created

    mint(ROOT_KEY)
    assert_response :created
    token = json["token"]
    2.times { check(token) }
    assert_equal true, json["active"]

    post "/api/v1/tool_root_keys/rotate", params: { soul: "hank", digest: ToolRootKey.digest(NEW_KEY) }, headers: admin, as: :json
    assert_equal 1, json.dig("data", "revoked_sessions")

    check(token)
    assert_equal [ false, "revoked" ], json.values_at("active", "code")
    mint(ROOT_KEY)
    assert_equal "bad_root_key", json["code"]

    mint(NEW_KEY)
    assert_response :created
    check(json["token"])
    assert_equal true, json["active"]

    first = AgentSession.where(tier: "tool").order(:issued_at).first
    assert_equal %w[active active revoked], first.tool_uses.order(:id).pluck(:outcome)
  end

  # ---- the throttles ----------------------------------------------------------

  def with_throttles
    start_throttle_period(Rack::Attack::TOOL_SESSION_PERIOD)
    was_enabled = Rack::Attack.enabled
    was_store = Rack::Attack.cache.store
    Rack::Attack.enabled = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    yield
  ensure
    Rack::Attack.cache.store = was_store
    Rack::Attack.enabled = was_enabled
  end

  def with_limit(name, limit)
    throttle = Rack::Attack.throttles.fetch(name)
    was = throttle.limit
    throttle.instance_variable_set(:@limit, limit)
    yield
  ensure
    throttle.instance_variable_set(:@limit, was)
  end

  test "the check is limited per address, whatever bearer a call carries" do
    # One check per guarded request: the anonymous 120 does not count this door.
    assert_equal Rack::Attack::API_TOKEN_LIMIT, Rack::Attack::TOOL_SESSION_VERIFY_LIMIT
    with_throttles do
      with_limit("api/anonymous/ip", 1) do
        2.times { |n| check("guess-#{n}", ip: "203.0.113.20") }
        assert_response :ok, "the anonymous API limit must not count the check"
      end
      with_limit("tool_sessions/verify/ip", 3) do
        3.times do |n|
          check("guess-#{n}", headers: { "Authorization" => "Bearer new-bearer-#{n}" })
          assert_response :ok
        end
        assert_no_difference -> { ToolSessionUse.count } do
          check("guess-4", headers: { "Authorization" => "Bearer new-bearer-4" })
        end
        assert_response :too_many_requests
        assert response.headers["Retry-After"].present?

        check("guess-5", ip: "203.0.113.8")
        assert_response :ok, "another address has its own count"
      end
    end
  end

  test "the mint is limited per address, whatever key a call carries" do
    assert_operator Rack::Attack::TOOL_SESSION_MINT_LIMIT, :<=, 60
    with_throttles do
      with_limit("tool_sessions/mint/ip", 2) do
        2.times do |n|
          mint("guessed-key-#{n}")
          assert_response :unauthorized
        end
        mint("guessed-key-3")
        assert_response :too_many_requests
      end
    end
  end

  test "neither throttle counts another path" do
    env = { method: "POST", "REMOTE_ADDR" => "203.0.113.7" }
    verify = Rack::Attack::Request.new(Rack::MockRequest.env_for("/api/v1/tool_sessions/verify", env))
    mint = Rack::Attack::Request.new(Rack::MockRequest.env_for("/api/v1/tool_sessions", env))
    block = ->(name, req) { Rack::Attack.throttles.fetch(name).block.call(req) }

    assert_equal "203.0.113.7", block.call("tool_sessions/verify/ip", verify)
    assert_nil block.call("tool_sessions/verify/ip", mint)
    assert_equal "203.0.113.7", block.call("tool_sessions/mint/ip", mint)
    assert_nil block.call("tool_sessions/mint/ip", verify)
  end
end
