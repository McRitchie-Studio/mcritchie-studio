# frozen_string_literal: true

require "json"
require "time"
require "fileutils"
require "securerandom"
require_relative "projects_root"
require_relative "op_vaults"
require_relative "op_meter"
require_relative "../../lib/task_usage_sandbox"

# SecretCache — the shared local cache for credentials that EXPIRE or ROTATE.
# Module doc: docs/agents/modules/secret-cache.md (registered as `secret-cache`).
#
# WHY (Alex McRitchie, 2026-10-27). 1Password's `op` hung from 06:14 to 08:17 MDT
# that morning and every ship waited on it. In the fourteen days before, about 77%
# of the 2,405 `op` reads were for one thing: the GitHub App credentials that mint a
# token which lives an hour. So 1Password becomes the FALLBACK: a credential with
# planned obsolescence is read from a deterministic local folder first, and `op` is
# read only on a miss, an expiry or a refresh, bounded, with a written contingency.
#
# WHERE. <projects>/.secret-cache (on this Mac /Users/alex/projects/.secret-cache),
# top-level and NOT inside .agents/, because local apps, desks and workflows on this
# Mac read it too. The directory is 0700 and every file 0600. Time Machine may back
# it up. It is never inside a git repository. A widened mode or a folder that has
# landed inside a repo FAILS LOUDLY (Unsafe), on read and on write.
#
# WHAT IS HERE, AND WHAT IS NOT. Cached secrets have planned obsolescence: GitHub
# App installation tokens (an hour), the machine's harness key (until revoked).
# Environment secrets (~/.zprofile, Heroku config) are meant to be stable and are
# NOT moved here. Production dynos cannot read this folder: it is a file on this Mac.
#
# THE RESOLUTION IS HOME-BASED (MCR_SECRET_CACHE_DIR, else CLAUDE_PROJECTS_DIR, else
# ~/projects), never __dir__-based, for the reason bin/gh-token#PROJECTS gives: an
# installed tooling snapshot lives at another path and must still reach the one
# shared folder.
#
# Ruby 2.6 syntax on purpose (no endless defs, no numbered params): bin/gh-token can
# load this under /usr/bin/ruby, like bin/lib/bounded_command.rb.
#
# NEVER A VALUE IN OUTPUT. Nothing here prints, logs or raises with a secret value.
# Status speaks in times; the manifest and README hold names and metadata only.
module SecretCache
  DIR_MODE = 0o700
  FILE_MODE = 0o600
  STORE = "secret-cache"
  MANIFEST = "manifest.json"
  README = "README.md"
  DIR_ENV = "MCR_SECRET_CACHE_DIR"

  GITHUB_FILE = "github-tokens.json"
  HARNESS_FILE = "harness-key.json"
  # GitHub App installation tokens live 3600 s; the last ten minutes are the
  # refresh window, so a read at 50 minutes mints and returns a fresh token.
  GITHUB_LIFETIME = 3600
  GITHUB_REFRESH_WINDOW = 600
  # A run that will hold a token for a long time (bin/release prepare/ship) starts
  # with one that has at least this much life left.
  LONG_RUN_MIN_LEFT = 45 * 60
  # Session start names any entry expired or expiring inside this horizon.
  SESSION_HORIZON = 3600

  # Raised when the folder is not safe to hold a credential: a widened mode, or a
  # location inside a git repository. Its message names the folder and the fix and
  # never a value.
  class Unsafe < StandardError; end

  # Raised when anything would put an ADMIN-vault credential on disk: an op-item
  # entry whose vault is an admin vault, or a GitHub slot for an identity whose
  # manifest entry is fed from one (github.deployer). A build lane must never be
  # able to lift an admin credential off this folder, so the write is refused
  # outright rather than quietly skipped. A subclass of Unsafe, so every caller
  # that already stops on an unsafe folder stops here too.
  class AdminVaultRefused < Unsafe; end

  # The admin vault's default name and the variable that renames it, from the
  # deployer lane (bin/lib/op_vaults.rb). Both count: the default stays admin even
  # when the variable points elsewhere.
  ADMIN_VAULT_DEFAULT = OpVaults::LANES.fetch(:deployer).fetch(:default_vault)
  ADMIN_VAULT_ENV = OpVaults::LANES.fetch(:deployer).fetch(:vault_env)

  CONTINGENCY = [
    "Use the other GitHub identity's cached token if it is still valid and its scope covers the job " \
    "(agent opens, reviews and merges PRs; deployer pushes main and deploys, and is never cached on disk).",
    "Run the token-session SOP (mcritchie-studio/docs/agents/modules/token-session.md).",
    "Ask Alex McRitchie to quit and reopen the 1Password app (that cleared the 2026-10-27 hang).",
    "Report it as a blocker: name the entry, the failing op read, and the steps tried."
  ].freeze

  GITHUB_COMMON = {
    "kind" => "github-app-token",
    "file" => GITHUB_FILE,
    "lifetime" => "60 minutes (GitHub App installation token)",
    "lifetime_seconds" => GITHUB_LIFETIME,
    "refresh_window" => "last 10 minutes: a read inside the window mints and returns a fresh token",
    "refresh_window_seconds" => GITHUB_REFRESH_WINDOW,
    "owner" => "steffon",
    "on_expired" => "bounded op read (about 14 s per attempt, under 30 s with its retry, bin/lib/op_meter.rb), mint, rewrite the cache",
    "contingency" => CONTINGENCY
  }.freeze

  # The default manifest entries. Names and metadata only: a value never appears
  # in the manifest. Long-lived 1Password items join only when named here (kind
  # "op-item"); none are by default — read bin/op-reads first, which now names the
  # item behind every bin/secret read.
  DEFAULT_ENTRIES = {
    "github.agent" => GITHUB_COMMON.merge(
      "identity" => "agent",
      "persist" => true,
      "source" => "1Password studio-agents/github.mcritchie-agent (app-id + private-key attachment)",
      "readers" => %w[bin/gh-token bin/gh-app-git-credential bin/lib/ci_status.rb bin/submit bin/pr-review
                      bin/dor-check bin/release]
    ),
    "github.deployer" => GITHUB_COMMON.merge(
      "identity" => "deployer",
      "persist" => false,
      "why_not_persisted" => "a build lane must not lift a deployer token off disk " \
                             "(bin/gh-token CACHEABLE_IDENTITIES); it is minted per call",
      "source" => "1Password studio-agents-admin/github.mcritchie-admin (app-id + private-key attachment)",
      "readers" => %w[bin/gh-token bin/gh-app-git-credential bin/release]
    ),
    "harness-key" => {
      "kind" => "harness-key",
      "file" => HARNESS_FILE,
      "lifetime" => "until revoked on the board",
      "refresh_window" => "none: the board answers a revoked key 401 and the tooling falls back to the shared token",
      "source" => "the board's grant (bin/harness-key request, then the Approve tap)",
      "owner" => "steffon",
      "readers" => %w[bin/lib/harness_key.rb bin/task bin/agent-activity bin/session-preflight],
      "on_expired" => "bin/harness-key request; until granted the tooling uses the shared agent token",
      "contingency" => [
        "The tooling already falls back to the shared agent token on a 401.",
        "Run bin/harness-key request and ask Alex McRitchie to approve it.",
        "Report it as a blocker if the shared token also fails."
      ]
    }
  }.freeze

  module_function

  # ── where ──────────────────────────────────────────────────────────────────

  # THE FOLDER, LAUNDERED. Every exported path to the folder goes through the
  # sandbox (lib/task_usage_sandbox.rb): an armed test run that is unpinned, or
  # pinned back at the operator's real folder, aborts here
  # (test/lib/state_store_containment_test.rb holds this file to that, LAYER 2a).
  def dir(env = ENV)
    TaskUsageSandbox.enforce!(location(env), store: STORE, env: TaskUsageSandbox.guard_env(env))
  end

  # The folder for a READ: nil, quietly, when a sandboxed run may not touch it, so
  # a read in a test answers "nothing cached" rather than reaching the real folder.
  def readable_dir(env = ENV)
    return nil if TaskUsageSandbox.violation(location(env), store: STORE, env: TaskUsageSandbox.guard_env(env))

    TaskUsageSandbox.enforce!(location(env), store: STORE, env: TaskUsageSandbox.guard_env(env))
  end

  # The raw resolution. Private: callers get #dir or #readable_dir.
  def location(env = ENV)
    override = env[DIR_ENV].to_s.strip
    return File.expand_path(override) unless override.empty?

    projects = env["CLAUDE_PROJECTS_DIR"].to_s.strip
    projects = File.expand_path("~/projects") if projects.empty?
    File.join(File.expand_path(projects), folder_name)
  end

  # ── safety ─────────────────────────────────────────────────────────────────

  # The directory (or a parent) that holds a REAL `.git`, or nil: a `.git` file (a
  # worktree's gitdir pointer) or a `.git` folder with a HEAD. A stray `.git` folder
  # with no HEAD (this Mac has ~/.git holding only info/) is not a repository.
  # A cache inside a repository is one `git add -A` away from a commit.
  def enclosing_repo(path)
    current = File.expand_path(path)
    loop do
      dot_git = File.join(current, ".git")
      return current if File.file?(dot_git) || File.file?(File.join(dot_git, "HEAD"))

      parent = File.dirname(current)
      return nil if parent == current

      current = parent
    end
  end

  def wider?(mode, allowed)
    (mode & 0o777 & ~allowed) != 0
  end

  # Fail loudly when the folder (if it exists) is unsafe. Cheap: a few stats.
  def check_safe!(env = ENV)
    home = readable_dir(env)
    return nil unless home

    repo = enclosing_repo(home)
    if repo
      raise Unsafe, "secret cache #{home} is inside the git repository at #{repo}; " \
                    "move it out (it belongs directly under the projects folder) — refusing to read or write it"
    end
    return home unless File.exist?(home)

    stat = File.lstat(home)
    raise Unsafe, "secret cache #{home} is a symlink; refusing it" if stat.symlink?

    mode = stat.mode & 0o777
    if wider?(mode, DIR_MODE)
      raise Unsafe, format("secret cache %s has mode %04o, wider than 0700; run `chmod 700 %s` " \
                           "and find what widened it", home, mode, home)
    end
    home
  end

  # A cache file must be a REGULAR file this user owns, at 0600 or narrower. A
  # symlink is refused (it could point a read or a later rename anywhere), and so
  # is a file another account owns (it could have been planted to be served).
  # +uid+ is a seam for the test: nothing else passes it.
  def check_file!(path, uid: Process.euid)
    return path unless File.exist?(path) || File.symlink?(path)

    stat = File.lstat(path)
    raise Unsafe, "secret cache file #{path} is a symlink; refusing it — delete it and let the tooling rewrite it" if stat.symlink?
    unless stat.file?
      raise Unsafe, "secret cache file #{path} is not a regular file; refusing it"
    end
    if stat.uid != uid
      raise Unsafe, "secret cache file #{path} is owned by uid #{stat.uid}, not this user (uid #{uid}); " \
                    "refusing it — delete it and find what wrote it"
    end

    mode = stat.mode & 0o777
    if wider?(mode, FILE_MODE)
      raise Unsafe, format("secret cache file %s has mode %04o, wider than 0600; run `chmod 600 %s` " \
                           "and find what widened it", path, mode, path)
    end
    path
  end

  # Create the folder if needed, prove it safe, and lay down the README and the
  # manifest. Every write goes through here. Under TASK_USAGE_SANDBOX an unpinned
  # run aborts rather than reach the operator's real folder.
  def ensure_home!(env = ENV)
    home = dir(env)
    check_safe!(env)
    unless File.directory?(home)
      FileUtils.mkdir_p(File.dirname(home))
      begin
        Dir.mkdir(home, DIR_MODE)
      rescue Errno::EEXIST
        nil
      end
      File.chmod(DIR_MODE, home)
    end
    check_safe!(env)
    write_readme(home)
    ensure_manifest(home)
    home
  end

  # ── files ──────────────────────────────────────────────────────────────────

  # The parsed JSON in +file+, or nil when it is absent or corrupt. Raises Unsafe
  # on a widened folder or file: a credential in a world-readable file is not a
  # cache miss.
  def read_json(file, env: ENV)
    check_safe!(env)
    home = readable_dir(env)
    return nil unless home

    path = File.join(home, file)
    return nil unless File.file?(path)

    check_file!(path)
    data = JSON.parse(File.read(path))
    data.is_a?(Hash) ? data : nil
  rescue JSON::ParserError, SystemCallError
    nil
  end

  # Write-then-rename, 0600 before the secret lands, so a reader never sees half a
  # file and no moment exists where the file is wider than 0600.
  def write_json(file, data, env: ENV)
    refuse_admin_github!(data, env) if file == GITHUB_FILE
    home = ensure_home!(env)
    atomic_write(File.join(home, file), "#{JSON.pretty_generate(data)}\n")
  end

  def delete(file, env: ENV)
    home = dir(env)
    path = File.join(home, file)
    File.delete(path) if File.exist?(path) || File.symlink?(path)
    true
  rescue Errno::ENOENT
    true
  end

  def file_exist?(file, env: ENV)
    home = readable_dir(env)
    !home.nil? && File.file?(File.join(home, file))
  end

  # The temp file is opened O_EXCL | O_NOFOLLOW under a random name: it must be a
  # NEW file this process created, never a pre-planted file or a symlink that would
  # send the secret somewhere else. Only a temp file this call created is cleaned up.
  def atomic_write(path, content)
    tmp = "#{path}.#{Process.pid}.#{SecureRandom.hex(8)}.tmp"
    created = false
    File.open(tmp, atomic_write_flags, FILE_MODE) do |f|
      created = true
      f.write(content)
    end
    File.chmod(FILE_MODE, tmp)
    File.rename(tmp, path)
    created = false
    path
  ensure
    File.delete(tmp) if created && tmp && File.file?(tmp) && !File.symlink?(tmp)
  end

  # The flags atomic_write opens its temp file with: create, and fail if the name
  # exists (O_EXCL) or is a symlink (O_NOFOLLOW).
  def atomic_write_flags
    File::CREAT | File::EXCL | File::WRONLY | File::NOFOLLOW
  end

  # ── the admin-vault refusal ───────────────────────────────────────────────

  def admin_vault?(vault, env = ENV)
    v = vault.to_s.strip
    return false if v.empty?

    configured = env[ADMIN_VAULT_ENV].to_s.strip
    v == ADMIN_VAULT_DEFAULT || (!configured.empty? && v == configured)
  end

  # True when an entry is fed from an admin vault: its own vault field, or a
  # source that names one ("studio-agents-admin/github.mcritchie-admin ...").
  def admin_entry?(meta, env = ENV)
    return false unless meta.is_a?(Hash)
    return true if admin_vault?(meta["vault"], env)

    source = meta["source"].to_s.sub(/\A1Password\s+/, "")
    admin_vault?(source.split("/").first, env)
  end

  def refuse_admin!(name, meta, env = ENV)
    return unless admin_entry?(meta, env)

    raise AdminVaultRefused, "secret cache: #{name} is fed from an admin vault and is never written to disk; " \
                             "read it per call instead (docs/agents/modules/secret-cache.md)"
  end

  # A GitHub store may hold only identities whose entry is not admin-fed.
  def refuse_admin_github!(data, env)
    return unless data.is_a?(Hash)

    entries = manifest_for_refusal(env)
    data.each_key do |identity|
      name, meta = entries.find { |_n, m| m["kind"] == "github-app-token" && m["identity"].to_s == identity.to_s }
      refuse_admin!(name, meta, env) if name
    end
  end

  # The manifest for a refusal check; the defaults when the folder is unreadable,
  # so a broken manifest can never loosen the refusal.
  def manifest_for_refusal(env)
    merged = DEFAULT_ENTRIES.dup
    begin
      manifest(env).each { |n, m| merged[n] = m }
    rescue StandardError
      nil
    end
    DEFAULT_ENTRIES.each { |n, m| merged[n] = m if admin_entry?(m, env) }
    merged
  end

  # ── legacy migration ───────────────────────────────────────────────────────

  # Move a legacy cache file into the folder and leave a symlink at the old path,
  # so a reader that still names the old path keeps working until every reader
  # has switched. The CALLER names and launders the legacy path (bin/gh-token,
  # bin/lib/harness_key.rb): this module never names <projects>/.agents.
  #
  # Idempotent. When the new file already exists and the legacy one is a regular
  # file (an older writer replaced the link by renaming over it), the legacy file
  # is re-pointed at the new one only when +relink+ is true — the caller has just
  # written the newer state.
  def adopt_legacy!(legacy_path, file, env: ENV, relink: false)
    return nil if legacy_path.to_s.empty?

    home = ensure_home!(env)
    target = File.join(home, file)
    legacy_is_file = File.file?(legacy_path) && !File.symlink?(legacy_path)
    if legacy_is_file && !File.exist?(target)
      content = File.read(legacy_path)
      # An admin-fed slot (the deployer) an older writer left is never adopted.
      content = "#{JSON.pretty_generate(JSON.parse(content).then { |d| d.is_a?(Hash) ? d.except(*admin_identities(env)) : {} })}\n" if file == GITHUB_FILE
      atomic_write(target, content)
      relink = true
    end
    return target unless relink && legacy_is_file

    link_tmp = "#{legacy_path}.#{Process.pid}.link"
    File.delete(link_tmp) if File.symlink?(link_tmp)
    File.symlink(target, link_tmp)
    File.rename(link_tmp, legacy_path)
    target
  rescue SystemCallError, JSON::ParserError
    target
  end

  def admin_identities(env)
    manifest_for_refusal(env).values.select { |m| m["kind"] == "github-app-token" && admin_entry?(m, env) }
                             .map { |m| m["identity"].to_s }
  end

  # ── manifest ───────────────────────────────────────────────────────────────

  def manifest(env = ENV)
    data = read_json(MANIFEST, env: env) || {}
    entries = data["entries"].is_a?(Hash) ? data["entries"] : {}
    merged = {}
    defaults(env).each { |name, meta| merged[name] = meta.merge(entries[name].is_a?(Hash) ? entries[name] : {}) }
    entries.each { |name, meta| merged[name] ||= meta if meta.is_a?(Hash) }
    merged
  rescue Unsafe
    raise
  rescue StandardError
    DEFAULT_ENTRIES.dup
  end

  def entry(name, env = ENV)
    manifest(env)[name.to_s]
  end

  # Keep the operator's edits; add any default entry the file lacks.
  def ensure_manifest(home)
    path = File.join(home, MANIFEST)
    data = begin
      File.file?(path) ? JSON.parse(File.read(path)) : {}
    rescue JSON::ParserError
      {}
    end
    data = {} unless data.is_a?(Hash)
    entries = data["entries"].is_a?(Hash) ? data["entries"] : {}
    changed = !File.file?(path)
    DEFAULT_ENTRIES.each do |name, meta|
      next if entries[name].is_a?(Hash)

      entries[name] = meta
      changed = true
    end
    return path unless changed

    data["about"] = "Names and metadata only, never a value. Rules: README.md here; " \
                    "doc: mcritchie-studio/docs/agents/modules/secret-cache.md"
    data["entries"] = entries
    atomic_write(path, "#{JSON.pretty_generate(data)}\n")
  end

  # Stamp expires_at on mint (and clear a recorded failure), or record a failed
  # refresh. Best-effort: bookkeeping never fails the read it describes.
  def record_mint!(name, expires_at, env: ENV)
    update_entry!(name, env) do |meta|
      meta["expires_at"] = expires_at.utc.iso8601
      meta.delete("last_refresh_failed_at")
      BACKOFF_KEYS.each { |key| meta.delete(key) }
    end
  end

  # A good mint of a secret that is never cached (the GitHub deployer): clear the
  # recorded failure and stamp nothing, since no copy is kept to expire.
  def clear_failure!(name, env: ENV)
    return unless entry(name, env)&.key?("last_refresh_failed_at")

    update_entry!(name, env) do |meta|
      meta.delete("last_refresh_failed_at")
      BACKOFF_KEYS.each { |key| meta.delete(key) }
    end
  end

  # ── ACCOUNT-WIDE BACKOFF (one-way-into-1password, 2026-10-31) ───────────────
  #
  # WHY. On 2026-10-30 and 2026-10-31 the dispatcher's harness probe asked
  # bin/gh-token for a token once a minute (bin/lib/agent_harness_probe.rb). The
  # cache had expired and 1Password was hung, then out of quota, so every beat
  # went back to `op`: 1,075 metered failed attempts across two windows, none of
  # which could succeed. A failure that is ACCOUNT-WIDE (a hung daemon, the
  # service-account rate limit) is the same answer for every process on the
  # machine, so it is recorded here, where every sibling reads it, and a refresh
  # inside the window skips `op` entirely.
  #
  # ONLY ACCOUNT-WIDE CAUSES. A failure one shell owns (its token not sourced, a
  # wrong vault) is NOT recorded: a launchd job with no token would otherwise
  # stall every healthy agent on the Mac. Doubling from BACKOFF_BASE, capped at
  # BACKOFF_MAX; a successful mint clears it (record_mint!). BACKOFF_OVERRIDE in
  # the environment skips it for one call, after the operator has fixed 1Password.
  BACKOFF_BASE = 60
  BACKOFF_MAX = 900
  BACKOFF_OVERRIDE = "MCR_OP_NO_BACKOFF"
  BACKOFF_KEYS = %w[backoff_until backoff_failures backoff_reason].freeze

  def backoff_seconds(failures)
    [BACKOFF_BASE * (2**([failures.to_i, 1].max - 1)), BACKOFF_MAX].min
  end

  # Record one account-wide failure (+reason+: "hung" or "rate-limited").
  def record_backoff!(name, reason, env: ENV, now: Time.now)
    update_entry!(name, env) do |meta|
      failures = meta["backoff_failures"].to_i + 1
      meta["backoff_failures"] = failures
      meta["backoff_reason"] = reason.to_s
      meta["backoff_until"] = (now + backoff_seconds(failures)).utc.iso8601
    end
  end

  # [until, reason] while +name+ is backing off, else nil. Never raises; an
  # override in the environment answers nil.
  def backoff(name, env: ENV, now: Time.now)
    return nil unless env[BACKOFF_OVERRIDE].to_s.strip.empty?

    meta = entry(name, env) || {}
    stamp = time_or_nil(meta["backoff_until"])
    stamp && stamp > now ? [stamp, meta["backoff_reason"].to_s] : nil
  rescue StandardError
    nil
  end

  def record_failure!(name, env: ENV, now: Time.now)
    update_entry!(name, env) { |meta| meta["last_refresh_failed_at"] = now.utc.iso8601 }
  end

  # A SECOND REFUSAL, MARKED (task agent-op-reads-ratchet). AuthRefresh read the
  # item fresh after a refusal, and +service+ refused the fresh value too: the
  # 1Password item itself is bad (revoked, wrong field, wrong account). `bin/secret
  # status` says so until a later refresh is accepted (#clear_refused!).
  REFUSED_KEYS = %w[still_refused_at still_refused_by].freeze

  def record_refused!(name, service, env: ENV, now: Time.now)
    update_entry!(name, env) do |meta|
      meta["still_refused_at"] = now.utc.iso8601
      meta["still_refused_by"] = service.to_s
    end
  end

  def clear_refused!(name, env: ENV)
    return false unless (entry(name, env) || {}).key?("still_refused_at")

    update_entry!(name, env) { |meta| REFUSED_KEYS.each { |key| meta.delete(key) } }
  end

  # The status suffix for a marked refusal, or "".
  def refused_words(meta, now: Time.now)
    stamp = time_or_nil(meta["still_refused_at"])
    return "" unless stamp

    " (REFUSED by #{meta['still_refused_by']} after a fresh read #{duration_words(now - stamp)} ago: " \
      "check the item in 1Password)"
  end

  def update_entry!(name, env)
    # Bookkeeping never aborts its caller: a sandboxed run that may not touch the
    # folder records nothing, quietly (the read or mint it describes goes on).
    return false unless readable_dir(env)

    home = ensure_home!(env)
    path = File.join(home, MANIFEST)
    data = JSON.parse(File.read(path))
    data["entries"] ||= {}
    meta = data["entries"][name.to_s].is_a?(Hash) ? data["entries"][name.to_s] : {}
    yield meta
    data["entries"][name.to_s] = meta
    atomic_write(path, "#{JSON.pretty_generate(data)}\n")
    true
  rescue StandardError
    false
  end

  # ── GitHub slots (the format bin/gh-token writes) ─────────────────────────

  def time_or_nil(value)
    value.to_s.strip.empty? ? nil : Time.parse(value.to_s).utc
  rescue ArgumentError
    nil
  end

  # When a slot's token expires: its recorded expires_at, else created_at + an hour.
  def slot_expires_at(slot)
    return nil unless slot.is_a?(Hash) && !slot["token"].to_s.strip.empty?

    time_or_nil(slot["expires_at"]) || begin
      created = time_or_nil(slot["created_at"])
      created && created + GITHUB_LIFETIME
    end
  end

  # The latest expiry among an identity's slots across +stores+, or nil.
  def github_expires_at(identity, stores)
    Array(stores).map { |store| store.is_a?(Hash) ? store[identity.to_s] : nil }
                 .select { |e| e.is_a?(Hash) }
                 .flat_map { |e| %w[a b].map { |k| slot_expires_at(e[k]) } }
                 .compact.max
  end

  # ── shared items (config/shared_secret_items.yml) ──────────────────────────
  #
  # Long-lived fields every soul reads (Discord webhooks, the R2 backup keys, the
  # Google service account), served from this folder as op-item entries (task
  # secret-silos-phase-two). The config file says why each is here.

  SHARED_ITEMS_ENV = "MCR_SHARED_SECRET_ITEMS"
  SHARED_DEFAULT_WINDOW = 3600
  DURATION = /\A(\d+)\s*([smhd])\z/.freeze
  UNITS = { "s" => 1, "m" => 60, "h" => 3600, "d" => 86_400 }.freeze

  class ConfigError < StandardError; end

  def shared_items_path(env = ENV)
    override = env[SHARED_ITEMS_ENV].to_s.strip
    override.empty? ? File.expand_path("../../config/shared_secret_items.yml", __dir__) : File.expand_path(override)
  end

  # "7d", "12h", "30m" in seconds.
  def duration_seconds(value)
    match = DURATION.match(value.to_s.strip)
    raise ConfigError, "shared secret items: #{value.inspect} is not a duration (30m, 12h, 7d)" unless match

    match[1].to_i * UNITS.fetch(match[2])
  end

  # The op-item entries the config names, validated. Raises ConfigError on a
  # malformed file or an admin vault (an admin value never lands on disk).
  def shared_item_entries!(env = ENV)
    require "yaml"
    data = YAML.safe_load(File.read(shared_items_path(env)))
    items = data.is_a?(Hash) ? data["items"] : nil
    raise ConfigError, "shared secret items: `items` is not a map" unless items.is_a?(Hash)

    items.each_with_object({}) do |(name, spec), out|
      out[name.to_s] = shared_entry(name.to_s, spec, env)
    end
  end

  def shared_entry(name, spec, env)
    unless spec.is_a?(Hash) && %w[item field lifetime].all? { |k| !spec[k].to_s.strip.empty? }
      raise ConfigError, "shared secret items: #{name} needs item, field and lifetime"
    end

    vault = if spec["lane"]
              lane = OpVaults.lane(spec["lane"].to_s.to_sym)
              named = env[lane[:vault_env]].to_s.strip
              named.empty? ? lane[:default_vault] : named
            else
              spec["vault"].to_s.strip
            end
    raise ConfigError, "shared secret items: #{name} names no lane or vault" if vault.empty?
    if spec["lane"].to_s == "deployer" || admin_vault?(vault, env)
      raise ConfigError, "shared secret items: #{name} is in the admin vault #{vault}; an admin value is never cached on disk"
    end

    lifetime = duration_seconds(spec["lifetime"])
    window = spec["refresh_window"] ? duration_seconds(spec["refresh_window"]) : [SHARED_DEFAULT_WINDOW, lifetime / 10].min
    { "kind" => "op-item", "vault" => vault, "item" => spec["item"].to_s, "field" => spec["field"].to_s,
      "lifetime" => spec["lifetime"].to_s, "lifetime_seconds" => lifetime,
      "refresh_window_seconds" => window, "owner" => "steffon",
      "source" => "1Password #{vault}/#{spec['item']} (field #{spec['field']})",
      "readers" => Array(spec["readers"]).map(&:to_s), "contingency" => CONTINGENCY }
  rescue ArgumentError, KeyError => e
    raise ConfigError, "shared secret items: #{name}: #{e.message}"
  end

  # The same, or {} when the file is missing or broken: a bin/ tree carried
  # without its config caches nothing extra, and every read goes to 1Password.
  def shared_item_entries(env = ENV)
    shared_item_entries!(env)
  rescue ConfigError, SystemCallError, StandardError
    {}
  end

  # Every default entry: the built-in ones and the shared items.
  def defaults(env = ENV)
    shared_item_entries(env).merge(DEFAULT_ENTRIES)
  end

  # An op reference (scheme, then vault/item/field) as [vault, item, field], or nil.
  REF_SHAPE = %r{\Aop:/{2}([^/]+)/([^/]+)/(.+)\z}.freeze

  def parse_ref(ref)
    match = REF_SHAPE.match(ref.to_s.strip)
    match ? [match[1], match[2], match[3]] : nil
  end

  # THE ONE READ for a shared item (bin/agents-backup, bin/r2-backup --op,
  # Workspace::Credentials, Gmail::Credentials): the cached copy when it is fresh
  # (logged `cache-hit`, quota-free), else one bounded, metered `op read`, stored
  # when the config names the field. A ref no entry names is read every time. A
  # run that may not touch the folder (an armed test that pinned none) reads
  # without the cache. Returns the value, or nil when the read failed or came
  # back empty. NEVER prints the value; `op` stderr is discarded.
  #
  #   deadline  seconds one attempt may take (OpMeter's default when nil)
  #   op_bin    the `op` to run (SECRET_OP_BIN, else /opt/homebrew/bin/op)
  #   stale_ok  when 1Password does not answer, serve the copy on disk although
  #             it is past its refresh date (logged `cache-stale`). For a run
  #             nobody is awake to retry (bin/agents-backup at night): the
  #             lifetime bounds how long a ROTATED value can linger, and a
  #             rotation drops the copy (`bin/secret forget --source`), so a
  #             copy still on disk is the value 1Password last gave.
  def read_ref(ref, via:, env: ENV, op_bin: nil, deadline: nil, now: Time.now, stale_ok: false)
    vault, item, field = parse_ref(ref)
    raise ArgumentError, "secret cache: #{via}: not an op:// reference" unless vault

    found = readable_dir(env) ? item_entry(vault, item, field, env) : nil
    found = nil if found && admin_entry?(found.last, env)
    if found
      cached = cached_item(found.first, env: env, now: now)
      if cached
        OpMeter.record(action: "cache-hit", outcome: "ok", via: "#{via}:#{vault}/#{item}", env: env)
        return cached
      end
    end

    value = op_read(ref, via: via, env: env, op_bin: op_bin, deadline: deadline)
    if value.empty?
      stale = stale_ok && found ? stale_item(found.first, env: env) : nil
      OpMeter.record(action: "cache-stale", outcome: "ok", via: "#{via}:#{vault}/#{item}", env: env) if stale
      return stale
    end

    store_item(found.first, value, env: env, now: now) if found
    value
  end

  # The copy on disk whatever its age, or nil. Only read_ref(stale_ok: true)
  # serves it, and only after 1Password failed to answer.
  def stale_item(name, env: ENV)
    refuse_admin!(name, entry(name, env) || {}, env)
    value = (read_json(value_file(name), env: env) || {})["value"].to_s
    value.empty? ? nil : value
  end

  # WARM one op-item entry ahead of its expiry (bin/agents-backup warm, by day,
  # so the night run never needs 1Password). Returns [state, expires_at]:
  #   :fresh      the copy has at least +under+ seconds left; no read
  #   :refreshed  read from 1Password and stored
  #   :failed     1Password did not answer; THE OLD COPY STAYS (bin/secret
  #               refresh drops it first, which is wrong for a copy that still works)
  #   :unknown    no manifest entry of that name
  # Never returns or prints the value.
  def warm_item(name, under:, via:, env: ENV, op_bin: nil, deadline: nil, now: Time.now)
    meta = entry(name, env)
    return [:unknown, nil] unless meta && meta["kind"] == "op-item"

    refuse_admin!(name, meta, env)
    data = read_json(value_file(name), env: env) || {}
    expires = data["value"].to_s.empty? ? nil : time_or_nil(data["expires_at"])
    return [:fresh, expires] if expires && expires - now >= under

    ref = "op://#{meta['vault']}/#{meta['item']}/#{meta['field'] || 'password'}"
    value = op_read(ref, via: via, env: env, op_bin: op_bin, deadline: deadline)
    if value.empty?
      record_failure!(name, env: env, now: now)
      return [:failed, expires]
    end
    store_item(name, value, env: env, now: now)
    [:refreshed, time_or_nil((read_json(value_file(name), env: env) || {})["expires_at"])]
  end

  def op_read(ref, via:, env:, op_bin:, deadline:)
    bin = op_bin || (env["SECRET_OP_BIN"].to_s.strip.empty? ? "/opt/homebrew/bin/op" : env["SECRET_OP_BIN"].to_s.strip)
    # OP_CACHE=false from the first attempt (a hung cache daemon is never asked),
    # so the uncached retry would only repeat it: one attempt, killed at the deadline.
    out = OpMeter.popen(OpMeter::CACHE_BYPASS, [bin, "read", ref], via: via, env: env, deadline: deadline,
                                                                    retry_uncached: false, announce: false, err: File::NULL)
    $?&.success? ? out.to_s.strip : ""
  end

  # ── values for op-item entries ────────────────────────────────────────────

  def value_file(name)
    "item.#{name.to_s.gsub(/[^A-Za-z0-9._-]/, '_')}.json"
  end

  # The manifest entry naming this 1Password reference, or nil.
  def item_entry(vault, item, field, env = ENV)
    manifest(env).find do |_name, meta|
      meta["kind"] == "op-item" && meta["vault"] == vault && meta["item"] == item &&
        (meta["field"] || "password") == field
    end
  end

  # [value, expires_at] for an op-item entry when still outside its refresh window.
  def cached_item(name, env: ENV, now: Time.now)
    meta = entry(name, env) || {}
    # A file planted for an admin-fed entry is never served.
    refuse_admin!(name, meta, env)
    data = read_json(value_file(name), env: env)
    return nil unless data && !data["value"].to_s.empty?

    expires = time_or_nil(data["expires_at"])
    return nil if expires.nil?
    return nil if now >= expires - meta["refresh_window_seconds"].to_i

    data["value"]
  end

  def store_item(name, value, env: ENV, now: Time.now)
    meta = entry(name, env) || {}
    refuse_admin!(name, meta, env)
    lifetime = meta["lifetime_seconds"].to_i
    lifetime = 86_400 unless lifetime.positive?
    expires = now + lifetime
    write_json(value_file(name), { "value" => value, "fetched_at" => now.utc.iso8601,
                                   "expires_at" => expires.utc.iso8601 }, env: env)
    record_mint!(name, expires, env: env)
  end

  # ── status ─────────────────────────────────────────────────────────────────

  # "42 min", "1 h 5 min", "under a minute".
  def duration_words(seconds)
    seconds = seconds.to_i.abs
    return "under a minute" if seconds < 60

    minutes = seconds / 60
    return "#{minutes} min" if minutes < 60

    hours = minutes / 60
    rest = minutes % 60
    rest.zero? ? "#{hours} h" : "#{hours} h #{rest} min"
  end

  # One entry's state as a hash: :state (:fresh, :window, :expired, :absent,
  # :not_persisted, :held), :expires_at, and a :words sentence. No value.
  def entry_state(name, meta, env: ENV, now: Time.now)
    case meta["kind"]
    when "github-app-token"
      return { state: :not_persisted, words: "not cached by design: minted per call" } if meta["persist"] == false

      expires = github_expires_at(meta["identity"], [read_json(GITHUB_FILE, env: env)])
      timed_state(expires, meta["refresh_window_seconds"] || GITHUB_REFRESH_WINDOW, now)
    when "harness-key"
      data = read_json(HARNESS_FILE, env: env)
      if data && !data["token"].to_s.strip.empty?
        { state: :held, words: "held: no expiry, revoked on the board" }
      else
        { state: :absent, words: "absent: the tooling uses the shared agent token" }
      end
    when "op-item"
      data = read_json(value_file(name), env: env)
      timed_state(data && time_or_nil(data["expires_at"]), meta["refresh_window_seconds"].to_i, now)
    else
      { state: :absent, words: "unknown kind #{meta['kind'].inspect}" }
    end
  end

  def timed_state(expires, window, now)
    return { state: :absent, words: "not cached: the next read fetches it" } if expires.nil?

    left = expires - now
    if left <= 0
      { state: :expired, expires_at: expires, words: "expired #{duration_words(left)} ago — refreshes on next read" }
    elsif left <= window.to_i
      { state: :window, expires_at: expires,
        words: "expires in #{duration_words(left)} — inside the refresh window, the next read refreshes" }
    else
      { state: :fresh, expires_at: expires, words: "expires in #{duration_words(left)}" }
    end
  end

  def status_lines(env: ENV, now: Time.now)
    lines = ["secret cache: #{dir(env)}"]
    manifest(env).each do |name, meta|
      state = entry_state(name, meta, env: env, now: now)
      line = "  #{name}: #{state[:words]}"
      failed = time_or_nil(meta["last_refresh_failed_at"])
      line += " (last refresh FAILED #{duration_words(now - failed)} ago)" if failed
      line += refused_words(meta, now: now)
      held = backoff(name, env: env, now: now)
      line += " (1Password #{held[1]}: no op read until #{held[0].iso8601})" if held
      lines << line
    end
    lines
  end

  # The SessionStart block: every entry expired or expiring within the hour, or ""
  # when nothing is due. Never raises and never spawns a process.
  def session_block(env: ENV, now: Time.now, horizon: SESSION_HORIZON)
    home = readable_dir(env)
    return "" unless home && File.directory?(home)

    due = manifest(env).map do |name, meta|
      state = entry_state(name, meta, env: env, now: now)
      failed = time_or_nil(meta["last_refresh_failed_at"])
      soon = state[:expires_at] && state[:expires_at] - now <= horizon
      next unless soon || failed

      words = state[:words]
      words += "; it refreshes itself on read" if meta["kind"] == "github-app-token" && !failed
      words += "; the LAST REFRESH FAILED — run bin/secret status and follow the contingency" if failed
      "- #{name}: #{words}"
    end.compact
    return "" if due.empty?

    "## Secret cache (#{home})\n#{due.join("\n")}"
  rescue Unsafe => e
    "## Secret cache\n- UNSAFE: #{e.message}"
  rescue StandardError
    ""
  end

  # The contingency ladder for +name+, step 1 annotated with the live state of the
  # other GitHub identity. Lines only; never a value.
  def contingency_lines(name, env: ENV, now: Time.now)
    meta = entry(name, env) || {}
    steps = Array(meta["contingency"]).empty? ? CONTINGENCY : Array(meta["contingency"])
    other = { "github.agent" => "github.deployer", "github.deployer" => "github.agent" }[name.to_s]
    lines = ["contingency for #{name} (in order):"]
    steps.each_with_index do |step, i|
      line = "  #{i + 1}. #{step}"
      if i.zero? && other
        other_meta = entry(other, env) || {}
        state = begin
          entry_state(other, other_meta, env: env, now: now)[:words]
        rescue StandardError
          "unreadable"
        end
        line += " Now: #{other} is #{state}."
      end
      lines << line
    end
    lines
  end

  # ── README ─────────────────────────────────────────────────────────────────

  def readme_text(home)
    <<~MD
      # Secret cache — #{home}

      Written by the tooling (bin/lib/secret_cache.rb). Do not edit; it is rewritten.
      Full doc: mcritchie-studio/docs/agents/modules/secret-cache.md (SOP name `secret-cache`).

      ## Rules

      - This folder holds credentials that EXPIRE or ROTATE, read here first and from
        1Password only on a miss, an expiry, or a read inside the refresh window.
      - Folder 0700, files 0600. The tooling refuses to read or write it if either is
        wider, or if the folder is inside a git repository. Never commit it, never copy
        a file out of it, never `cat` a file in it.
      - Read through `bin/secret` (status, get, refresh, forget) or bin/gh-token, never
        by opening the files. `bin/secret status` shows time left and never a value.
      - Environment secrets (~/.zprofile, Heroku config) are stable and do NOT live here.
      - Nothing from an admin vault is ever written here (the deployer token included).
      - Every file must be a regular file this user owns; a symlink is refused.
      - Production dynos cannot read this folder; it exists only on this Mac.
      - A rotated key: run `bin/secret forget <name>` (credential-rotation SOP) so the
        old value never lingers here.
      - Each `<soul>/` folder holds that soul's own set (config/soul_secret_sets.yml),
        warmed at launch by `bin/secret warm <soul>`; `bin/secret sets` shows them.

      ## Manifest

      `#{MANIFEST}` names every entry with its lifetime, refresh window, source,
      owner, readers, on-expiry action and contingency. Names and metadata only.
    MD
  end

  # The folder's name. Private, like every raw builder here (LAYER 2a).
  def folder_name
    ".secret-cache"
  end

  private_class_method :location
  private_class_method :folder_name

  def write_readme(home)
    path = File.join(home, README)
    text = readme_text(home)
    return path if File.file?(path) && File.read(path) == text

    atomic_write(path, text)
  rescue SystemCallError
    path
  end
end
