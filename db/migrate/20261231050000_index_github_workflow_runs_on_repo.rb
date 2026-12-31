# Every CI read on the board filters github_workflow_runs by repo and branch and
# takes the newest run (Ci::LadderRung, Ci::ReviewGate, Ci::BranchGate). The table
# had indexes on head_sha and run_id only, so each read scanned it: that query was
# 78% of hub database time in the 2026-12-28 audit. Built concurrently, outside a
# transaction, so the Actions webhook's writes never wait on it.
#
# The last column is DESC NULLS LAST because that is how every reader sorts
# (`run_started_at DESC NULLS LAST`). An ascending index holds NULLs last too, so
# read backwards it yields them FIRST; the planner then cannot use its order and
# sorts every row of the branch (76 ms against 0.03 ms on 100,000 rows).
#
# A concurrent build that is cancelled leaves an INVALID index under the same
# name, which `if_not_exists` would take for the real one. So the migration first
# drops an index of this name that is invalid or is not this definition.
class IndexGithubWorkflowRunsOnRepo < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  NAME = "index_github_workflow_runs_on_repo_branch_started"

  def up
    remove_index :github_workflow_runs, name: NAME, algorithm: :concurrently if unusable?
    add_index :github_workflow_runs, [ :repo, :head_branch, :run_started_at ],
              name: NAME, order: { run_started_at: "DESC NULLS LAST" },
              algorithm: :concurrently, if_not_exists: true
  end

  def down
    remove_index :github_workflow_runs, name: NAME, algorithm: :concurrently, if_exists: true
  end

  private

  # True when an index of this name exists and is either INVALID (a cancelled
  # concurrent build) or not the descending definition (an earlier build of this
  # migration, which was ascending).
  def unusable?
    row = select_one(<<~SQL.squish)
      SELECT i.indisvalid AS valid, pg_get_indexdef(i.indexrelid) AS definition
      FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
      WHERE c.relname = #{quote(NAME)} AND c.relnamespace = current_schema()::regnamespace
    SQL
    return false if row.nil?

    !row["valid"] || !row["definition"].include?("run_started_at DESC NULLS LAST")
  end
end
