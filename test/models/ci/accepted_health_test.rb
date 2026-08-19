require "test_helper"

# [unit] Ci::AcceptedHealth — the board's read of `accepted` CI health.
#
# WHAT THIS DEFENDS. bin/release refuses to promote a red `accepted`, and before
# this strip that refusal was the FIRST time anyone heard about it — mid-sweep,
# with the conductor already committed. The verdict was readable the whole time;
# nothing displayed it.
#
# The grading rules carry the weight, so they are tested apart from the view:
# what counts as red, what must NEVER be folded into green, and which repos can
# carry a verdict at all.
class Ci::AcceptedHealthTest < ActiveSupport::TestCase
  Row = Ci::AcceptedHealth::Row

  def row(state) = Row.new(repo: "r", state: state, sha: "abc123")

  # --- the three states ---------------------------------------------------------

  # :none MUST NOT READ AS GREEN. It means nothing has been ingested for that
  # branch — a repo that never certifies `accepted` would otherwise be
  # indistinguishable from a healthy one, which is the exact silence
  # Ci::BranchGate was built to end. Folding it into green here would reintroduce
  # it one layer up, where it is even easier to believe.
  test "an absent verdict is never green" do
    refute row(:none).green?
    assert row(:none).unknown?
  end

  test "pending and unverified are unknown, not red" do
    %i[pending unverified].each do |state|
      refute row(state).red?, "#{state} must not cry wolf — only an asserted failure blocks a sweep"
      assert row(state).unknown?
    end
  end

  # RED MATCHES THE SWEEP'S OWN RULE, character for character. bin/release's
  # red_accepted_repos selects %w[red conflicted]; a display that disagreed with
  # the guard would be worse than no display — it would say "green" about a tree
  # the sweep is about to refuse.
  test "red matches the states the sweep refuses to promote" do
    assert row(:red).red?
    assert row(:conflicted).red?, "the sweep refuses `conflicted` too — see red_accepted_repos"
    refute row(:green).red?
  end

  # --- the headline -------------------------------------------------------------

  test "one red repo makes the whole summary red" do
    assert_equal :red, Ci::AcceptedHealth.summary([row(:green), row(:red), row(:green)])
  end

  # RED OUTRANKS UNKNOWN. An asserted failure is the only state that stops a
  # sweep, so it is the only one worth interrupting anyone for; a mixed board
  # must not report the softer answer.
  test "red outranks unknown in the summary" do
    assert_equal :red, Ci::AcceptedHealth.summary([row(:none), row(:red)])
  end

  test "any unknown keeps the summary off green" do
    assert_equal :unknown, Ci::AcceptedHealth.summary([row(:green), row(:none)])
    assert_equal :unknown, Ci::AcceptedHealth.summary([]), "no rows is not a clean bill of health"
  end

  test "all green is green" do
    assert_equal :green, Ci::AcceptedHealth.summary([row(:green), row(:green)])
  end

  # --- which repos are listed ---------------------------------------------------

  # A REPO WITH NO WORKFLOW CAN NEVER CARRY A VERDICT — BranchGate fails closed
  # to :none on an unresolved workflow. Listing it as a permanently grey chip is
  # noise, and noise is what teaches people to stop reading a status strip.
  test "repos with no declared CI workflow are split out, not listed as unknown" do
    assert_not_includes Ci::AcceptedHealth.rows.map(&:repo), "solana-studio"
    assert_includes Ci::AcceptedHealth.unwired, "solana-studio"
  end

  # BUT NEVER SILENTLY. Hiding them would make "this repo LOST its workflow" look
  # identical to "this repo was never in the list" — the same silence :none
  # exists to end, one level up.
  test "every registered repo appears in exactly one of the two lists" do
    listed = Ci::AcceptedHealth.rows.map(&:repo) + Ci::AcceptedHealth.unwired

    assert_equal Ci::AcceptedHealth.repos.sort, listed.sort,
                 "a registered repo vanished from the display entirely"
  end

  test "the repo list is stable so the strip does not reshuffle" do
    assert_equal Ci::AcceptedHealth.repos, Ci::AcceptedHealth.repos.sort
  end
end
