require "test_helper"

# [component] The accepted-health strip's markup, per state.
#
# The chain from an ingested row to a painted chip is covered by
# test/integration/accepted_health_strip_test.rb. This covers what only the
# rendered markup can answer: that each state is DISTINGUISHABLE, and by
# something other than colour.
# NAMED …RenderTest, not …StripTest: test/integration/accepted_health_strip_test.rb
# already owns that constant with a DIFFERENT superclass. Both passed alone and
# raised "superclass mismatch" the moment the suite loaded them together — an
# error no single-file run can show you.
class AcceptedHealthStripRenderTest < ActionView::TestCase
  Row = Ci::AcceptedHealth::Row

  # Returns THIS render's markup. ActionView::TestCase#rendered ACCUMULATES
  # across calls, so a test that rendered two states would see the union and
  # every refute below would pass vacuously.
  def strip(*rows)
    render partial: "tasks/accepted_health", locals: { rows: rows }
  end

  def row(repo, state, sha: "abc123def456")
    Row.new(repo: repo, state: state, sha: sha)
  end

  test "each state paints a distinguishable chip" do
    html = strip(row("a", :green), row("b", :red), row("c", :none))

    assert_match(/data-accepted-repo="a"[^>]*data-accepted-state="green"/, html)
    assert_match(/data-accepted-repo="b"[^>]*data-accepted-state="red"/, html)
    assert_match(/data-accepted-repo="c"[^>]*data-accepted-state="none"/, html)
  end

  # COLOUR IS NOT A STATUS. A reader who cannot distinguish the dots gets the
  # state from the title and the screen-reader text, so both must carry it.
  test "the state is available without seeing the colour" do
    html = strip(row("turf-monster", :red))

    assert_match(/title="turf-monster: accepted is red/, html)
    assert_match(%r{<span class="sr-only">red</span>}, html)
  end

  test "the sha is offered for the run you would go and read" do
    html = strip(row("turf-monster", :red, sha: "abcdef1234567890"))

    assert_match(/abcdef123/, html, "the tip is named so the run can be found")
  end

  # A RED BOARD NAMES WHICH REPO. "Something is red" sends the operator hunting;
  # the sweep will abort on exactly these, so the strip says which.
  test "a red repo is named in the warning, not merely coloured" do
    html = strip(row("turf-monster", :red), row("mcritchie-studio", :green))

    assert_match(/turf-monster/, html)
    assert_match(/refuse to promote/, html, "the consequence is stated, not left to be inferred")
  end

  test "an all-green board carries no warning" do
    html = strip(row("a", :green), row("b", :green))

    refute_match(/RED on accepted/, html)
    assert_match(/data-accepted-summary="green"/, html)
  end

  # AN UNKNOWN BOARD MUST NOT LOOK CLEAN. :none is not a pass, and the summary
  # attribute is what a spec (and a reader) keys on.
  test "an unknown board is not summarised as green" do
    html = strip(row("a", :green), row("b", :none))

    assert_match(/data-accepted-summary="unknown"/, html)
  end
end
