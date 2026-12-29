# frozen_string_literal: true

require "digest"
require "find"
require "json"
require "open3"
require "fileutils"
require "tempfile"
require "time"

# AgentsBackup — the nightly ENCRYPTED backup of this Mac's agent state that no
# git repository holds: /Users/alex/projects/.agents, Claude Code's memory
# folder and its archive, and the commercial-welding-llc notes folder (task
# safety-floor-settings, 2026-11-06; 11-02 system audit finding 8; the last two
# added by task agent-backup-fails-loud, 2026-12-20).
#
# Shape. Ruby picks the files (`plan`): regular files only, symlinks never
# followed, and every token or secret file excluded by name (EXCLUDE_*). rclone
# then copies exactly that list, `--files-from`, through an rclone `crypt`
# remote (file contents AND names encrypted, key in 1Password) into the private
# R2 bucket `mcritchie-agents-backup`:
#
#   current/<source>/<path>        the latest copy of every file ever backed up
#   archive/<stamp>/<source>/...   the old copy of each file a run overwrote
#
# `copy`, never `sync`: a file deleted on the Mac stays in current/, so a wiped
# folder cannot wipe its backup. The archive keeps ARCHIVE_DAYS of overwrites;
# `run` collects older stamps after a successful copy. Paths in the bucket are
# encrypted names, so the bucket listing reveals nothing but sizes.
#
# Credentials: item r2.mcritchie-agents-backup in the agent vault (fields
# access-key-id, secret-access-key, endpoint, crypt-password, crypt-salt), read
# by the CLI and handed to rclone in the child's environment only. Nothing here
# prints a value.
#
# Fails loud (task agent-backup-fails-loud). Every real run, good or bad, writes
# a receipt (record_receipt): a credential read or rclone failure leaves
# ok:false and a reason, and the last good stamp rides along in "last_good".
# `status` (verdict) is red when the last run failed or the last good run is
# older than STALE_HOURS. It once reported a stale green for weeks because a
# failed 1Password read aborted before any receipt was written.
#
# Whole state (task backup-restores-whole-state, 2026-12-28: nights failed and
# nothing read the receipt).
#   - session_line: the same verdict as ONE red line for the SessionStart hook
#     (bin/session-insights), so a failed or missed night is seen the next time
#     anybody starts a session. Silent when green.
#   - warm (bin/agents-backup warm): the five keys are re-read from 1Password by
#     day, when it can answer, once they have under WARM_UNDER_HOURS left; the
#     night run then reads the secret cache only. The hook starts it detached.
#   - Runner#restore_all: every source the bucket holds, into one empty folder.
#   - compare: a restored folder against the live source, by SHA-256.
#   - Four more sources (SOURCE_NAMES), three of them a short list of named
#     files under a wider folder (ONLY).
module AgentsBackup
  BUCKET = "mcritchie-agents-backup"
  ITEM = "r2.#{BUCKET}"
  ARCHIVE_DAYS = 30
  STAMP_FORMAT = "%Y%m%dT%H%M%SZ"
  STAMP_RE = /\A\d{8}T\d{6}Z\z/

  # The sources. Their default roots live in bin/agents-backup
  # (default_sources), not here: a shared lib may export no path into the
  # agent store (test/lib/state_store_containment_test.rb, LAYER 2a).
  SOURCE_NAMES = %w[agents memory memory-archive commercial-welding-llc
                    memory-projects claude-config codex-config dotfiles].freeze
  # Backed up only where the folder exists; a required source with no files
  # fails the run, an absent optional one is simply not a source on this Mac.
  OPTIONAL_SOURCES = %w[commercial-welding-llc memory-projects claude-config codex-config dotfiles].freeze
  # A source that is a SHORT LIST of entries under a wider folder: only these
  # (a file, or a folder walked whole) are planned, never their siblings.
  # ~/.claude holds 1.7 GB of transcripts, ~/.codex a login file and its
  # sessions, the home folder everything else; none of that is named here.
  ONLY = {
    "claude-config" => %w[settings.json disciplines],
    "codex-config" => %w[config.toml],
    "dotfiles" => %w[.gitconfig .zshrc .config/mcritchie/app-ids.json]
  }.freeze
  SOURCE_NAME_RE = /\A[a-z0-9][a-z0-9-]*\z/

  # The 1Password fields a run reads, each a shared item in the secret cache
  # (config/shared_secret_items.yml) under the entry name "<ITEM>.<field>".
  KEY_FIELDS = %w[access-key-id secret-access-key endpoint crypt-password crypt-salt].freeze
  # `warm` re-reads a key with less than this left. The cache serves a key for
  # 7 days, so a Mac used once in any four days never reads 1Password at night.
  WARM_UNDER_HOURS = 72
  # The hook starts a warm at most this often, and only in these local hours.
  WARM_RETRY_HOURS = 4
  WARM_DAY_HOURS = (7..21)
  WARM_FILE = "warm.json"
  WARM_LOCK = "warm.lock"
  # The session line says so when a warm failed and the keys have under this left.
  WARM_RED_HOURS = 48
  SESSION_LINE_MAX = 300
  UNPRINTABLE = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/

  RECEIPT_FILE = "last-run.json"
  # A nightly job: a good run older than this means at least one night missed.
  STALE_HOURS = 36

  # A credential or rclone setup failure, raised before any copy. Its message
  # names the item and field, never a value.
  class CredentialError < StandardError; end

  # Directories never entered. .secret-* covers the secret cache (live tokens),
  # should one ever be nested here; tooling/ and bin.pre-tooling-* are copies of
  # shipped hub code; locks/ is runtime state.
  EXCLUDE_DIRS = [".git", "node_modules", "tooling", "locks"].freeze
  EXCLUDE_DIR_GLOBS = [".secret-*", "bin.pre-tooling-*"].freeze

  # Files never copied, matched on the basename (File.fnmatch, case-insensitive,
  # dotfiles included). A note ABOUT tokens (memory/hub-entry-tokens.md) is not
  # a token file and is kept.
  EXCLUDE_FILE_GLOBS = [
    "*.token", "token.json", "*-token.json", "*tokens.json", "*tokens.json.lock",
    ".env", ".env*", "*.env",
    "*.pem", "*.key", "*.p12", "*.pfx", "id_rsa*", "id_ed25519*",
    "harness-key.json", "*-key.json", "keys.txt", "*credentials*.json", "*secret*.json",
    "*.lock",
    # The op read log names every 1Password item and field read on this Mac: a
    # map of the credentials, worthless to restore.
    "op-reads.log*",
    # The admin-login session marker holds a live board bearer token
    # (bin/lib/admin_login.rb).
    "*.admin-login"
  ].freeze

  FNM = File::FNM_CASEFOLD | File::FNM_DOTMATCH

  module_function

  def excluded_dir?(name)
    EXCLUDE_DIRS.include?(name) || EXCLUDE_DIR_GLOBS.any? { |g| File.fnmatch?(g, name, FNM) }
  end

  def excluded_file?(name) = EXCLUDE_FILE_GLOBS.any? { |g| File.fnmatch?(g, name, FNM) }

  # +defaults+ is source name => root; AGENTS_BACKUP_<NAME>_DIR overrides a root
  # (dashes become underscores: AGENTS_BACKUP_MEMORY_ARCHIVE_DIR). An optional
  # source whose root is not a folder is dropped, and so is one whose ONLY list
  # names nothing that exists there.
  def sources(defaults, env = ENV)
    SOURCE_NAMES.to_h { |name| [name, env.fetch("AGENTS_BACKUP_#{name.upcase.tr('-', '_')}_DIR", defaults.fetch(name))] }
                .reject { |name, root| OPTIONAL_SOURCES.include?(name) && !present?(name, root) }
  end

  def present?(name, root)
    return false unless File.directory?(root)

    ONLY[name].nil? || ONLY[name].any? { |rel| File.exist?(File.join(root, rel)) }
  end

  # The relative paths under +root+ a run copies, sorted. Symlinks (to files or
  # folders) are skipped, not followed: .agents/github-tokens.json is a symlink
  # into .secret-cache. With +only+ (ONLY[source]) the walk starts at those
  # entries and never sees a sibling.
  def plan(root, only: nil)
    return [] unless File.directory?(root)

    starts = only ? only.map { |rel| File.join(root, rel) }.select { |p| File.exist?(p) } : [root]
    files = []
    starts.each do |start|
      Find.find(start) do |path|
        next if path == root

        name = File.basename(path)
        if File.symlink?(path)
          Find.prune if File.directory?(path)
          next
        end
        if File.directory?(path)
          Find.prune if excluded_dir?(name)
          next
        end
        next unless File.file?(path)
        next if excluded_file?(name)

        files << path.delete_prefix("#{root}/")
      end
    end
    files.sort
  end

  # The paths a backup reads on this Mac: a walked root, or each ONLY entry.
  def protected_paths(sources)
    sources.flat_map do |name, root|
      ONLY[name] ? ONLY[name].map { |rel| File.join(root, rel) } : [root]
    end.map { |p| File.expand_path(p) }
  end

  # A restore-all target must be an empty (or new) folder that is not, is not
  # inside, and does not hold a folder a backup reads: a restore never lands in
  # place. Returns the expanded path; raises ArgumentError saying why.
  def check_restore_target!(dir, sources)
    target = File.expand_path(dir)
    raise ArgumentError, "#{target} is a file" if File.exist?(target) && !File.directory?(target)
    raise ArgumentError, "#{target} is not empty; restore-all writes only into an empty folder" if File.directory?(target) && !Dir.empty?(target)

    real = real_path(target)
    protected_paths(sources).each do |path|
      live = real_path(path)
      next unless real == live || real.start_with?("#{live}/") || live.start_with?("#{real}/")

      raise ArgumentError, "#{target} overlaps the live folder #{path}; restore-all never restores in place"
    end
    target
  end

  # +path+ with its existing part resolved (symlinks, and letter case on a
  # case-insensitive volume), so a live folder reached by another spelling is
  # still that folder.
  def real_path(path)
    tail = []
    path, tail = File.dirname(path), [File.basename(path), *tail] until File.exist?(path) || path == File.dirname(path)
    File.join(File.realpath(path), *tail)
  end

  def sha256(path) = Digest::SHA256.file(path).hexdigest

  # Compare a restored copy of one source (+restored+) with the live +root+, by
  # SHA-256 over the planned files. A live file touched after +since+ (the
  # backup's stamp) cannot match a backup taken before it, so it counts as
  # changed_since or new_since and is not a failure; one that is older and
  # differs or is absent is. "extra" counts restored files the live plan no
  # longer holds: current/ keeps every file ever copied.
  def compare(root, restored, only: nil, since: nil)
    planned = plan(root, only: only)
    result = { "planned" => planned.length, "match" => 0, "changed_since" => 0, "new_since" => 0,
               "vanished" => 0, "differ" => [], "missing" => [] }
    planned.each do |rel|
      live = File.join(root, rel)
      got = File.join(restored, rel)
      begin
        stat = File.stat(live)
        newer = since && [stat.mtime, stat.ctime].max > since
        if !File.file?(got) then newer ? result["new_since"] += 1 : result["missing"] << rel
        elsif sha256(live) == sha256(got) then result["match"] += 1
        elsif newer then result["changed_since"] += 1
        else result["differ"] << rel
        end
      rescue Errno::ENOENT # the live file went away mid-compare
        result["vanished"] += 1
      end
    end
    restored_files = File.directory?(restored) ? Dir.glob("**/*", File::FNM_DOTMATCH, base: restored).count { |rel| File.file?(File.join(restored, rel)) } : 0
    kept = result["match"] + result["changed_since"] + result["differ"].length
    result.merge("restored" => restored_files, "extra" => restored_files - kept,
                 "ok" => result["differ"].empty? && result["missing"].empty?)
  end

  def stamp(now = Time.now.utc) = now.utc.strftime(STAMP_FORMAT)

  def parse_stamp(stamp) = Time.strptime("#{stamp}+0000", "#{STAMP_FORMAT}%z")

  # The receipt of a run that failed before any copy. +reason+ must name what
  # failed, never a secret value.
  def failure_receipt(reason, now: Time.now.utc, dry_run: false)
    { "stamp" => stamp(now), "bucket" => BUCKET, "dry_run" => dry_run, "sources" => {}, "collected" => [],
      "ok" => false, "reason" => reason }
  end

  # The receipt's last good stamp: its own when it is ok, else what it carries.
  def last_good(receipt)
    return nil unless receipt.is_a?(Hash)

    receipt["ok"] ? receipt["stamp"] : receipt["last_good"]
  end

  # Writes +receipt+ as <dir>/last-run.json, carrying the last good stamp
  # forward from the receipt it replaces. Returns what it wrote.
  def record_receipt(dir, receipt)
    path = File.join(dir, RECEIPT_FILE)
    previous = begin
      JSON.parse(File.read(path))
    rescue Errno::ENOENT, JSON::ParserError
      nil
    end
    written = receipt.merge("last_good" => receipt["ok"] ? receipt["stamp"] : last_good(previous))
    FileUtils.mkdir_p(dir, mode: 0o700)
    File.write(path, JSON.pretty_generate(written))
    written
  end

  # [green?, lines] for `status`: red when the last run failed, when no good
  # run is on record, or when the last good run is older than +stale_hours+.
  def verdict(receipt, now: Time.now.utc, stale_hours: STALE_HOURS)
    lines = []
    ok = true
    if receipt["ok"]
      lines << "agents-backup: ok #{receipt['stamp']}"
    else
      ok = false
      lines << "agents-backup: FAILED #{receipt['stamp']}: #{receipt['reason'] || 'no reason recorded'}"
    end
    good = last_good(receipt)
    if good.nil? || !good.to_s.match?(STAMP_RE)
      ok = false
      lines << "agents-backup: no good run on record"
    else
      hours = ((now - parse_stamp(good)) / 3600.0).round(1)
      lines << "agents-backup: last good run #{good} (#{hours} hours ago)" unless receipt["ok"]
      if hours > stale_hours
        ok = false
        lines << "agents-backup: STALE: the last good run is older than #{stale_hours} hours"
      end
    end
    [ok, lines]
  end

  def one_line(value, limit)
    text = value.to_s.gsub(UNPRINTABLE, " ").squeeze(" ").strip
    text.length > limit ? "#{text[0, limit - 1]}…" : text
  end

  def read_json(path)
    JSON.parse(File.read(path))
  rescue Errno::ENOENT
    nil
  rescue JSON::ParserError, SystemCallError
    :unreadable
  end

  # The ONE line the SessionStart hook prints, or "" when there is nothing to
  # say: the last run failed, a night was missed (the last good run is older
  # than STALE_HOURS), the receipt is unreadable or absent, or a day warm failed
  # with the keys close to expiry. No receipt at all is red too: a job that was
  # never installed writes nothing, and a Mac that starts agent sessions holds
  # state worth a backup. Never a secret: the reason names an item and a field
  # at most. Capped at SESSION_LINE_MAX characters.
  def session_line(dir, now: Time.now.utc)
    receipt = read_json(File.join(dir, RECEIPT_FILE))
    problems = []
    if receipt.nil?
      problems << "no backup has ever run on this Mac (no receipt in #{dir}; install the nightly job: bin/sop r2-backup, section 7)"
    elsif receipt == :unreadable || !receipt.is_a?(Hash)
      problems << "the receipt #{File.join(dir, RECEIPT_FILE)} is unreadable"
    else
      green, = verdict(receipt, now: now)
      unless green
        good = last_good(receipt)
        ago = good.to_s.match?(STAMP_RE) ? "last good run #{good}, #{((now - parse_stamp(good)) / 3600.0).round} h ago" : "no good run on record"
        problems << if receipt["ok"]
                      "no run since #{receipt['stamp']} (a night was missed; #{ago})"
                    else
                      "the last run FAILED (#{receipt['stamp']}: #{one_line(receipt['reason'] || 'no reason recorded', 110)}); #{ago}"
                    end
      end
    end
    warm = warm_problem(dir, now: now)
    problems << warm if warm
    return "" if problems.empty?

    one_line("RED agents-backup: #{problems.join('; ')}. Check: bin/agents-backup status", SESSION_LINE_MAX)
  rescue StandardError
    ""
  end

  # A failed day warm with the keys under WARM_RED_HOURS from expiry, as words.
  def warm_problem(dir, now: Time.now.utc)
    warm = read_json(File.join(dir, WARM_FILE))
    return nil unless warm.is_a?(Hash) && warm["ok"] == false

    left = warm_left(warm, now)
    return nil if left && left > WARM_RED_HOURS * 3600

    "the keys #{left && left.positive? ? "expire in #{(left / 3600.0).round} h" : 'are past their refresh date'} " \
      "and the day refresh failed (run bin/agents-backup warm)"
  end

  def warm_left(warm, now)
    expires = Time.iso8601(warm["keys_expire_at"].to_s)
    expires - now
  rescue ArgumentError
    nil
  end

  # Should the SessionStart hook start a warm now? Only where the backup has run
  # (a receipt folder exists), in the day hours, when the keys have under
  # WARM_UNDER_HOURS left (or no warm is on record), and not within
  # WARM_RETRY_HOURS of the last attempt. Reads one small file; no process.
  def warm_due?(dir, now: Time.now)
    return false unless File.directory?(dir)
    return false unless WARM_DAY_HOURS.cover?(now.getlocal.hour)

    warm = read_json(File.join(dir, WARM_FILE))
    return true unless warm.is_a?(Hash)

    at = begin
      Time.iso8601(warm["at"].to_s)
    rescue ArgumentError
      nil
    end
    return false if at && now - at < WARM_RETRY_HOURS * 3600

    left = warm_left(warm, now)
    left.nil? || left < WARM_UNDER_HOURS * 3600
  rescue StandardError
    false
  end

  # Re-read every key that has under WARM_UNDER_HOURS left. +refresh+ is
  # (field) -> [state, expires_at]: :fresh (enough life, no read), :refreshed
  # (read and stored) or :failed (1Password did not answer; the old copy
  # stays). Writes <dir>/warm.json and returns it. One warm at a time: a second
  # caller returns nil without a read.
  def warm(dir, now: Time.now.utc, &refresh)
    FileUtils.mkdir_p(dir, mode: 0o700)
    File.open(File.join(dir, WARM_LOCK), File::RDWR | File::CREAT, 0o600) do |lock|
      return nil unless lock.flock(File::LOCK_EX | File::LOCK_NB)

      results = KEY_FIELDS.to_h { |field| [field, refresh.call(field)] }
      expiries = results.values.map(&:last)
      record = { "at" => now.utc.iso8601, "ok" => results.values.none? { |state, _| state == :failed },
                 "fields" => results.transform_values { |state, _| state.to_s },
                 "keys_expire_at" => expiries.all? ? expiries.min.utc.iso8601 : nil }
      File.write(File.join(dir, WARM_FILE), JSON.pretty_generate(record))
      record
    end
  end

  # Why a runner receipt is not ok, from its sources; nil when it is ok.
  def sources_reason(sources)
    bad = sources.filter_map do |name, s|
      if !s["rclone_exit"].zero? then "#{name}: rclone exit #{s['rclone_exit']}"
      elsif !s["files"].positive? then "#{name}: no files (missing or empty folder #{s['root']})"
      end
    end
    bad.empty? ? nil : bad.join("; ")
  end

  # Archive stamps older than +days+ before +now+; anything not stamp-shaped is
  # never returned, so collection can only ever delete a stamp folder.
  def expired_stamps(names, now:, days: ARCHIVE_DAYS)
    cutoff = now - (days * 86_400)
    names.map { |n| n.to_s.strip.delete_suffix("/") }.select do |n|
      n.match?(STAMP_RE) && parse_stamp(n) < cutoff
    end.sort
  end

  # rclone's environment: an S3 remote `ab_r2` on R2 and a crypt remote
  # `ab_crypt` over the bucket. +creds+ holds the 1Password fields; the crypt
  # passwords must already be in rclone's obscured form.
  def rclone_env(creds)
    {
      "RCLONE_CONFIG_AB_R2_TYPE" => "s3",
      "RCLONE_CONFIG_AB_R2_PROVIDER" => "Cloudflare",
      "RCLONE_CONFIG_AB_R2_NO_CHECK_BUCKET" => "true",
      "RCLONE_CONFIG_AB_R2_ENDPOINT" => creds.fetch("endpoint"),
      "RCLONE_CONFIG_AB_R2_ACCESS_KEY_ID" => creds.fetch("access-key-id"),
      "RCLONE_CONFIG_AB_R2_SECRET_ACCESS_KEY" => creds.fetch("secret-access-key"),
      "RCLONE_CONFIG_AB_CRYPT_TYPE" => "crypt",
      "RCLONE_CONFIG_AB_CRYPT_REMOTE" => "ab_r2:#{BUCKET}",
      "RCLONE_CONFIG_AB_CRYPT_FILENAME_ENCRYPTION" => "standard",
      "RCLONE_CONFIG_AB_CRYPT_DIRECTORY_NAME_ENCRYPTION" => "true",
      "RCLONE_CONFIG_AB_CRYPT_PASSWORD" => creds.fetch("crypt-password-obscured"),
      "RCLONE_CONFIG_AB_CRYPT_PASSWORD2" => creds.fetch("crypt-salt-obscured")
    }
  end

  # Drives rclone. +shell+ is (argv, env) -> [output, exitstatus]; tests pass a fake.
  class Runner
    attr_reader :log

    def initialize(env:, sources:, shell: nil, out: $stdout)
      @env = env
      @shell = shell || method(:system_shell)
      @sources = sources
      @out = out
    end

    # Copy every planned file of every source; then collect expired archive
    # stamps, only when every copy succeeded. Returns a receipt hash.
    def run(now: Time.now.utc, dry_run: false)
      stamp = AgentsBackup.stamp(now)
      receipt = { "stamp" => stamp, "bucket" => BUCKET, "dry_run" => dry_run, "sources" => {}, "collected" => [] }
      @sources.each do |name, root|
        files = AgentsBackup.plan(root, only: ONLY[name])
        rc = files.empty? ? 0 : copy(root, name, files, stamp, dry_run: dry_run)
        receipt["sources"][name] = { "root" => root, "files" => files.length, "rclone_exit" => rc }
      end
      reason = AgentsBackup.sources_reason(receipt["sources"])
      receipt["ok"] = reason.nil?
      receipt["reason"] = reason if reason
      receipt["collected"] = collect(now: now, dry_run: dry_run) if receipt["ok"]
      receipt
    end

    # Restore one file of +source+ from current/ into +dest_dir+ (never in place).
    def restore(source, rel, dest_dir)
      raise ArgumentError, "unknown source #{source}" unless @sources.key?(source)
      raise ArgumentError, "path must be relative and inside the source" if rel.start_with?("/") || rel.split("/").include?("..")

      FileUtils.mkdir_p(dest_dir)
      target = File.join(dest_dir, File.basename(rel))
      _, rc = rclone("copyto", "ab_crypt:current/#{source}/#{rel}", target)
      [target, rc]
    end

    # The source folders the bucket holds under current/: [names, rclone exit].
    def backed_up_sources
      out, rc = rclone("lsf", "--dirs-only", "ab_crypt:current/")
      [out.lines.map { |l| l.strip.delete_suffix("/") }.grep(SOURCE_NAME_RE).sort, rc]
    end

    # Restore every source the bucket holds (or only +names+) into
    # +dest_dir+/<source>/. READ-ONLY against the bucket: one listing and one
    # `copy` per source, remote to local. +dest_dir+ must pass
    # check_restore_target!. Returns source => { "in_bucket", "rclone_exit",
    # "files" }; raises ArgumentError on a bad target, a bad name, or a listing
    # that failed.
    def restore_all(dest_dir, names: nil)
      target = AgentsBackup.check_restore_target!(dest_dir, @sources)
      bad = Array(names).grep_v(SOURCE_NAME_RE)
      raise ArgumentError, "not a source name: #{bad.join(', ')}" unless bad.empty?

      held, rc = backed_up_sources
      raise ArgumentError, "could not list the bucket (rclone exit #{rc})" unless rc.zero?

      FileUtils.mkdir_p(target)
      (names || held).to_h do |name|
        next [name, { "in_bucket" => false, "rclone_exit" => nil, "files" => 0 }] unless held.include?(name)

        into = File.join(target, name)
        _, copy_rc = rclone("copy", "ab_crypt:current/#{name}", into, "--transfers", "8", "-q")
        files = File.directory?(into) ? Dir.glob("**/*", File::FNM_DOTMATCH, base: into).count { |rel| File.file?(File.join(into, rel)) } : 0
        [name, { "in_bucket" => true, "rclone_exit" => copy_rc, "files" => files }]
      end
    end

    def collect(now:, dry_run:)
      out, rc = rclone("lsf", "--dirs-only", "ab_crypt:archive/")
      return [] unless rc.zero?

      AgentsBackup.expired_stamps(out.lines, now: now).each do |s|
        rclone("purge", "ab_crypt:archive/#{s}") unless dry_run
      end
    end

    private

    def copy(root, name, files, stamp, dry_run:)
      Tempfile.create(["agents-backup-#{name}", ".txt"]) do |list|
        list.write(files.join("\n"))
        list.write("\n")
        list.flush
        args = ["copy", root, "ab_crypt:current/#{name}", "--files-from-raw", list.path,
                "--backup-dir", "ab_crypt:archive/#{stamp}/#{name}",
                "--transfers", "8", "--stats-one-line", "--stats", "0", "-q"]
        args << "--dry-run" if dry_run
        _, rc = rclone(*args)
        rc
      end
    end

    def rclone(*args) = @shell.call(["rclone", *args], @env)

    # stdout only: rclone's log lines (stderr) go to the caller's stderr, the
    # launchd log at night, and never into a listing the runner parses.
    def system_shell(argv, env)
      out, status = Open3.capture2(env, *argv)
      [out, status.exitstatus || 1]
    end
  end
end
