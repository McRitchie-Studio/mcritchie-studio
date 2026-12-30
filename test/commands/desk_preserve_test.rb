require "test_helper"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../support/agent_worktree_fixture"
require_relative "../../bin/lib/desk_preserve"

# Preserve, then reclaim (task preserve-then-reclaim-desks). A teardown deletes the
# worktree and its local branch, so it first puts HEAD on origin, and `remove` takes a
# finished task's desk whose branch never merged.
#
# The fixture origin is an ssh URL that never answers, so these tests add a PUSH url: a
# bare repository on disk. The fetch url stays GitHub's, so the repo slug still resolves.
class DeskPreserveTest < ActiveSupport::TestCase
  include AgentWorktreeFixture

  ORIGIN = "git@github.com:McRitchie-Studio/mcritchie-studio.git".freeze

  def stage_bare_origin!
    @bare = File.join(@projects_dir, "origin.git")
    git!(@projects_dir, "init", "--bare", @bare)
    git!(@hub_dir, "config", "url.#{@bare}.pushInsteadOf", ORIGIN)
    git!(@hub_dir, "push", "origin", "main")
  end

  def bare_sha(ref)
    out, = Open3.capture2("git", "-C", @bare, "rev-parse", "--verify", "--quiet", ref)
    out.strip
  end

  def finished_env(stage: "archived", open_pr: nil)
    fake_bin = write_fake_gh_pr_state(open_pr: open_pr)
    removal_env("AGENT_WORKTREE_TASK_JSON" => board_record_at(stage),
                "PATH" => "#{fake_bin}:#{ENV.fetch("PATH", "")}")
  end

  def remove_desk(env)
    out, err, status = agent_worktree("remove", "mcritchie-studio", @task, "--yes", env: env)
    ["#{out}\n#{err}", status]
  end

  # ---- unit: where HEAD goes ------------------------------------------------

  test "[unit] a free branch name takes the branch" do
    assert_equal "refs/heads/feat/x",
                 DeskPreserve.target_ref(branch: "feat/x", slug: "x", remote_branch_sha: "")
  end

  test "[unit] a taken branch name, a detached desk and an integration branch take the tag" do
    assert_equal "refs/tags/preserved/x",
                 DeskPreserve.target_ref(branch: "feat/x", slug: "x", remote_branch_sha: "a" * 40)
    assert_equal "refs/tags/preserved/x", DeskPreserve.target_ref(branch: "", slug: "x", remote_branch_sha: "")
    DeskPreserve::PROTECTED_BRANCHES.each do |name|
      assert_equal "refs/tags/preserved/x",
                   DeskPreserve.target_ref(branch: name, slug: "x", remote_branch_sha: ""),
                   "#{name} must never be pushed, even when origin has no such branch"
    end
  end

  test "[unit] a finished stage clears the content guard only with a clean tree and no open PR" do
    decide = lambda do |dirty:, stage:, pr:|
      script_eval("print finished_clears_content_blocker?({ dirty: #{dirty} }, stage: #{stage.inspect}, pr_status: #{pr.inspect})")
    end

    assert_equal "true", decide.call(dirty: false, stage: "archived", pr: :none)
    assert_equal "true", decide.call(dirty: false, stage: "shipped", pr: :none)
    assert_equal "false", decide.call(dirty: true, stage: "archived", pr: :none), "a dirty desk is never cleared"
    assert_equal "false", decide.call(dirty: false, stage: "archived", pr: :open)
    assert_equal "false", decide.call(dirty: false, stage: "archived", pr: :unavailable),
                 "a GitHub that did not answer is not an answer of no open PR"
    %w[building submitted reviewed assembled].each do |stage|
      assert_equal "false", decide.call(dirty: false, stage: stage, pr: :none), "#{stage} is not finished"
    end
    assert_equal "false", decide.call(dirty: false, stage: nil, pr: :none)
  end

  # ---- integration: the real script, a real git remote ----------------------

  test "[integration] an archived task's unmerged desk is pushed to origin, then removed" do
    stage_bare_origin!
    head = rev(@worktree_dir, "HEAD")

    combined, status = remove_desk(finished_env)

    assert status.success?, combined
    assert_equal head, bare_sha("refs/heads/feat/terminal-context"),
                 "the desk's commit must be on origin before the desk goes"
    assert_includes combined, "preserved 1 commit(s)"
    assert_not Dir.exist?(@worktree_dir), "the desk should have been removed"
  end

  test "[integration] a branch name origin already holds is left alone and a tag is pushed" do
    stage_bare_origin!
    git!(@hub_dir, "push", "origin", "main:refs/heads/feat/terminal-context")
    taken = bare_sha("refs/heads/feat/terminal-context")
    head = rev(@worktree_dir, "HEAD")

    combined, status = remove_desk(finished_env)

    assert status.success?, combined
    assert_equal taken, bare_sha("refs/heads/feat/terminal-context"), "an existing origin branch is never moved"
    assert_equal head, bare_sha("refs/tags/preserved/terminal-context")
    assert_not Dir.exist?(@worktree_dir)
  end

  # A tracking ref outlives a branch deleted on origin: the count is zero, origin has nothing.
  test "[integration] a stale tracking ref for a branch origin no longer holds still pushes HEAD" do
    stage_bare_origin!
    head = rev(@worktree_dir, "HEAD")
    git!(@hub_dir, "update-ref", "refs/remotes/origin/feat/terminal-context", head)

    combined, status = remove_desk(finished_env)

    assert status.success?, combined
    assert_equal head, bare_sha("refs/heads/feat/terminal-context"), "origin must hold HEAD before the desk goes"
    assert_not Dir.exist?(@worktree_dir)
  end

  # No push url: the push meets the fixture's ssh stub and fails.
  test "[integration] a desk whose commits cannot reach origin is left in place" do
    combined, status = remove_desk(finished_env)

    assert_not status.success?, combined
    assert_includes combined, "The desk is left in place"
    assert Dir.exist?(@worktree_dir), "a failed preserve must destroy nothing"
    assert_equal "feat/terminal-context", head_branch(@worktree_dir)
  end

  test "[integration] an archived task with an open PR still refuses" do
    stage_bare_origin!

    combined, status = remove_desk(finished_env(open_pr: 77))

    assert_not status.success?, combined
    assert_includes combined, "branch content is not represented on"
    assert Dir.exist?(@worktree_dir)
    assert_equal "", bare_sha("refs/heads/feat/terminal-context"), "a refused remove pushes nothing"
  end

  test "[integration] a task the pipeline still holds refuses as before" do
    stage_bare_origin!

    combined, status = remove_desk(finished_env(stage: "reviewed"))

    assert_not status.success?, combined
    assert_includes combined, "branch content is not represented on"
    assert Dir.exist?(@worktree_dir)
  end

  # A merged PR means the content landed: nothing is owed, and a pruned branch is not
  # pushed back.
  test "[integration] force with a merged PR pushes nothing" do
    stage_bare_origin!

    out, err, status = agent_worktree("remove", "mcritchie-studio", @task, "--force", "--yes",
                                      env: removal_env("AGENT_WORKTREE_MERGED_PR" => "159"))

    assert status.success?, "#{out}\n#{err}"
    assert_equal "", bare_sha("refs/heads/feat/terminal-context")
    assert_not Dir.exist?(@worktree_dir)
  end
end
