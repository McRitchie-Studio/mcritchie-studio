# One distinct error alert from one app: the satellites' signed POSTs to
# /api/v1/error_alerts (studio-engine Studio::ErrorAlerts), the hub's own
# ErrorLog rows (recorded in-process), and the hourly front-door probe
# (FrontDoorProbeJob). Guide: docs/agents/system/error-alerts.md.
#
# A row is keyed by app_slug + alert_fingerprint, which the engine derives from
# the category, the error class and the message with its variable parts blanked.
# A repeat bumps the counts and the latest details under a row lock.
#
# DEDUPE. The Discord post (ErrorAlertNotifyJob) goes out at most once per
# POST_EVERY per row: #record! answers notify: true only when no post went out in
# the last hour, and stamps last_posted_at in the same lock, so racing receipts
# cannot both post. The page (/admin/error_alerts/:id) always shows the live
# counts.
class ErrorAlert < ApplicationRecord
  KINDS = %w[front_door error].freeze
  CATEGORIES = %w[magic_link_delivery mail_transport_missing sign_in login_page_down error].freeze
  POST_EVERY = 1.hour
  HOUR = 1.hour
  MAX_MESSAGE = 2000
  MAX_FRAMES = 20
  MAX_CONTEXT_KEYS = 20

  validates :app_slug, :alert_fingerprint, :error_class, :first_seen_at, :last_seen_at, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :category, inclusion: { in: CATEGORIES }

  scope :recent, -> { order(last_seen_at: :desc) }
  scope :front_door, -> { where(kind: "front_door") }

  Receipt = Struct.new(:alert, :notify, keyword_init: true) do
    def notify? = notify
  end

  # Record one alert payload (string or symbol keys, the engine's SCHEMA 1
  # shape). Returns a Receipt; notify? says the caller should post it.
  def self.record!(app_slug:, payload:, now: Time.current)
    payload = payload.to_h.deep_stringify_keys
    fingerprint = payload["alert_fingerprint"].to_s.presence || fallback_fingerprint(app_slug, payload)
    count = payload["count"].to_i.clamp(1, 1_000_000)
    occurred = parse_time(payload["occurred_at"]) || now

    alert = find_or_create_by!(app_slug: app_slug.to_s, alert_fingerprint: fingerprint[0, 64]) do |row|
      row.assign_attributes(category_fields(payload).merge(first_seen_at: occurred, last_seen_at: occurred,
                                                            hour_started_at: now))
    end
    notify = false
    alert.with_lock do
      alert.roll_hour(now)
      alert.assign_attributes(details(payload))
      alert.occurrences += count
      alert.hour_occurrences += count
      alert.last_seen_at = [ alert.last_seen_at, occurred ].compact.max
      alert.first_seen_at = [ alert.first_seen_at, occurred ].compact.min
      if alert.last_posted_at.nil? || alert.last_posted_at <= now - POST_EVERY
        alert.last_posted_at = now
        notify = true
      end
      alert.save!
    end
    Receipt.new(alert: alert, notify: notify)
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  def self.category_fields(payload)
    category = CATEGORIES.include?(payload["category"].to_s) ? payload["category"].to_s : "error"
    kind = KINDS.include?(payload["kind"].to_s) ? payload["kind"].to_s : (category == "error" ? "error" : "front_door")
    { category: category, kind: kind, error_class: payload["error_class"].to_s.presence&.first(200) || "Error" }
  end

  def self.details(payload)
    context = payload["context"].is_a?(Hash) ? payload["context"].first(MAX_CONTEXT_KEYS).to_h.transform_values { |v| v.to_s.first(300) } : {}
    {
      message: payload["message"].to_s.first(MAX_MESSAGE),
      backtrace: Array(payload["backtrace"]).first(MAX_FRAMES).map { |line| line.to_s.first(300) },
      context: context,
      mail_transport: payload["mail_transport"].is_a?(Hash) ? payload["mail_transport"].slice("configured", "transport", "delivery_method") : nil,
      engine_version: payload["engine_version"].to_s.first(40).presence,
      environment: payload["environment"].to_s.first(40).presence,
      source_error_log: payload["error_log_slug"].to_s.first(80).presence
    }.merge(category_fields(payload))
  end

  def self.fallback_fingerprint(app_slug, payload)
    Digest::SHA256.hexdigest([ app_slug, payload["category"], payload["error_class"], payload["message"].to_s.gsub(/\d+/, "N") ].join("|"))[0, 32]
  end

  def self.parse_time(value)
    Time.iso8601(value.to_s)
  rescue ArgumentError
    nil
  end

  def front_door? = kind == "front_door"

  # A new hour of counting opens HOUR after the last one did.
  def roll_hour(now)
    return if hour_started_at && hour_started_at > now - HOUR

    self.hour_started_at = now
    self.hour_occurrences = 0
  end

  def app_entry = AppCatalog.app(app_slug)
  def app_name = app_entry&.name || app_slug.to_s.titleize

  # The app's own ErrorLog row, on the app (studio-engine's /error_logs/:id).
  def app_error_log_url
    base = app_entry&.production_url
    return nil if base.blank? || source_error_log.blank?

    "#{base.chomp('/')}/error_logs/#{source_error_log}"
  end

  def explanation = ErrorAlerts::Explainer.new(self)
end
