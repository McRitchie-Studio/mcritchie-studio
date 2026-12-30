require "test_helper"
require_relative "../support/throttle_clock"

# The JSON API's rate limits (config/initializers/rack_attack.rb): a call is
# counted by its bearer token, a call with none by its address, and the secret
# exchange bars an address after repeated refusals. The suite runs with
# Rack::Attack off and a null cache, so these cases switch both on for their own
# requests only.
class ApiThrottleTest < ActionDispatch::IntegrationTest
  include ThrottleClock

  SECRET = "api-throttle-test-secret".freeze

  setup do
    start_throttle_period(Rack::Attack::API_PERIOD, Rack::Attack::API_AUTH_FINDTIME)
    @was_enabled = Rack::Attack.enabled
    @was_store = Rack::Attack.cache.store
    Rack::Attack.enabled = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    @was_secret = ENV["AGENT_API_SECRET"]
    ENV["AGENT_API_SECRET"] = SECRET
    # The controller reads the credentials file before the env.
    @secret = Rails.application.credentials.agent_api_secret.presence || SECRET
  end

  teardown do
    ENV["AGENT_API_SECRET"] = @was_secret
    Rack::Attack.cache.store = @was_store
    Rack::Attack.enabled = @was_enabled
  end

  def request_for(path, method: "GET", **env)
    Rack::Attack::Request.new(Rack::MockRequest.env_for(path, { method: method, "REMOTE_ADDR" => "203.0.113.7" }.merge(env)))
  end

  def discriminator(name, request) = Rack::Attack.throttles.fetch(name).block.call(request)

  def shared_token
    Rails.application.message_verifier("api_auth").generate("test", purpose: :api_auth, expires_in: 1.hour)
  end

  def exchange(secret, ip:)
    post "/api/v1/auth", params: { secret: secret }, as: :json, headers: { "REMOTE_ADDR" => ip }
  end

  def with_limit(name, limit)
    throttle = Rack::Attack.throttles.fetch(name)
    was = throttle.limit
    throttle.instance_variable_set(:@limit, limit)
    yield
  ensure
    throttle.instance_variable_set(:@limit, was)
  end

  # ---- [unit] what each throttle counts, and by what ---------------------------

  test "[unit] a call with a bearer token is counted by the token's digest, never the token" do
    request = request_for("/api/v1/tasks", "HTTP_AUTHORIZATION" => "Bearer abc.def")

    assert_equal Digest::SHA256.hexdigest("abc.def"), discriminator("api/token", request)
    assert_nil discriminator("api/anonymous/ip", request), "a call with a token is not counted as anonymous"
    assert_equal "203.0.113.7", discriminator("api/ip", request)
  end

  test "[unit] two tokens from one address are counted apart" do
    one = discriminator("api/token", request_for("/api/v1/tasks", "HTTP_AUTHORIZATION" => "Bearer one"))
    two = discriminator("api/token", request_for("/api/v1/tasks", "HTTP_AUTHORIZATION" => "Bearer two"))

    assert_not_equal one, two
  end

  test "[unit] a call with no token is counted by address" do
    [ {}, { "HTTP_AUTHORIZATION" => "" }, { "HTTP_AUTHORIZATION" => "Basic abc" } ].each do |env|
      request = request_for("/api/v1/tasks", **env)

      assert_nil discriminator("api/token", request), env.inspect
      assert_equal "203.0.113.7", discriminator("api/anonymous/ip", request), env.inspect
    end
  end

  test "[unit] only /api/ is counted, and the signed GitHub webhook is not" do
    %w[api/token api/anonymous/ip api/ip].each do |name|
      assert_nil discriminator(name, request_for("/tasks", "HTTP_AUTHORIZATION" => "Bearer abc")), name
      assert_nil discriminator(name, request_for("/apiary", "HTTP_AUTHORIZATION" => "Bearer abc")), name
      assert_nil discriminator(name, request_for("/api/v1/github/webhook", method: "POST")), name
    end
  end

  test "[unit] the limits: a token's allowance sits above an anonymous address's, the ceiling above both" do
    limits = %w[api/token api/anonymous/ip api/ip].to_h { |name| [ name, Rack::Attack.throttles.fetch(name).limit ] }

    assert_equal({ "api/token" => 600, "api/anonymous/ip" => 120, "api/ip" => 1800 }, limits)
    assert_equal 10, Rack::Attack::API_AUTH_FAILURE_LIMIT
    assert_equal 60, Rack::Attack::API_AUTH_FINDTIME.to_i
  end

  test "[unit] a refused exchange is not counted while Rack::Attack is off" do
    Rack::Attack.enabled = false

    (Rack::Attack::API_AUTH_FAILURE_LIMIT + 1).times { Rack::Attack.record_api_auth_refusal("203.0.113.7") }

    assert_not Rack::Attack::Fail2Ban.banned?(Rack::Attack.api_auth_discriminator("203.0.113.7"))
  end

  # ---- [integration] the secret exchange ---------------------------------------

  test "[integration] the eleventh bad exchange in a minute from one address answers 429" do
    Rack::Attack::API_AUTH_FAILURE_LIMIT.times do
      exchange("wrong", ip: "203.0.113.7")
      assert_response :unauthorized, "under the limit the request reaches the controller"
    end

    exchange("wrong", ip: "203.0.113.7")

    assert_response :too_many_requests
    assert_equal Rack::Attack::API_AUTH_BANTIME.to_i.to_s, response.headers["Retry-After"]
    assert_match "Too many requests", response.parsed_body["error"]

    exchange(@secret, ip: "203.0.113.7")
    assert_response :too_many_requests, "the bar holds whatever secret the next attempt carries"

    exchange(@secret, ip: "203.0.113.8")
    assert_response :success, "another address is not affected"

    travel Rack::Attack::API_AUTH_BANTIME + 1.second
    exchange(@secret, ip: "203.0.113.7")
    assert_response :success, "the bar lifts after a minute"
  end

  test "[integration] good exchanges are never counted, so a busy machine is not barred" do
    (Rack::Attack::API_AUTH_FAILURE_LIMIT * 3).times do
      exchange(@secret, ip: "203.0.113.7")
      assert_response :success
    end

    (Rack::Attack::API_AUTH_FAILURE_LIMIT - 1).times { exchange("wrong", ip: "203.0.113.7") }
    exchange(@secret, ip: "203.0.113.7")
    assert_response :success, "nine refusals do not bar the address"
  end

  test "[integration] the bar covers the exchange only: the address still reaches the rest of the API" do
    (Rack::Attack::API_AUTH_FAILURE_LIMIT + 1).times { exchange("wrong", ip: "203.0.113.7") }
    assert_response :too_many_requests

    get "/api/v1/tasks", headers: { "REMOTE_ADDR" => "203.0.113.7", "Authorization" => "Bearer #{shared_token}" }
    assert_response :success
  end

  # ---- [integration] the general API throttle ----------------------------------

  test "[integration] one token is cut off at its limit; another token on the same address is not starved" do
    busy = { "REMOTE_ADDR" => "203.0.113.7", "Authorization" => "Bearer #{shared_token}" }
    session = AgentSession.create!(soul: "steffon", tier: "admin", issued_by: "operator_grant")
    good = { "REMOTE_ADDR" => "203.0.113.7", "Authorization" => "Bearer #{session.token}" }

    with_limit("api/token", 3) do
      3.times do
        get "/api/v1/agents", headers: busy
        assert_response :success
      end
      get "/api/v1/agents", headers: busy
      assert_response :too_many_requests
      assert_equal "60", response.headers["Retry-After"]

      get "/api/v1/agents", headers: good
      assert_response :success, "a valid token keeps its own allowance"
    end
  end

  test "[integration] calls with no token are cut off by address; a token from that address still passes" do
    with_limit("api/anonymous/ip", 3) do
      3.times do
        get "/api/v1/agents", headers: { "REMOTE_ADDR" => "203.0.113.7" }
        assert_response :unauthorized
      end
      get "/api/v1/agents", headers: { "REMOTE_ADDR" => "203.0.113.7" }
      assert_response :too_many_requests

      get "/api/v1/agents", headers: { "REMOTE_ADDR" => "203.0.113.8" }
      assert_response :unauthorized, "another address is not affected"

      get "/api/v1/agents", headers: { "REMOTE_ADDR" => "203.0.113.7", "Authorization" => "Bearer #{shared_token}" }
      assert_response :success
    end
  end

  test "[integration] a caller sending a new token each time is cut off at the address ceiling" do
    with_limit("api/ip", 3) do
      3.times do |i|
        get "/api/v1/agents", headers: { "REMOTE_ADDR" => "203.0.113.7", "Authorization" => "Bearer guess-#{i}" }
        assert_response :unauthorized
      end
      get "/api/v1/agents", headers: { "REMOTE_ADDR" => "203.0.113.7", "Authorization" => "Bearer guess-new" }
      assert_response :too_many_requests
    end
  end
end
