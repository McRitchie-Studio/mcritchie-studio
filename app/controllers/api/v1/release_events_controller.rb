module Api
  module V1
    class ReleaseEventsController < BaseController
      include Api::RequiresEventUsage

      STEP_ALIASES = {
        "testing" => "review_tests",
        "assembling" => "assemble_release",
        "qa_deploying" => "deploy_qa",
        "confirming" => "ship_gate",
        "production_deploying" => "deploy_prod"
      }.freeze

      ADMIN_SESSION_HINT = "The ship_authorized step is production authority. An admin soul asks the board for a " \
                           "session with `bin/agent-activity heartbeat steffon` and the operator grants it on the " \
                           "tasks page. The Approve button on /deployments is the other door".freeze

      # Production authority takes an admin session and nothing else; the gate
      # answers before the release is looked up, with the way to get one. Every
      # other step takes an admin session too; the shared token answers 403.
      require_admin_session_only if: :ship_authorization_step?
      before_action :set_release
      require_admin_session

      def start
        record("started")
      end

      def complete
        record("completed")
      end

      def fail
        record("failed")
      end

      private

      # `current` targets the singleton active release, so an operating agent can
      # post a stage update without knowing the slug. Only an ASSEMBLY-START
      # kick-off (Release::STAGES_THAT_MAY_OPEN) may OPEN a fresh candidate when
      # none is active — that is the true beginning of the next cycle (qa-release).
      # A review-wave testing/start (or any other stage) against a missing/inactive
      # release is a 404, never a ghost candidate born before assembly.
      def set_release
        @release =
          if params[:slug].to_s == "current"
            Release.current || (stage_may_open? ? Release.open! : nil)
          else
            Release.find_by(slug: params[:slug])
          end
        return if @release

        render_error("release not found", status: :not_found, error_code: "NOT_FOUND")
      end

      def stage_may_open?
        action_name == "start" &&
          Release::STAGES_THAT_MAY_OPEN.include?(Release::EVENT_STAGE_STAMPS[[normalized_step, "started"]])
      end

      def record(status)
        return unless event_usage_present?(event_attributes, status)

        event = @release.record_event!(
          step: normalized_step,
          status: status,
          **event_attributes
        )
        # Return the event plus the stage snapshot it moved, so the posting agent
        # sees the whole timeline (the tracker's time-and-boolean inputs).
        render_data(event.as_json.merge("release" => release_stage_snapshot), status: :created)
      rescue StandardError => e
        render_error(e.message)
      end

      def release_stage_snapshot
        @release.reload
        {
          "slug" => @release.slug,
          "state" => @release.state,
          "stage" => @release.current_stage,
          "stage_stamps" => @release.stage_stamps
        }
      end

      def ship_authorization_step?
        normalized_step == Release::SHIP_AUTHORIZATION_STEP
      end

      def admin_session_hint = ADMIN_SESSION_HINT

      def normalized_step
        raw = params[:step].to_s.strip
        STEP_ALIASES.fetch(raw, raw)
      end

      def event_payload
        raw = params[:event]
        raw = params unless raw.is_a?(ActionController::Parameters)
        raw.permit(
          :source, :actor, :model, :tokens_in, :tokens_out, :cost,
          :repo, :app, :sha, :url, :command, :message, :idempotency_key,
          metadata: {}
        )
      end

      def event_attributes
        attrs = event_payload.to_h.symbolize_keys
        attrs[:actor] = session_actor(attrs[:actor])
        attrs[:source] = attrs[:source].presence || "api"
        attrs[:tokens_in] = attrs[:tokens_in].presence&.to_i
        attrs[:tokens_out] = attrs[:tokens_out].presence&.to_i
        attrs[:cost] = attrs[:cost].presence&.to_d
        attrs
      end
    end
  end
end
