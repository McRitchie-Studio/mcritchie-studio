require "test_helper"

# [unit] InsightClustersJob: the weekly cause-cluster report goes to its report
# destination once per ISO week, and a week with nothing to cluster posts nothing.
class InsightClustersJobTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 12, 28, 12)

  def grade(slug)
    task_rows!(slug)
    TaskGrade.create!(task_slug: slug, grader: "mason", verdict: TaskGrade::LEARNING, tripped: %w[gate_failures],
                      facts: { "gate_failures" => { "dor" => 3 } }, learning: "#{slug}: gate dor failed repeatedly",
                      graded_at: NOW - 1.day)
  end

  test "[unit] it delivers the week's report under the ISO week's key" do
    3.times { |i| grade("job-dor-#{i}") }
    calls = []

    InsightClustersJob.new.perform(now: NOW, deliver: ->(key, **opts) { calls << [ key, opts ] })

    key, opts = calls.sole
    assert_equal "weekly_learning_clusters", key
    assert_equal "weekly_learning_clusters:2026-W53", opts[:idempotency_key]
    assert_includes opts[:content], "- 3 x gate dor failed 3 times or more"
    assert_operator opts[:content].length, :<=, ReportDestinations::CONTENT_LIMIT
  end

  test "[unit] a week with nothing to cluster delivers nothing" do
    calls = []
    InsightClustersJob.new.perform(now: NOW, deliver: ->(key, **opts) { calls << [ key, opts ] })

    assert_empty calls
  end

  test "[unit] a failed delivery is an ErrorLog receipt, never a raise" do
    grade("job-dor-raise")

    assert_difference -> { ErrorLog.count }, 1 do
      InsightClustersJob.new.perform(now: NOW, deliver: ->(*, **) { raise "discord is down" })
    end
  end

  test "[unit] the report key is registered and the job is scheduled weekly in production" do
    registry = YAML.safe_load_file(Rails.root.join("config/report_destinations.yml"))
    schedule = YAML.safe_load_file(Rails.root.join("config/recurring.yml"))

    assert registry["reports"].key?(InsightClustersJob::REPORT_KEY)
    assert_equal "InsightClustersJob", schedule.dig("production", "insight_clusters", "class")
  end
end
