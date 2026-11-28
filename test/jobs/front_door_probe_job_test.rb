require "test_helper"
require_relative "../support/daily_app_report_fixtures"

# [integration] FrontDoorProbeJob over real sockets (127.0.0.1): an app whose
# /login answers 503 and whose health report says no mail transport raises two
# front-door alerts; a healthy app raises none; an app on an engine with no
# `front_door` key is unknown, not red; a 404 /login on an app that never
# declared one is skipped. Nothing reaches a real app or Discord.
class FrontDoorProbeJobTest < ActiveJob::TestCase
  include DailyAppReportFixtures

  def health(front_door: nil)
    body = health_body
    body["front_door"] = front_door if front_door
    JSON.generate(body)
  end

  test "[unit] the probe skips showcase apps, which run on the shared Eco pool" do
    statuses = ErrorAlerts::FrontDoorProbe.apps.map(&:status).uniq
    assert_empty statuses - %w[active delinquent]
    assert AppCatalog.apps.any? { |app| app.engine && app.status == "showcase" }, "catalog has an engine showcase app to skip"
  end

  test "[integration] the probe is scheduled hourly in production" do
    entry = YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "front_door_probe")

    assert_equal "FrontDoorProbeJob", entry["class"]
    assert_match(/\A\d+ \* \* \* \* America\/Denver\z/, entry["schedule"])
  end

  test "[integration] red checks become front-door alerts; green, unknown and undeclared ones do not" do
    broken = TinyServer.new("/login" => [ 503, "down" ],
                            "/_studio/health_report" => [ 200, health(front_door: { "login_path" => "/login",
                              "mail_transport" => { "configured" => false, "transport" => "default", "delivery_method" => "smtp" } }) ])
    healthy = TinyServer.new("/login" => [ 200, "ok" ],
                             "/_studio/health_report" => [ 200, health(front_door: { "login_path" => "/login",
                               "mail_transport" => { "configured" => true, "transport" => "resend", "delivery_method" => "resend" } }) ])
    old_engine = TinyServer.new("/login" => [ 200, "ok" ], "/_studio/health_report" => [ 200, health ])
    no_login = TinyServer.new("/login" => [ 404, "nope" ])
    apps = [ app_entry("commercial-welding", name: "Commercial Welding", url: broken.url),
             app_entry("turf-monster", name: "Turf Monster", url: healthy.url),
             app_entry("cyvasse", name: "Cyvasse", url: old_engine.url),
             app_entry("rantly", name: "Rantly", url: no_login.url) ]

    with_env("HEALTH_TOKEN_COMMERCIAL_WELDING", "cw") do
      with_env("HEALTH_TOKEN_TURF_MONSTER", "tm") do
        with_env("HEALTH_TOKEN_CYVASSE", "cy") do
          ErrorAlerts::FrontDoorProbe.stub(:apps, apps) do
            assert_enqueued_jobs(2, only: ErrorAlertNotifyJob) { FrontDoorProbeJob.perform_now }
            assert_no_enqueued_jobs(only: ErrorAlertNotifyJob) { FrontDoorProbeJob.perform_now } # still red next run: no second post inside the hour
          end
        end
      end
    end

    alerts = ErrorAlert.order(:category).to_a
    assert_equal [ [ "commercial-welding", "login_page_down" ], [ "commercial-welding", "mail_transport_missing" ] ],
                 alerts.map { |a| [ a.app_slug, a.category ] }
    assert alerts.all?(&:front_door?)
    assert_equal [ 2, 2 ], alerts.map(&:occurrences)
    assert_match(/HTTP 503/, alerts.first.message)
    assert_equal "Bearer cw", broken.requests.find { |r| r[:path] == "/_studio/health_report" }[:headers]["authorization"]
  ensure
    [ broken, healthy, old_engine, no_login ].each { |server| server&.close }
  end

  test "[integration] a sign-in page that cannot be reached at all is red" do
    dead = TinyServer.new({})
    url = dead.url
    dead.close

    ErrorAlerts::FrontDoorProbe.stub(:apps, [ app_entry("moms-app", url: url) ]) { FrontDoorProbeJob.perform_now }

    assert_equal "login_page_down", ErrorAlert.sole.category
    assert_match(/unreachable/, ErrorAlert.sole.message)
  end
end
