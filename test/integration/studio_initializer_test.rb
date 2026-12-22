require "test_helper"

# config/initializers/studio.rb sets only settings studio-engine still reads.
#
# The engine retired Studio.magic_link_token_name and Studio.magic_link_store at
# 0.31.0: every magic link is a Studio::Link row, nothing reads the token name,
# and the store writer accepts :database alone. The engine keeps both accessors
# only so an initializer that still sets them boots; it drops them once no
# consumer sets them, and an initializer that still did would then fail to boot.
class StudioInitializerTest < ActiveSupport::TestCase
  INITIALIZER = Rails.root.join("config/initializers/studio.rb")
  RETIRED = %w[magic_link_token_name magic_link_store].freeze

  # [unit] Neither retired key appears in the initializer, as a setting or a comment.
  test "the initializer names no retired magic-link setting" do
    source = File.read(INITIALIZER)

    RETIRED.each do |key|
      refute source.match?(/\b#{key}\b/), "config/initializers/studio.rb still names #{key}"
    end
  end

  # [integration] The app boots in test with the engine loaded and this
  # initializer applied.
  test "the app boots with studio-engine loaded and configured" do
    assert_includes Rails.application.railties.map(&:class), Studio::Engine
    assert_equal "McRitchie Studio", Studio.app_name
  end

  # [unit] voice-profile-on-every-profile: the hub turns the engine's voice row
  # on, and tests run the fake embedder. Every lock has the setting, so no guard
  # (task engine-deprecation-ledger).
  test "the initializer turns the voice row on, with the fake embedder in test" do
    source = File.read(INITIALIZER)

    assert_includes source, "  config.voice_profile = true\n"
    assert_includes source, '  config.voice_embedder = "fake" if Rails.env.test?'
    refute_match(/respond_to\?\(:voice_profile=\)/, source)
  end

  # [integration] The setting is on in this app.
  test "the voice row is on" do
    assert Studio.voice_profile
    assert_equal "fake", Studio.voice_embedder
  end
end
