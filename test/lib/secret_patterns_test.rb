# frozen_string_literal: true

# [unit] bin/lib/secret_patterns.rb, the one list of key shapes (task agent-session-guard).
# Every key in this file is built at run time from repeated letters. None is real.

require "minitest/autorun"
require "json"
require_relative "../../bin/lib/secret_patterns"

class SecretPatternsTest < Minitest::Test
  SHAPES = {
    "private-key-block" => "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaA\n-----END OPENSSH PRIVATE KEY-----",
    "stripe-key" => "sk_live_#{"a" * 24}",
    "aws-access-key-id" => "AKIA#{"B" * 16}",
    "github-token" => "ghs_#{"c" * 36}",
    "slack-token" => "xoxb-#{"1" * 12}-#{"d" * 12}",
    "heroku-api-key" => "HRKU-#{"e" * 60}",
    "1password-service-account-token" => "ops_#{"f" * 60}",
    "anthropic-api-key" => "sk-ant-#{"g" * 40}",
    "openai-api-key" => "sk-proj-#{"h" * 40}",
    "google-oauth-client-secret" => "GOCSPX-#{"i" * 28}",
    "resend-api-key" => "re_#{"j" * 8}_#{"k" * 24}",
    "discord-bot-token" => "M#{"l" * 23}.#{"m" * 6}.#{"n" * 27}",
    "solana-keypair-array" => "[#{(1..64).to_a.join(", ")}]"
  }.freeze

  def test_unit_the_table_covers_every_format
    assert_equal SecretPatterns::VALUE_FORMATS.keys.sort, SHAPES.keys.sort
  end

  def test_unit_findings_name_each_shape_and_never_return_the_value
    SHAPES.each do |name, value|
      found = SecretPatterns.findings("before #{value} after")
      assert_equal [name], found, name
      refute_includes found.join, value
    end
    assert_equal %w[github-token stripe-key], SecretPatterns.findings("#{SHAPES["stripe-key"]} #{SHAPES["github-token"]}")
  end

  def test_unit_redact_masks_each_shape_and_keeps_the_text_around_it
    SHAPES.each do |name, value|
      out = SecretPatterns.redact("before #{value} after")
      refute_includes out, value, name
      assert_equal "before [redacted] after", out, name
    end
  end

  def test_unit_ordinary_text_has_no_findings
    ["session 2aa216f6-7565-4bf4-bd01-70793c8ba617", "task-board-api.md risk-register", "[1, 2, 3]", "sk_live_short",
     "re_render the page", "ops_team", "git push origin main", "a" * 200, (1..63).to_a.inspect].each do |text|
      assert_empty SecretPatterns.findings(text), text
      assert_equal text, SecretPatterns.redact(text), text
    end
  end

  def test_unit_redact_masks_an_assignment_at_every_quoting_depth
    value = "s3cr3t-VALUE-9F2xQ"
    plain = JSON.generate("api_key" => value, "name" => "ok")
    once = JSON.generate("out" => plain)
    twice = JSON.generate("out" => once)
    ["API_KEY=#{value}", "api_key: #{value}", "export AUTH_TOKEN=\"#{value}\"", plain, once, twice].each do |text|
      out = SecretPatterns.redact(text)
      refute_includes out, value, text.gsub(value, "<value>")
      assert_includes out, "[redacted]"
    end
    assert_includes SecretPatterns.redact(once), "ok", "the field after the key survives"
    assert_equal "API_KEY=[redacted]", SecretPatterns.redact("API_KEY=#{value}"), "the key name is kept"
  end

  def test_unit_env_text_secrets
    real = "x9" * 16
    assert SecretPatterns.env_text_secrets?("PORT=3000\nRAILS_MASTER_KEY=#{real}\n")
    assert SecretPatterns.env_text_secrets?("export AGENT_API_SECRET=\"#{real}\"\n")
    assert SecretPatterns.env_text_secrets?("NOTE=#{SHAPES["stripe-key"]}\n"), "a key shape under a plain name"
    ["", "PORT=3000\nDATABASE_URL=postgres://localhost/dev\n", "RAILS_MASTER_KEY=\n", "RESEND_API_KEY=your-key-here\n",
     "GOOGLE_CLIENT_SECRET=<from 1Password>\n", "X_API_KEY=   # the key from the developer portal 2026\n",
     "APP_SESSION_KEY=_app_session_desk_name\n", "# RAILS_MASTER_KEY=#{real}x y\n", "API_TOKEN=${OTHER_TOKEN}\n",
     "SIGNING_ENABLED=true\n"].each do |text|
      refute SecretPatterns.env_text_secrets?(text), text.gsub(real, "<value>")
    end
  end
end
