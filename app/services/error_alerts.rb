# The hub half of the error-alert standard (studio-engine docs/ERROR_ALERTS.md;
# the hub guide is docs/agents/system/error-alerts.md):
#
#   receive   Api::V1::ErrorAlertsController verifies a satellite's signed POST
#             (ErrorAlerts::Signature) and records it (ErrorAlert.record!).
#   in-process the hub's own ErrorLog rows arrive through the engine's
#             Studio.error_alerts_sink (config/initializers/error_alerts.rb).
#   probe     FrontDoorProbeJob, hourly, raises login_page_down and
#             mail_transport_missing for each active engine app.
#   post      ErrorAlertNotifyJob posts the Discord message (ErrorAlerts::Discord)
#             at most once an hour per alert, with a link to /admin/error_alerts/:id.
module ErrorAlerts
  module_function

  # Record and, when the hour's post is owed, enqueue it. Returns the Receipt.
  def ingest(app_slug:, payload:, now: Time.current)
    receipt = ErrorAlert.record!(app_slug: app_slug, payload: payload, now: now)
    ErrorAlertNotifyJob.perform_later(receipt.alert.id) if receipt.notify?
    receipt
  end

  # The hub's own alert, from the engine's sink. Runs on the engine's reporter
  # thread, so it takes its own connection. Never raises, never writes an
  # ErrorLog (that would alert again).
  def ingest_local(payload)
    Rails.application.executor.wrap { ingest(app_slug: DailyAppReport::HUB_SLUG, payload: payload) }
  rescue StandardError => e
    Rails.logger.warn("[error-alerts] could not record the hub's own alert: #{e.class}")
    nil
  end
end
