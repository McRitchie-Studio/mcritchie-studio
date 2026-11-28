module Api
  module V1
    # POST /api/v1/error_alerts — one app's error alert (studio-engine
    # Studio::ErrorAlerts; contract in its docs/ERROR_ALERTS.md, the hub side in
    # docs/agents/system/error-alerts.md).
    #
    #   X-Studio-App: <slug in config/apps.yml>
    #   X-Studio-Timestamp: <unix seconds>
    #   X-Studio-Signature: v1=<HMAC-SHA256("<timestamp>.<raw body>", HEALTH_TOKEN_<SLUG>)>
    #
    #   202 {status: "recorded", alert:, notified:}   recorded (notified: this one posts)
    #   401 unknown app, no token, bad or stale signature (one answer for all)
    #   422 body is not a JSON object
    #
    # AUTH is the app's daily-health-report token used as an HMAC key, never sent:
    # the hub already holds it as HEALTH_TOKEN_<SLUG> to PULL the app's health, so
    # an app wired for that report is wired for this. No agent session, no user.
    # The Discord post runs in ErrorAlertNotifyJob, so the app's reporter thread
    # waits only for the row.
    class ErrorAlertsController < BaseController
      skip_before_action :authenticate_api!
      before_action :verify_signature!

      def create
        payload = JSON.parse(@raw_body)
        return render_error("the alert must be a JSON object", error_code: "INVALID") unless payload.is_a?(Hash)

        receipt = ErrorAlerts.ingest(app_slug: @app_slug, payload: payload)
        render json: { status: "recorded", alert: receipt.alert.id, notified: receipt.notify? }, status: :accepted
      rescue JSON::ParserError
        render_error("the alert must be a JSON object", error_code: "INVALID")
      end

      private

      def verify_signature!
        @app_slug = request.headers[ErrorAlerts::Signature::APP].to_s.strip
        @raw_body = request.raw_post.to_s
        token = ErrorAlerts::Signature.token_for(@app_slug)
        valid = ErrorAlerts::Signature.valid?(body: @raw_body,
                                              timestamp: request.headers[ErrorAlerts::Signature::TIMESTAMP],
                                              presented: request.headers[ErrorAlerts::Signature::HEADER], token: token)
        return if valid

        render_error("a signed alert from a known app is required", status: :unauthorized, error_code: "UNAUTHORIZED")
      end
    end
  end
end
