# frozen_string_literal: true

require "test_helper"

# [unit] github_workflow_runs is read by repo and branch, newest run first, on
# every CI read of the board. The index that serves that read exists, leads with
# repo, and its migration builds it concurrently, outside a transaction.
class IndexGithubWorkflowRunsOnRepoTest < ActiveSupport::TestCase
  NAME = "index_github_workflow_runs_on_repo_branch_started"
  MIGRATION = Rails.root.join("db/migrate/20261231050000_index_github_workflow_runs_on_repo.rb")

  test "[unit] the index leads with repo, then branch, then the run's start" do
    index = ActiveRecord::Base.connection.indexes("github_workflow_runs").find { |i| i.name == NAME }

    assert index, "no #{NAME}: db/schema.rb lost the index"
    assert_equal %w[repo head_branch run_started_at], index.columns
  end

  # Every reader sorts `run_started_at DESC NULLS LAST`. An ascending index cannot give that order (read
  # backwards it yields NULLs first), so the planner sorts every row of the branch (task audit-follow-up-sweep).
  test "[unit] the index holds the run's start newest first, NULLs last, as its readers sort" do
    index = ActiveRecord::Base.connection.indexes("github_workflow_runs").find { |i| i.name == NAME }

    assert_equal({ run_started_at: "DESC NULLS LAST" }, index.orders.symbolize_keys)
  end

  test "[unit] the planner can use it for the newest run of a repo and branch" do
    sql = GithubWorkflowRun.for_repo("McRitchie-Studio/mcritchie-studio").where(head_branch: "accepted")
                           .order(Arel.sql("run_started_at DESC NULLS LAST")).limit(1).to_sql
    plan = ActiveRecord::Base.transaction do
      ActiveRecord::Base.connection.execute("SET LOCAL enable_seqscan = off")
      ActiveRecord::Base.connection.execute("EXPLAIN #{sql}").values.flatten.join("\n")
    end

    assert_includes plan, NAME
    refute_match(/\bSort\b/, plan, "the index gives the readers' order, so the plan sorts nothing")
  end

  test "[unit] the migration builds it concurrently, outside a transaction" do
    source = MIGRATION.read

    assert_includes source, "disable_ddl_transaction!"
    assert_includes source, "algorithm: :concurrently"
    assert_includes source, "if_not_exists: true"
  end

  # A database that ran the first, ascending form of the migration never runs it again; the follow-up does.
  test "[unit] a second migration runs the same steps where the first form already ran" do
    source = Rails.root.join("db/migrate/20261231090000_ensure_github_workflow_runs_index_is_descending.rb").read

    assert_includes source, "disable_ddl_transaction!"
    assert_includes source, "run IndexGithubWorkflowRunsOnRepo"
  end

  # A cancelled concurrent build leaves an INVALID index under the same name, and `if_not_exists` skips it.
  test "[unit] the migration drops an invalid or ascending leftover before it builds" do
    source = MIGRATION.read

    assert_match(/remove_index .*algorithm: :concurrently if unusable\?\n\s+add_index/, source)
    assert_includes source, "indisvalid"
    assert_includes source, 'order: { run_started_at: "DESC NULLS LAST" }'
  end
end
