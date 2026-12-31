require_relative "20261231050000_index_github_workflow_runs_on_repo"

# 20261231050000 first built its index ascending, and was then edited in place to build
# it DESC NULLS LAST before it reached production. A database that ran the first form
# (a laptop, a desk) holds the ascending index and will not run that migration again.
# This runs the same steps there: drop the leftover, build the descending index. Where
# the index is already the descending one, production included, it does nothing.
class EnsureGithubWorkflowRunsIndexIsDescending < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    run IndexGithubWorkflowRunsOnRepo
  end

  def down
    # Nothing to undo: 20261231050000 owns the index.
  end
end
