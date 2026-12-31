# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "open3"
require_relative "../../bin/lib/test_health"
require_relative "../../bin/lib/doc_budget"

# [unit] The ratchets' base after `bin/release eject`. The eject's git step reverts a member's merge on `release`;
# the revert restores what the member cut, which is not an author's diff (task audit-follow-up-sweep).
class TestHealthRevertBaseTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("revert-base")
    git "init", "-q", "-b", "accepted"
    write "docs/agents/page.md", "# Page\n<!-- kind: sop -->\n#{"line\n" * 30}"
    write "config/doc_budgets.yml", "tree_total: 100\nkinds:\n  sop: 200\n"
    commit "start"
    git "checkout", "-q", "-b", "feat/cut"
    write "docs/agents/page.md", "# Page\n<!-- kind: sop -->\n#{"line\n" * 10}"
    commit "cut twenty lines"
    git "checkout", "-q", "accepted"
    git "merge", "-q", "--no-ff", "feat/cut", "-m", "Merge pull request #1"
    @merge = git("rev-parse", "HEAD")
    write "other.txt", "later work\n"
    commit "later work"
    @snapshot = git("rev-parse", "HEAD")
    git "update-ref", "refs/remotes/origin/accepted", @snapshot
    git "checkout", "-q", "-b", "release"
    @was = ENV.delete("TEST_HEALTH_BASE")
  end

  def teardown
    ENV["TEST_HEALTH_BASE"] = @was if @was
    FileUtils.remove_entry(@root)
  end

  def test_an_eject_revert_alone_makes_head_the_base_and_the_doc_budget_holds
    git "revert", "-m", "1", "--no-edit", @merge
    assert_equal git("rev-parse", "HEAD"), TestHealth.base_ref(@root)
    assert_empty DocBudget.problems(@root)
  end

  # The control: the same tree read against the merge base is the red an eject used to cause.
  def test_the_restored_lines_read_as_growth_against_the_merge_base
    git "revert", "-m", "1", "--no-edit", @merge
    ENV["TEST_HEALTH_BASE"] = @snapshot
    assert_equal @snapshot, TestHealth.base_ref(@root)
    assert_includes DocBudget.problems(@root).join("\n"), "docs/agents grew by 20 lines since the merge base"
  ensure
    ENV.delete("TEST_HEALTH_BASE")
  end

  def test_a_commit_that_is_not_a_revert_keeps_the_merge_base
    git "revert", "-m", "1", "--no-edit", @merge
    write "docs/agents/page.md", "#{File.read(File.join(@root, "docs/agents/page.md"))}one more\n"
    commit "an edit on release"
    assert_equal @snapshot, TestHealth.base_ref(@root)
    assert_includes DocBudget.problems(@root).join("\n"), "grew by 21 lines"
  end

  def test_a_revert_edited_by_hand_keeps_the_merge_base
    git "revert", "-m", "1", "--no-edit", @merge
    write "docs/agents/page.md", "#{File.read(File.join(@root, "docs/agents/page.md"))}slipped in\n"
    git "commit", "-q", "-a", "--amend", "--no-edit"
    assert_equal @snapshot, TestHealth.base_ref(@root)
  end

  def test_a_message_that_only_claims_a_revert_keeps_the_merge_base
    write "docs/agents/page.md", "# Page\n<!-- kind: sop -->\n#{"line\n" * 40}"
    commit "Revert \"x\"\n\nThis reverts commit #{@merge}."
    assert_equal @snapshot, TestHealth.base_ref(@root)
  end

  def test_a_revert_of_a_commit_the_base_does_not_hold_keeps_the_merge_base
    write "extra.txt", "new\n"
    commit "new on release"
    git "revert", "--no-edit", "HEAD"
    assert_equal @snapshot, TestHealth.base_ref(@root)
  end

  # The same change can reach the base under another SHA (a cherry-pick). The commit named must itself be in the base.
  def test_a_faithful_revert_of_a_commit_outside_the_base_keeps_the_merge_base
    git "checkout", "-q", "-b", "side", @snapshot
    write "other.txt", "later work\nside line\n"
    commit "side work"
    side = git("rev-parse", "HEAD")
    git "checkout", "-q", "accepted"
    write "third.txt", "work between\n" # a different parent, so the pick is never the same commit as `side`
    commit "work between"
    git "cherry-pick", side
    refute_equal side, git("rev-parse", "HEAD")
    git "update-ref", "refs/remotes/origin/accepted", "HEAD"
    git "checkout", "-q", "-B", "release", "accepted"
    git "revert", "--no-edit", side
    assert_equal git("rev-parse", "accepted"), TestHealth.base_ref(@root)
  end

  def test_no_commit_since_the_base_keeps_the_merge_base
    assert_equal @snapshot, TestHealth.base_ref(@root)
  end

  private

  def git(*args)
    out, err, status = Open3.capture3({ "GIT_AUTHOR_NAME" => "t", "GIT_AUTHOR_EMAIL" => "t@example.com", "GIT_COMMITTER_NAME" => "t",
                                        "GIT_COMMITTER_EMAIL" => "t@example.com", "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL },
                                      "git", "-C", @root, *args)
    raise "git #{args.join(" ")}: #{err}" unless status.success?

    out.strip
  end

  def write(rel, body)
    path = File.join(@root, rel)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, body)
  end

  def commit(message)
    git "add", "-A"
    git "commit", "-q", "-m", message
  end
end
