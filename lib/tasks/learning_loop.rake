# frozen_string_literal: true

namespace :learning_loop do
  desc "Grade the last N shipped tasks (default 30). DRY RUN unless LIVE=1; LINES=0 skips the GitHub PR read."
  task backfill: :environment do
    limit = ENV.fetch("LIMIT", 30).to_i
    live = ENV["LIVE"] == "1"
    pr_reader = ENV["LINES"] == "0" ? Struct.new(:x) { def lines_for(_url) = nil }.new : nil
    Insights::TaskGrader::Backfill.run(limit: limit, live: live, pr_reader: pr_reader)
  end

  desc "The measurement-only learnings by cause (Insights::LearningClusters). DAYS=7 by default; ALL=1 reads every graded task. Read-only."
  task clusters: :environment do
    report = ENV["ALL"] == "1" ? Insights::LearningClusters.new : Insights::LearningClusters.last_days(ENV.fetch("DAYS", Insights::LearningClusters::DEFAULT_DAYS))
    puts report.report
  end
end
