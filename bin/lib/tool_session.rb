# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "socket"
require "time"
require "uri"
require_relative "soul_secrets"
require_relative "http_retry"
require_relative "../../lib/tool_registry"

# ToolSession: a tool's side of tooling sessions (Alex McRitchie's ruling of
# 2026-12-30; SOP: docs/agents/agents/steffon/sops/tool-root-key.md). No app
# holds a static tool secret. A tool asks the hub for a one-hour session, minted
# with its soul's root key, and presents that session's token to its app.
#
#   client = ToolSession::Client.new(soul: "hank", tool: "email-to-prospect", caller: "alex at the desk")
#   answer = client.call do |token|
#     # one HTTP call; return what Net::HTTP returned (anything with #code and #body)
#     http.request(Net::HTTP::Post.new(uri, "Authorization" => "Bearer #{token}"))
#   end
#
# THE CALLER KEEPS NO BOOKS. #call hands the block a token and reads the answer:
#   * `expired`, `revoked`, `unknown`, `missing`: the kept session is forgotten, a
#     new one is minted and the block runs ONCE more. A second refusal raises.
#   * `wrong_scope`, `wrong_app`, `tool_not_registered`: a retry cannot help. It
#     raises Refused, whose message is the fix.
#   * `hub_unreachable`: the app could not ask the hub. It raises and says so.
# The code is the `code` of the app's JSON refusal (the engine's shared verifier
# answers a 401 with `{ error, code }`); any other answer is returned as it came.
#
# A session is kept in the soul's secret-cache folder (0600) until a minute before
# it expires. The root key is read from 1Password at each mint and is never
# written anywhere: where it lives is the soul's `tool_root_key` in
# config/soul_secret_sets.yml. NO TOKEN AND NO KEY IS EVER PRINTED: every line
# names the soul, the tool, the session's slug and times only.
module ToolSession
  HUB_ENV = "TOOL_SESSION_HUB_URL"
  DEFAULT_HUB = "https://mcritchie.studio"
  TOKEN_ENV = "TOOL_SESSION_TOKEN"
  MINT_PATH = "/api/v1/tool_sessions"
  # Stop using a kept session this many seconds before it expires.
  MARGIN = 60
  RETRY_CODES = %w[expired revoked unknown missing].freeze
  STOP_CODES = %w[wrong_scope wrong_app tool_not_registered].freeze
  UNREACHABLE = "hub_unreachable"
  NETWORK_ERRORS = [SocketError, SystemCallError, Timeout::Error, IOError, OpenSSL::SSL::SSLError, EOFError].freeze

  # A refusal with its machine-readable code. The message is what to do.
  class Refused < StandardError
    attr_reader :code

    def initialize(code, message)
      @code = code
      super(message)
    end
  end

  module_function

  def hub(env = ENV)
    url = env[HUB_ENV].to_s.strip
    (url.empty? ? DEFAULT_HUB : url).chomp("/")
  end

  # The fix a refusal code names, for +soul+ and +tool+.
  def fix(code, soul, tool, detail = nil)
    entry = ToolRegistry.find(tool)
    case code
    when "wrong_scope"
      "#{tool}'s session carries the scope #{entry ? entry.scope : 'the registry gives it'}, and the endpoint wants another. " \
        "Fix: call the endpoint this tool is registered for, or change its `scope` in config/tools.yml to the one the app checks."
    when "wrong_app"
      "#{tool}'s session is for #{entry ? entry.app : 'its registered app'}, and another app was called. " \
        "Fix: point the tool at that app, or change its `app` in config/tools.yml."
    when "tool_not_registered"
      "#{tool} is not registered under #{soul}. Fix: add it to config/tools.yml under #{soul} (scope, app, endpoints, ttl) and ship the hub."
    when "bad_root_key"
      "the hub does not know #{soul}'s root key: it was rotated or never recorded. " \
        "Fix: run the tool-root-key SOP (`bin/sop tool-root-key`); `bin/tool-root-key check #{soul}` shows which side is stale."
    when UNREACHABLE
      "the hub could not be reached#{detail ? " (#{detail})" : ''}, so no session can be minted or checked. Nothing was retried; run it again when the hub answers."
    else
      detail.to_s
    end
  end

  # The default transport: one JSON POST. Returns [status, body].
  def post_json(url, headers, body)
    uri = URI(url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = 5
    http.read_timeout = 20
    request = Net::HTTP::Post.new(uri.request_uri, { "Content-Type" => "application/json" }.merge(headers))
    request.body = JSON.generate(body)
    answer = HttpRetry.call { http.request(request) }
    [answer.code.to_i, answer.body.to_s]
  end

  class Client
    attr_reader :soul, :tool

    # +post+ is the transport seam for tests: ->(url, headers, body) { [status, body] }.
    def initialize(soul:, tool:, caller: nil, env: ENV, cfg: nil, post: nil, now: -> { Time.now })
      @soul = soul.to_s
      @tool = tool.to_s
      raise ArgumentError, "#{@soul.inspect} is not a soul slug" unless SoulSecrets::SLUG.match?(@soul)
      @caller = caller.to_s.strip.empty? ? "#{File.basename($PROGRAM_NAME)}@#{Socket.gethostname.split('.').first}" : caller.to_s.strip
      @env = env
      @cfg = cfg
      @post = post || ToolSession.method(:post_json)
      @now = now
    end

    # A live token: the kept session's, else a newly minted one.
    def token(fresh: false)
      kept = fresh ? nil : self.kept
      kept ? kept["token"] : mint!
    end

    # What is kept, without its token: { "slug", "label", "expires_at", "caller" } or nil.
    def status
      kept&.reject { |key, _| key == "token" }
    end

    # The kept session while it is this soul's, this tool's, this hub's and not
    # within MARGIN of its expiry; else nil.
    def kept
      path = kept_path(read: true)
      return nil unless path && File.exist?(path)

      SecretCache.check_file!(path)
      data = JSON.parse(File.read(path))
      return nil unless data.is_a?(Hash) && data.values_at("soul", "tool", "hub") == [@soul, @tool, ToolSession.hub(@env)]
      return nil if data["token"].to_s.empty? || Time.parse(data["expires_at"].to_s) - MARGIN <= @now.call

      data
    rescue JSON::ParserError, ArgumentError
      nil
    end

    def forget
      path = kept_path(read: true)
      File.delete(path) if path && (File.exist?(path) || File.symlink?(path))
      true
    rescue Errno::ENOENT
      true
    end

    # Mint a session with the soul's root key, keep it, and return its token.
    # Raises Refused (bad_root_key, tool_not_registered, hub_unreachable, ...).
    def mint!
      status, body = begin
        @post.call("#{ToolSession.hub(@env)}#{MINT_PATH}", { "Authorization" => "Bearer #{root_key}" },
                   { "tool" => @tool, "caller" => @caller })
      rescue *NETWORK_ERRORS => e
        raise Refused.new(UNREACHABLE, ToolSession.fix(UNREACHABLE, @soul, @tool, e.class.name))
      end
      data = parse(body)
      return keep(data) if status == 201 && !data["token"].to_s.empty? && data["session"].is_a?(Hash)
      raise Refused.new(UNREACHABLE, ToolSession.fix(UNREACHABLE, @soul, @tool, "HTTP #{status}")) if status >= 500
      raise Refused.new("throttled", "the hub is limiting mints from this address (HTTP 429); wait a minute and run it again") if status == 429

      code = data["code"].to_s
      known = ToolSession.fix(code, @soul, @tool)
      raise Refused.new(code.empty? ? "refused" : code, known.empty? ? "the hub refused the mint (HTTP #{status}): #{data['error']}" : known)
    end

    # Run one HTTP call with a live token. See the header: retry once on a session
    # that ended, stop with the fix on a refusal a retry cannot cure.
    def call
      answer = yield(token)
      code = refusal_code(answer)
      return answer unless code

      if RETRY_CODES.include?(code)
        forget
        answer = yield(mint!)
        again = refusal_code(answer)
        return answer unless again

        raise Refused.new(again, "the app still refuses #{@tool}'s session (#{again}) after one new mint; it was not retried again. " \
                                 "#{ToolSession.fix(again, @soul, @tool)}".strip)
      end
      raise Refused.new(code, ToolSession.fix(code, @soul, @tool))
    end

    private

    # The refusal code this client acts on, or nil. An answer that is not a
    # refusal, or carries another code, is the caller's to read.
    def refusal_code(answer)
      return nil unless answer.respond_to?(:code) && answer.code.to_i >= 400

      code = parse(answer.body)["code"].to_s
      (RETRY_CODES + STOP_CODES + [UNREACHABLE]).include?(code) ? code : nil
    end

    def parse(body)
      data = JSON.parse(body.to_s)
      data.is_a?(Hash) ? data : {}
    rescue JSON::ParserError
      {}
    end

    def cfg
      @cfg ||= SoulSecrets.config(@env)
    end

    # The root key, read from 1Password for this one mint. Never kept.
    def root_key
      manifest, entry = SoulSecrets.root_key_location(@soul, cfg)
      fields = SoulSecrets.fetch(manifest, entry, env: SoulSecrets.account_env(manifest, @env))
      fields.values.first
    rescue SoulSecrets::Unavailable, SoulSecrets::ConfigError => e
      raise Refused.new("root_key_unreadable", "#{@soul}'s root key could not be read: #{e.message}")
    end

    def keep(data)
      session = data["session"]
      record = { "soul" => @soul, "tool" => @tool, "hub" => ToolSession.hub(@env), "token" => data["token"],
                 "slug" => session["slug"], "label" => session["label"], "caller" => session["caller"],
                 "expires_at" => session["expires_at"] }
      SoulSecrets.ensure_soul_dir!(@soul, @env)
      SecretCache.atomic_write(kept_path, "#{JSON.generate(record)}\n")
      data["token"]
    end

    def kept_path(read: false)
      home = read ? SecretCache.readable_dir(@env) : SecretCache.dir(@env)
      home && File.join(home, @soul, "tool-session.#{@tool.gsub(/[^a-z0-9-]/, '_')}.json")
    end
  end
end
