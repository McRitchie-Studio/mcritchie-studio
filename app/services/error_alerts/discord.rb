module ErrorAlerts
  # The Discord message for one alert, and its delivery on the `alerts` lane of
  # DiscordChannels (DISCORD_ALERTS_WEBHOOK_URL, else the internal lane).
  #
  # THE PING. A front-door alert mentions the user named by
  # DISCORD_ALERTS_MENTION_USER_ID (a Discord user id; Alex McRitchie's is
  # AgentPerson::OWNER[:external_id]). Unset, nobody is pinged: no Discord post
  # in this app mentioned him before this lane, so the ping is opt-in. Every
  # other alert pings nobody, and allowed_mentions lets only that one user
  # through, so an "@everyone" inside an app's error message stays inert.
  # The app's error text rides in the embed only, never in `content`.
  module Discord
    LANE = :alerts
    MENTION_ENV = "DISCORD_ALERTS_MENTION_USER_ID".freeze
    FRONT_DOOR_COLOR = 0xE5484D
    ERROR_COLOR = 0xF5A524

    module_function

    def mention_id(env: ENV)
      id = env[MENTION_ENV].to_s.strip
      id.match?(/\A\d{5,25}\z/) ? id : nil
    end

    def page_url(alert)
      base = "https://#{ENV.fetch('APP_HOST', 'mcritchie.studio')}"
      "#{base}#{Rails.application.routes.url_helpers.admin_error_alert_path(alert)}"
    end

    # { content:, embeds:, allowed_mentions: } — pure, so tests read it without a network.
    def message(alert, env: ENV)
      words = alert.explanation
      ping = alert.front_door? ? mention_id(env: env) : nil
      lead = alert.front_door? ? "Front door alert" : "Error alert"
      content = [ ping && "<@#{ping}>", "#{lead}: #{words.headline}" ].compact.join(" ")
      fields = [
        { name: "App", value: alert.app_name, inline: true },
        { name: "Count", value: "#{alert.hour_occurrences} this hour · #{alert.occurrences} total", inline: true },
        { name: "Kind", value: alert.front_door? ? "Front door (#{alert.category.tr('_', ' ')})" : "Error", inline: true }
      ]
      fields << { name: "Where", value: words.where.to_s.truncate(1000), inline: false } if words.where.present?
      fields << { name: "Read it", value: page_url(alert), inline: false }
      {
        content: content.truncate(1900),
        embeds: [ {
          title: words.headline.truncate(250),
          url: page_url(alert),
          description: words.what_failed.truncate(1500),
          color: alert.front_door? ? FRONT_DOOR_COLOR : ERROR_COLOR,
          fields: fields,
          footer: { text: "#{alert.error_class.to_s.truncate(200)} · #{alert.alert_fingerprint.first(8)}" },
          timestamp: alert.last_seen_at.iso8601
        } ],
        allowed_mentions: { parse: [], users: [ ping ].compact }
      }
    end

    # Post it. Returns :posted, or :not_configured when no lane has a webhook.
    # Raises ReleaseNotes::DiscordClient::DeliveryError on a failed post.
    def post(alert, env: ENV)
      url = DiscordChannels.delivery_url(LANE)
      return :not_configured if url.nil?

      ReleaseNotes::DiscordClient.deliver(**message(alert, env: env), webhook_url: url)
      :posted
    end
  end
end
