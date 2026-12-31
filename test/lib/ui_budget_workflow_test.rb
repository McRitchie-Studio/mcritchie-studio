# frozen_string_literal: true

# [unit] Guard test for .github/workflows/ui-budget.yml, the nightly alarm: it runs every night
# off the hour over the whole config (no --only); an OVER row or failure opens or comments on
# one "UI budget over:" issue and only a clean night closes it; a held row passes and an OVER
# row fails the run (the ratchet, task console-and-budget-gate); the table reaches the job summary and the JSON an artifact even on failure; the token
# writes issues only. Modelled on test/lib/ci_service_images_test.rb and
# r2_backup_workflow_test.rb.
# History: task ui-budget-report-never-gates.
require "minitest/autorun"
require "yaml"

class UiBudgetWorkflowTest < Minitest::Test
  WORKFLOW = File.expand_path("../../.github/workflows/ui-budget.yml", __dir__)
  BIN = File.expand_path("../../bin/ui-budget", __dir__)
  CRON = "23 10 * * *"
  PREFIX = "UI budget over:"

  def doc = @doc ||= YAML.safe_load_file(WORKFLOW)
  def steps = doc.dig("jobs", "budget", "steps")
  def step(name) = steps.find { |s| s["name"] == name } || flunk("no step named #{name.inspect}")

  # Psych reads the bare `on:` key as true.
  def test_it_runs_nightly_off_the_hour_and_by_hand
    on = doc.fetch(true)
    assert_equal [CRON], on["schedule"].map { |e| e["cron"] }
    minute, _hour, *rest = CRON.split
    refute_equal "0", minute, "a top-of-hour schedule starts hours late"
    assert_equal %w[* * *], rest, "nightly means every day"
    assert on.key?("workflow_dispatch")
  end

  def test_one_run_at_a_time_and_none_cancelled
    assert_equal({ "group" => "ui-budget", "cancel-in-progress" => false }, doc["concurrency"])
  end

  def test_the_token_reads_code_and_writes_issues_only
    # packages: read pulls the lane image from ghcr.io (test/lib/ci_lane_image_test.rb).
    assert_equal({ "contents" => "read", "issues" => "write", "packages" => "read" }, doc["permissions"])
  end

  def test_it_runs_the_collector_over_the_whole_config
    run = step("Measure and judge")["run"]
    assert_equal "bin/ui-budget --collect --out ui-budget.json --summary ui-budget-summary.md", run
    refute_match(/--only/, run, "the nightly measures every page, not one")
    assert File.executable?(BIN), "bin/ui-budget is missing or not executable"
  end

  def test_the_browser_and_node_deps_are_installed_from_the_lockfile
    assert_equal "npm ci", step("Install JS dependencies")["run"]
    # The browser only: its libraries are in the lane image, so no `--with-deps` apt fetch.
    assert_equal "npx playwright install chromium", step("Install Playwright browser")["run"]
    assert_equal "ghcr.io/mcritchie-studio/ci-rails:24.04", doc.dig("jobs", "budget", "container", "image")
    assert_equal ".tool-versions", step("Set up Node").dig("with", "node-version-file")
    assert_nil step("Set up Node").dig("with", "node-version"), "Node's major is pinned once, in .tool-versions"
  end

  def test_summary_and_artifact_survive_a_failing_run
    assert_equal "always()", step("Write the job summary")["if"]
    assert_match(/GITHUB_STEP_SUMMARY/, step("Write the job summary")["run"])
    upload = step("Upload the results")
    assert_equal "always()", upload["if"]
    assert_match(%r{\Aactions/upload-artifact@}, upload["uses"])
    assert_equal "ui-budget.json", upload.dig("with", "path")
  end

  def test_an_over_night_or_a_failure_opens_or_comments_one_dated_issue
    alert = step("Alert when over or failed")
    # !cancelled() runs on green and red alike, so the alert never depends on which
    # exit status a bad night has.
    assert_equal "${{ !cancelled() }}", alert["if"]
    assert_equal "${{ job.status }}", alert.dig("env", "JOB_STATUS")
    early_exit = alert["run"].lines.first(4).join
    assert_match(/"\$JOB_STATUS" = "success"/, early_exit, "a red run must always alert")
    assert_match(/grep -qE '\\\| \(OVER\|MISSING\) \\\|\$'/, early_exit, "a green run with OVER rows must alert")
    assert_includes alert["run"], %(prefix="#{PREFIX}")
    # Through the REST API: the lane image has no `gh` (test/lib/ci_container_tools_test.rb).
    assert_includes alert["run"], %(--arg title "$prefix $(date -u +%F)")
    assert_includes alert["run"], %(-X POST "$api/issues" -d @-), "no open alert: one dated issue is opened"
    assert_includes alert["run"], %(-X POST "$api/issues/$existing/comments" -d @-), "an open alert takes a comment"
    assert_match(/startswith\(\$p\)/, alert["run"], "the search must match the prefix, not any issue mentioning it")
    refute_match(/^\s*gh /, alert["run"])
  end

  def test_the_alert_survives_a_table_with_no_over_rows
    # bash -e: a grep that matches nothing would end the step before the issue.
    alert = step("Alert when over or failed")["run"]
    greps = alert.lines.grep(/=\$\(grep /)
    assert_equal 2, greps.size
    greps.each { |line| assert_match(/\|\| true\)\z/, line.strip, line) }
  end

  def test_only_a_clean_green_run_closes_the_open_alert
    close = step("Close a resolved alert")
    assert_equal "success()", close["if"]
    guard = close["run"].lines.first(5).join
    assert_match(/grep -qE '\\\| \(OVER\|MISSING\) \\\|\$' ui-budget-summary\.md/, guard,
                 "a green run with OVER rows must leave the alert open")
    assert_includes close["run"], %(prefix="#{PREFIX}")
    assert_includes close["run"], %(-X PATCH "$api/issues/$n")
    assert_includes close["run"], %("state":"closed")
    refute_match(/^\s*gh /, close["run"])
  end
end
