module Api
  module V1
    # An app queues work about its own records (docs/agents/system/work-queue.md).
    #
    #   POST /api/v1/app_work_items   { kind, pointer?, revision?, run_after? }
    #
    #   201 queued · 200 this event is already queued · 422 refused, with a code
    #   401 unknown app, no token, bad or stale signature (one answer for all)
    #
    # AUTH is the signature the app already puts on an error alert: the body signed
    # with HEALTH_TOKEN_<SLUG> (ErrorAlertsController). The app is the signer, never
    # a field, so an app can name only itself. A kind takes items from an app only
    # when config/work_queue.yml says so (enqueue_by), up to its daily_cap. This key
    # reads, claims and completes nothing.
    class AppWorkItemsController < BaseController
      include Api::WorkItemRefusals

      skip_before_action :authenticate_api!
      before_action :verify_signature!

      def create
        body = JSON.parse(@raw_body)
        return render_error("the item must be a JSON object", error_code: "INVALID") unless body.is_a?(Hash)

        outcome = guarded do
          WorkItem.enqueue!(kind: body["kind"], app: @app_slug, by_app: @app_slug, requested_by: "app:#{@app_slug}",
                            pointer: body["pointer"], revision: body["revision"], run_after: body["run_after"])
        end
        render_enqueued(outcome) unless performed?
      rescue JSON::ParserError
        render_error("the item must be a JSON object", error_code: "INVALID")
      end

      private

      def verify_signature!
        signature = ErrorAlerts::Signature
        @app_slug = request.headers[signature::APP].to_s.strip
        @raw_body = request.raw_post.to_s
        return if signature.valid?(body: @raw_body, timestamp: request.headers[signature::TIMESTAMP],
                                   presented: request.headers[signature::HEADER], token: signature.token_for(@app_slug))

        render_error("a signed request from a known app is required", status: :unauthorized, error_code: "UNAUTHORIZED")
      end
    end
  end
end
