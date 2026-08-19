require "test_helper"

# [integration] The accepted-health strip, painted from REAL ingested rows.
#
# WHY A REQUEST TEST AND NOT A VIEW ONE. The whole claim is that a webhook row
# lands and the board changes colour. A view test hands the partial a Row it
# built itself, which proves the markup and nothing about the chain — the chain
# is GithubWorkflowRun → Ci::ReviewGate (latest sha, check-runs payload) →
# CiStatus → Ci::BranchGate → AcceptedHealth → the strip, and every link is a
# place the colour can get lost.
class AcceptedHealthStripTest < ActionDispatch::IntegrationTest
  REPO = "turf-monster"
  NWO = "McRitchie-Studio/turf-monster"

  # The board reads publicly in test, same as tasks_board_primitive_test — no
  # sign-in, so a broken session helper can never be mistaken for a broken strip.
  setup { GithubWorkflowRun.where(repo: NWO).delete_all }

  # The ingestion the App-level webhook performs, minus the HTTP.
  def ingest(conclusion:, sha: "deadbeef1234", branch: "accepted", workflow: "CI", status: "completed")
    GithubWorkflowRun.create!(
      repo: NWO, run_id: rand(1_000_000_000), workflow_name: workflow,
      head_branch: branch, head_sha: sha, status: status, conclusion: conclusion,
      run_attempt: 1, run_started_at: 1.minute.ago
    )
  end

  test "the strip renders on the deployments page" do
    get "/deployments"

    assert_response :success
    assert_includes response.body, 'data-test="accepted-health"'
  end

  # THE POINT OF THE WHOLE TASK: a red run on `accepted` is visible on the board
  # BEFORE anyone starts a sweep. bin/release already refuses to promote it; this
  # is the part that stops the refusal being the first anyone hears of it.
  test "a red ingested run paints the repo red" do
    ingest(conclusion: "failure")
    get "/deployments"

    assert_match(/data-accepted-repo="#{REPO}"[^>]*data-accepted-state="red"/, response.body,
                 "an asserted CI failure on accepted did not reach the board")
    assert_includes response.body, 'data-accepted-summary="red"'
    assert_match(/#{REPO}.*RED on accepted/m, response.body, "the red repo must be NAMED, not just coloured")
  end

  test "a green ingested run paints the repo green" do
    ingest(conclusion: "success")
    get "/deployments"

    assert_match(/data-accepted-repo="#{REPO}"[^>]*data-accepted-state="green"/, response.body)
  end

  # A RUN ON ANOTHER BRANCH IS NOT A VERDICT ABOUT ACCEPTED. This is the failure
  # that would be easiest to ship and hardest to notice: the strip would go green
  # off a `main` run while `accepted` was never built at all.
  test "a green run on a different branch does not certify accepted" do
    ingest(conclusion: "success", branch: "main")
    get "/deployments"

    refute_match(/data-accepted-repo="#{REPO}"[^>]*data-accepted-state="green"/, response.body,
                 "a run on `main` was credited to `accepted`")
  end

  # AND NEITHER IS A DIFFERENT WORKFLOW. turf's CI workflow is "CI"; a green from
  # some other workflow on the same branch must not stand in for it.
  test "a green run from another workflow does not certify accepted" do
    ingest(conclusion: "success", workflow: "Dependabot Updates")
    get "/deployments"

    refute_match(/data-accepted-repo="#{REPO}"[^>]*data-accepted-state="green"/, response.body)
  end

  # NOTHING INGESTED IS NOT GREEN — the silence the branch gate exists to end,
  # asserted at the surface where it is easiest to believe otherwise.
  test "a repo with nothing ingested is not shown as green" do
    get "/deployments"

    refute_match(/data-accepted-repo="#{REPO}"[^>]*data-accepted-state="green"/, response.body)
    assert_match(/data-accepted-repo="#{REPO}"[^>]*data-accepted-state="none"/, response.body)
  end
end
