require "test_helper"

# [unit] Insights::LearningClusters: the grader's measurement-only learnings rolled
# up by cause for one window (task one-context-builder).
class Insights::LearningClustersTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 12, 28, 12)

  def grade(slug, tripped:, facts: {}, at: NOW - 1.day, verdict: TaskGrade::LEARNING)
    task_rows!(slug)
    learning = verdict == TaskGrade::LEARNING ? "#{slug}: a learning line" : nil
    TaskGrade.create!(task_slug: slug, grader: "mason", verdict: verdict, tripped: tripped, facts: facts,
                      learning: learning, graded_at: at)
  end

  def week = Insights::LearningClusters.last_days(7, now: NOW)

  test "[unit] many rows about one gate are one cluster, counted, with example tasks" do
    5.times { |i| grade("dor-#{i}", tripped: %w[gate_failures], facts: { "gate_failures" => { "dor" => 3 + i } }) }
    grade("ci-1", tripped: %w[gate_failures cost], facts: { "gate_failures" => { "g2_ci" => 4, "dor" => 1 } })

    clusters = week.clusters

    dor = clusters.find { |c| c.key == "gate:dor" }
    assert_equal 5, dor.count
    assert_equal "gate dor failed 3 times or more", dor.label
    assert_equal Insights::LearningClusters::EXAMPLES, dor.tasks.size
    assert_equal 1, clusters.find { |c| c.key == "gate:g2_ci" }.count, "a gate under the threshold names no cluster"
    assert_equal "gate:dor", clusters.first.key, "largest first"
  end

  test "[unit] a slow or costly row is clustered by the cause its own facts name" do
    grade("slow-bounced", tripped: %w[build_cycle], facts: { "bounces" => 1, "gate_failures" => { "dor" => 1 } })
    grade("slow-gates", tripped: %w[build_cycle], facts: { "bounces" => 0, "gate_failures" => { "dor" => 2 } })
    grade("slow-grew", tripped: %w[build_cycle], facts: { "size_delta" => 2 })
    grade("slow-bare", tripped: %w[build_cycle], facts: {})
    grade("cost-bare", tripped: %w[cost review_cycle], facts: { "size_delta" => -1 })

    keys = week.clusters.map(&:key)

    assert_equal %w[build_cycle:bounced build_cycle:gate_retries build_cycle:grew build_cycle:none cost:none], keys.sort
    assert_equal "slow build: the task bounced back to its builder first",
                 week.clusters.find { |c| c.key == "build_cycle:bounced" }.label
  end

  test "[unit] only measurement-only learnings are read: no bounce, no escalation, no quiet grade" do
    grade("bounced-task", tripped: %w[bounces cost])
    grade("escalated-task", tripped: %w[escalation])
    grade("quiet-task", tripped: [], verdict: TaskGrade::NOTHING_TO_LEARN)

    assert_empty week.clusters
    assert_equal 0, week.rows
    assert_includes week.report, "Nothing to cluster."
  end

  test "[unit] the window bounds the read; no window reads every graded task" do
    grade("this-week", tripped: %w[cost], at: NOW - 2.days)
    grade("last-month", tripped: %w[cost], at: NOW - 30.days)
    grade("after-the-window", tripped: %w[cost], at: NOW + 1.day)

    assert_equal [ "this-week" ], week.clusters.flat_map(&:tasks)
    assert_equal 2, Insights::LearningClusters.new(to: NOW).rows
  end

  test "[unit] the report names each finding once and folds the outliers into one line" do
    4.times { |i| grade("dor-#{i}", tripped: %w[gate_failures], facts: { "gate_failures" => { "dor" => 3 } }) }
    grade("lone-slow", tripped: %w[review_cycle])

    report = week.report

    assert_includes report, "Cause clusters, 2026-12-21 to 2026-12-28: 5 measurement-only learning(s)."
    assert_match(/^- 4 x gate dor failed 3 times or more \(for example dor-\d, dor-\d, dor-\d\)$/, report)
    assert_includes report, "- 1 outlier row(s) in 1 cluster(s) under 3: dropped."
    refute_includes report, "lone-slow", "an outlier is counted, never listed"
    assert_equal 1, week.findings.size
    assert_equal report, week.to_h["report"]
  end

  test "[unit] the days are clamped to a year" do
    assert_equal NOW - 366.days, Insights::LearningClusters.last_days(100_000, now: NOW).from
    assert_equal NOW - 1.day, Insights::LearningClusters.last_days("junk", now: NOW).from
  end
end
