require "test_helper"
require_relative "../support/work_queue_fixtures"

# [unit] WorkSchedules: one item per slot, Denver time, and the two catch-up rules.
class WorkSchedulesTest < ActiveSupport::TestCase
  include WorkQueueFixtures

  DAILY = { "kind" => "runner-check", "app" => "mcritchie-studio", "cron" => "0 6 * * *", "starts_on" => "2027-01-05",
            "catch_up" => "once" }.freeze
  POLL = DAILY.merge("cron" => "*/15 * * * *", "catch_up" => "skip", "late_by" => 10).freeze

  def denver(text) = ActiveSupport::TimeZone["America/Denver"].parse(text)

  def tick(at, schedule = DAILY)
    WorkSchedules.new(config: WorkQueueFixtures.config(schedules: { "s" => schedule })).tick!(now: denver(at))
  end

  test "a slot is made on its second, once, however often and from wherever the minute runs" do
    assert_empty tick("2027-01-06 05:59:59").select { |i| i.run_after == denver("2027-01-06 06:00") }
    made = tick("2027-01-06 06:00:00")
    assert_equal [ denver("2027-01-06 06:00") ], made.map(&:run_after)
    assert_equal "slot/s/2027-01-06T13:00:00Z", made.first.unique_key
    assert_empty tick("2027-01-06 06:00:00") + tick("2027-01-06 23:00")
  end

  test "nothing is made before starts_on" do
    assert_empty tick("2027-01-04 12:00") + tick("2027-01-05 05:00")
    assert_equal 1, tick("2027-01-05 06:01").size
  end

  test "the cron follows Denver's clock through both changes" do
    assert_equal Time.utc(2027, 3, 13, 13), tick("2027-03-13 07:00").first.run_after
    assert_equal Time.utc(2027, 3, 14, 12), tick("2027-03-14 07:00").first.run_after
    assert_equal Time.utc(2027, 11, 7, 13), tick("2027-11-07 07:00").first.run_after
  end

  test "once: days with the hub down make the newest slot only, and a newer slot replaces one nobody took" do
    old = tick("2027-01-06 06:00").first
    newest = tick("2027-01-09 15:00")

    assert_equal [ denver("2027-01-09 06:00") ], newest.map(&:run_after)
    assert_equal "skipped", old.reload.status
    assert_equal "newer_slot", old.events.last.detail["code"]
  end

  test "once: a slot a Mac is running is left alone" do
    running = tick("2027-01-06 06:00").first
    claim!(now: denver("2027-01-06 06:01"))
    tick("2027-01-07 06:00")
    assert_equal "claimed", running.reload.status
  end

  test "once: a slot over a week late is not made" do
    assert_empty tick("2027-03-20 12:00", DAILY.merge("cron" => "0 6 1 * *"))
  end

  test "skip: a late slot is not made, and one no Mac took expires" do
    item = tick("2027-01-06 06:00", POLL).first
    WorkItem.sweep!(now: denver("2027-01-06 06:09"))
    assert_equal "queued", item.reload.status

    late = denver("2027-01-06 06:10")
    assert_nil claim!(now: late).item
    WorkItem.sweep!(now: late)
    assert_equal "skipped", item.reload.status
    assert_empty tick("2027-01-06 06:12", POLL)
    assert_equal 1, tick("2027-01-06 06:15", POLL).size
  end

  test "a cron that does not parse is logged and stops no other schedule" do
    config = WorkQueueFixtures.config(schedules: { "bad" => DAILY.merge("cron" => "99 99 * * *"), "good" => DAILY })
    assert_difference("ErrorLog.count", 1) do
      assert_equal %w[good], WorkSchedules.new(config: config).tick!(now: denver("2027-01-06 07:00")).map(&:schedule)
    end
  end

  test "every shipped schedule's cron parses" do
    assert WorkQueueConfig.load.schedules.values.all? { |schedule| WorkSchedules.cron(schedule) }
  end
end
