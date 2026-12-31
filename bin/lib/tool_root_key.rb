# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "openssl"
require "securerandom"
require "uri"
require_relative "soul_secrets"
require_relative "tool_session"
require_relative "held_session"
require_relative "harness_key"
require_relative "http_retry"
require_relative "../../lib/tool_registry"

# ToolRootKeyCli: create, rotate and check a soul's tooling-session root key
# (bin/tool-root-key; SOP: docs/agents/agents/steffon/sops/tool-root-key.md).
#
# A root key is a random value this process mints. It goes to two places and no
# third: the soul's 1Password silo (config/soul_secret_sets.yml `tool_root_key`),
# on `op`'s stdin, and the hub, as a SHA-256 digest (POST /api/v1/tool_root_keys,
# admin login). It is never printed, never an argument and never written to disk.
#
# CREATING A CREDENTIAL NEEDS ALEX MCRITCHIE'S YES. `create` and `rotate` print
# what they will do and stop unless `--yes-alex-approved` is passed. The flag is
# how the operator's yes in chat is written down; it is not the yes.
#
# `rotate` heals a half-done `create` or `rotate`: it replaces the filed value and
# has the hub revoke whatever key and sessions it held, or record its first.
class ToolRootKeyCli
  OK = 0
  FAILED = 1
  USAGE_CODE = 3
  APPROVAL = "--yes-alex-approved"
  USAGE = "usage: tool-root-key create <soul> #{APPROVAL} | rotate <soul> #{APPROVAL} | check <soul>"
  NETWORK_ERRORS = ToolSession::NETWORK_ERRORS

  class Stop < StandardError; end

  # +http+ is the hub seam for tests: ->(method, path, body, token) { [status, parsed_json] }.
  def initialize(argv, env: ENV, out: $stdout, err: $stderr, http: nil, cfg: nil, key: nil)
    @argv = argv.dup
    @env = env
    @out = out
    @err = err
    @http = http || method(:hub_json)
    @cfg = cfg
    @key = key || -> { "mtrk_#{SecureRandom.hex(32)}" }
  end

  def run
    approved = !@argv.delete(APPROVAL).nil?
    verb, soul, *extra = @argv
    unless %w[create rotate check].include?(verb) && soul.to_s.match?(SoulSecrets::SLUG) && extra.empty?
      @err.puts(USAGE)
      return USAGE_CODE
    end

    @soul = soul
    @manifest, @entry = SoulSecrets.root_key_location(soul, cfg)
    raise Stop, "#{soul} owns no tool in config/tools.yml, so it holds no root key" unless ToolRegistry.souls.include?(soul)
    return check if verb == "check"

    @out.puts(plan(verb))
    unless approved
      @out.puts("Nothing was done. Creating a credential needs Alex McRitchie's yes in chat; after it, run this again with #{APPROVAL}.")
      return FAILED
    end
    write(verb)
  rescue Stop, SoulSecrets::Unavailable, SoulSecrets::ConfigError => e
    @err.puts("tool-root-key: #{e.message}")
    FAILED
  end

  private

  def cfg
    @cfg ||= SoulSecrets.config(@env)
  end

  def where
    account = @manifest["account"].to_s.empty? ? "the Studio 1Password account" : "the #{@manifest['account']} 1Password account"
    "#{account}, vault #{@entry['vault']}, item #{@entry['item'].inspect}, field #{@entry['fields'].first}"
  end

  def plan(verb)
    steps = ["mint a random root key in this process (never printed, never a command argument)",
             "#{verb == 'create' ? 'file it as a new item' : 'replace the value'} in #{where} (the value goes to `op` on stdin)",
             "record its SHA-256 digest on the hub #{ToolSession.hub(@env)} " \
             "(POST /api/v1/tool_root_keys#{'/rotate' if verb == 'rotate'}, admin login)"]
    steps << "the hub revokes #{@soul}'s old key and every live session it minted" if verb == "rotate"
    steps << "read the item back and compare its digest with the hub's"
    (["tool-root-key #{verb} #{@soul} will:"] + steps.each_with_index.map { |step, i| "  #{i + 1}. #{step}" }).join("\n")
  end

  def write(verb)
    token = admin_token
    env = SoulSecrets.account_env(@manifest, @env)
    held = filed_digest(env)
    live = hub_digest(token)
    if verb == "create"
      raise Stop, "#{@entry['item'].inspect} is already in 1Password; nothing was written. Use `rotate`." if held
      raise Stop, "the hub already holds a live root key for #{@soul}; nothing was written. Use `rotate`." if live
    end

    if verb == "rotate" && held.nil?
      raise Stop, "#{@entry['item'].inspect} could not be read from 1Password; nothing was written. " \
                  "`rotate` replaces the value of an item that is there; a first key is `create`."
    end

    key = @key.call
    SoulSecrets.file(@manifest, @entry, key, create: verb == "create", env: env)
    @out.puts("filed in 1Password (#{verb == 'create' ? 'new item' : 'value replaced'})")
    status, data = hub("POST", "/api/v1/tool_root_keys#{'/rotate' if verb == 'rotate'}",
                       { "soul" => @soul, "digest" => Digest::SHA256.hexdigest(key) }, token)
    unless [200, 201].include?(status)
      raise Stop, "the hub refused the digest (HTTP #{status}: #{data['error']}). 1Password now holds a key the hub does not know; " \
                  "run `bin/tool-root-key rotate #{@soul} #{APPROVAL}` to heal it."
    end
    ended = data.dig("data", "revoked_sessions")
    @out.puts("recorded on the hub#{", #{ended} live session(s) revoked" if ended}")
    check(token: token, env: env)
  end

  # Read the item back and compare digests. Read-only.
  def check(token: admin_token, env: SoulSecrets.account_env(@manifest, @env))
    filed = filed_digest(env)
    live = hub_digest(token)
    if filed && filed == live
      @out.puts("check: 1Password and the hub hold the same root key for #{@soul} (digest #{filed[0, 12]}…)")
      return OK
    end
    @err.puts("tool-root-key: MISMATCH for #{@soul}: 1Password #{filed ? "digest #{filed[0, 12]}…" : 'holds no item'}, " \
              "the hub #{live ? "digest #{live[0, 12]}…" : 'holds no live key'}. " \
              "Run the tool-root-key SOP's rotate step (after Alex McRitchie's yes).")
    FAILED
  end

  # The digest of the key 1Password holds, or nil when the item is not there.
  def filed_digest(env)
    value = SoulSecrets.fetch(@manifest, @entry, env: env).values.first
    Digest::SHA256.hexdigest(value)
  rescue SoulSecrets::Unavailable => e
    raise if OpMeter.last_hung? || e.message.include?("CLI is not at")

    nil
  end

  def hub_digest(token)
    status, data = hub("GET", "/api/v1/tool_root_keys/#{@soul}", nil, token)
    return nil if status == 404
    raise Stop, "the hub refused the read (HTTP #{status}: #{data['error']})" unless status == 200

    data.dig("data", "digest")
  end

  def hub(method, path, body, token)
    @http.call(method, path, body, token)
  rescue *NETWORK_ERRORS => e
    raise Stop, "the hub #{ToolSession.hub(@env)} could not be reached (#{e.class.name})"
  end

  # The admin login: AGENT_ADMIN_SESSION_TOKEN, else the one this harness session
  # holds (bin/agent-activity heartbeat steffon). A held login goes only to the
  # board it was granted on, never to another host.
  def admin_token
    explicit = @env[HeldSession::ADMIN_ENV].to_s.strip
    return explicit unless explicit.empty?

    if ToolSession.hub(@env) == ToolSession::DEFAULT_HUB
      login = HeldSession.find(env: @env.to_h, projects_dir: HarnessKey.projects_dir(@env), tier: "admin")
      return login["token"] if login && !login["token"].to_s.empty?
    end
    raise Stop, "no admin login is held. Take one first: `bin/agent-activity heartbeat steffon` and its grant " \
                "(or #{HeldSession::ADMIN_ENV} in the environment)."
  end

  def hub_json(method, path, body, token)
    uri = URI("#{ToolSession.hub(@env)}#{path}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = 5
    http.read_timeout = 20
    request = (method == "GET" ? Net::HTTP::Get : Net::HTTP::Post).new(uri.request_uri, "Authorization" => "Bearer #{token}",
                                                                                         "Content-Type" => "application/json")
    request.body = JSON.generate(body) if body
    answer = HttpRetry.call { http.request(request) }
    data = begin
      JSON.parse(answer.body.to_s)
    rescue JSON::ParserError
      {}
    end
    [answer.code.to_i, data.is_a?(Hash) ? data : {}]
  end
end
