# Prelaunch audit H6 (2026-05-24): rate limiting on the SSO hub.
#
# mcritchie-studio is the SSO hub for the McRitchie ecosystem — a compromised
# hub account previously meant a compromised turf-monster account too (closed
# by the C3 cookie isolation, but the hub still holds user identity and any
# future satellite that re-enables SSO would re-inherit the trust). Brute-force
# on the hub login was previously unbounded; this initializer closes that.
#
# Pattern mirrors turf-monster's rack_attack.rb (OPSEC-019). Throttles are
# intentionally generous for legit usage. Test env disabled so suites don't
# accidentally hit limits.
#
# The JSON API (/api/) is counted too: by bearer token, by address when a call
# carries none, and the secret exchange bars an address after repeated refusals.

Rails.application.config.middleware.use Rack::Attack

if Rails.env.test?
  Rack::Attack.enabled = false
end

class Rack::Attack
  ### Counter store
  # A throttle is only as good as the counter behind it. Rails.cache in
  # production is a file store on each dyno's own disk, so counters kept there
  # reset on every deploy and restart, and each web dyno counts separately (two
  # dynos let a caller through at twice the limit). Production therefore keeps
  # the counters in Solid Cache, in the primary database (config/cache.yml),
  # where every dyno and every release reads the same rows.
  #
  # The store is Rack::Attack's own rather than Rails.cache, so moving the
  # counters moves nothing else: the tokens other code caches in Rails.cache
  # (Github::AppToken, Tiktok::OauthClient) stay off the database.
  #
  # Solid Cache answers a transient database error (a lost connection, a
  # timeout) with nil rather than raising, and Rack::Attack then counts the
  # request as the first in its window: a database outage opens the throttles
  # instead of closing the app. Development and test keep Rails.cache (a memory
  # or null store); the throttle tests install their own store.
  def self.counter_store(env = Rails.env)
    env.production? ? SolidCache::Store.new : Rails.cache
  end

  cache.store = counter_store

  ### Throttle: sign-in (the engine's magic-link door) — IP + email
  # POST /magic_link is the hub's one email sign-in door: it mints a link and
  # mails it. The hub has no password sign-in (User has no has_secure_password),
  # so POST /login is not a door to count; studio-engine stops drawing it for a
  # passwordless app (PR 420). Per address it bounds a caller probing the door;
  # per email it bounds the mail one inbox can be sent.
  throttle("magic_link/ip", limit: 10, period: 1.minute) do |req|
    req.ip if req.post? && req.path == "/magic_link"
  end

  throttle("magic_link/email", limit: 5, period: 1.minute) do |req|
    if req.post? && req.path == "/magic_link"
      req.params["email"].to_s.strip.downcase.presence
    end
  end

  ### Throttle: signup — sybil + spam prevention
  throttle("signup/ip", limit: 5, period: 1.minute) do |req|
    req.ip if req.post? && req.path == "/signup"
  end

  ### Throttle: SSO continue — account-creation path from hub session fields
  # Even with C3 cookie isolation in the satellite, the hub itself processes
  # this endpoint for its own session-creation flow.
  throttle("sso_continue/ip", limit: 5, period: 1.minute) do |req|
    req.ip if req.post? && req.path == "/sso_continue"
  end

  ### Throttle: OAuth callback — DoS protection on signature verification
  throttle("oauth_callback/ip", limit: 20, period: 1.minute) do |req|
    req.ip if req.get? && req.path.start_with?("/auth/") && req.path.end_with?("/callback")
  end

  ### Throttle: chat — every POST /chat costs an Anthropic call and signup is open,
  # so one address and one account are each bounded. The user key is the session's
  # user id (nil for a visitor, who counts only by address). The limits sit well
  # above a person typing and well below a loop.
  CHAT_IP_LIMIT    = 10
  CHAT_IP_PERIOD   = 1.minute
  CHAT_USER_LIMIT  = 30
  CHAT_USER_PERIOD = 10.minutes

  throttle("chat/ip", limit: CHAT_IP_LIMIT, period: CHAT_IP_PERIOD) do |req|
    req.ip if req.post? && req.path == "/chat"
  end

  throttle("chat/user", limit: CHAT_USER_LIMIT, period: CHAT_USER_PERIOD) do |req|
    if req.post? && req.path == "/chat"
      session = req.env["rack.session"] || {}
      user_id = session[Studio.session_key.to_s] || session[Studio.session_key]
      user_id&.to_s
    end
  end

  ### Throttle: voice takes — every POST /voice/takes is a paid speech-to-text
  # call (studio-engine docs/VOICE_TRANSCRIPTION.md; /chat's hold to talk). The
  # engine adds its own per-user limit (task engine-voice-takes-hardened); this
  # one is the hub's floor until then, and stays as the per-address bound. A
  # person talking takes a few a minute; a loop takes hundreds.
  VOICE_IP_LIMIT    = 12
  VOICE_IP_PERIOD   = 1.minute
  VOICE_USER_LIMIT  = 40
  VOICE_USER_PERIOD = 10.minutes

  throttle("voice_takes/ip", limit: VOICE_IP_LIMIT, period: VOICE_IP_PERIOD) do |req|
    req.ip if req.post? && req.path == "/voice/takes"
  end

  throttle("voice_takes/user", limit: VOICE_USER_LIMIT, period: VOICE_USER_PERIOD) do |req|
    if req.post? && req.path == "/voice/takes"
      session = req.env["rack.session"] || {}
      user_id = session[Studio.session_key.to_s] || session[Studio.session_key]
      user_id&.to_s
    end
  end

  ### Throttle: the JSON API (/api/)
  # A call that carries a bearer token is counted by that token, so one agent's
  # burst never spends another agent's allowance, and agents that share an
  # address (every desk on one machine) do not share a bucket. The key is a
  # digest: no token is written to the counter store. A call with no token is
  # counted by address. The per-address ceiling bounds a caller that sends a new
  # token on every request; it sits far above what one machine's agents send
  # (about 4 a minute on average, read from the legacy-use census).
  #
  # GitHub's webhook is signed, carries no bearer and arrives from a shared
  # address pool, so it is not counted here.
  API_TOKEN_LIMIT      = 600
  API_ANONYMOUS_LIMIT  = 120
  API_IP_CEILING       = 1800
  API_PERIOD           = 1.minute
  API_UNCOUNTED_PATHS  = [ "/api/v1/github/webhook" ].freeze
  TOOL_SESSION_MINT_PATH   = "/api/v1/tool_sessions"
  TOOL_SESSION_VERIFY_PATH = "/api/v1/tool_sessions/verify"

  def self.api_request?(req)
    req.path.start_with?("/api/") && !API_UNCOUNTED_PATHS.include?(req.path)
  end

  # The bearer token's digest, or nil when the request carries none.
  def self.api_token_key(req)
    token = req.get_header("HTTP_AUTHORIZATION").to_s[/\ABearer\s+(\S+)/, 1]
    token && Digest::SHA256.hexdigest(token)
  end

  throttle("api/token", limit: API_TOKEN_LIMIT, period: API_PERIOD) do |req|
    api_token_key(req) if api_request?(req)
  end

  throttle("api/anonymous/ip", limit: API_ANONYMOUS_LIMIT, period: API_PERIOD) do |req|
    req.ip if api_request?(req) && api_token_key(req).nil? && req.path != TOOL_SESSION_VERIFY_PATH
  end

  throttle("api/ip", limit: API_IP_CEILING, period: API_PERIOD) do |req|
    req.ip if api_request?(req)
  end

  ### Throttle: tooling sessions (POST /api/v1/tool_sessions and …/verify)
  # These two count by address whatever header a call carries. The check takes
  # no bearer and an app's server makes one check per guarded request (the
  # engine keeps no memory of an answer), so it has its own limit, the size of
  # the per-token one, in place of the anonymous 120; the 1,800 ceiling still
  # counts it. An app reads a 429 here as `hub_unreachable` and answers 503: the
  # contract has no refusal code for it. A tool mints once an hour; a loop on
  # the mint is a caller guessing root keys.
  TOOL_SESSION_MINT_LIMIT   = 20
  TOOL_SESSION_VERIFY_LIMIT = API_TOKEN_LIMIT
  TOOL_SESSION_PERIOD       = 1.minute

  throttle("tool_sessions/mint/ip", limit: TOOL_SESSION_MINT_LIMIT, period: TOOL_SESSION_PERIOD) do |req|
    req.ip if req.post? && req.path == TOOL_SESSION_MINT_PATH
  end

  throttle("tool_sessions/verify/ip", limit: TOOL_SESSION_VERIFY_LIMIT, period: TOOL_SESSION_PERIOD) do |req|
    req.ip if req.post? && req.path == TOOL_SESSION_VERIFY_PATH
  end

  ### Block: the secret exchange (POST /api/v1/auth) after repeated refusals
  # Only a REFUSED exchange counts (Api::V1::AuthController records it), so the
  # scripts that exchange the secret correctly are never slowed. The tenth
  # refusal inside a minute bars the address from the exchange for the next
  # minute: the eleventh attempt answers 429, whatever secret it carries.
  API_AUTH_PATH          = "/api/v1/auth"
  API_AUTH_FAILURE_LIMIT = 10
  API_AUTH_FINDTIME      = 1.minute
  API_AUTH_BANTIME       = 1.minute
  API_AUTH_BLOCK         = "api_auth/refusals"

  def self.api_auth_discriminator(ip) = "api_auth:#{ip}"

  # Count one refused exchange from this address. Never raises: the counter must
  # not fail the answer it counts.
  def self.record_api_auth_refusal(ip)
    return unless enabled

    Fail2Ban.filter(api_auth_discriminator(ip), maxretry: API_AUTH_FAILURE_LIMIT,
                                                findtime: API_AUTH_FINDTIME.to_i, bantime: API_AUTH_BANTIME.to_i) { true }
  rescue StandardError => e
    Rails.logger.warn("[rack-attack] api auth refusal not counted (#{e.class})")
    nil
  end

  blocklist(API_AUTH_BLOCK) do |req|
    req.post? && req.path == API_AUTH_PATH && Fail2Ban.banned?(api_auth_discriminator(req.ip))
  end

  # The exchange's block answers 429 as a throttle does; any other block keeps
  # Rack::Attack's 403.
  self.blocklisted_responder = lambda do |request|
    if request.env["rack.attack.matched"] == API_AUTH_BLOCK
      retry_after = API_AUTH_BANTIME.to_i
      [ 429, { "Content-Type" => "application/json", "Retry-After" => retry_after.to_s },
        [ { error: "Too many requests. Try again later.", retry_after: retry_after }.to_json ] ]
    else
      [ 403, { "Content-Type" => "text/plain" }, [ "Forbidden\n" ] ]
    end
  end

  ### Response: throttled requests get 429
  self.throttled_responder = lambda do |request|
    match_data = request.env["rack.attack.match_data"] || {}
    retry_after = match_data[:period].to_i

    [
      429,
      {
        "Content-Type" => "application/json",
        "Retry-After" => retry_after.to_s
      },
      [{ error: "Too many requests. Try again later.", retry_after: retry_after }.to_json]
    ]
  end
end

# Log throttle hits for tuning.
ActiveSupport::Notifications.subscribe("throttle.rack_attack") do |_name, _start, _finish, _id, payload|
  req = payload[:request]
  Rails.logger.warn("[rack-attack] throttled match=#{req.env['rack.attack.matched']} ip=#{req.ip} path=#{req.path}")
end

ActiveSupport::Notifications.subscribe("blocklist.rack_attack") do |_name, _start, _finish, _id, payload|
  req = payload[:request]
  Rails.logger.warn("[rack-attack] blocked match=#{req.env['rack.attack.matched']} ip=#{req.ip} path=#{req.path}")
end
