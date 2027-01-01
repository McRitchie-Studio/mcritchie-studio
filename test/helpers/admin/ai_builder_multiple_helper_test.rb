require "test_helper"

class Admin::AiBuilderMultipleHelperTest < ActionView::TestCase
  include Admin::AiBuilderMultipleHelper

  WeekRange = Struct.new(:week_end_date)

  test "week header omits the year when the week ends in the current year" do
    travel_to Time.utc(2026, 12, 31, 23, 59) do
      html = ai_commit_week_header(WeekRange.new(Date.new(2026, 6, 12)))

      assert_includes html, "Jun 12"
      assert_not_includes html, "2026"
    end
  end

  test "week header shows the year once the clock crosses into a new year" do
    travel_to Time.utc(2027, 1, 1, 0, 1) do
      html = ai_commit_week_header(WeekRange.new(Date.new(2026, 6, 12)))

      assert_includes html, "Jun 12"
      assert_includes html, "2026"
    end
  end

  test "week header shows the year for a week in a later year" do
    travel_to Time.utc(2026, 6, 15) do
      html = ai_commit_week_header(WeekRange.new(Date.new(2027, 1, 1)))

      assert_includes html, "Jan 1"
      assert_includes html, "2027"
    end
  end

  test "week that straddles the boundary keys off its end date against the UTC year" do
    straddling = WeekRange.new(Date.new(2027, 1, 1)) # Sat 2026-12-26 to Fri 2027-01-01

    travel_to(Time.utc(2026, 12, 31, 23, 59, 59)) { assert_includes ai_commit_week_header(straddling), "2027" }
    travel_to(Time.utc(2027, 1, 1, 0, 0, 0)) { assert_not_includes ai_commit_week_header(straddling), "2027" }
  end
end
