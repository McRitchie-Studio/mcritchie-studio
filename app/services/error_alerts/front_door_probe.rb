require "net/http"

module ErrorAlerts
  # The hourly front-door check (FrontDoorProbeJob): for each live studio-engine
  # app, is the sign-in page up, and would a magic link actually be sent?
  #
  #   login page      GET <production_url><login_path>, following up to
  #                   MAX_REDIRECTS same-host redirects. 200 is green. A 5xx, a
  #                   timeout or a refused connection is red (login_page_down).
  #                   A 404 is red only when the app SAID it has that path;
  #                   otherwise the app has no sign-in page and is skipped.
  #   mail transport  the app's own word, from GET /_studio/health_report's
  #                   `front_door.mail_transport.configured` (HEALTH_TOKEN_<SLUG>).
  #                   false is red (mail_transport_missing). A missing key (an
  #                   app on an engine before the standard), no token or an
  #                   unreadable report is UNKNOWN, never red. The hub reads
  #                   itself in-process.
  #
  # A red check is an ErrorAlert like any other (ErrorAlerts.ingest), so it is
  # deduped the same way: one Discord post an hour while it stays red.
  #
  # Every active or delinquent engine app is checked, the unannounced ones too: the alerts lane is
  # an internal channel, never a public post (AppCatalog::UNANNOUNCED governs
  # public posts).
  class FrontDoorProbe
    DEFAULT_LOGIN_PATH = "/login".freeze
    MAX_REDIRECTS = 3
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 10

    Check = Struct.new(:app_slug, :name, :state, :reason, keyword_init: true) do
      def red? = state == :red
    end

    # Showcase apps are left out: they share the Eco pool, an hourly GET keeps a
    # dyno awake, and a spent pool 503s /login, which would ping all month-end.
    PROBED_STATUSES = %w[active delinquent].freeze

    def self.apps
      AppCatalog.apps.select { |app| app.engine && PROBED_STATUSES.include?(app.status) && app.production_url.present? }
    end

    def initialize(fetcher: DailyAppReport::Fetcher.new, env: ENV, now: Time.current)
      @fetcher = fetcher
      @env = env
      @now = now
    end

    # Every check for every app; each red one recorded. Returns the Checks.
    def run(apps = self.class.apps)
      apps.flat_map { |app| check(app) }.each { |result| record(result) if result.red? }
    end

    def check(app)
      door = front_door(app)
      [ login_check(app, door), mail_check(app, door) ].compact
    end

    # { "mail_transport" => {...}, "login_path" => "/login" }, or {} when unknown.
    def front_door(app)
      if app.slug == DailyAppReport::HUB_SLUG
        mail = Studio::MailTransport.respond_to?(:status) ? Studio::MailTransport.status.deep_stringify_keys : nil
        return { "mail_transport" => mail, "login_path" => DEFAULT_LOGIN_PATH }.compact
      end

      token = @env[DailyAppReport.token_env(app.slug)].to_s.strip
      return {} if token.empty?

      body = @fetcher.fetch(app.production_url, token: token, ending: DailyAppReport.window_end(@now))
      body.is_a?(Hash) && body["front_door"].is_a?(Hash) ? body["front_door"] : {}
    rescue StandardError => e
      Rails.logger.info("[front-door-probe] #{app.slug} health unreadable: #{e.class}")
      {}
    end

    def login_check(app, door)
      declared = door["login_path"].presence
      path = declared || DEFAULT_LOGIN_PATH
      code = get_status(URI.join(app.production_url.chomp("/") + "/", path.delete_prefix("/")))
      return Check.new(app_slug: app.slug, name: :login_page, state: :green) if code == 200
      return nil if code == 404 && declared.nil?

      Check.new(app_slug: app.slug, name: :login_page, state: :red, reason: "#{path} answered HTTP #{code}")
    rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error
      Check.new(app_slug: app.slug, name: :login_page, state: :red, reason: "#{path} timed out")
    rescue *DailyAppReport::Fetcher::NETWORK_ERRORS => e
      Check.new(app_slug: app.slug, name: :login_page, state: :red, reason: "#{path} unreachable (#{e.class.name.demodulize})")
    end

    def mail_check(app, door)
      configured = door.dig("mail_transport", "configured")
      return nil if configured.nil?
      return Check.new(app_slug: app.slug, name: :mail_transport, state: :green) if configured == true

      transport = door["mail_transport"]
      Check.new(app_slug: app.slug, name: :mail_transport, state: :red,
                reason: "no transactional transport configured (transport #{transport['transport']}, " \
                        "delivery_method #{transport['delivery_method'].presence || 'none'})")
    end

    def record(result)
      category = result.name == :login_page ? "login_page_down" : "mail_transport_missing"
      ErrorAlerts.ingest(app_slug: result.app_slug, now: @now, payload: {
        "alert_fingerprint" => "probe:#{result.app_slug}:#{result.name}",
        "kind" => "front_door", "category" => category, "error_class" => "FrontDoorProbe",
        "message" => result.reason, "count" => 1, "occurred_at" => @now.iso8601,
        "context" => { "probe" => result.name.to_s }, "environment" => "production"
      })
    rescue StandardError => e
      Rails.logger.warn("[front-door-probe] could not record #{result.app_slug} #{result.name}: #{e.class}")
    end

    private

    def get_status(uri, redirects = 0)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      request = Net::HTTP::Get.new(uri)
      request["Accept"] = "text/html"
      request["User-Agent"] = "McRitchieStudio-FrontDoorProbe/1"
      response = http.request(request)
      location = response["Location"].to_s
      if response.is_a?(Net::HTTPRedirection) && redirects < MAX_REDIRECTS && location.present?
        target = URI.join(uri.to_s, location)
        return get_status(target, redirects + 1) if target.host == uri.host
      end
      response.code.to_i
    end
  end
end
