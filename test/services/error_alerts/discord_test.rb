require "test_helper"

# [unit] ErrorAlerts::Discord: the message an alert posts. A front-door alert
# names the owner only when DISCORD_ALERTS_MENTION_USER_ID is set, and
# allowed_mentions lets only that user through; an ordinary error pings nobody;
# the app's error text never reaches `content`; the post links the hub page.
class ErrorAlerts::DiscordTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 11, 28, 18)

  def alert!(**over)
    payload = { "kind" => "front_door", "category" => "sign_in", "alert_fingerprint" => "fp-#{SecureRandom.hex(3)}",
                "error_class" => "RuntimeError", "message" => "@everyone boom", "count" => 2, "occurred_at" => NOW.iso8601,
                "context" => { "method" => "POST", "path" => "/magic_link", "controller" => "MagicLinksController" } }
    ErrorAlert.record!(app_slug: "cyvasse", payload: payload.merge(over.transform_keys(&:to_s)), now: NOW).alert
  end

  test "a front-door alert pings the configured user and only that user" do
    message = ErrorAlerts::Discord.message(alert!, env: { "DISCORD_ALERTS_MENTION_USER_ID" => "536552944271753216" })

    assert message[:content].start_with?("<@536552944271753216> Front door alert: Sign-in is failing on Cyvasse")
    assert_equal({ parse: [], users: [ "536552944271753216" ] }, message[:allowed_mentions])
    refute_includes message[:content], "@everyone", "the app's error text rides in the embed, never in content"
    embed = message[:embeds].sole
    assert_match %r{\Ahttps://[^/]+/admin/error_alerts/\d+\z}, embed[:url]
    assert_equal "2 this hour · 2 total", embed[:fields].find { |f| f[:name] == "Count" }[:value]
    assert_equal "POST /magic_link (MagicLinksController)", embed[:fields].find { |f| f[:name] == "Where" }[:value]
  end

  test "with no mention configured nobody is pinged, and an ordinary error never pings" do
    quiet = ErrorAlerts::Discord.message(alert!, env: {})
    loud_error = ErrorAlerts::Discord.message(alert!(kind: "error", category: "error"), env: { "DISCORD_ALERTS_MENTION_USER_ID" => "536552944271753216" })

    refute_match(/<@/, quiet[:content])
    assert_equal({ parse: [], users: [] }, quiet[:allowed_mentions])
    assert loud_error[:content].start_with?("Error alert: RuntimeError on Cyvasse")
    assert_equal [], loud_error[:allowed_mentions][:users]
  end

  test "post goes to the alerts webhook, else the internal one, else nowhere" do
    calls = []
    ReleaseNotes::DiscordClient.stub(:deliver, ->(**kwargs) { calls << kwargs }) do
      with_env("DISCORD_ALERTS_WEBHOOK_URL", nil) do
        with_env("DISCORD_INTERNAL_WEBHOOK_URL", "https://discord.example/int") { assert_equal :posted, ErrorAlerts::Discord.post(alert!) }
        with_env("DISCORD_INTERNAL_WEBHOOK_URL", nil) { assert_equal :not_configured, ErrorAlerts::Discord.post(alert!) }
      end
    end

    assert_equal [ "https://discord.example/int" ], calls.map { |c| c[:webhook_url] }
    assert_equal({ parse: [], users: [] }, calls.sole[:allowed_mentions])
  end
end
