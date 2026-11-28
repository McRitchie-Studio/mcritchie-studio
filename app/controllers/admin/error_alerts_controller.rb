module Admin
  # /admin/error_alerts (Ops → Error alerts): every app's error alerts
  # (ErrorAlert), front-door ones first, and /admin/error_alerts/:id, one alert
  # explained in words (ErrorAlerts::Explainer) with its raw details below. The
  # Discord post (ErrorAlertNotifyJob) links to the show page. Admin only: it
  # shows backtraces. Guide: docs/agents/system/error-alerts.md.
  class ErrorAlertsController < ApplicationController
    before_action :require_admin

    WINDOWS = { "1" => 1.day, "7" => 7.days, "30" => 30.days }.freeze
    LIMIT = 100

    def index
      @window_key = WINDOWS.key?(params[:days]) ? params[:days] : "7"
      scope = ErrorAlert.where(last_seen_at: WINDOWS.fetch(@window_key).ago..)
      @front_door = scope.front_door.recent.limit(LIMIT).to_a
      @errors = scope.where(kind: "error").recent.limit(LIMIT).to_a
    end

    def show
      @alert = ErrorAlert.find(params[:id])
      @words = @alert.explanation
    end
  end
end
