# The hub's own error alerts. studio-engine's Studio::ErrorAlerts POSTs every
# app's ErrorLog rows to this hub; for the hub itself that would be HTTP to
# itself, so the sink records them in-process instead (ErrorAlerts.ingest_local).
# The engine's other gates still apply: production only, never QA, and on only
# while STUDIO_HEALTH_TOKEN or this sink is set. Guarded by respond_to? so the
# hub boots on an engine that predates the standard (studio-engine < the release
# that ships docs/ERROR_ALERTS.md). Guide: docs/agents/system/error-alerts.md.
Rails.application.config.after_initialize do
  if Studio.respond_to?(:error_alerts_sink=)
    Studio.error_alerts_app_slug = DailyAppReport::HUB_SLUG
    Studio.error_alerts_sink = ->(payload) { ErrorAlerts.ingest_local(payload) }
  end
end
