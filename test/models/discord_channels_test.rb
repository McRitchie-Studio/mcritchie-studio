require "test_helper"

# [unit] DiscordChannels — the lanes the app posts to, split by who the
# message comes from. A lane's webhook is a secret read from ENV; an unset lane
# is nil (callers skip), and an unknown lane is a typo that raises.
class DiscordChannelsTest < ActiveSupport::TestCase
  def with_env(key, value)
    original = ENV[key]
    ENV[key] = value
    yield
  ensure
    ENV[key] = original
  end

  test "three lanes, external, internal and alerts, each with its own env var, channel and 1Password field" do
    assert_equal %i[external internal alerts], DiscordChannels::LANES.keys
    envs = DiscordChannels::LANES.values.map { |lane| lane[:env] }
    assert_equal envs.uniq, envs, "no two lanes may share a webhook"
    assert_equal "#alerts", DiscordChannels.channel_label(:alerts)
    assert_equal "alerts-webhook", DiscordChannels.lane(:alerts)[:op_field]
    assert_equal "#external-communication", DiscordChannels.channel_label(:external)
    assert_equal "internal-communication-webhook", DiscordChannels.lane(:internal)[:op_field]
  end

  test "a lane resolves its webhook from its own env var, and nil when unset or blank" do
    with_env("DISCORD_EXTERNAL_WEBHOOK_URL", "https://discord.example/webhooks/ext") do
      assert_equal "https://discord.example/webhooks/ext", DiscordChannels.webhook_url(:external)
      assert DiscordChannels.configured?(:external)
    end
    with_env("DISCORD_EXTERNAL_WEBHOOK_URL", "  ") { assert_nil DiscordChannels.webhook_url(:external) }
    with_env("DISCORD_EXTERNAL_WEBHOOK_URL", nil) { refute DiscordChannels.configured?(:external) }
  end

  test "an unknown lane raises rather than posting nowhere quietly" do
    error = assert_raises(DiscordChannels::UnknownLane) { DiscordChannels.webhook_url(:scratch_pad) }
    assert_match(/external, internal, alerts/, error.message)
  end

  test "the alerts lane falls back to the internal lane while its own webhook is unset" do
    with_env("DISCORD_ALERTS_WEBHOOK_URL", nil) do
      with_env("DISCORD_INTERNAL_WEBHOOK_URL", "https://discord.example/webhooks/int") do
        assert_equal :internal, DiscordChannels.resolve(:alerts)
        assert_equal "https://discord.example/webhooks/int", DiscordChannels.delivery_url(:alerts)
      end
      with_env("DISCORD_INTERNAL_WEBHOOK_URL", nil) { assert_nil DiscordChannels.delivery_url(:alerts) }
    end
    with_env("DISCORD_ALERTS_WEBHOOK_URL", "https://discord.example/webhooks/alerts") do
      assert_equal "https://discord.example/webhooks/alerts", DiscordChannels.delivery_url(:alerts)
    end
    with_env("DISCORD_EXTERNAL_WEBHOOK_URL", nil) { assert_nil DiscordChannels.resolve(:external), "a lane with no fallback stays unset" }
  end
end
