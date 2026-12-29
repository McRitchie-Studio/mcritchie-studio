# The weekly cause-cluster report (Insights::LearningClusters; task
# one-context-builder), registered in config/recurring.yml for production. It
# posts the last seven days' report to the `weekly_learning_clusters` report
# destination, which Alex McRitchie points at a channel on
# /admin/report_destinations; until he does, the delivery answers
# :not_configured and nothing is posted. Mason reads the same text with
# bin/insight-clusters (docs/agents/agents/mason/sops/grade-events.md).
#
# Best-effort, like BooksReminderJob: a failure is an ErrorLog receipt, never a
# retry storm, and the idempotency key (the ISO week) keeps a rerun from posting
# twice. A QA app holds no graded tasks, so it stands down.
class InsightClustersJob < ApplicationJob
  REPORT_KEY = "weekly_learning_clusters"

  def perform(now: Time.current, deliver: ReportDestinations.method(:deliver))
    return if Studio.qa_environment?

    report = Insights::LearningClusters.last_days(Insights::LearningClusters::DEFAULT_DAYS, now: now)
    return if report.clusters.empty?

    deliver.call(REPORT_KEY, content: report.report.truncate(ReportDestinations::CONTENT_LIMIT - 100),
                             idempotency_key: "#{REPORT_KEY}:#{now.to_date.strftime('%G-W%V')}")
  rescue StandardError => e
    ErrorLog.capture!(e)
  end
end
