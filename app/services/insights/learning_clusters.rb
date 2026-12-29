# frozen_string_literal: true

module Insights
  # The grader's measurement-only learnings, rolled up BY CAUSE for one window.
  #
  # Insights::TaskGrader writes one learning per shipped task that trips a
  # threshold. Most of them report a number and nothing else: "slow build — 3.2h
  # building vs p90 2.4h", "cost above p90", "gate dor failed 3x". One such row
  # tells an agent nothing to do, so the session-start feed leaves them out
  # (LearningSignal). Many of them together do say something: 74 tasks that failed
  # the same gate three times are one finding with one fix. This class is that
  # read: every metric-only TaskGrade in the window, grouped by the cause the
  # grade's own facts name. (Named apart from the CI cause cards, Ci::CauseCard:
  # those are red-CI causes; these are learnings.)
  #
  # THE CAUSE of a row, from facts already on the grade (no LLM, no new query):
  #
  #   gate_failures  one cluster per gate that failed at least the threshold times
  #   cost, build_cycle, review_cycle
  #                  the first of these the facts show, else "no recorded cause":
  #                    bounced      the task was sent back at least once
  #                    gate_retries a gate failed at least once on the way
  #                    grew         it shipped larger than its forecast size
  #
  # A cluster of CLUSTER_MIN rows or more is one finding: a card, or a dream
  # proposal. A smaller one is an outlier and is listed under one line.
  #
  #   Insights::LearningClusters.last_days(7).report   # the weekly text
  #   Insights::LearningClusters.new.to_h              # every graded task, as data
  #
  # Mason reads it weekly (docs/agents/agents/mason/sops/grade-events.md);
  # InsightClustersJob posts the same text to the `weekly_learning_clusters` report
  # destination; GET /api/v1/insights/clusters and bin/insight-clusters serve it.
  class LearningClusters
    DEFAULT_DAYS = 7
    MAX_DAYS = 366
    CLUSTER_MIN = 3
    EXAMPLES = 3
    HEADLINES = {
      "cost" => "cost above the trailing percentile",
      "build_cycle" => "slow build",
      "review_cycle" => "slow review to ship"
    }.freeze
    CAUSES = {
      "bounced" => "the task bounced back to its builder first",
      "gate_retries" => "a gate failed on the way",
      "grew" => "the task shipped larger than its forecast size",
      "none" => "no recorded cause"
    }.freeze

    Cluster = Struct.new(:key, :label, :count, :tasks, keyword_init: true) do
      def to_h = { "key" => key, "label" => label, "count" => count, "tasks" => tasks }
    end

    attr_reader :from, :to

    def self.last_days(days, now: Time.current)
      span = days.to_i.clamp(1, MAX_DAYS)
      new(from: now - span.days, to: now)
    end

    # `from` nil reads every graded task up to `to`.
    def initialize(from: nil, to: Time.current, gate_threshold: nil)
      @from = from
      @to = to
      @gate_threshold = (gate_threshold || TaskGrader.config.fetch("gate_failures", 3)).to_i
    end

    # Largest first; ties by key, so the order is the same on every read.
    def clusters
      @clusters ||= grouped.map do |key, slugs|
        Cluster.new(key: key, label: label_for(key), count: slugs.size, tasks: slugs.first(EXAMPLES))
      end.sort_by { |cluster| [ -cluster.count, cluster.key ] }
    end

    def findings = clusters.select { |cluster| cluster.count >= CLUSTER_MIN }
    def outliers = clusters.reject { |cluster| cluster.count >= CLUSTER_MIN }
    def rows = grades.size

    def to_h
      { "from" => from&.iso8601, "to" => to.iso8601, "rows" => rows, "cluster_min" => CLUSTER_MIN,
        "clusters" => clusters.map(&:to_h), "report" => report }
    end

    # The short text Mason reads. Plain lines; no row is quoted, only task slugs.
    def report
      lines = [ "Cause clusters, #{window_label}: #{rows} measurement-only learning(s)." ]
      return (lines << "Nothing to cluster.").join("\n") if clusters.empty?

      findings.each do |cluster|
        lines << "- #{cluster.count} x #{cluster.label} (for example #{cluster.tasks.join(', ')})"
      end
      if outliers.any?
        lines << "- #{outliers.sum(&:count)} outlier row(s) in #{outliers.size} cluster(s) under #{CLUSTER_MIN}: dropped."
      end
      lines << "A cluster of #{CLUSTER_MIN} or more is one finding: write one card or one dream proposal for its cause."
      lines.join("\n")
    end

    private

    def window_label
      from ? "#{from.to_date.iso8601} to #{to.to_date.iso8601}" : "every graded task to #{to.to_date.iso8601}"
    end

    def grades
      @grades ||= begin
        scope = TaskGrade.metric_only.where(graded_at: ..to)
        scope = scope.where(graded_at: from..) if from
        scope.order(graded_at: :desc, id: :desc).pluck(:task_slug, :tripped, :facts)
      end
    end

    # { cluster key => [task slug, …] }, newest task first.
    def grouped
      grades.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |(slug, tripped, facts), groups|
        keys_for(Array(tripped).first.to_s, facts.to_h).each { |key| groups[key] << slug }
      end
    end

    def keys_for(claimed, facts)
      return gate_keys(facts) if claimed == "gate_failures"

      [ "#{claimed}:#{cause_of(facts)}" ]
    end

    def gate_keys(facts)
      failing = facts["gate_failures"].to_h.select { |_gate, count| count.to_i >= @gate_threshold }.keys
      failing.empty? ? [ "gate:unknown" ] : failing.sort.map { |gate| "gate:#{gate}" }
    end

    def cause_of(facts)
      return "bounced" if facts["bounces"].to_i.positive?
      return "gate_retries" if facts["gate_failures"].to_h.values.sum(&:to_i).positive?
      return "grew" if facts["size_delta"].to_i.positive?

      "none"
    end

    def label_for(key)
      kind, detail = key.split(":", 2)
      return "gate #{detail} failed #{@gate_threshold} times or more" if kind == "gate"

      "#{HEADLINES.fetch(kind, kind)}: #{CAUSES.fetch(detail, detail)}"
    end
  end
end
