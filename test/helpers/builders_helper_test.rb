require "test_helper"

class BuildersHelperTest < ActionView::TestCase
  include BuildersHelper

  WeekRange = Struct.new(:week_end_date)

  test "week header omits the year inside the current year and shows it after the rollover" do
    range = WeekRange.new(Date.new(2026, 6, 12))

    travel_to(Time.utc(2026, 12, 31, 23, 59)) { assert_not_includes builder_week_header(range), "2026" }
    travel_to(Time.utc(2027, 1, 1, 0, 1)) { assert_includes builder_week_header(range), "2026" }
  end
end
