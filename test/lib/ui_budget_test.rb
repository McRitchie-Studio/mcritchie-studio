# frozen_string_literal: true

# [unit] The UI budget evaluator (bin/lib/ui_budget.rb): it reads the collector's JSON and
# config/ui_budget.yml and decides, row by row, whether a page is over. Fixtures live under
# test/fixtures/files/ui_budget/. An unmeasured page must fail the run, or a dead host reads
# clean. The budget is a ratchet: a row past its ceiling is held at its baseline and fails
# only when it grows.
# History: tasks ui-budget-nightly-pass, console-and-budget-gate.
require "minitest/autorun"
require "json"
require "open3"
require "tempfile"
require "tmpdir"
require_relative "../../bin/lib/ui_budget"

class UiBudgetTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  FIXTURES = File.join(ROOT, "test/fixtures/files/ui_budget")
  BIN = File.join(ROOT, "bin/ui-budget")

  def config = UiBudget.load_config(File.join(FIXTURES, "config.yml"))
  def results(name) = JSON.parse(File.read(File.join(FIXTURES, "results_#{name}.json")))
  def rows(name, **opts) = UiBudget.evaluate(config, results(name), **opts)
  def verdicts(rows) = rows.map(&:verdict).tally

  def find(rows, page, width, metric)
    rows.find { |r| r.page == page && r.width == width && r.metric == metric }
  end

  # ---- under ----

  def test_all_under_passes_and_judges_every_applicable_ceiling
    under = rows("under")
    refute UiBudget.over?(under)
    assert_equal({ "ok" => 25, "n/a" => 2 }, verdicts(under))
  end

  def test_third_party_js_is_not_judged_on_a_sign_in_page
    under = rows("under")
    assert_nil find(under, "https://example.test/login", 390, "third_party_js_bytes")
    assert_equal "ok", find(under, "https://example.test/", 390, "third_party_js_bytes").verdict
  end

  def test_total_weight_is_judged_only_on_a_landing_page_at_phone_width
    under = rows("under")
    assert_equal "ok", find(under, "https://example.test/", 390, "total_bytes").verdict
    assert_nil find(under, "https://example.test/", 1280, "total_bytes"), "the 2 MB desktop landing is not judged"
    assert_nil find(under, "https://example.test/login", 390, "total_bytes")
  end

  def test_no_images_or_no_assets_is_not_applicable_not_missing
    under = rows("under")
    assert_equal "n/a", find(under, "https://example.test/login", 1280, "largest_image_ratio").verdict
    assert_equal "n/a", find(under, "https://example.test/login", 1280, "assets_cached_one_year_pct").verdict
  end

  # ---- over ----

  def test_every_metric_over_on_one_page_is_flagged
    over = rows("over")
    assert UiBudget.over?(over)
    refute UiBudget.missing?(over)
    assert_equal 1, UiBudget.exit_code(over), "OVER with no baseline fails the run"
    flagged = over.select { |r| r.verdict == "OVER" }
    assert_equal config.ceilings.keys.sort, flagged.map(&:metric).sort
    assert(flagged.all? { |r| r.page == "https://example.test/" && r.width == 390 })
  end

  def test_a_min_ceiling_is_over_when_below
    row = find(rows("over"), "https://example.test/", 390, "assets_cached_one_year_pct")
    assert_equal "OVER", row.verdict
    assert_equal "0.0%", row.value
    assert_equal ">= 100%", row.ceiling
  end

  def test_values_print_in_readable_units
    over = rows("over")
    assert_equal "324 KB", find(over, "https://example.test/", 390, "js_bytes").value
    assert_equal "<= 250 KB", find(over, "https://example.test/", 390, "js_bytes").ceiling
    assert_equal "3.67x", find(over, "https://example.test/", 390, "largest_image_ratio").value
    assert_equal "2352 KB", find(over, "https://example.test/", 390, "total_bytes").value
    assert_equal "3", find(over, "https://example.test/", 390, "axe_serious_critical").value
  end

  def test_at_the_ceiling_is_not_over
    doc = results("under")
    doc["results"][0]["metrics"]["js_bytes"] = 256_000
    row = find(UiBudget.evaluate(config, doc), "https://example.test/", 390, "js_bytes")
    assert_equal "ok", row.verdict
  end

  # ---- missing ----

  def test_a_page_never_measured_is_missing_and_fails
    missing = rows("missing")
    assert UiBudget.missing?(missing)
    refute UiBudget.over?(missing), "an unmeasured page is MISSING, not OVER"
    assert_equal 1, UiBudget.exit_code(missing)
    row = find(missing, "https://example.test/login", 1280, "page")
    assert_equal "MISSING", row.verdict
    assert_equal "no result", row.value
  end

  def test_a_page_that_errored_is_missing_with_its_error
    row = find(rows("missing"), "https://example.test/login", 390, "page")
    assert_equal "MISSING", row.verdict
    assert_match(/ERR_NAME_NOT_RESOLVED/, row.value)
  end

  def test_a_null_axe_count_or_an_absent_metric_is_missing_not_a_pass
    missing = rows("missing")
    assert_equal "MISSING", find(missing, "https://example.test/", 390, "axe_serious_critical").verdict
    assert_equal "MISSING", find(missing, "https://example.test/", 1280, "css_bytes").verdict
  end

  def test_an_empty_results_file_fails_every_page
    empty = UiBudget.evaluate(config, { "results" => [] })
    assert_equal 4, empty.size
    assert(empty.all? { |r| r.verdict == "MISSING" })
  end

  # ---- --only ----

  def test_only_narrows_the_pages_judged
    one = rows("missing", only: "https://example.test/")
    assert_equal ["https://example.test/"], one.map(&:page).uniq
    refute(one.any? { |r| r.metric == "page" })
  end

  def test_only_refuses_a_url_the_config_does_not_name
    error = assert_raises(UiBudget::Error) { rows("under", only: "https://elsewhere.test/") }
    assert_match(/not in the config/, error.message)
  end

  # ---- table ----

  def test_table_has_the_six_columns_and_a_verdict_line
    text = UiBudget.table(rows("over"))
    header = text.lines.first.split
    assert_equal %w[page width metric value ceiling verdict], header
    assert_match(/^ui-budget: 8 over, 0 missing/, text.lines.last)
  end

  def test_markdown_is_a_pipe_table
    md = UiBudget.markdown(rows("under"))
    assert_match(/^\| page \| width \| metric \| value \| ceiling \| verdict \|$/, md)
    assert_match(/^\|---/, md)
  end

  # ---- the real config ----

  def test_the_real_config_names_three_apps_and_the_eleven_ceilings
    real = UiBudget.load_config(UiBudget::CONFIG)
    assert_equal UiBudget::METRICS.sort, real.ceilings.keys.sort
    assert_equal [390, 1280], real.widths
    hosts = real.pages.map { |p| URI(p.url).host }.uniq
    assert_equal %w[mcritchie.studio turfmonster.media cyvasse.xyz], hosts
    assert_equal 3, real.pages.count(&:landing)
    assert_equal 2, real.pages.count(&:sign_in)
    assert_equal 0, real.ceilings.dig("axe_serious_critical", "max")
    assert_equal 256_000, real.ceilings.dig("js_bytes", "max")
    assert_equal 1_048_576, real.ceilings.dig("total_bytes", "max")
  end

  # Alex McRitchie, 2026-12-30: console errors start at 0, not at today's count.
  def test_the_real_console_ceilings_are_zero_and_never_seeded
    real = UiBudget.load_config(UiBudget::CONFIG)
    %w[console_errors page_errors].each do |metric|
      assert_equal 0, real.ceilings.dig(metric, "max"), metric
      assert_equal false, real.ceilings.dig(metric, "seed"), metric
    end
    assert_equal 0, real.ceilings.dig("failed_requests", "max")
  end

  # The day-one promise: the numbers the baseline was recorded from pass under it.
  def test_the_real_baseline_holds_only_rows_the_real_config_judges
    real = UiBudget.load_config(UiBudget::CONFIG)
    held = UiBudget.load_baseline(UiBudget::BASELINE)
    refute_empty held, "config/ui_budget_baseline.yml holds nothing: every row past a ceiling would fail"
    urls = real.pages.map(&:url)
    held.each do |(url, width, metric), value|
      assert_includes urls, url
      assert_includes real.widths, width
      spec = real.ceilings.fetch(metric)
      assert UiBudget.past?(spec, value, spec["max"] || spec["min"]), "#{url} #{width} #{metric} is held within its ceiling"
    end
  end

  # ---- the ratchet ----

  HOME = "https://example.test/"

  # results_over.json has every metric past its ceiling on / at 390: js_bytes is 331,776.
  def held_at(value, metric = "js_bytes") = { [HOME, 390, metric] => value }
  def js_row(baseline, **metrics)
    doc = results("over")
    doc["results"][0]["metrics"].merge!(metrics.transform_keys(&:to_s))
    find(UiBudget.evaluate(config_with_slack, doc, baseline: baseline), HOME, 390, "js_bytes")
  end

  def config_with_slack
    config.tap do |c|
      c.ceilings["js_bytes"]["slack_pct"] = 5
      c.ceilings["axe_serious_critical"]["seed"] = false
    end
  end

  def test_a_row_at_its_baseline_is_held_and_passes
    row = js_row(held_at(331_776))
    assert_equal "held", row.verdict
    assert_equal "<= 250 KB, held at 324 KB", row.ceiling
    assert_equal 0, UiBudget.exit_code([row])
  end

  def test_the_ratchet_refuses_growth
    row = js_row(held_at(300_000))
    assert_equal "OVER", row.verdict
    assert_equal "<= 250 KB, held at 293 KB", row.ceiling
    assert_equal 1, UiBudget.exit_code([row])
  end

  def test_the_ratchet_accepts_a_drop
    assert_equal "held", js_row(held_at(400_000)).verdict
    assert_equal "ok", js_row(held_at(400_000), js_bytes: 200_000).verdict
  end

  def test_slack_absorbs_noise_and_nothing_more
    assert_equal "held", js_row(held_at(331_776), js_bytes: (331_776 * 1.05).floor).verdict
    assert_equal "OVER", js_row(held_at(331_776), js_bytes: (331_776 * 1.05).ceil + 1).verdict
  end

  def test_a_count_has_no_slack
    doc = results("over")
    rows = UiBudget.evaluate(config, doc, baseline: held_at(3, "axe_serious_critical"))
    assert_equal "held", find(rows, HOME, 390, "axe_serious_critical").verdict
    doc["results"][0]["metrics"]["axe_serious_critical"] = 4
    rows = UiBudget.evaluate(config, doc, baseline: held_at(3, "axe_serious_critical"))
    assert_equal "OVER", find(rows, HOME, 390, "axe_serious_critical").verdict
  end

  def test_a_min_ceiling_is_held_while_it_does_not_fall
    doc = results("over")
    doc["results"][0]["metrics"]["assets_cached_one_year_pct"] = 80.0
    held = held_at(80.0, "assets_cached_one_year_pct")
    assert_equal "held", find(UiBudget.evaluate(config, doc, baseline: held), HOME, 390, "assets_cached_one_year_pct").verdict
    doc["results"][0]["metrics"]["assets_cached_one_year_pct"] = 70.0
    assert_equal "OVER", find(UiBudget.evaluate(config, doc, baseline: held), HOME, 390, "assets_cached_one_year_pct").verdict
  end

  def test_a_baseline_never_excuses_a_row_within_its_ceiling_or_an_unmeasured_one
    assert_equal "ok", find(UiBudget.evaluate(config, results("under"), baseline: held_at(900_000)), HOME, 390, "js_bytes").verdict
    missing = UiBudget.evaluate(config, results("missing"), baseline: held_at(9, "axe_serious_critical"))
    assert_equal "MISSING", find(missing, HOME, 390, "axe_serious_critical").verdict
  end

  def test_one_console_error_is_over_and_a_page_without_the_metric_is_missing
    strict = config.tap { |c| c.ceilings["console_errors"] = { "label" => "console", "max" => 0, "seed" => false } }
    doc = results("under")
    assert_equal "MISSING", find(UiBudget.evaluate(strict, doc), HOME, 390, "console_errors").verdict
    doc["results"].each { |r| r["metrics"]["console_errors"] = 0 }
    assert_equal "ok", find(UiBudget.evaluate(strict, doc), HOME, 390, "console_errors").verdict
    doc["results"][0]["metrics"]["console_errors"] = 1
    rows = UiBudget.evaluate(strict, doc)
    assert_equal "OVER", find(rows, HOME, 390, "console_errors").verdict
    assert_equal 1, UiBudget.exit_code(rows)
    assert_empty UiBudget.rebaseline(strict, doc, {}, seed: true), "a console error is never seeded into the baseline"
  end

  # ---- record ----

  def test_seeding_holds_every_row_past_a_ceiling_and_then_the_same_numbers_pass
    seeded = UiBudget.rebaseline(config, results("over"), {}, seed: true)
    assert_equal UiBudget::METRICS.select { |m| config.ceilings.key?(m) }.sort, seeded.keys.map(&:last).sort
    again = UiBudget.evaluate(config, results("over"), baseline: seeded)
    assert_equal 0, UiBudget.exit_code(again)
    assert_equal 8, again.count { |r| r.verdict == "held" }
  end

  def test_a_seed_false_ceiling_is_never_seeded
    seeded = UiBudget.rebaseline(config_with_slack, results("over"), {}, seed: true)
    refute seeded.key?([HOME, 390, "axe_serious_critical"])
    assert seeded.key?([HOME, 390, "js_bytes"])
  end

  def test_record_without_seed_holds_nothing_new
    assert_empty UiBudget.rebaseline(config, results("over"), {})
  end

  def test_record_lowers_after_a_drop_and_never_raises
    lowered = UiBudget.rebaseline(config, results("over"), held_at(400_000))
    assert_equal 331_776, lowered[[HOME, 390, "js_bytes"]]
    grown = UiBudget.rebaseline(config, results("over"), held_at(300_000))
    assert_equal 300_000, grown[[HOME, 390, "js_bytes"]], "growth must not move the baseline up"
    grown_seeded = UiBudget.rebaseline(config, results("over"), held_at(300_000), seed: true)
    assert_equal 300_000, grown_seeded[[HOME, 390, "js_bytes"]], "--seed must not raise an entry either"
  end

  def test_record_drops_an_entry_once_the_row_is_within_its_ceiling
    assert_empty UiBudget.rebaseline(config, results("under"), held_at(400_000))
  end

  def test_record_keeps_the_entries_of_a_page_it_could_not_measure
    held = { ["https://example.test/login", 390, "js_bytes"] => 300_000, [HOME, 390, "axe_serious_critical"] => 2 }
    assert_equal held, UiBudget.rebaseline(config, results("missing"), held)
  end

  # ---- a baseline entry under an unknown metric ----

  def test_an_unknown_metric_in_the_baseline_is_named_and_judges_nothing
    held = held_at(331_776).merge([HOME, 390, "js_byte"] => 1, ["https://example.test/login", 390, "consle_errors"] => 9)
    assert_equal ["https://example.test/ 390 js_byte", "https://example.test/login 390 consle_errors"],
                 UiBudget.unknown_baseline_keys(config, held)
    assert_empty UiBudget.unknown_baseline_keys(config, held_at(331_776))
    assert_equal "held", find(UiBudget.evaluate(config, results("over"), baseline: held), HOME, 390, "js_bytes").verdict
  end

  # It crashed here: the page is MISSING, so its entries are kept, and the writer
  # sorted the unknown name by an index it does not have.
  def test_record_keeps_an_unknown_metric_and_writes_the_file
    held = { ["https://example.test/login", 390, "consle_errors"] => 9, ["https://example.test/login", 390, "js_bytes"] => 300_000 }
    kept = UiBudget.rebaseline(config, results("missing"), held)
    assert_equal held, kept
    Tempfile.create(%w[baseline .yml]) do |f|
      f.write(UiBudget.baseline_yaml(kept, "a test"))
      f.flush
      assert_equal held, UiBudget.load_baseline(f.path)
    end
    assert_equal({ [HOME, 390, "js_byte"] => 1 }, UiBudget.rebaseline(config, results("under"), { [HOME, 390, "js_byte"] => 1 }),
                 "kept on a measured page too")
  end

  def test_cli_warns_of_an_unknown_baseline_metric_by_name_and_still_judges
    Dir.mktmpdir do |dir|
      baseline = File.join(dir, "baseline.yml")
      File.write(baseline, UiBudget.baseline_yaml({ ["https://example.test/login", 390, "consle_errors"] => 9 }, "a test"))
      common = ["--config", File.join(FIXTURES, "config.yml"), "--baseline", baseline]
      [["--evaluate", 0, "results_under.json"], ["--record", 1, "results_missing.json"]].each do |mode, exit_status, file|
        out, err, status = run_bin(mode, File.join(FIXTURES, file), *common)
        assert_equal exit_status, status.exitstatus, "#{mode}: #{out}#{err}"
        assert_match(%r{holds https://example\.test/login 390 consle_errors, a metric}, err, mode)
        assert_match(/^ui-budget: \d+ over/, out, mode)
      end
      assert_equal 9, UiBudget.load_baseline(baseline)[["https://example.test/login", 390, "consle_errors"]]
    end
  end

  # ---- distinct counts, and one more measurement ----
  # The collector counts each distinct fault once (test/javascript/ui_budget_distinct_test.js:
  # nine identical failures count 1). Here: what the ratchet does with those counts.

  def runtime_config
    config.tap do |c|
      c.ceilings["console_errors"] = { "label" => "console", "max" => 0, "seed" => false }
      c.ceilings["failed_requests"] = { "label" => "failed", "max" => 0 }
    end
  end

  def runtime_doc(console:, failed:)
    results("under").tap do |doc|
      doc["results"].each { |r| r["metrics"].merge!("console_errors" => 0, "failed_requests" => 0) }
      doc["results"][0]["metrics"].merge!("console_errors" => console, "failed_requests" => failed)
    end
  end

  def test_one_held_fault_passes_however_often_it_repeats_and_a_second_distinct_fault_is_over
    held = { [HOME, 390, "console_errors"] => 1, [HOME, 390, "failed_requests"] => 1 }
    same = UiBudget.evaluate(runtime_config, runtime_doc(console: 1, failed: 1), baseline: held)
    assert_equal %w[held held], [find(same, HOME, 390, "console_errors"), find(same, HOME, 390, "failed_requests")].map(&:verdict)
    assert_equal 0, UiBudget.exit_code(same)

    second = UiBudget.evaluate(runtime_config, runtime_doc(console: 1, failed: 2), baseline: held)
    assert_equal "OVER", find(second, HOME, 390, "failed_requests").verdict
    assert_equal "<= 0, held at 1", find(second, HOME, 390, "failed_requests").ceiling
    assert_equal 1, UiBudget.exit_code(second)
  end

  def test_only_a_page_over_on_a_runtime_count_is_measured_again
    assert_empty UiBudget.remeasure_targets(rows("over")), "bytes, axe and images do not change on a second look"
    over = UiBudget.evaluate(runtime_config, runtime_doc(console: 0, failed: 1))
    assert_equal [HOME], UiBudget.remeasure_targets(over)
    held = UiBudget.evaluate(runtime_config, runtime_doc(console: 0, failed: 1), baseline: { [HOME, 390, "failed_requests"] => 1 })
    assert_empty UiBudget.remeasure_targets(held), "a held row is not OVER"
  end

  def test_the_second_measurement_is_the_one_judged_and_the_first_is_kept_for_the_report
    first = runtime_doc(console: 0, failed: 1)
    again = { "results" => [runtime_doc(console: 0, failed: 0)["results"][0]] }
    merged = UiBudget.merge_remeasure(first, again)

    assert_equal 4, merged["results"].size, "pages not measured again are untouched"
    assert_equal 1, merged["results"][0].dig("first_measure", "metrics", "failed_requests")
    assert_nil merged["results"][1]["first_measure"]
    assert_equal 0, UiBudget.exit_code(UiBudget.evaluate(runtime_config, merged)), "one transient failure does not redden the night"

    still = UiBudget.merge_remeasure(first, { "results" => [first["results"][0]] })
    assert_equal 1, UiBudget.exit_code(UiBudget.evaluate(runtime_config, still)), "a failure seen twice is OVER"
  end

  def test_the_baseline_file_round_trips
    seeded = UiBudget.rebaseline(config, results("over"), {}, seed: true)
    Tempfile.create(%w[baseline .yml]) do |f|
      f.write(UiBudget.baseline_yaml(seeded, "2026-12-30 from a test"))
      f.flush
      assert_equal seeded, UiBudget.load_baseline(f.path)
    end
    assert_empty UiBudget.load_baseline("/nonexistent/baseline.yml")
  end

  def test_a_ceiling_with_an_unknown_scope_is_refused
    bad = File.read(File.join(FIXTURES, "config.yml")).sub("applies_to: not_sign_in", "applies_to: nowhere")
    Tempfile.create(%w[ui_budget .yml]) do |f|
      f.write(bad)
      f.flush
      assert_raises(UiBudget::Error) { UiBudget.load_config(f.path) }
    end
  end

  # ---- the CLI ----

  # Every CLI test names a baseline, so the real one never judges a fixture.
  NO_BASELINE = ["--baseline", "/nonexistent/baseline.yml"].freeze
  def run_bin(*args) = Open3.capture3("ruby", BIN, *args, *(args.include?("--baseline") || args.empty? ? [] : NO_BASELINE))

  def test_cli_evaluate_exits_zero_when_under
    out, _err, status = run_bin("--evaluate", File.join(FIXTURES, "results_under.json"), "--config", File.join(FIXTURES, "config.yml"))
    assert_equal 0, status.exitstatus, out
    assert_match(/ui-budget: 0 over, 0 missing/, out)
  end

  def test_cli_evaluate_exits_one_when_over_with_no_baseline
    out, _err, status = run_bin("--evaluate", File.join(FIXTURES, "results_over.json"), "--config", File.join(FIXTURES, "config.yml"))
    assert_equal 1, status.exitstatus, out
    assert_match(/ui-budget: 8 over, 0 missing/, out)
    assert_match(/\bOVER\z/, out.lines.grep(/OVER/).first.to_s.strip, "the OVER rows stay in the log")
  end

  # The whole ratchet through the CLI: seed, pass, grow, fail, and a record that raises nothing.
  def test_cli_record_seeds_a_baseline_that_then_gates_growth
    Dir.mktmpdir do |dir|
      baseline = File.join(dir, "baseline.yml")
      common = ["--config", File.join(FIXTURES, "config.yml"), "--baseline", baseline]
      over = File.join(FIXTURES, "results_over.json")

      out, _err, status = run_bin("--record", over, "--seed", *common)
      assert_equal 0, status.exitstatus, out
      assert_match(/8 held \(8 changed\)/, out)
      assert_match(/ui-budget: 0 over, 0 missing, 8 held/, out)

      out, _err, status = run_bin("--evaluate", over, *common)
      assert_equal 0, status.exitstatus, out

      grown = JSON.parse(File.read(over))
      grown["results"][0]["metrics"]["axe_serious_critical"] += 1
      grown_path = File.join(dir, "grown.json")
      File.write(grown_path, JSON.generate(grown))
      out, _err, status = run_bin("--evaluate", grown_path, *common)
      assert_equal 1, status.exitstatus, out
      assert_match(/ui-budget: 1 over, 0 missing, 7 held/, out)

      before = File.read(baseline)
      out, _err, status = run_bin("--record", grown_path, *common)
      assert_equal 1, status.exitstatus, "a record cannot turn growth green: #{out}"
      assert_equal YAML.safe_load(before)["held"], YAML.safe_load_file(baseline)["held"]
    end
  end

  def test_cli_seed_without_record_runs_nothing
    _out, err, status = run_bin("--evaluate", File.join(FIXTURES, "results_over.json"), "--seed", "--config", File.join(FIXTURES, "config.yml"))
    assert_equal 2, status.exitstatus
    assert_match(/NOTHING ran/, err)
  end

  def test_cli_evaluate_exits_one_when_a_page_went_unmeasured
    out, _err, status = run_bin("--evaluate", File.join(FIXTURES, "results_missing.json"), "--config", File.join(FIXTURES, "config.yml"))
    assert_equal 1, status.exitstatus, out
    assert_match(/ui-budget: 0 over, 4 missing/, out)
  end

  def test_cli_evaluate_exits_one_when_over_and_missing_together
    over = JSON.parse(File.read(File.join(FIXTURES, "results_over.json")))
    Dir.mktmpdir do |dir|
      path = File.join(dir, "both.json")
      # Keep only the over page at 390: it stays OVER, every other page goes MISSING.
      File.write(path, JSON.generate(over.merge("results" => over["results"].first(1))))
      out, _err, status = run_bin("--evaluate", path, "--config", File.join(FIXTURES, "config.yml"))
      assert_match(/ui-budget: 8 over, [1-9]\d* missing/, out)
      assert_equal 1, status.exitstatus, out
    end
  end

  def test_cli_exits_two_when_the_results_file_is_unreadable
    _out, _err, status = run_bin("--evaluate", "/nonexistent/results.json", "--config", File.join(FIXTURES, "config.yml"))
    assert_equal 2, status.exitstatus
  end

  def test_cli_writes_the_markdown_summary
    Dir.mktmpdir do |dir|
      summary = File.join(dir, "summary.md")
      run_bin("--evaluate", File.join(FIXTURES, "results_over.json"), "--config", File.join(FIXTURES, "config.yml"), "--summary", summary)
      assert_match(/\| OVER \|/, File.read(summary))
    end
  end

  def test_cli_refuses_both_modes_or_neither
    [[], ["--collect", "--evaluate", "x.json"], ["--evaluate", "x.json", "--record", "x.json"]].each do |args|
      _out, _err, status = run_bin(*args)
      assert_equal 2, status.exitstatus, args.inspect
    end
  end

  def test_cli_help_runs_nothing
    out, _err, status = run_bin("--collect", "--help")
    assert_equal 0, status.exitstatus
    assert_match(/usage: bin\/ui-budget/, out)
  end
end
