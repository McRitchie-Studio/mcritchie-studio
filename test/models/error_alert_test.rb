require "test_helper"

# [unit] ErrorAlert.record!: one row per app per alert_fingerprint, counts that
# add the engine's held-back count, an hourly count that rolls, and the hourly
# post gate (notify? true at most once an hour per row).
class ErrorAlertTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 11, 28, 18)

  def payload(**over)
    { "kind" => "front_door", "category" => "magic_link_delivery", "alert_fingerprint" => "fp-1",
      "error_class" => "Errno::ECONNREFUSED", "message" => "connect(2) for localhost port 25", "count" => 1,
      "occurred_at" => NOW.iso8601, "context" => { "job" => "Studio::EmailDeliveryJob" },
      "backtrace" => [ "net/smtp.rb:663" ], "engine_version" => "0.145.0" }.merge(over.transform_keys(&:to_s))
  end

  test "the first alert posts; repeats inside the hour count but do not" do
    first = ErrorAlert.record!(app_slug: "commercial-welding", payload: payload, now: NOW)
    second = ErrorAlert.record!(app_slug: "commercial-welding", payload: payload(count: 4), now: NOW + 10.minutes)

    assert first.notify?
    refute second.notify?
    alert = ErrorAlert.sole
    assert_equal 5, alert.occurrences, "the engine's held-back count is added"
    assert_equal 5, alert.hour_occurrences
    assert_equal NOW, alert.last_posted_at
  end

  test "after an hour the next repeat posts again and the hour count restarts" do
    ErrorAlert.record!(app_slug: "cw", payload: payload, now: NOW)
    later = ErrorAlert.record!(app_slug: "cw", payload: payload(count: 2), now: NOW + 61.minutes)

    assert later.notify?
    assert_equal 3, later.alert.occurrences
    assert_equal 2, later.alert.hour_occurrences
  end

  test "each app and fingerprint is its own row" do
    ErrorAlert.record!(app_slug: "cw", payload: payload, now: NOW)
    ErrorAlert.record!(app_slug: "cyvasse", payload: payload, now: NOW)
    ErrorAlert.record!(app_slug: "cw", payload: payload(alert_fingerprint: "fp-2"), now: NOW)

    assert_equal 3, ErrorAlert.count
  end

  test "an unknown category or kind is coerced, and the details are bounded" do
    receipt = ErrorAlert.record!(app_slug: "cw", payload: payload(category: "made_up", kind: "loud", message: "x" * 5000,
                                                                  backtrace: Array.new(50) { "frame" }), now: NOW)

    assert_equal [ "error", "error" ], [ receipt.alert.category, receipt.alert.kind ]
    assert_equal ErrorAlert::MAX_MESSAGE, receipt.alert.message.size
    assert_equal ErrorAlert::MAX_FRAMES, receipt.alert.backtrace.size
  end

  test "the explanation speaks the category in words" do
    alert = ErrorAlert.record!(app_slug: "commercial-welding", payload: payload, now: NOW).alert
    words = alert.explanation

    assert_equal "Sign-in emails are failing on Commercial Welding", words.headline
    assert_match(/magic-link sign-in emails go out the same way/i, words.what_failed)
    assert_match(/RESEND_API_KEY/, words.likely_fix)
    assert_match(/background job Studio::EmailDeliveryJob/, words.where)
  end
end
