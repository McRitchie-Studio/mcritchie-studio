# frozen_string_literal: true

require "json"
require "net/http"
require "uri"
require "time"
require "fileutils"
require_relative "op_vaults"
require_relative "op_meter"
require_relative "projects_root"
require_relative "held_session"
require_relative "harness_key"
require_relative "http_retry"
require_relative "../../lib/task_usage_sandbox"

# AgentApi — the ONE agent-API client behind the narration/insights bin stack
# (bin/agent-activity, bin/atomic-capture-hook, bin/session-insights). Each of
# those used to RE-IMPLEMENT the same boilerplate: mint the 24h agent token
# (POST /api/v1/auth { secret }), cache it on disk at
# <projects>/.agents/atomic-capture/token.json (ONE cache shared across the
# whole stack, so `op read` runs at most ~once/day, never per call), source the
# secret (AGENT_API_SECRET env → the repo .env → 1Password `op read` LAST), and speak
# bearer-authed JSON to ATOMIC_CAPTURE_URL (default https://mcritchie.studio).
# This class is that boilerplate, extracted verbatim. A machine that holds a
# harness key presents it before the shared token wherever the board takes it
# (#call, HarnessKey::DOORS), so a logged-out agent narrates and reads with it.
#
# PARAMETERIZED only where the scripts genuinely diverge: the HTTP timeouts (the
# PostToolUse hook fires on EVERY tool call so it must fail in ~1-2s; the
# narration CLI and the SessionStart hook afford a little more). Everything the
# scripts agreed on — cache path, refresh margin, secret order, base_url —
# stays shared and unparameterized. The 401 policy stays with the CALLER: the
# client only EXPOSES invalidate_token! (bin/agent-activity and the capture hook
# invalidate on a 401; bin/session-insights deliberately never does).
#
# Same error posture as the scripts it serves: BEST-EFFORT, never raises —
# every failure degrades to nil, so telemetry can never break the session.
class AgentApi
  # Presence — the tiny nil/false/blank helpers every AgentApi-consuming script
  # (bin/atomic-event, bin/atomic-capture-hook, bin/session-insights) used to
  # repeat as private methods delegating to @api.present?. Include in the
  # script's class; AgentApi itself includes it too (re-exposing present? as its
  # public helper), so the logic lives exactly once.
  module Presence
    private

    def present?(value)
      !value.nil? && value != false && !value.to_s.strip.empty?
    end

    def blank_to_nil(value)
      present?(value) ? value : nil
    end

    def first_present(hash, *keys)
      keys.each do |key|
        value = hash[key]
        return value if present?(value)
      end
      nil
    end
  end

  include Presence
  public :present?

  OP = "/opt/homebrew/bin/op"
  # The board secret is a SHARED agent credential, not an admin one — it
  # resolves in the agent vault. See bin/lib/op_vaults.rb for why the vault
  # name is no longer written down in eleven places.
  SECRET_REF = OpVaults.ref("Agent API Secret", "AGENT_API_SECRET")
  # Reuse a cached token until this margin (seconds) before its 24h expiry.
  TOKEN_REFRESH_MARGIN = 300
  # `AGENT_LEGACY_TOKEN=off` stops this client using the shared secret's token at
  # all: a call then needs a login (HeldSession), and without one it is not made.
  # That is the degraded mode: nothing is recorded, and no actor is declared
  # under a credential that names nobody.
  LEGACY_ENV = "AGENT_LEGACY_TOKEN"
  LEGACY_OFF = %w[off 0 false no].freeze
  # The request header that names the calling script in the board's legacy-use
  # census (LegacyAuthUse). Client-asserted; the board uses it for counting only.
  CALLER_HEADER = "X-Agent-Caller"

  # One call that presents a login first, then this machine's harness key, then
  # the shared token. `session` is a HeldSession login, or nil.
  # - The login, when one is given; any answer but 401 (it ended) is returned.
  # - The harness key, when the machine holds one and the board takes it on this
  #   call (HarnessKey.accepts?: reads, narration, the mint doors). Any answer
  #   HarnessKey.fall_back? does not name is returned.
  # - The shared token otherwise. With it off (LEGACY_ENV) the call is not made,
  #   and the last answer (a login's or the key's refusal) is returned.
  # `api` is an AgentApi, or a stand-in with #token, #http_json and
  # #invalidate_token! (and #harness_key, when it stands in for a keyed machine).
  def self.call(api, method, path, body = nil, session: nil)
    res = nil
    if session && !session["token"].to_s.empty?
      res = api.http_json(method, path, body, bearer: session["token"])
      return res unless res && res.code.to_i == 401
    end
    key = api.respond_to?(:harness_key) && HarnessKey.accepts?(method, path, body) ? api.harness_key : nil
    if key
      res = api.http_json(method, path, body, bearer: key)
      return res unless HarnessKey.fall_back?(res)
    end
    token = api.token
    return res unless token

    res = api.http_json(method, path, body, bearer: token)
    api.invalidate_token! if res && res.code.to_i == 401
    res
  end

  # The repo this script stack ships in (bin/lib/ → two levels up) — the CONFIG
  # anchor for the .env secret fallback. A worktree ships its own bin/, so this
  # resolves to the worktree root there, exactly as the inlined versions did
  # (each anchored one level up from bin/).
  REPO_ROOT = File.expand_path("../..", __dir__)

  # +env+ is exposed because it is what RESOLVED projects_dir — and the marker
  # sandbox (bin/lib/session_markers.rb) must evaluate its "was the store pinned?"
  # rule against that SAME env, not the process ENV. A test that injects an env
  # here is correctly pinned even though the process ENV is not.
  attr_reader :open_timeout, :read_timeout, :env

  def initialize(open_timeout:, read_timeout:, env: ENV)
    @env = env
    @open_timeout = open_timeout
    @read_timeout = read_timeout
  end

  # ── Base URL ───────────────────────────────────────────────────────────────

  # Activities, actions and insights MUST land on the same server for the
  # server-side activity attribution to work — so the whole stack shares this one
  # ATOMIC_CAPTURE_URL resolution.
  def base_url
    url = @env["ATOMIC_CAPTURE_URL"].to_s.strip
    url.empty? ? "https://mcritchie.studio" : url
  end

  # ── Token: mint once, cache to disk under the 24h expiry ──────────────────

  def legacy_token_allowed?
    !LEGACY_OFF.include?(@env[LEGACY_ENV].to_s.strip.downcase)
  end

  # The logins this harness session holds (HeldSession), for #call's `session:`.
  def held_session(soul: nil, tier: nil, session_id: nil)
    HeldSession.find(env: @env, projects_dir: projects_dir, soul: soul, tier: tier, session_id: session_id)
  end

  # This machine's harness key (HarnessKey), or nil when it holds none. It is not
  # the shared token: AGENT_LEGACY_TOKEN=off leaves it in use.
  def harness_key
    HarnessKey.token(projects_dir, env: @env)
  end

  # The bearer token — the unexpired disk cache when present, else minted via
  # POST /api/v1/auth and written back to the cache. nil on any failure, and nil
  # when the shared token is turned off (LEGACY_ENV).
  def token
    return nil unless legacy_token_allowed?

    cached = read_cached_token
    return cached if cached

    secret = agent_secret
    return nil unless secret

    res = http_json(:post, "/api/v1/auth", { "secret" => secret }, bearer: nil)
    return nil unless res && res.code.to_i.between?(200, 299)

    body = JSON.parse(res.body) rescue {}
    tok = body["token"]
    write_cached_token(tok, body["expires_at"]) if present?(tok)
    tok
  rescue StandardError
    nil
  end

  # Drop the cached token (the caller's 401 policy) so the next call re-mints.
  #
  # GUARDED, like every other write into the operator's real .agents state — and
  # this one is routinely exercised: the narration leak this guard family was built
  # for fired an authenticated GET at the PRODUCTION board on every unpinned suite
  # run, and a 401 on that GET drives exactly this delete.
  #
  # HONEST SEVERITY, because it sets the priority and an overstatement here would
  # be its own bug: token.json is a RE-MINTABLE CACHE, not a credential. `token`
  # (above) re-mints from the 1Password/env secret on the very next call, so a stray
  # delete is a self-healing cache eviction — a wasted `op read`, not credential
  # destruction, and nothing an operator would notice. It is guarded because it is
  # an unguarded write into the real store and the whole point of this family is
  # that there is no such thing as a write we may leave to luck; not because it is
  # an emergency.
  def invalidate_token!
    File.delete(guarded_token_cache_path)
  rescue StandardError
    nil
  end

  # ── HTTP (bounded timeouts, nil on any failure) ────────────────────────────

  def http_get(path, bearer:)
    http_request(Net::HTTP::Get, path, nil, bearer: bearer)
  end

  def http_json(method, path, body, bearer:)
    klass = { get: Net::HTTP::Get, post: Net::HTTP::Post, delete: Net::HTTP::Delete }.fetch(method)
    http_request(klass, path, body, bearer: bearer)
  end

  # ── Paths + tiny helpers (the scripts' own marker reads share these) ───────

  def projects_dir
    dir = @env["CLAUDE_PROJECTS_DIR"].to_s.strip
    dir.empty? ? default_projects_dir : File.expand_path(dir)
  end

  private

  def token_cache_path
    File.join(projects_dir, ".agents", "atomic-capture", "token.json")
  end

  # token_cache_path resolved FOR MUTATION — the choke point for this store. Reads
  # (read_cached_token) use the raw builder: a read cannot pollute. Writes and the
  # delete come through here, so a sandboxed process that cannot prove its
  # destination aborts instead of falling back onto the operator's real cache.
  #
  # The pin comes from @env (which resolved projects_dir) and the arming from the
  # process ENV — TaskUsageSandbox.guard_env; see its comment for why the two
  # differ.
  def guarded_token_cache_path
    TaskUsageSandbox.enforce!(token_cache_path, store: "agent-token",
                                                env: TaskUsageSandbox.guard_env(@env))
  end

  def read_cached_token
    path = token_cache_path
    return nil unless File.file?(path)

    data = JSON.parse(File.read(path))
    return nil unless present?(data["token"])

    if present?(data["expires_at"])
      expires = Time.parse(data["expires_at"])
      return nil if Time.now >= (expires - TOKEN_REFRESH_MARGIN)
    end
    data["token"]
  rescue StandardError
    nil
  end

  # The cache holds a live bearer token, so it is owner-only (0600): created 0600,
  # and chmod-ed after the write so a cache an older writer left 0644 is tightened
  # on its next refresh. `perm:` alone applies only when the file is created.
  TOKEN_CACHE_MODE = 0o600

  def write_cached_token(tok, expires_at)
    path = guarded_token_cache_path
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.generate("token" => tok, "expires_at" => expires_at), perm: TOKEN_CACHE_MODE)
    File.chmod(TOKEN_CACHE_MODE, path)
  rescue StandardError
    nil
  end

  # ENV, then the repo .env, then 1Password — the same order as bin/task, and
  # the vault is LAST in both for the same reason. It used to sit second, ahead
  # of the .env that already holds the secret on every provisioned machine, so
  # the metered read won a race it should never have entered. See
  # bin/lib/task_board.rb#agent_secret for the measurement. The vault branch
  # stays: a fresh machine mid-bootstrap has no .env and nothing else to try.
  #
  # This client already caches its TOKEN on disk, which capped the damage here at
  # roughly one read per day rather than one per call — but the ordering was the
  # same defect, and a cold cache on an unprovisioned machine still paid it.
  def agent_secret
    # Blank-stripped for the same reason dotenv_secret rejects a blank value: a
    # set-but-blank AGENT_API_SECRET would short-circuit the .env and the vault.
    env = @env["AGENT_API_SECRET"].to_s.strip
    return env unless env.empty?

    from_dotenv = dotenv_secret(File.join(REPO_ROOT, ".env"))
    return from_dotenv if from_dotenv

    op_secret
  rescue StandardError
    nil
  end

  # Twin of bin/lib/task_board.rb#dotenv_secret — SAME rules, and they must stay
  # the same: the two chains resolve one secret for one fleet, and a machine whose
  # .env one accepts and the other rejects is the hardest kind of thing to debug.
  #
  # BOTH predicates are needed. `File.file?` alone (what this used to be) closes
  # the DIRECTORY case (Errno::EISDIR) but NOT a mode-000 regular file, which is
  # still `File.file?` => true and raises Errno::EACCES; `File.readable?` alone
  # closes EACCES but a directory is readable, so it lets EISDIR through. Every
  # unusable .env must come back nil so the caller falls through to the vault.
  # This client HAS a `rescue StandardError` upstream at #agent_secret, but that
  # swallowed these into an indistinguishable nil rather than skipping the file.
  def dotenv_secret(path)
    return nil unless File.file?(path) && File.readable?(path)

    line = File.readlines(path).find { |l| l.start_with?("AGENT_API_SECRET=") }
    line ? unquote(line.split("=", 2)[1]) : nil
  rescue SystemCallError
    nil
  end

  # Strips ONE matched pair of surrounding quotes; nil for an empty value. A bare
  # `AGENT_API_SECRET=` used to return "" — TRUTHY in Ruby — which short-circuited
  # the vault fallback and defeated the callers' own emptiness guards.
  def unquote(raw)
    value = raw.to_s.strip
    value = Regexp.last_match(1) if value =~ /\A"(.*)"\z/m || value =~ /\A'(.*)'\z/m
    value.empty? ? nil : value
  end

  # Memoized per client: the only metered step in the chain, and nothing about
  # the answer changes within one process. Failures memoize too — a retry bills.
  def op_secret
    return @op_secret if defined?(@op_secret)

    @op_secret = read_op_secret
  end

  def read_op_secret
    return nil unless File.executable?(OP)

    op = begin
      # Metered so `bin/op-reads` can say WHICH command spent this read. The
      # wrapper runs the same child and returns the same string; it spawns no
      # process of its own, so `$?` still holds op's status for the caller.
      OpMeter.popen({}, [OP, "read", SECRET_REF], via: "agent_api", env: @env, err: File::NULL).strip
    rescue StandardError
      ""
    end
    op.empty? ? nil : op
  end

  def http_request(klass, path, body, bearer:)
    uri = URI.join(base_url, path)
    req = klass.new(uri)
    req["Authorization"] = "Bearer #{bearer}" if bearer
    req[CALLER_HEADER] = "bin/#{File.basename($PROGRAM_NAME.to_s)}"[0, 64]
    if body
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(body)
    end
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == "https")
    http.open_timeout = @open_timeout
    http.read_timeout = @read_timeout
    # Narration runs in hooks on one- and two-second deadlines: HttpRetry sends
    # nothing twice for those, and never waits past a longer caller's deadline.
    HttpRetry.call(retries: 1, deadline: @read_timeout) { http.request(req) }
  rescue StandardError
    nil
  end

  # The projects root when CLAUDE_PROJECTS_DIR is unset — see ProjectsRoot.
  def default_projects_dir
    ProjectsRoot.default_projects_dir(REPO_ROOT)
  end
end
