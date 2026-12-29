# frozen_string_literal: true

module Triage
  # The triage inbox's CLOSING PATH, run over every open finding
  # (`bin/rails triage:close_out`). The inbox took findings in and let none out:
  # 136 open on 2026-12-28, the oldest from August. A finding costs nothing to
  # file, so most are never promoted, and an inbox nobody can finish is one nobody
  # reads. This pass gives each open finding one of three ends, oldest first:
  #
  #   kept     a protected signal (PROTECTED_SLUGS: a finding a job rewrites and
  #            dismisses itself), or a finding still inside the window.
  #   folded   the same title and repo as a NEWER open finding. The newest of the
  #            group carries it; the note names that finding.
  #   expired  open longer than `expire_days` with no promote. The note says how
  #            long. The row and its body stay readable by slug, so an expired
  #            dream proposal can still be imported (`bin/dream import`).
  #
  # `resolved` is a judgment, so no rule here makes it: close one finding by hand
  # with `bin/rails "triage:close[<slug>,resolved,<reason>]"`.
  #
  # A dry run by default: `call` returns the plan and writes nothing; `apply:
  # true` writes every close in one transaction. Idempotent: a second run finds
  # only what is still open.
  class CloseOut
    DEFAULT_EXPIRE_DAYS = 30
    PROTECTED_SLUGS = [ StateCheckConstraints::SIGNAL_SLUG ].freeze
    DREAM_PROPOSAL = Insights::DreamProposer::SLUG_PREFIX

    Decision = Struct.new(:finding, :action, :note, keyword_init: true)
    Result = Struct.new(:decisions, :applied, keyword_init: true) do
      def counts = decisions.group_by(&:action).transform_values(&:size)

      def lines
        head = "triage close-out (#{applied ? 'APPLIED' : 'dry run, nothing written'}): " \
               "#{decisions.size} open finding(s): " +
               %w[folded expired kept].map { |action| "#{counts.fetch(action, 0)} #{action}" }.join(", ")
        [ head ] + decisions.reject { |d| d.action == "kept" }.map { |d| "  #{d.action.ljust(7)} #{d.finding.slug}: #{d.note}" }
      end
    end

    def initialize(expire_days: DEFAULT_EXPIRE_DAYS, now: Time.current)
      @expire_days = [ expire_days.to_i, 1 ].max
      @now = now
    end

    def call(apply: false)
      decisions = plan
      if apply
        TriageFinding.transaction do
          decisions.each do |d|
            d.finding.close!(resolution: d.action, note: d.note, now: @now) unless d.action == "kept"
          end
        end
      end
      Result.new(decisions: decisions, applied: apply)
    end

    private

    def plan
      open = TriageFinding.where(status: "open").order(:created_at, :id).to_a
      newest = open.group_by { |finding| group_key(finding) }.transform_values(&:last)
      open.map { |finding| decide(finding, newest[group_key(finding)]) }
    end

    def decide(finding, carrier)
      return Decision.new(finding: finding, action: "kept", note: "protected signal") if PROTECTED_SLUGS.include?(finding.slug)

      if carrier && carrier.id != finding.id
        return Decision.new(finding: finding, action: "folded",
                            note: "same title and repo as #{carrier.slug}, which carries it (triage:close_out #{today})")
      end

      days = ((@now - finding.created_at) / 1.day).floor
      return Decision.new(finding: finding, action: "kept", note: "open #{days} day(s)") if days < @expire_days

      Decision.new(finding: finding, action: "expired", note: expiry_note(finding, days))
    end

    def expiry_note(finding, days)
      what = finding.slug.start_with?(DREAM_PROPOSAL) ? "dream proposal never imported" : "never promoted"
      "open #{days} days, #{what}; past the #{@expire_days}-day window (triage:close_out #{today})"
    end

    # A title compared without case, digits or punctuation, per repo: "CI red 3x
    # on foo" and "ci red 4x on foo" are one cause. A blank key never groups.
    def group_key(finding)
      title = finding.title.to_s.downcase.gsub(/[^a-z]+/, " ").strip
      title.empty? ? "finding:#{finding.id}" : "#{finding.repo}|#{title}"
    end

    def today = @now.to_date.iso8601
  end
end
