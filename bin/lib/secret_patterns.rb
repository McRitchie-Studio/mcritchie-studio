# frozen_string_literal: true

# SecretPatterns: the one list of key shapes the agent tooling knows.
#
# Three readers share it, so a new shape is added once:
#   - bin/atomic-capture-hook masks values before a tool call is stored (redact);
#   - bin/lib/desk_preserve.rb scans unpushed commits before a preserve push (findings);
#   - bin/lib/session_guard.rb asks whether a `.env` file holds a secret (env_file_secrets?).
#
# No method here returns or prints a matched value. `findings` returns shape NAMES only.
module SecretPatterns
  REDACTED_VALUE = "[redacted]"

  # A variable or field NAME that holds a secret.
  SECRET_NAME = /
    SECRET|TOKEN|PASSWORD|PASSWD|API[_-]?KEY|PRIVATE[_-]?KEY|ACCESS[_-]?KEY|
    SECRET[_-]?KEY|_KEY|CREDENTIAL|WEBHOOK|SIGNING|MNEMONIC|SEED[_-]?PHRASE
  /xi

  # An assignment whose KEY names a secret. Groups: 1 key, 2 separator, 3 opening quote,
  # 4 value. It covers shell `KEY=VALUE`, YAML `KEY: VALUE` and JSON `"KEY":"VALUE"`.
  # The backslash runs cover JSON nested in a JSON string, where every quote is escaped
  # (`\"api_key\":\"VALUE\"`), at any nesting depth. A backslash inside the value is part
  # of the value unless it leads into a quote, so the closing `\"` ends the value.
  SECRET_ASSIGNMENT = /
    ([A-Za-z0-9_.\-]*(?:#{SECRET_NAME.source})[A-Za-z0-9_.\-]*)
    (\\*['"]?\s*[:=]\s*)(\\*['"]?)((?:[^\s'",\\]|\\(?!\\*['"]))+)
  /xi

  PRIVATE_KEY_BLOCK = /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?-----END [A-Z0-9 ]*PRIVATE KEY-----/m
  BEARER = /\b([Bb]earer)\s+[A-Za-z0-9._\-]{20,}/

  # Values recognizable with no key beside them. Each is a provider's own fixed format,
  # so a match is a key and not prose. A plain UUID (the older Heroku key format) is NOT
  # here: session ids and record ids are UUIDs too.
  VALUE_FORMATS = {
    "private-key-block" => PRIVATE_KEY_BLOCK,
    "stripe-key" => /\b[sr]k_(?:live|test)_[A-Za-z0-9]{10,}/,
    "aws-access-key-id" => /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/,
    "github-token" => /\b(?:ghp|gho|ghs|ghr|ghu|github_pat)_[A-Za-z0-9_]{20,}/,
    "slack-token" => /\bxox[baprs]-[A-Za-z0-9-]{10,}/,
    "heroku-api-key" => /\bHRKU-[A-Za-z0-9_-]{20,}/,
    "1password-service-account-token" => /\bops_[A-Za-z0-9+\/=_-]{40,}/,
    "anthropic-api-key" => /\bsk-ant-[A-Za-z0-9_-]{20,}/,
    "openai-api-key" => /\bsk-(?!ant-)(?:proj-)?[A-Za-z0-9_-]{32,}/,
    "google-oauth-client-secret" => /\bGOCSPX-[A-Za-z0-9_-]{20,}/,
    "resend-api-key" => /\bre_[A-Za-z0-9]{8,}_[A-Za-z0-9]{16,}/,
    "discord-bot-token" => /\b[MNO][A-Za-z0-9_-]{23,25}\.[A-Za-z0-9_-]{6}\.[A-Za-z0-9_-]{27,}/,
    "solana-keypair-array" => /\[\s*(?:\d{1,3}\s*,\s*){63}\d{1,3}\s*\]/
  }.freeze

  # Values that stand in for a secret in an example file.
  PLACEHOLDER = /\A(?:|x+|\*+|\.+|changeme|change[_-]me|todo|tbd|none|null|nil|false|true|example|placeholder|
                    your[\w-]*|<[^>]*>|\$\{?\w+\}?|\[redacted\])\z/xi

  module_function

  # Mask every secret value in a string. The key of an assignment is kept.
  def redact(str, mask: REDACTED_VALUE)
    s = str.to_s
    return s if s.empty?

    s = s.gsub(SECRET_ASSIGNMENT) { "#{Regexp.last_match(1)}#{Regexp.last_match(2)}#{Regexp.last_match(3)}#{mask}" }
    VALUE_FORMATS.each_value { |format| s = s.gsub(format, mask) }
    s.gsub(BEARER, "\\1 #{mask}")
  end

  # The NAMES of the key shapes a text holds, sorted. Never a value.
  def findings(text)
    s = text.to_s.scrub("")
    VALUE_FORMATS.select { |_, format| s.match?(format) }.keys.sort
  end

  # True when dotenv text assigns a real value to a secret-named key, or holds a key shape.
  # A real value is 12 or more characters with a letter and a digit and no space, so a
  # placeholder, a comment and a cookie name (`_app_session`) do not count.
  def env_text_secrets?(text)
    s = text.to_s.scrub("")
    return true unless findings(s).empty?

    s.each_line.any? do |line|
      match = /\A\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)\z/m.match(line)
      next false unless match && match[1].match?(SECRET_NAME)

      value = match[2].sub(/(?:\A|\s)\s*#.*\z/m, "").strip.delete_prefix('"').delete_suffix('"').delete_prefix("'").delete_suffix("'")
      value.length >= 12 && value.match?(/[A-Za-z]/) && value.match?(/\d/) && !value.match?(/\s/) && !value.match?(PLACEHOLDER)
    end
  end
end
