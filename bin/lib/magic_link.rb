# frozen_string_literal: true

require "json"
require "net/http"
require "socket"
require "time"
require "uri"
require_relative "review_hop"
require_relative "http_retry"
require_relative "../../lib/app_catalog"

# The judgment behind `bin/magic-link`: the one standard Magic Link an agent
# hands Alex McRitchie for a local page.
#
# The standard form is `http://localhost:<port>/l/<token>`. The destination
# lives in the Studio::Link record (its return_to), not in the URL, so the link
# reads the same for every page. Alex McRitchie ruled this on 2026-12-21; the old
# `/_studio/local_review?return_to=...` handoff is retired from chat.
#
# The token must be born in the database the local server serves, so this never
# mints in a console (a console binds the shared development database and the
# link bounces to /login). It asks the running server instead: studio-engine's
# loopback-only `GET /_studio/local_review.json?return_to=<path>` mints in the
# server's own database and answers `{"url": ..., "expires_at": ...}`.
#
# A GET of /l/<token> shows the "Signing you in" page and consumes nothing; only
# the POST from that page spends the token. So a GET check is safe.
#
# Pure Ruby with seams (env reader, port probe, HTTP getter) so the tests run
# with no server and no network.
module MagicLink
  MINT_JSON_PATH = "#{ReviewHop::MINT_PATH}.json".freeze
  ENV_FILE = ".env.agent-stack"
  DENVER = "America/Denver"
  DEFAULT_TIMEOUT = 5

  Target = Struct.new(:port, :source, keyword_init: true)
  Result = Struct.new(:ok, :url, :expires_at, :error, :forever, keyword_init: true) do
    def ok? = ok
    def forever? = !!forever
  end

  # The devops keys a task keeps its saved link in (Task::DEVOPS_SCALAR_KEYS).
  SAVED_URL_KEY = "local_magic_link"
  SAVED_EXPIRY_KEY = "local_magic_link_expires_at"

  class Error < StandardError; end

  class << self
    # The port of the local server for <app-or-port>:
    #   * a number                      -> that port
    #   * a loopback URL (localhost:N)  -> its port
    #   * an app slug                   -> the desk's own APP_PORT when the cwd is
    #     a desk of that app, else the app's primary port from config/apps.yml when
    #     it listens, else the first listening port in the app's block.
    # Raises MagicLink::Error naming what it tried.
    def resolve(target, cwd: Dir.pwd, env_reader: method(:read_env_file),
                listening: method(:listening?), catalog: AppCatalog)
      value = target.to_s.strip
      raise Error, "name an app slug or a port" if value.empty?

      return Target.new(port: Integer(value), source: "port #{value}") if value.match?(/\A\d+\z/)

      url_port = loopback_url_port(value)
      return Target.new(port: url_port, source: value) if url_port

      desk = desk_env(cwd, env_reader)
      if desk["APP_SLUG"] == value && desk["APP_PORT"].to_s.match?(/\A\d+\z/)
        return Target.new(port: Integer(desk["APP_PORT"]), source: "this desk's #{ENV_FILE}")
      end

      app = catalog.app(value)
      unless app&.port
        known = catalog.apps.select(&:port).map(&:slug).join(", ")
        raise Error, "unknown app #{value.inspect}; pass a port, or one of: #{known}"
      end

      return Target.new(port: app.port, source: "#{value} primary port") if listening.call(app.port)

      found = app.port_range.find { |port| listening.call(port) }
      return Target.new(port: found, source: "#{value} block, first listening port") if found

      raise Error, "no #{value} server is listening on ports #{app.port}-#{app.port_range.max}; " \
                   "start it, then run this again"
    end

    # A same-origin absolute path, as Studio::LinkToken.sanitize_path wants it.
    def normalize_path(path)
      value = path.to_s.strip
      value = "/" if value.empty?
      value.start_with?("/") ? value : "/#{value}"
    end

    # The JSON mint endpoint, with the path (and the optional reviewer address)
    # form-encoded, so `#`, `&` and `?` in the path survive.
    #
    # `forever: true` asks for the forever kind (studio-engine >= the release
    # carrying task task-magic-link-forever): no expiry, signs in on every click.
    # An older engine ignores the parameter and answers the 24-hour link.
    def endpoint(port, path, email: nil, forever: false)
      query = { "return_to" => normalize_path(path) }
      query["email"] = email if email && !email.to_s.strip.empty?
      query["forever"] = "1" if forever
      "http://localhost:#{port}#{MINT_JSON_PATH}?#{URI.encode_www_form(query)}"
    end

    # Judge what the mint answered. Only a loopback /l/<token> (or turf-monster's
    # /magic_link/<token>) with an expiry is a link to hand over.
    def parse(status:, body:)
      code = status.to_i
      if code == 404
        return failure("the server answered 404: this app has no #{MINT_JSON_PATH} " \
                       "(no Studio.routes, or a studio-engine too old for the JSON mint)")
      end
      if (300..399).cover?(code)
        return failure("the mint answered #{code}, a redirect with no JSON: this server's studio-engine " \
                       "has no JSON mint yet. Hand the plain Local Demo URL, or update the engine")
      end
      return failure("the mint answered #{code}, expected 200") unless code == 200

      data = JSON.parse(body.to_s)
      return failure("the mint answered JSON that is not an object") unless data.is_a?(Hash)

      url = data["url"].to_s
      uri = URI.parse(url)
      unless uri.is_a?(URI::HTTP) && ReviewHop.loopback?(uri.host) && uri.path.to_s.match?(ReviewHop::TOKEN_PATH)
        return failure("the mint answered no loopback /l/<token> URL: #{url.inspect}")
      end

      # Forever only when the engine says so AND names no expiry. An engine that
      # predates the kind answers neither field, so its link reads as 24-hour.
      forever = data["forever"] == true && data["expires_at"].to_s.empty?
      Result.new(ok: true, url: url, expires_at: data["expires_at"], forever: forever)
    rescue JSON::ParserError
      failure("the mint answered a body that is not JSON (is a sign-in wall in front of it?)")
    rescue URI::InvalidURIError
      failure("the mint answered a URL that does not parse: #{data["url"].inspect}")
    end

    # Resolve, ask the server, judge. Never raises: a server that does not answer
    # is a failed Result, so callers print no link.
    def mint(target, path, email: nil, forever: false, timeout: DEFAULT_TIMEOUT, http: method(:http_get),
             **resolve_opts)
      port = resolve(target, **resolve_opts).port
      status, body = http.call(endpoint(port, path, email: email, forever: forever), timeout)
      parse(status: status, body: body)
    rescue Error => e
      failure(e.message)
    rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL, Errno::EHOSTUNREACH
      failure("no server answers on localhost:#{port}; start it, then run this again")
    rescue Net::OpenTimeout, Net::ReadTimeout, IOError, SystemCallError, SocketError => e
      failure("the server on localhost:#{port} did not answer (#{e.class.name.split("::").last})")
    end

    # An ISO-8601 expiry, shown in Denver time: "2026-12-21 8:03 PM MST".
    def denver(expires_at)
      time = Time.iso8601(expires_at.to_s)
      previous = ENV.fetch("TZ", nil)
      begin
        ENV["TZ"] = DENVER
        time.getlocal.strftime("%Y-%m-%d %-l:%M %p %Z")
      ensure
        ENV["TZ"] = previous
      end
    rescue ArgumentError
      expires_at.to_s
    end

    # The `magic link:` line `bin/task begin` prints for a desk's local_url, and
    # the SAVE behind it (task task-magic-link-forever): begin mints the FOREVER
    # link on the desk server and saves it on the task, so the board's Local URL
    # card signs in on one click, every time. `save` takes the devops hash to
    # write (SAVED_URL_KEY, SAVED_EXPIRY_KEY) and raises on a failed write.
    #
    # Never fails begin. A desk server that is down saves nothing and says so; an
    # engine that predates the forever kind saves the 24-hour link, labelled with
    # its expiry. A short timeout keeps begin fast; a desk server is usually not
    # up yet at begin, and `bin/magic-link --task <slug>` mints once it is.
    def begin_line(app, local_url, slug: nil, save: nil, timeout: 2, http: method(:http_get))
      path = local_path(local_url)
      result = mint_for_local_url(local_url, timeout: timeout, http: http)
      unless result.ok?
        shown = path.match?(%r{\A[\w/.-]+\z}) ? path : "'#{path}'"
        hint = slug ? "bin/magic-link --task #{slug}" : "bin/magic-link #{app} #{shown}"
        return "magic link: none saved (#{result.error}); once the server runs, run #{hint}"
      end

      "magic link: #{result.url} (#{label(result)}#{save_note(result, save)})"
    rescue URI::InvalidURIError
      "magic link: none yet; once the server runs, run bin/magic-link #{app} /"
    end

    # Mint for a task's local_url (a loopback URL): the forever kind, from the
    # server on the URL's port, landing on the URL's path. A failed Result for a
    # local_url that is not a loopback server.
    def mint_for_local_url(local_url, timeout: DEFAULT_TIMEOUT, http: method(:http_get))
      uri = URI.parse(local_url.to_s)
      unless uri.is_a?(URI::HTTP) && ReviewHop.loopback?(uri.host)
        return failure("the task's local URL #{local_url.to_s.inspect} is not a local server")
      end

      mint(uri.port.to_s, local_path(local_url), forever: true, timeout: timeout, http: http)
    rescue URI::InvalidURIError
      failure("the task's local URL #{local_url.to_s.inspect} does not parse")
    end

    # `bin/magic-link --task <slug>`: re-mint the task's forever link from its
    # desk server (the task's local_url) and save it on the task. `read` answers
    # the task's devops hash (raising when the board cannot be read); `save`
    # takes the devops write (raising on a failed write). Never raises: a failed
    # Result names what went wrong, and nothing is saved.
    def remint_for_task(slug, read:, save:, timeout: DEFAULT_TIMEOUT, http: method(:http_get))
      local_url = read.call(slug).to_h["local_url"].to_s.strip
      return failure("task #{slug} has no local URL; set it with bin/task update #{slug} --local-url <url>") if local_url.empty?

      result = mint_for_local_url(local_url, timeout: timeout, http: http)
      return result unless result.ok?

      save.call(saved_devops(result))
      result
    rescue StandardError => e
      failure("task #{slug}: #{e.message.to_s.lines.first.to_s.strip}")
    end

    # The devops write that saves a minted link on its task. A forever link
    # clears any earlier expiry.
    def saved_devops(result)
      { SAVED_URL_KEY => result.url.to_s, SAVED_EXPIRY_KEY => result.forever? ? "" : result.expires_at.to_s }
    end

    # The devops write that forgets a task's saved link (its desk is gone).
    def cleared_devops = { SAVED_URL_KEY => "", SAVED_EXPIRY_KEY => "" }

    def label(result)
      return "never expires, signs in on every click" if result.forever?

      expiry = result.expires_at ? "expires #{denver(result.expires_at)}" : "no expiry given"
      "#{expiry}; this server's studio-engine predates the forever link"
    end

    # The same-origin path (and query) of a local URL; "/" for none.
    def local_path(local_url)
      uri = URI.parse(local_url.to_s)
      path = uri.path.to_s.empty? ? "/" : uri.path
      uri.query ? "#{path}?#{uri.query}" : path
    end

    def save_note(result, save)
      return "" unless save

      save.call(saved_devops(result))
      "; saved on the task"
    rescue StandardError => e
      "; NOT saved on the task: #{e.message.to_s.lines.first.to_s.strip}"
    end

    def lines(result)
      out = ["Magic Link: #{result.url}"]
      if result.forever?
        out << "Expires: never (signs in on every click; dies with its desk)"
      elsif result.expires_at
        out << "Expires: #{denver(result.expires_at)}"
      end
      out
    end

    def listening?(port, host: "127.0.0.1")
      Socket.tcp(host, port, connect_timeout: 0.2).close
      true
    rescue StandardError
      false
    end

    def read_env_file(path)
      return {} unless File.file?(path)

      File.readlines(path, chomp: true).each_with_object({}) do |line, env|
        next if line.start_with?("#") || !line.include?("=")

        key, value = line.split("=", 2)
        env[key.strip] = value.to_s.strip
      end
    end

    private

    def failure(message) = Result.new(ok: false, error: message)

    def loopback_url_port(value)
      candidate = value.include?("://") ? value : "http://#{value}"
      uri = URI.parse(candidate)
      return nil unless uri.is_a?(URI::HTTP) && ReviewHop.loopback?(uri.host)
      return nil unless value.match?(/:\d+/)

      uri.port
    rescue URI::InvalidURIError
      nil
    end

    # The nearest .env.agent-stack at or above cwd: a desk names its own port.
    def desk_env(cwd, env_reader)
      dir = File.expand_path(cwd)
      loop do
        path = File.join(dir, ENV_FILE)
        return env_reader.call(path) if File.file?(path)

        parent = File.dirname(dir)
        return {} if parent == dir

        dir = parent
      end
    end

    def http_get(url, timeout)
      uri = URI.parse(url)
      Net::HTTP.start(uri.host, uri.port, open_timeout: timeout, read_timeout: timeout) do |http|
        res = HttpRetry.call(deadline: timeout) { http.get(uri.request_uri, "Accept" => "application/json") }
        [res.code.to_i, res.body]
      end
    end
  end
end
