# Posts one ErrorAlert to Discord (ErrorAlerts::Discord, the `alerts` lane of
# DiscordChannels, falling back to the internal lane). Enqueued by
# ErrorAlerts.ingest only when the alert's hourly post is owed, so a storm of
# repeats is one message.
#
# BEST EFFORT AND NEVER LOUD ABOUT ITSELF. A failed or unconfigured post is
# recorded on the row (last_post_error) and in the log, and is never retried and
# never an ErrorLog row: an ErrorLog row would raise another alert about the
# alert. The row and its page keep the error either way.
class ErrorAlertNotifyJob < ApplicationJob
  queue_as :default
  discard_on StandardError

  def perform(alert_id)
    alert = ErrorAlert.find_by(id: alert_id)
    return if alert.nil?
    # QA boots RAILS_ENV=production; only production's board posts.
    return if Studio.qa_environment?

    case ErrorAlerts::Discord.post(alert)
    when :posted
      alert.update_columns(posts_count: alert.posts_count + 1, last_post_error: nil, updated_at: Time.current)
    when :not_configured
      note(alert, "no Discord webhook: DISCORD_ALERTS_WEBHOOK_URL and DISCORD_INTERNAL_WEBHOOK_URL are unset")
    end
  rescue ReleaseNotes::DiscordClient::DeliveryError, ReleaseNotes::DiscordClient::MissingWebhook => e
    note(alert, e.message.to_s.gsub(%r{https?://\S+}, "[url]").first(250))
  end

  private

  def note(alert, reason)
    Rails.logger.warn("[error-alerts] alert #{alert&.id} not posted: #{reason}")
    alert&.update_columns(last_post_error: reason, updated_at: Time.current)
  end
end
