require "test_helper"

# [integration] The error-alert path end to end, through the real router: a
# satellite's signed POST /api/v1/error_alerts is recorded, its hourly Discord
# post runs (ErrorAlertNotifyJob, Discord stubbed at ReleaseNotes::DiscordClient),
# a repeat inside the hour counts without posting, a bad signature is refused,
# and the linked /admin/error_alerts/:id page explains it in words, for admins only.
class ErrorAlertsFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  TOKEN = "cw-health-token-0123456789"
  WEBHOOK = "https://discord.example/webhooks/alerts"

  def alert_body(**over)
    { schema: 1, app: "commercial-welding", app_name: "Commercial Welding", engine_version: "0.145.0",
      environment: "production", kind: "front_door", category: "magic_link_delivery", alert_fingerprint: "3f2a9c",
      count: 1, occurred_at: Time.current.utc.iso8601, error_class: "Errno::ECONNREFUSED",
      message: "Connection refused - connect(2) for \"localhost\" port 25", backtrace: [ "net/smtp.rb:663:in `connect'" ],
      context: { job: "Studio::EmailDeliveryJob", mailer_action: "UserMailer#magic_link" }, error_log_slug: "error-log-812",
      mail_transport: { configured: false, transport: "default", delivery_method: "smtp" } }.merge(over).to_json
  end

  def post_alert(body, app: "commercial-welding", token: TOKEN, timestamp: Time.current.to_i.to_s)
    signature = ErrorAlerts::Signature.sign(body, timestamp: timestamp, token: token)
    post api_v1_error_alerts_path, params: body,
         headers: { "Content-Type" => "application/json", "X-Studio-App" => app, "X-Studio-Timestamp" => timestamp,
                    "X-Studio-Signature" => signature }
  end

  test "a signed alert is recorded, posted once an hour, and explained on its page" do
    calls = []
    ReleaseNotes::DiscordClient.stub(:deliver, ->(**kwargs) { calls << kwargs }) do
      with_env("HEALTH_TOKEN_COMMERCIAL_WELDING", TOKEN) do
        with_env("DISCORD_ALERTS_WEBHOOK_URL", WEBHOOK) do
          perform_enqueued_jobs do
            post_alert(alert_body)
            assert_response :accepted
            assert_equal true, response.parsed_body["notified"]

            post_alert(alert_body(count: 3))
            assert_response :accepted
            assert_equal false, response.parsed_body["notified"], "a repeat inside the hour does not post again"
          end
        end
      end
    end

    alert = ErrorAlert.sole
    assert_equal [ "commercial-welding", 4, 1 ], [ alert.app_slug, alert.occurrences, alert.posts_count ]
    post = calls.sole
    assert_equal WEBHOOK, post[:webhook_url]
    assert_match(/Front door alert: Sign-in emails are failing on Commercial Welding/, post[:content])
    assert_match %r{/admin/error_alerts/#{alert.id}\z}, post[:embeds].first[:url]

    get admin_error_alert_path(alert)
    assert_response :redirect, "the page shows backtraces: admins only"

    log_in_as(users(:alex))
    get admin_error_alert_path(alert)
    assert_response :ok
    assert_select "[data-test=error-alert-what]", /Magic-link sign-in emails go out the same way/
    assert_select "[data-test=error-alert-where]", /background job Studio::EmailDeliveryJob, sending UserMailer#magic_link/
    assert_select "[data-test=error-alert-times]", /4 times since/
    assert_select "[data-test=error-alert-fix]", /RESEND_API_KEY/
    assert_select "[data-test=error-alert-backtrace]", /net\/smtp\.rb:663/

    get admin_error_alerts_path
    assert_response :ok
    assert_select "[data-test=error-alerts-front-door] [data-test=error-alert-row]", 1
  end

  test "a bad signature, a stale timestamp, a wrong token or an unknown app is one 401 and no row" do
    with_env("HEALTH_TOKEN_COMMERCIAL_WELDING", TOKEN) do
      post_alert(alert_body, token: "not-the-token")
      assert_response :unauthorized
      post_alert(alert_body, timestamp: 1.hour.ago.to_i.to_s)
      assert_response :unauthorized
      post_alert(alert_body, app: "not-an-app")
      assert_response :unauthorized
    end
    with_env("HEALTH_TOKEN_COMMERCIAL_WELDING", nil) do
      post_alert(alert_body)
      assert_response :unauthorized, "an app with no hub token cannot alert"
    end

    assert_equal 0, ErrorAlert.count
  end

  test "a signed body that is not a JSON object is a 422" do
    with_env("HEALTH_TOKEN_COMMERCIAL_WELDING", TOKEN) { post_alert("[1,2]") }

    assert_response :unprocessable_entity
    assert_equal 0, ErrorAlert.count
  end

  test "an unconfigured Discord records why on the row and never raises" do
    with_env("HEALTH_TOKEN_COMMERCIAL_WELDING", TOKEN) do
      with_env("DISCORD_ALERTS_WEBHOOK_URL", nil) do
        with_env("DISCORD_INTERNAL_WEBHOOK_URL", nil) do
          perform_enqueued_jobs { post_alert(alert_body) }
        end
      end
    end

    assert_response :accepted
    assert_match(/no Discord webhook/, ErrorAlert.sole.last_post_error)
    assert_equal 0, ErrorAlert.sole.posts_count
  end
end
