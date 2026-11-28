require "openssl"

module ErrorAlerts
  # Verifies a satellite's alert. The SAME rule as studio-engine's
  # Studio::ErrorAlerts.verify, kept here so the hub verifies alerts from apps on
  # any engine version without waiting for its own engine bump:
  #
  #   X-Studio-Signature: v1=<hex HMAC-SHA256("<timestamp>.<raw body>", token)>
  #   X-Studio-Timestamp: <unix seconds>, within MAX_SKEW of now
  #
  # The key is the app's health token, HEALTH_TOKEN_<SLUG> (DailyAppReport.token_env),
  # the twin of the app's STUDIO_HEALTH_TOKEN. No token, no verify.
  module Signature
    MAX_SKEW = 300
    HEADER = "X-Studio-Signature".freeze
    TIMESTAMP = "X-Studio-Timestamp".freeze
    APP = "X-Studio-App".freeze

    module_function

    def sign(body, timestamp:, token:)
      "v1=#{OpenSSL::HMAC.hexdigest('SHA256', token.to_s, "#{timestamp}.#{body}")}"
    end

    def valid?(body:, timestamp:, presented:, token:, now: Time.current)
      return false if token.to_s.strip.empty? || presented.to_s.empty? || !timestamp.to_s.match?(/\A\d{1,12}\z/)
      return false if (now.to_i - timestamp.to_i).abs > MAX_SKEW

      expected = sign(body, timestamp: timestamp, token: token.to_s.strip)
      ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.hexdigest(expected), Digest::SHA256.hexdigest(presented.to_s))
    end

    # The app's key, or nil for an app the catalog does not know or has no token.
    def token_for(app_slug, env: ENV)
      return nil unless AppCatalog.app(app_slug.to_s)

      env[DailyAppReport.token_env(app_slug)].to_s.strip.presence
    end
  end
end
