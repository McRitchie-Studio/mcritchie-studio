# frozen_string_literal: true

require "cgi"
require "fileutils"
require "json"
require "net/http"
require "open3"
require "openssl"
require "time"
require "uri"

# bin/egnyte — THE way an agent reads, writes and organizes files in Commercial
# Welding's Egnyte (welding.egnyte.com), through Egnyte's public API
# (docs/agents/modules/egnyte.md). Alex McRitchie, 2026-12-03: "make API the
# main way our platform interacts with Egnyte." The Egnyte Drive mount on this
# Mac (~/Library/CloudStorage/Egnyte-CommercialWelding) is the fallback only.
#
# THE KEY. An Egnyte "Internal Application" key (Prod Collaborate). It signs in
# with the resource-owner (password) grant only: client_id + client_secret +
# an Egnyte user's username and password. There is no browser redirect. The
# token lives 30 days and acts as that user, with that user's folder rights.
#
# THE WALLS (Egnyte would allow more; these are policy, enforced here):
#   - one domain, DOMAIN; every call goes through #api, which refuses any other host;
#   - paths start /Shared or /Private; nothing is written into another user's
#     /Private folder, and the top three levels (/Shared/Businesses/<entity>)
#     are never moved, renamed or deleted;
#   - put never overwrites unless --overwrite (Egnyte then keeps the old version);
#   - get writes 0600 and never replaces a local file unless --overwrite;
#   - mv and cp never land on an existing path;
#   - rm is a dry run unless --yes; a folder also needs --recursive. Egnyte puts
#     a deleted item in its trash; it is not gone at once.
#
# SECRETS. From 1Password through bin/secret: the key item KEY_ITEM
# (api-key, api-secret) and the login item LOGIN_ITEM (username, password).
# The token is cached in the shared secret cache (TOKEN_FILE, 0600) so Egnyte's
# per-user token limit is not spent on every call. No value is printed.
#
# Pure Ruby, no Rails. Seams for tests: EgnyteCli.http
# ((method, url, headers, body) -> [status, body]), EgnyteCli.secret
# ((vault, item, field) -> value), EgnyteCli.token_store (#read, #write, #clear)
# and EgnyteCli.out.
module EgnyteCli
  DOMAIN = "welding.egnyte.com"
  HOST = "https://#{DOMAIN}"
  API = "#{HOST}/pubapi/v1"
  KEY_VAULT = "studio-applications"
  KEY_ITEM = "egnyte.commercial-welding.applications"
  # The bot user `team` (team@commercialwelding.llc, admin, made for agents on
  # 2026-12-03), so Egnyte's audit log tells agent work from Alex McRitchie's.
  LOGIN_VAULT = "studio-applications"
  LOGIN_ITEM = "egnyte.bot.commercial-welding"
  TOKEN_FILE = "egnyte.welding.token.json"
  ROOTS = %w[/Shared /Private].freeze
  PROTECTED_DEPTH = 3 # /Shared/Businesses/Commercial Welding LLC and above
  MAX_UPLOAD = 100 * 1024 * 1024 # one-shot upload limit; chunked upload is not built
  RENEW_BEFORE = 24 * 3600
  MIN_GAP = 0.55 # seconds between calls: Egnyte allows 2 a second
  RETRIES = 3

  Error = Class.new(StandardError)

  USAGE = <<~TEXT
    usage: bin/egnyte <verb> [args] [--json]

    Read
      whoami                                   the Egnyte user the token acts as
      ls PATH                                  a folder's folders and files
      stat PATH                                one file or folder's metadata
      get PATH [--to DIR] [--overwrite]        download a file, 0600 (default $TMPDIR/egnyte)
      search 'TEXT' [-n N]                     Egnyte search, names and content
    Write
      put LOCAL FOLDER [--as NAME] [--overwrite]   upload a file into FOLDER
      mkdir PATH [--parents]                   make a folder
      mv SRC DEST                              move or rename (DEST is the full new path)
      cp SRC DEST                              copy (DEST is the full new path)
      rm PATH [--yes] [--recursive]            delete to Egnyte's trash; a dry run without --yes
    Health
      doctor                                   keys, login, token, a read of /Shared

    Domain #{DOMAIN}. Paths start /Shared or /Private.
    Detail and the rules: docs/agents/modules/egnyte.md
    Exit: 0 ok · 1 the call failed or was refused · 2 usage.
  TEXT

  # The token in the shared secret cache (docs/agents/modules/secret-cache.md).
  class CacheStore
    def read
      require_relative "secret_cache"
      SecretCache.read_json(TOKEN_FILE)
    end

    def write(data)
      require_relative "secret_cache"
      SecretCache.write_json(TOKEN_FILE, data)
    end

    def clear
      require_relative "secret_cache"
      SecretCache.delete(TOKEN_FILE)
    end
  end

  class << self
    attr_writer :http, :secret, :out, :token_store, :sleeper
    attr_accessor :last_call

    def http = @http ||= method(:net_http)
    def secret = @secret ||= method(:bin_secret)
    def out = @out ||= $stdout
    def token_store = @token_store ||= CacheStore.new
    def sleeper = @sleeper ||= ->(seconds) { sleep(seconds) }

    def reset!
      @http = @secret = @out = @token_store = @sleeper = @last_call = nil
      @token = @me = nil
    end
  end

  module_function

  def default_options = { json: false, to: nil, as: nil, overwrite: false, parents: false, yes: false, recursive: false, top: 20 }

  def run(verb, args, opts)
    case verb
    when "whoami" then print_whoami(opts)
    when "ls" then print_listing(list(path!(args.first)), opts)
    when "stat" then print_stat(stat(path!(args.first)), opts)
    when "get" then say(get(path!(args.first), to: opts[:to], overwrite: opts[:overwrite]))
    when "search" then print_search(search(need!(args, "TEXT"), top: opts[:top]), opts)
    when "put" then say(put(need!(args, "LOCAL"), path!(args[1]), as: opts[:as], overwrite: opts[:overwrite]))
    when "mkdir" then say(mkdir(path!(args.first), parents: opts[:parents]))
    when "mv" then say(move(path!(args[0]), path!(args[1])))
    when "cp" then say(copy(path!(args[0]), path!(args[1])))
    when "rm" then say(remove(path!(args.first), yes: opts[:yes], recursive: opts[:recursive]))
    when "doctor" then return doctor
    else
      warn "bin/egnyte: unknown verb #{verb.inspect}\n\n#{USAGE}"
      return 2
    end
    0
  rescue Error => e
    warn "bin/egnyte: #{e.message}"
    1
  rescue StandardError => e # an unsafe cache folder, a network fault: one line, no backtrace
    warn "bin/egnyte: #{e.class}: #{e.message.to_s.lines.first.to_s.strip}"
    1
  end

  # ── reads ────────────────────────────────────────────────────────────────

  def whoami = @me ||= api("GET", "/userinfo")

  def stat(path)
    api("GET", "/fs#{escape(path)}?list_content=false")
  rescue Error => e
    raise Error, "#{path}: not found" if e.message.include?("HTTP 404")

    raise
  end

  def exists?(path)
    stat(path)
    true
  rescue Error => e
    raise unless e.message.end_with?("not found")

    false
  end

  def list(path)
    meta = api("GET", "/fs#{escape(path)}")
    raise Error, "#{path} is a file, not a folder (bin/egnyte stat shows it)" unless meta["is_folder"]

    meta
  end

  # The download is written 0600 (company files hold personal and financial
  # data), through a temporary file renamed into place. An existing local file
  # is replaced only with overwrite: true (--overwrite).
  def get(path, to: nil, overwrite: false)
    meta = stat(path)
    raise Error, "#{path} is a folder; get downloads one file" if meta["is_folder"]

    dir = to || File.join(ENV.fetch("TMPDIR", "/tmp"), "egnyte")
    FileUtils.mkdir_p(dir)
    target = File.join(dir, safe_name(meta["name"]))
    if (File.exist?(target) || File.symlink?(target)) && !overwrite
      raise Error, "#{target} already exists; pass --overwrite to replace it, or --to another folder"
    end
    raise Error, "#{target} is a folder; pass --to another folder" if File.directory?(target)

    status, body = request("GET", "#{API}/fs-content#{escape(path)}")
    raise Error, "download of #{path} answered HTTP #{status}" unless status.between?(200, 299)

    write_private(target, body)
    "#{path} → #{target} (#{body.bytesize} bytes)"
  end

  def write_private(target, body)
    temp = "#{target}.egnyte-#{Process.pid}-#{rand(1 << 32).to_s(16)}"
    File.open(temp, File::WRONLY | File::CREAT | File::EXCL | File::BINARY, 0o600) { |f| f.write(body) }
    File.chmod(0o600, temp)
    File.rename(temp, target)
  ensure
    File.unlink(temp) if temp && File.exist?(temp)
  end

  def search(text, top: 20)
    query = URI.encode_www_form(query: text, count: top.to_i.clamp(1, 100))
    api("GET", "/search?#{query}").fetch("results", [])
  end

  # ── writes ───────────────────────────────────────────────────────────────

  def put(local, folder, as: nil, overwrite: false)
    raise Error, "#{local}: no such file" unless File.file?(local)
    raise Error, "#{local} is over #{MAX_UPLOAD / 1024 / 1024} MB; chunked upload is not built" if File.size(local) > MAX_UPLOAD

    name = as || File.basename(local)
    raise Error, "--as #{name.inspect}: a file name only, no '/'" if name.include?("/")

    target = path!(join(folder, name)) # the walls (no '.' or '..') hold for --as too
    check_writable!(target)
    raise Error, "#{folder} is not a folder" unless stat(folder)["is_folder"]

    existed = exists?(target)
    raise Error, "#{target} already exists; pass --overwrite to add a new version" if existed && !overwrite

    data = File.binread(local)
    result = api("POST", "/fs-content#{escape(target)}", body: data, type: "application/octet-stream")
    back = stat(target)
    unless back["size"].to_i == data.bytesize
      raise Error, "uploaded #{target}, but Egnyte reports #{back['size']} bytes, not #{data.bytesize}"
    end

    "#{existed ? 'new version of' : 'uploaded'} #{target} (#{data.bytesize} bytes, entry #{result['entry_id'] || back['entry_id']})"
  end

  def mkdir(path, parents: false)
    check_writable!(path)
    return "#{path} already exists" if exists?(path)

    parent = File.dirname(path)
    unless exists?(parent)
      raise Error, "#{parent} does not exist; pass --parents to make it too" unless parents

      mkdir(parent, parents: true)
    end
    api("POST", "/fs#{escape(path)}", json: { action: "add_folder" })
    "made folder #{path}"
  end

  def move(src, dest) = relocate("move", src, dest)
  def copy(src, dest) = relocate("copy", src, dest)

  def relocate(action, src, dest)
    check_writable!(dest)
    check_movable!(src) if action == "move"
    stat(src)
    raise Error, "#{dest} already exists; mv and cp never replace an item" if exists?(dest)
    raise Error, "#{File.dirname(dest)} does not exist; make it first (bin/egnyte mkdir)" unless exists?(File.dirname(dest))

    api("POST", "/fs#{escape(src)}", json: { action: action, destination: dest })
    "#{action == 'move' ? 'moved' : 'copied'} #{src} → #{dest}"
  end

  def remove(path, yes: false, recursive: false)
    check_movable!(path)
    meta = stat(path)
    if meta["is_folder"] && !recursive
      raise Error, "#{path} is a folder; deleting it deletes everything inside. Pass --recursive as well"
    end

    what = meta["is_folder"] ? "folder #{path} and everything in it" : "file #{path} (#{meta['size']} bytes)"
    return "DRY RUN: would move the #{what} to Egnyte's trash. Pass --yes to do it" unless yes

    api("DELETE", "/fs#{escape(path)}")
    "deleted the #{what}; it is in Egnyte's trash, where an admin can restore it"
  end

  # ── doctor ───────────────────────────────────────────────────────────────

  def doctor
    problems = []
    %w[api-key api-secret].each { |f| read_secret(KEY_VAULT, KEY_ITEM, f) }
    say "keys: api-key and api-secret read from #{KEY_VAULT}/#{KEY_ITEM}"
    me = whoami
    say "token: OK, acts as #{me['username']} (#{me['user_type']})"
    cached = EgnyteCli.token_store.read
    expires = cached_expiry(cached)
    say "token: cached, expires #{cached['expires_at']} (#{((expires - Time.now) / 86_400).floor} days)" if expires
    shared = list("/Shared")
    say "/Shared: read OK, #{Array(shared['folders']).size} folders"
    say "doctor: all clear"
    0
  rescue StandardError => e
    problems << (e.is_a?(Error) ? e.message : "#{e.class}: #{e.message.to_s.lines.first.to_s.strip}")
    problems.each { |p| say "PROBLEM: #{p}" }
    say "doctor: #{problems.size} problem(s)"
    1
  end

  # ── the walls ────────────────────────────────────────────────────────────

  def path!(raw)
    path = raw.to_s.strip
    raise Error, "a PATH is required (it starts /Shared or /Private)" if path.empty?

    path = "/#{path}" unless path.start_with?("/")
    path = path.chomp("/") unless path == "/"
    raise Error, "#{path}: paths start #{ROOTS.join(' or ')}" unless ROOTS.any? { |r| path == r || path.start_with?("#{r}/") }
    raise Error, "#{path}: '..' and '.' segments are not allowed" if path.split("/").any? { |s| %w[. ..].include?(s) }

    path
  end

  def depth(path) = path.split("/").reject(&:empty?).size

  # Writes land under /Shared, or in the signed-in user's own /Private folder.
  def check_writable!(path)
    parts = path.split("/").reject(&:empty?)
    raise Error, "#{path}: nothing is written at the top two levels" if parts.size < 3
    return unless parts.first == "Private"

    me = whoami["username"].to_s
    raise Error, "#{path}: another user's private folder; only /Private/#{me} is writable" unless parts[1] == me
  end

  # The structure (/Shared/Businesses/<entity> and above) is never moved or deleted.
  def check_movable!(path)
    check_writable!(path)
    return if path.start_with?("/Private/") || depth(path) > PROTECTED_DEPTH

    raise Error, "#{path}: the top #{PROTECTED_DEPTH} levels are structure; never moved, renamed or deleted by an agent"
  end

  # ── the API and the token ────────────────────────────────────────────────

  def api(method, path, json: nil, body: nil, type: nil)
    url = "#{API}#{path}"
    headers = {}
    if json
      body = JSON.generate(json)
      headers["Content-Type"] = "application/json"
    elsif type
      headers["Content-Type"] = type
    end
    status, raw = request(method, url, headers, body)
    data = parse(raw)
    return data if status.between?(200, 299)

    detail = data["errorMessage"] || data["message"] || data["error"] || raw.to_s[0, 160].strip
    raise Error, "Egnyte answered HTTP #{status} to #{method} #{path.split('?').first}: #{detail}"
  end

  # Egnyte allows 2 calls a second per token ("spike arrest"): every call,
  # the sign-in included, goes through #send_paced, which spaces calls MIN_GAP
  # apart and retries a 429 (or the older 403 "Developer Over Qps") with a
  # growing wait. A 401 (a revoked or expired token) mints a new token once.
  # The spacing is per process: two bin/egnyte runs at once do not see each other.
  def request(method, url, headers = {}, body = nil, reminted: false)
    raise Error, "refusing a URL outside #{HOST}: #{url}" unless url.start_with?("#{HOST}/")

    token = access_token
    status, raw = send_paced(method, url, headers.merge("Authorization" => "Bearer #{token}"), body)
    if status == 401 && !reminted
      forget_token!
      return request(method, url, headers, body, reminted: true)
    end

    [status, raw]
  end

  def send_paced(method, url, headers, body)
    attempt = 0
    loop do
      pace!
      status, raw = EgnyteCli.http.call(method, url, headers, body)
      status = status.to_i
      return [status, raw] unless rate_limited?(status, raw)
      raise Error, "Egnyte's rate limit held after #{RETRIES} retries (2 calls a second, and a daily quota); wait and try again" if attempt >= RETRIES

      attempt += 1
      EgnyteCli.sleeper.call(attempt)
    end
  end

  def rate_limited?(status, raw) = status == 429 || (status == 403 && raw.to_s.include?("Over Qps"))

  def pace!
    last = EgnyteCli.last_call
    gap = last ? MIN_GAP - (now_mono - last) : 0
    EgnyteCli.sleeper.call(gap) if gap.positive?
    EgnyteCli.last_call = now_mono
  end

  def now_mono = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def access_token
    @token ||= cached_token || mint_token
  end

  def cached_token
    data = EgnyteCli.token_store.read
    return nil unless data.is_a?(Hash) && data["access_token"] && data["domain"] == DOMAIN

    expires = cached_expiry(data)
    expires && expires - Time.now > RENEW_BEFORE ? data["access_token"] : nil
  end

  # A missing or unreadable expires_at counts as expired: a new token is minted.
  def cached_expiry(data)
    return nil unless data.is_a?(Hash) && data["expires_at"].is_a?(String)

    Time.iso8601(data["expires_at"])
  rescue ArgumentError
    nil
  end

  def mint_token
    form = URI.encode_www_form(
      client_id: read_secret(KEY_VAULT, KEY_ITEM, "api-key"),
      client_secret: read_secret(KEY_VAULT, KEY_ITEM, "api-secret"),
      username: read_secret(LOGIN_VAULT, LOGIN_ITEM, "username"),
      password: read_secret(LOGIN_VAULT, LOGIN_ITEM, "password"),
      grant_type: "password"
    )
    status, raw = send_paced("POST", "#{HOST}/puboauth/token",
                             { "Content-Type" => "application/x-www-form-urlencoded" }, form)
    data = parse(raw)
    unless status.to_i == 200 && data["access_token"]
      detail = data["errorMessage"] || data["message"] || "no detail"
      raise Error, "Egnyte refused the sign-in (HTTP #{status}: #{detail}). See 'Troubleshooting' in docs/agents/modules/egnyte.md"
    end

    expires_at = (Time.now + data.fetch("expires_in", 2_592_000).to_i).utc.iso8601
    EgnyteCli.token_store.write("domain" => DOMAIN, "access_token" => data["access_token"], "expires_at" => expires_at)
    data["access_token"]
  end

  def forget_token!
    @token = nil
    EgnyteCli.token_store.clear
  end

  def read_secret(vault, item, field)
    value = EgnyteCli.secret.call(vault, item, field).to_s.strip
    raise Error, "#{vault}/#{item} field #{field} is empty" if value.empty?

    value
  end

  def bin_secret(vault, item, field)
    bin = ENV["EGNYTE_SECRET_BIN"] || File.expand_path("../secret", __dir__)
    value, err, status = Open3.capture3(bin, vault, item, field)
    raise Error, "bin/secret could not read #{item} #{field}: #{err.lines.last.to_s.strip}" unless status.success?

    value
  end

  def net_http(method, url, headers, body)
    uri = URI(url)
    klass = { "GET" => Net::HTTP::Get, "POST" => Net::HTTP::Post, "DELETE" => Net::HTTP::Delete }.fetch(method)
    req = klass.new(uri)
    headers.each { |k, v| req[k] = v }
    req.body = body if body
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 120) { |h| h.request(req) }
    [res.code.to_i, res.body.to_s]
  rescue SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse, Net::OpenTimeout, Net::ReadTimeout => e
    raise Error, "cannot reach #{uri.host}: #{e.class}: #{e.message}"
  end

  # ── output ───────────────────────────────────────────────────────────────

  def print_whoami(opts)
    me = whoami
    return say(JSON.pretty_generate(me)) if opts[:json]

    say "#{me['username']} <#{me['email']}> #{me['user_type']} on #{DOMAIN}"
  end

  def print_listing(meta, opts)
    return say(JSON.pretty_generate(meta)) if opts[:json]

    say meta["path"]
    Array(meta["folders"]).sort_by { |f| f["name"].to_s.downcase }.each { |f| say "  #{f['name']}/" }
    Array(meta["files"]).sort_by { |f| f["name"].to_s.downcase }.each do |f|
      say "  #{f['name']}  #{f['size']} bytes  #{f['last_modified']}  #{f['uploaded_by']}"
    end
  end

  def print_stat(meta, opts)
    return say(JSON.pretty_generate(meta)) if opts[:json]

    keys = meta["is_folder"] ? %w[path folder_id lastModified] : %w[path size last_modified uploaded_by entry_id group_id num_versions]
    keys.each { |k| say "#{k}: #{meta[k]}" if meta.key?(k) }
  end

  def print_search(results, opts)
    return say(JSON.pretty_generate(results)) if opts[:json]
    return say("no results") if results.empty?

    results.each { |r| say "#{r['path']}  #{r['size']} bytes  #{r['last_modified']}" }
  end

  # ── helpers ──────────────────────────────────────────────────────────────

  def need!(args, name)
    value = args.first.to_s.strip
    raise Error, "#{name} is required" if value.empty?

    value
  end

  def join(folder, name) = "#{folder.chomp('/')}/#{name}"
  def escape(path) = path.split("/", -1).map { |s| ERB_ESCAPE.call(s) }.join("/")

  ERB_ESCAPE = ->(segment) { CGI.escape(segment).gsub("+", "%20") }

  def parse(raw)
    data = JSON.parse(raw.to_s.empty? ? "{}" : raw)
    data.is_a?(Hash) ? data : { "results" => data }
  rescue JSON::ParserError
    {}
  end

  def safe_name(name)
    base = File.basename(name.to_s).gsub(/[\/\x00]/, "_").strip
    base.empty? || base.start_with?(".") ? "download#{base}" : base
  end

  def say(line = "") = EgnyteCli.out.puts(line)
end
