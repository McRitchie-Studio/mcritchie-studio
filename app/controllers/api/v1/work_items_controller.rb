module Api
  module V1
    # The shared work queue (WorkItem; docs/agents/system/work-queue.md), for the
    # Macs that work it and the agents that read it.
    #
    #   GET  /api/v1/work_items              list (status, kind, limit)
    #   GET  /api/v1/work_items/:id          one item with its events
    #   POST /api/v1/work_items              { kind, app, pointer?, revision?, run_after? }  201 new, 200 known
    #   POST /api/v1/work_items/claim        { worker, kinds[] } -> the item or null; meta.claim_token once, meta.more
    #   POST /api/v1/work_items/:id/renew    { claim_token }
    #   POST /api/v1/work_items/:id/complete { claim_token, result? }
    #   POST /api/v1/work_items/:id/release  { claim_token, code, error? }
    #
    # AUTH is an admin session or the shared token, which is what bin/dispatcher
    # holds. The shared token sits in every agent shell, so the holder's calls also
    # need the claim token the claim answered. A soul's own session, a harness key
    # and a client key reach none of this. An app queues its own items at
    # POST /api/v1/app_work_items and has no other call.
    #
    # A claim answers at once. There is no long poll here: the dispatcher learns
    # that work waits from its chat claim (work_kinds) and its minute ping, both as
    # meta.work_waiting.
    class WorkItemsController < BaseController
      include Api::WorkItemRefusals

      require_admin_session shared_token: true

      before_action :load_item, only: [ :show, :renew, :complete, :release ]

      LIST_LIMIT = 200

      def index
        scope = WorkItem.newest_first
        scope = scope.where(status: params[:status].to_s) if params[:status].present?
        scope = scope.where(kind: params[:kind].to_s) if params[:kind].present?
        limit = params[:limit].present? ? params[:limit].to_i.clamp(1, LIST_LIMIT) : 50
        render_data(scope.limit(limit).map(&:as_api_json))
      end

      def show
        render_data(@item.as_api_json(events: true))
      end

      def create
        outcome = guarded do
          WorkItem.enqueue!(kind: params[:kind], app: params[:app], pointer: params[:pointer], revision: params[:revision],
                            run_after: params[:run_after], requested_by: current_agent_session&.soul || "board")
        end
        render_enqueued(outcome) unless performed?
      end

      def claim
        claimed = guarded { WorkItem.claim!(worker: params[:worker], kinds: params[:kinds]) }
        return if performed?

        render_data(claimed.item&.as_api_json, meta: { claim_token: claimed.token, more: claimed.more }.compact)
      end

      def renew
        guarded(target: @item) { @item.renew!(token: claim_token) }
        render_data(@item.as_api_json) unless performed?
      end

      def complete
        outcome = guarded(target: @item) { @item.complete!(token: claim_token, result: result_param) }
        render_data(@item.as_api_json, meta: { outcome: outcome.to_s }) unless performed?
      end

      def release
        guarded(target: @item) { @item.release!(token: claim_token, code: params[:code], error: params[:error]) }
        render_data(@item.as_api_json) unless performed?
      end

      private

      def claim_token = params[:claim_token].to_s

      def load_item
        @item = WorkItem.find(params[:id])
      end

      # The model keeps only what the kind declares.
      def result_param
        raw = params[:result]
        raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : {}
      end
    end
  end
end
