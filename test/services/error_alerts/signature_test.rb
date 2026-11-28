require "test_helper"

# [unit] ErrorAlerts::Signature: the hub's copy of studio-engine's
# Studio::ErrorAlerts.verify. A body signed with the app's HEALTH_TOKEN_<SLUG>
# verifies; a tampered body, a wrong token, a stale timestamp, an unknown app or
# an app with no token does not.
class ErrorAlerts::SignatureTest < ActiveSupport::TestCase
  S = ErrorAlerts::Signature
  NOW = Time.utc(2026, 11, 28, 18)
  TOKEN = "cw-health-token-0123456789"

  test "a signed body verifies within the skew window and nothing else does" do
    body = '{"app":"commercial-welding"}'
    ts = NOW.to_i.to_s
    sig = S.sign(body, timestamp: ts, token: TOKEN)

    assert S.valid?(body: body, timestamp: ts, presented: sig, token: TOKEN, now: NOW + 60)
    refute S.valid?(body: body.sub("commercial", "x"), timestamp: ts, presented: sig, token: TOKEN, now: NOW)
    refute S.valid?(body: body, timestamp: ts, presented: sig, token: "another-token", now: NOW)
    refute S.valid?(body: body, timestamp: ts, presented: sig, token: TOKEN, now: NOW + S::MAX_SKEW + 1)
    refute S.valid?(body: body, timestamp: "soon", presented: sig, token: TOKEN, now: NOW)
    refute S.valid?(body: body, timestamp: ts, presented: sig, token: nil, now: NOW)
  end

  test "matches studio-engine's wire format: v1= plus hex HMAC-SHA256 of timestamp.body" do
    assert_equal "v1=#{OpenSSL::HMAC.hexdigest('SHA256', TOKEN, '1700000000.{}')}", S.sign("{}", timestamp: "1700000000", token: TOKEN)
  end

  test "the key is the catalog app's HEALTH_TOKEN_<SLUG>, and nil for an unknown app" do
    env = { "HEALTH_TOKEN_COMMERCIAL_WELDING" => " #{TOKEN} \n" }

    assert_equal TOKEN, S.token_for("commercial-welding", env: env)
    assert_nil S.token_for("turf-monster", env: env)
    assert_nil S.token_for("not-an-app", env: { "HEALTH_TOKEN_NOT_AN_APP" => TOKEN })
  end
end
