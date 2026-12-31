# Every CI read on the board filters github_workflow_runs by repo and branch and
# takes the newest run (Ci::LadderRung, Ci::ReviewGate, Ci::BranchGate). The table
# had indexes on head_sha and run_id only, so each read scanned it: that query was
# 78% of hub database time in the 2026-12-28 audit. Built concurrently, outside a
# transaction, so the Actions webhook's writes never wait on it.
class IndexGithubWorkflowRunsOnRepo < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :github_workflow_runs, [ :repo, :head_branch, :run_started_at ],
              name: "index_github_workflow_runs_on_repo_branch_started",
              algorithm: :concurrently, if_not_exists: true
  end
end
