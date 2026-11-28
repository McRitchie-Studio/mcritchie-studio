module ErrorAlerts
  # An alert in words: the headline Discord shows, and the page's "what failed",
  # "which request" and "likely fix". The engine sends facts (a category, the
  # class, the message, the context); the words live here, so they can improve
  # without an engine bump in every app.
  class Explainer
    ZONE = "America/Denver".freeze

    def initialize(alert)
      @alert = alert
      @app = alert.app_name
    end

    def headline
      case @alert.category
      when "magic_link_delivery" then "Sign-in emails are failing on #{@app}"
      when "mail_transport_missing" then "#{@app} has no mail transport: magic links cannot be sent"
      when "sign_in" then "Sign-in is failing on #{@app}"
      when "login_page_down" then "The sign-in page on #{@app} is not answering"
      else "#{short_class} on #{@app}"
      end
    end

    def what_failed
      case @alert.category
      when "magic_link_delivery"
        "#{@app} tried to send an email and the mail server did not take it (#{short_class}). " \
          "Magic-link sign-in emails go out the same way, so a person who asks for a link gets nothing. " \
          "The login page still looks fine."
      when "mail_transport_missing"
        "#{@app} is running with no transactional mail transport. Every email, the magic link included, " \
          "goes to the Rails default mail server on this machine, which is not there. " \
          "The login page looks fine, but no one can sign in by email."
      when "sign_in"
        "A request on #{@app}'s way in raised #{short_class}. The person trying to sign in " \
          "got an error page or was sent back to the login page."
      when "login_page_down"
        "The hub's hourly check could not load #{@app}'s sign-in page: #{@alert.message}."
      else
        "#{@app} raised #{short_class}: #{@alert.message.to_s.truncate(300)}"
      end
    end

    # "POST /magic_link (MagicLinksController#create)" or the job, or nil.
    def where
      ctx = @alert.context.to_h
      if ctx["path"].present?
        handler = [ ctx["controller"], ctx["action"] ].compact.join("#").presence
        [ [ ctx["method"], ctx["path"] ].compact.join(" "), handler && "(#{handler})" ].compact.join(" ")
      elsif ctx["job"].present?
        [ "background job #{ctx['job']}", ctx["mailer_action"].presence && "sending #{ctx['mailer_action']}" ].compact.join(", ")
      elsif ctx["phase"] == "boot"
        "while the app started up"
      elsif ctx["probe"].present?
        "the hub's hourly front-door check (#{ctx['probe']})"
      end
    end

    def times
      total = @alert.occurrences.to_i
      hour = @alert.hour_occurrences.to_i
      "#{pluralize(total, 'time')} since #{stamp(@alert.first_seen_at)}; #{pluralize(hour, 'time')} in the current hour"
    end

    def likely_fix
      case @alert.category
      when "magic_link_delivery", "mail_transport_missing"
        mail_fix
      when "sign_in"
        "Read the message and the first app frame below. Common causes: a changed SECRET_KEY_BASE or " \
          "session secret (every cookie stops working), a Google OAuth client or callback URL that no longer " \
          "matches, or a login form served from a cache with a stale CSRF token."
      when "login_page_down"
        "Open #{login_url || "the app's /login"} yourself. Then check the dyno (`heroku ps -a #{heroku_app}`) " \
          "and its logs. A showcase app on Eco dynos goes dark when the month's Eco hours run out."
      else
        "Read the backtrace below; the first frame in app/ is where it raised. " \
          "The app's own error log row has the full record."
      end
    end

    def mail_fix
      refused = @alert.error_class.to_s.include?("ECONNREFUSED") || @alert.message.to_s.match?(/localhost|port 25|127\.0\.0\.1/)
      transport = @alert.mail_transport.to_h
      if @alert.category == "mail_transport_missing" || refused || transport["configured"] == false
        "Set RESEND_API_KEY on #{heroku_app}: pipe the key from 1Password into " \
          "`bin/heroku-secret-set #{heroku_app} RESEND_API_KEY` (never on the command line), then restart it. " \
          "With no key, Studio::MailTransport leaves Rails on SMTP at localhost:25, which refuses every message."
      else
        "The transport is set (#{transport['transport'].presence || 'unknown'}), so the provider refused the mail. " \
          "Check the Resend dashboard for the sending domain and the API key's status, then send a test magic link."
      end
    end

    def short_class = @alert.error_class.to_s.split("::").last(2).join("::")
    def login_url = @alert.app_entry&.production_url&.then { |url| "#{url.chomp('/')}/login" }
    def heroku_app = @alert.app_entry&.heroku_app || @alert.app_slug

    def stamp(time) = time ? time.in_time_zone(ZONE).strftime("%b %-d, %-l:%M %p %Z") : "unknown"

    private

    def pluralize(count, noun) = "#{count} #{count == 1 ? noun : "#{noun}s"}"
  end
end
