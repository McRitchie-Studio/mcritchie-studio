require "test_helper"
require_relative "../support/work_queue_fixtures"

# [unit] config/work_queue.yml, the reviewed allow-list (WorkQueueConfig).
class WorkQueueConfigTest < ActiveSupport::TestCase
  KIND = WorkQueueFixtures::KINDS["lead-notes"]
  SLOT = { "kind" => "k", "app" => "commercial-welding", "cron" => "0 6 * * *", "starts_on" => "2027-01-01", "catch_up" => "once" }.freeze

  def build(kind: {}, schedule: nil)
    WorkQueueConfig.new("kinds" => { "k" => KIND.merge(kind) }, "schedules" => schedule ? { "s" => SLOT.merge(schedule) } : {})
  end

  test "the shipped file has the harmless runner-check, no live schedule, and a handler for every kind" do
    config = WorkQueueConfig.load
    check = config.kind("runner-check")

    assert_equal [ "none", [], [] ], [ check.side_effects, check.tools, check.enqueue_by ]
    assert_empty config.schedules
    config.kinds.each_value { |kind| assert Rails.root.join("bin/lib/work_handlers/#{kind.handler}.rb").file?, kind.handler }
  end

  test "it refuses a kind or a schedule that leaves something unsaid" do
    { { "handler" => "../evil" } => /handler/, { "side_effects" => " " } => /side_effects/, { "time_limit" => 7201 } => /time_limit/,
      { "apps" => [] } => /apps/, { "enqueue_by" => %w[tax-studio] } => /enqueue_by/, { "daily_cap" => nil } => /daily_cap/, { "max_running" => 0 } => /max_running/,
      { "pointer" => [ "A Lead" ] } => /pointer/, { "tools" => [ "rm -rf" ] } => /tools/ }.each do |bad, message|
      assert_match message, assert_raises(WorkQueueConfig::Invalid, bad.to_s) { build(kind: bad) }.message
    end
    { { "kind" => "other" } => /kind/, { "app" => "tax-studio" } => /app/, { "cron" => "daily" } => /cron/, { "starts_on" => nil } => /starts_on/,
      { "catch_up" => "always" } => /catch_up/, { "catch_up" => "skip" } => /late_by/, { "late_by" => 5 } => /late_by/ }.each do |bad, message|
      assert_match message, assert_raises(WorkQueueConfig::Invalid, bad.to_s) { build(schedule: bad) }.message
    end
    assert_equal 600, build(schedule: { "catch_up" => "skip", "late_by" => 10 }).schedules["s"].late_by
  end
end
