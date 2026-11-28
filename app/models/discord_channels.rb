# The team's Discord channels this app posts to, as LANES, split by who the
# message comes from, because each will want its own bot filters:
#
#   external — messages from the OUTSIDE WORLD: /build app requests, and later
#              anything a customer or visitor sends in.
#   internal — the team talking to itself: agents, releases, operators.
#   alerts   — the apps' error alerts (ErrorAlertNotifyJob). While its webhook
#              is unset it FALLS BACK to the internal lane (`fallback:`), so an
#              alert is never lost to a missing channel.
#
# A lane's webhook URL is a secret, so it lives in ENV (set on Heroku from the
# 1Password item discord.webhooks, field `op_field`) and never in this file.
# An unset lane answers nil: callers skip the post and log, and nothing else
# breaks — a missing webhook must never cost a visitor anything.
module DiscordChannels
  LANES = {
    external: {
      env: "DISCORD_EXTERNAL_WEBHOOK_URL",
      channel: "external-communication",
      op_field: "external-communication-webhook",
      purpose: "Messages from the outside world: app requests from /build, and inbound customer messages."
    },
    internal: {
      env: "DISCORD_INTERNAL_WEBHOOK_URL",
      channel: "internal-communication",
      op_field: "internal-communication-webhook",
      purpose: "Internal communication between the team and its agents."
    },
    alerts: {
      env: "DISCORD_ALERTS_WEBHOOK_URL",
      channel: "alerts",
      op_field: "alerts-webhook",
      purpose: "Error alerts from every app; front-door (sign-in) failures can ping the owner.",
      fallback: :internal
    }
  }.freeze

  class UnknownLane < ArgumentError; end

  module_function

  def lane(name)
    LANES.fetch(name.to_sym) { raise UnknownLane, "unknown Discord lane #{name.inspect} — known: #{LANES.keys.join(', ')}" }
  end

  # The lane's webhook URL, or nil when it is not configured.
  def webhook_url(name) = ENV[lane(name).fetch(:env)].presence

  def configured?(name) = !webhook_url(name).nil?

  # The lane that will actually carry a post to `name`: itself when set, else
  # its fallback lane when that is set, else nil. Never the URL.
  def resolve(name)
    return name.to_sym if configured?(name)

    fallback = lane(name)[:fallback]
    fallback && configured?(fallback) ? fallback : nil
  end

  # The webhook a post to `name` uses, after the fallback.
  def delivery_url(name) = (lane_name = resolve(name)) && webhook_url(lane_name)

  # "#external-communication" — for copy on pages and in logs. Never the URL.
  def channel_label(name) = "##{lane(name).fetch(:channel)}"
end
