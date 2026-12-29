require "test_helper"
require "rake"

# Triage::CloseOut and `bin/rails triage:close_out` (task one-context-builder):
# the inbox's closing path. Each open finding is folded into a newer one with the
# same title, expired past the window, or kept.
class Triage::CloseOutTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 12, 28, 12)

  def finding(title, age_days:, **attrs)
    TriageFinding.create!({ title: title, created_at: NOW - age_days.days }.merge(attrs))
  end

  def close_out(**opts) = Triage::CloseOut.new(now: NOW, **opts)

  # ── [unit] the plan ────────────────────────────────────────────────────────

  test "[unit] an old finding expires with how long it sat; a young one is kept" do
    old = finding("An old follow-up nobody promoted", age_days: 140)
    young = finding("A follow-up filed this week", age_days: 3)

    result = close_out.call
    by = result.decisions.index_by { |d| d.finding.slug }

    assert_equal "expired", by[old.slug].action
    assert_equal "open 140 days, never promoted; past the 30-day window (triage:close_out 2026-12-28)", by[old.slug].note
    assert_equal "kept", by[young.slug].action
  end

  test "[unit] findings with one title in one repo fold into the newest, whatever their age" do
    first = finding("CI red 3x on the hub", age_days: 90, repo: "mcritchie-studio")
    second = finding("ci red 4x on the hub!", age_days: 50, repo: "mcritchie-studio")
    newest = finding("CI red 12x on the hub", age_days: 2, repo: "mcritchie-studio")
    other_repo = finding("CI red 3x on the hub", age_days: 2, repo: "turf-monster")

    by = close_out.call.decisions.index_by { |d| d.finding.slug }

    [ first, second ].each do |f|
      assert_equal "folded", by[f.slug].action
      assert_includes by[f.slug].note, "same title and repo as #{newest.slug}"
    end
    assert_equal "kept", by[newest.slug].action
    assert_equal "kept", by[other_repo.slug].action
  end

  test "[unit] the newest of an old group expires; it is never folded into itself" do
    finding("Stale twice", age_days: 80)
    newest = finding("Stale twice", age_days: 60)

    decision = close_out.call.decisions.find { |d| d.finding.slug == newest.slug }

    assert_equal "expired", decision.action
  end

  test "[unit] a job's own signal is kept however old it is" do
    signal = finding("State CHECK constraints unsettled: 2", age_days: 200, slug: StateCheckConstraints::SIGNAL_SLUG)

    decision = close_out.call.decisions.find { |d| d.finding.slug == signal.slug }

    assert_equal "kept", decision.action
    assert_equal "protected signal", decision.note
  end

  test "[unit] an old dream proposal expires, and its note says it was never imported" do
    proposal = finding("Dream proposal for carl: some-task", age_days: 45,
                       slug: "#{Insights::DreamProposer::SLUG_PREFIX}some-task", body: "the proposed dream text")

    decision = close_out.call.decisions.find { |d| d.finding.slug == proposal.slug }

    assert_equal "expired", decision.action
    assert_includes decision.note, "dream proposal never imported"
  end

  test "[unit] the window is a setting, and findings that already left are not read" do
    mid = finding("Twenty days open", age_days: 20)
    finding("Dismissed long ago", age_days: 300).dismiss!

    assert_equal %w[kept], close_out.call.decisions.map(&:action)
    assert_equal "expired", close_out(expire_days: 14).call.decisions.sole.action
    assert_equal mid.slug, close_out.call.decisions.sole.finding.slug
  end

  # ── [integration] the writes ───────────────────────────────────────────────

  test "[integration] a dry run writes nothing" do
    old = finding("Dry run leaves me open", age_days: 100)

    result = close_out.call

    assert_not result.applied
    assert_equal "open", old.reload.status
    assert_includes result.lines.first, "dry run, nothing written"
  end

  test "[integration] apply closes every folded and expired finding with its reason, and a second run finds nothing" do
    dup = finding("Same cause", age_days: 70)
    carrier = finding("Same cause", age_days: 5)
    old = finding("Old and alone", age_days: 70, body: "the body stays readable")

    result = close_out.call(apply: true)

    assert result.applied
    assert_equal({ "folded" => 1, "expired" => 1, "kept" => 1 }, result.counts)
    assert_equal %w[dismissed folded], dup.reload.values_at(:status, :resolution)
    assert_includes dup.resolution_note, carrier.slug
    assert_equal %w[dismissed expired], old.reload.values_at(:status, :resolution)
    assert_equal NOW, old.resolved_at
    assert_equal "the body stays readable", old.body
    assert_equal "open", carrier.reload.status

    again = close_out.call(apply: true)
    assert_equal({ "kept" => 1 }, again.counts)
  end

  test "[integration] one close that fails rolls the whole pass back" do
    first = finding("First to close", age_days: 70)
    broken = finding("Second to close", age_days: 60)
    broken.update_column(:title, "") # no longer valid, so its close raises

    assert_raises(ActiveRecord::RecordInvalid) { close_out.call(apply: true) }

    assert_equal %w[open open], [ first, broken ].map { |f| f.reload.status }
    assert_nil first.resolution
  end

  # ── [integration] the rake tasks ───────────────────────────────────────────

  test "[integration] the rake task is a dry run unless APPLY=1, and the single close records a reason" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("triage:close_out")
    old = finding("Rake closes me", age_days: 400)
    judged = finding("Rake resolves me", age_days: 1)

    out = run_task("triage:close_out")
    assert_includes out, "dry run, nothing written"
    assert_includes out, "Re-run with APPLY=1"
    assert_equal "open", old.reload.status

    out = with_env("APPLY" => "1") { run_task("triage:close_out") }
    assert_includes out, "APPLIED"
    assert_equal "expired", old.reload.resolution

    out = run_task("triage:close", judged.slug, "resolved", "fixed by the retry change")
    assert_includes out, "closed as resolved: fixed by the retry change"
    assert_equal "resolved", judged.reload.resolution
  end

  private

  def run_task(name, *args)
    task = Rake::Task[name]
    task.reenable
    capture_io { task.invoke(*args) }.first
  end

  def with_env(vars)
    before = vars.keys.index_with { |key| ENV[key] }
    vars.each { |key, value| ENV[key] = value }
    yield
  ensure
    before.each { |key, value| ENV[key] = value }
  end
end
