# The hub's own error alerts. studio-engine's Studio::ErrorAlerts POSTs every
# app's ErrorLog rows to this hub; for the hub itself that would be HTTP to
# itself, so the sink records them in-process instead (ErrorAlerts.ingest_local).
# The engine's other gates still apply: production only, never QA, and on only
# while STUDIO_HEALTH_TOKEN or this sink is set. Guide: docs/agents/system/error-alerts.md.
Rails.application.config.after_initialize do
  Studio.error_alerts_app_slug = DailyAppReport::HUB_SLUG
  Studio.error_alerts_sink = ->(payload) { ErrorAlerts.ingest_local(payload) }
end
