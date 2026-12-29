# frozen_string_literal: true

# Which grader learnings tell an agent something to DO, and which only report a
# number. One list, read by both halves of the learning loop:
#
#   the board   ActionGrade.insight_feed(actionable: true) leaves out a banked
#               learning whose every tripped threshold is in METRIC_KEYS, and
#               Insights::LearningClusters rolls those same rows up by cause.
#   the hook    bin/session-insights drops a feed line whose headline is one of
#               the grader's metric templates (metric_only?), so a board that
#               predates the filter still prints no timing line.
#
# A metric learning ("slow build — 3.2h building vs p90 2.4h", "cost above p90",
# "gate dor failed repeatedly") names a threshold and its evidence. It names no
# cause and no action, so one row is not a lesson; the weekly cluster report is
# where a lesson can come from many of them
# (docs/agents/agents/mason/sops/grade-events.md, "Weekly cause clusters").
# Escalations and bounces stay in the feed: their evidence is the ruling or the
# reviewer's own summary.
module LearningSignal
  # Insights::TaskGrader's threshold keys whose learning is a measurement only.
  METRIC_KEYS = %w[cost build_cycle review_cycle gate_failures].freeze

  # The headlines Insights::TaskGrader#trip writes for those keys.
  METRIC_HEADLINES = [
    /\Aslow build\b/i,
    /\Aslow review\b/i,
    /\Acost above p\d+\b/i,
    /\Agate .+ failed repeatedly\z/i
  ].freeze

  module_function

  # Is this headline (a banked insight's slug) one of the metric templates?
  def metric_only?(headline)
    text = headline.to_s.strip
    METRIC_HEADLINES.any? { |pattern| text.match?(pattern) }
  end
end
