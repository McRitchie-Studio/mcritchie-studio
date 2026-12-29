require "test_helper"

# [unit] Devops::StateBrief: what is in flight right now, for the SessionStart
# state brief (task one-context-builder).
class Devops::StateBriefTest < ActiveSupport::TestCase
  def task(slug, stage:, **attrs)
    agent_rows!(attrs[:agent_slug]) if attrs[:agent_slug]
    Task.create!({ title: "brief #{slug} task", slug: slug, stage: stage }.merge(attrs))
  end

  test "[unit] it lists building and submitted tasks with their souls, and nothing else" do
    task("brief-building", stage: "building", agent_slug: "pokemon")
    task("brief-submitted", stage: "submitted", agent_slug: "steffon")
    task("brief-designed", stage: "designed")
    task("brief-shipped", stage: "shipped")

    brief = Devops::StateBrief.call
    rows = brief["tasks"].index_by { |row| row["slug"] }

    assert_equal({ "slug" => "brief-building", "stage" => "building", "soul" => "pokemon" }, rows["brief-building"])
    assert_equal "steffon", rows.dig("brief-submitted", "soul")
    assert_nil rows["brief-designed"]
    assert_nil rows["brief-shipped"]
    assert_operator brief["counts"]["building"], :>=, 1
    assert_operator brief["counts"]["submitted"], :>=, 1
  end

  test "[unit] a task with no assignee reads the soul its build was stamped with" do
    task("brief-stamped", stage: "building", metadata: { "devops" => { "built_by" => "pokemon" } })

    row = Devops::StateBrief.call["tasks"].find { |r| r["slug"] == "brief-stamped" }
    assert_equal "pokemon", row["soul"]
  end

  test "[unit] a blocked task says so in its row and on a red line" do
    blocked = task("brief-blocked", stage: "building", agent_slug: "pokemon")
    blocked.update_columns(blocked_at: Time.current, block_kind: "rework")

    brief = Devops::StateBrief.call
    row = brief["tasks"].find { |r| r["slug"] == "brief-blocked" }

    assert row["blocked"]
    assert_equal "rework", row["block_kind"]
    assert_includes brief["red"], "task brief-blocked blocked (rework)"
  end

  test "[unit] the counts are the whole stage, the rows only its newest" do
    (Devops::StateBrief::PER_STAGE + 3).times { |i| task("brief-many-#{i}", stage: "submitted") }

    brief = Devops::StateBrief.call

    assert_equal Devops::StateBrief::PER_STAGE, brief["tasks"].count { |r| r["stage"] == "submitted" }
    assert_operator brief["counts"]["submitted"], :>=, Devops::StateBrief::PER_STAGE + 3
  end

  test "[unit] the current release, its stage, its tasks, and a gate whose newest attempt failed" do
    Release.active.update_all(state: "abandoned")
    release = Release.open!(slug: "brief-release")
    task("brief-on-release", stage: "reviewed").update_columns(release_slug: release.slug)
    key = GateRun::RELEASE_KEYS.first
    GateRun.close!(subject_type: "release", subject_slug: release.slug, key: key, success: false)

    brief = Devops::StateBrief.call

    assert_equal "brief-release", brief.dig("release", "slug")
    assert_equal "assembling", brief.dig("release", "state")
    assert_equal 1, brief.dig("release", "tasks")
    assert_includes brief["red"], "release brief-release: gate #{key} failed (attempt 1)"
  end

  test "[unit] a gate that failed and then passed is not red" do
    Release.active.update_all(state: "abandoned")
    release = Release.open!(slug: "brief-green")
    key = GateRun::RELEASE_KEYS.first
    GateRun.close!(subject_type: "release", subject_slug: release.slug, key: key, success: false)
    GateRun.close!(subject_type: "release", subject_slug: release.slug, key: key, success: true)

    assert_empty Devops::StateBrief.call["red"].grep(/brief-green/)
  end

  test "[unit] no open release is nil, not an error" do
    Release.active.update_all(state: "abandoned")

    assert_nil Devops::StateBrief.call["release"]
  end
end
