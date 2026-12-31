# frozen_string_literal: true

require "json"
require "uri"
require "yaml"

# UiBudget — the evaluator half of bin/ui-budget. It reads the collector's JSON
# (bin/lib/ui_budget/collect.cjs) and config/ui_budget.yml, and turns each page,
# width and ceiling into one row with a verdict:
#
#   ok       within the ceiling
#   held     past the ceiling, but no worse than its recorded baseline
#   OVER     past the ceiling and past its baseline, or past it with no baseline
#   n/a      nothing to judge (no rendered image, no /assets/ request)
#   MISSING  the page, or a metric the ceiling needs, was never measured
#
# A RATCHET (Alex McRitchie's ruling, 2026-12-30; the idea of bin/doc-budget). The
# ceilings are the targets. A page that was already past one on the day the
# baseline was measured is `held` at that number (config/ui_budget_baseline.yml)
# and may only shrink: growth past the held number, plus the ceiling's
# `slack_pct` for run-to-run noise, is OVER. `record` lowers held numbers after a
# drop and never raises one; a raise is a hand edit a reviewer sees. A ceiling
# with `seed: false` (console and page errors) starts at its ceiling: `record
# --seed` never holds a row for it, so an entry is always a hand edit.
#
# DISTINCT COUNTS. Console errors, page errors and failed requests are counted
# once per distinct fault (bin/lib/ui_budget/distinct.cjs), so a page that fails
# once per row of its data does not go OVER when the data grows. The raw totals
# stay in each result's `detail.raw_totals`.
#
# OVER AND MISSING FAIL (exit 1). MISSING means the MEASUREMENT failed: a host
# that is down, a page that 404s, an axe pass that never ran. A report that could
# not measure must not read as a clean night.
#
# A ceiling may be scoped (`applies_to`): `landing_phone` judges only landing
# pages at a phone width, `not_sign_in` skips sign-in flows. An out-of-scope
# ceiling produces no row at all.
#
# Unit tests: test/lib/ui_budget_test.rb
module UiBudget
  class Error < StandardError; end

  ROOT = File.expand_path("../..", __dir__)
  CONFIG = File.join(ROOT, "config/ui_budget.yml")
  BASELINE = File.join(ROOT, "config/ui_budget_baseline.yml")
  COLLECTOR = File.join(ROOT, "bin/lib/ui_budget/collect.cjs")

  # The ceilings, in the order the table prints them, and how each prints.
  UNITS = {
    "console_errors" => :count,
    "page_errors" => :count,
    "failed_requests" => :count,
    "axe_serious_critical" => :count,
    "js_bytes" => :bytes,
    "third_party_js_bytes" => :bytes,
    "total_bytes" => :bytes,
    "largest_image_ratio" => :ratio,
    "html_raw_bytes" => :bytes,
    "css_bytes" => :bytes,
    "assets_cached_one_year_pct" => :percent
  }.freeze
  METRICS = UNITS.keys.freeze
  # A fault that can be a single transient answer; a page OVER on one of these
  # is measured once more before the verdict stands.
  RUNTIME_COUNTS = %w[console_errors page_errors failed_requests].freeze
  # A null here means there was nothing to measure, not that measuring failed.
  NULLABLE = %w[largest_image_ratio assets_cached_one_year_pct].freeze
  SCOPES = %w[landing_phone not_sign_in].freeze
  PHONE_MAX_WIDTH = 767

  Page = Struct.new(:app, :url, :landing, :sign_in, keyword_init: true)
  Config = Struct.new(:widths, :ceilings, :pages, keyword_init: true)
  Row = Struct.new(:page, :width, :metric, :value, :ceiling, :verdict, :raw, keyword_init: true)

  module_function

  def load_config(path = CONFIG)
    doc = YAML.safe_load_file(path)
    ceilings = doc.fetch("ceilings")
    unknown = ceilings.keys - METRICS
    raise Error, "#{path}: unknown ceiling(s) #{unknown.join(', ')}" if unknown.any?

    ceilings.each do |metric, spec|
      raise Error, "#{path}: #{metric} needs exactly one of max or min" unless spec.key?("max") ^ spec.key?("min")
      scope = spec["applies_to"]
      raise Error, "#{path}: #{metric} applies_to #{scope.inspect} is not one of #{SCOPES.join(', ')}" if scope && !SCOPES.include?(scope)
      slack = spec.fetch("slack_pct", 0)
      raise Error, "#{path}: #{metric} slack_pct must be a number from 0 to 25" unless slack.is_a?(Numeric) && slack.between?(0, 25)
    end

    pages = doc.fetch("apps").flat_map do |app, spec|
      host = spec.fetch("host").chomp("/")
      spec.fetch("pages").map do |page|
        Page.new(app: app, url: host + page.fetch("path"), landing: page["landing"] == true, sign_in: page["sign_in"] == true)
      end
    end
    Config.new(widths: doc.fetch("widths").map(&:to_i), ceilings: ceilings, pages: pages)
  end

  def select_pages(config, only: nil)
    return config.pages unless only

    picked = config.pages.select { |p| p.url == only }
    raise Error, "#{only} is not in the config; add it to config/ui_budget.yml first" if picked.empty?
    picked
  end

  # The held numbers, keyed [url, width, metric]. No file means nothing is held.
  def load_baseline(path = BASELINE)
    return {} unless File.exist?(path)

    (YAML.safe_load_file(path) || {}).fetch("held", {}).each_with_object({}) do |(url, widths), out|
      widths.each { |width, metrics| metrics.each { |metric, value| out[[url, width.to_i, metric]] = value } }
    end
  end

  # Baseline entries under a metric name the config does not judge (a typo, or a
  # ceiling since removed), as "<url> <width> <metric>". They hold nothing.
  def unknown_baseline_keys(config, baseline)
    baseline.keys.reject { |(_, _, metric)| config.ceilings.key?(metric) }.map { |key| key.join(" ") }.sort
  end

  # The pages to measure once more: those OVER on a runtime count.
  def remeasure_targets(rows)
    rows.select { |r| r.verdict == "OVER" && RUNTIME_COUNTS.include?(r.metric) }.map(&:page).uniq
  end

  # `doc` with each result `again` measured put in place of the first one, which
  # is kept under the new result's `first_measure` for the report.
  def merge_remeasure(doc, again)
    fresh = (again["results"] || []).to_h { |r| [[r["url"], r["width"].to_i], r] }
    results = (doc["results"] || []).map do |first|
      second = fresh[[first["url"], first["width"].to_i]]
      next first unless second

      second.merge("first_measure" => first.slice("status", "error", "metrics"))
    end
    doc.merge("results" => results)
  end

  def evaluate(config, doc, only: nil, baseline: {})
    measured = (doc["results"] || []).to_h { |r| [[r["url"], r["width"].to_i], r] }
    select_pages(config, only: only).flat_map do |page|
      config.widths.flat_map do |width|
        result = measured[[page.url, width]]
        next [missing_page(page, width, "no result")] if result.nil?
        next [missing_page(page, width, result["error"].to_s)] if result["error"]

        judge_page(config, page, width, result.fetch("metrics", {}), baseline)
      end
    end
  end

  def missing_page(page, width, why)
    Row.new(page: page.url, width: width, metric: "page", value: why, ceiling: "measured", verdict: "MISSING")
  end

  def judge_page(config, page, width, metrics, baseline = {})
    METRICS.filter_map do |metric|
      spec = config.ceilings[metric]
      next unless spec && applies?(spec["applies_to"], page, width)

      judge(page, width, metric, spec, metrics, baseline[[page.url, width, metric]])
    end
  end

  def applies?(scope, page, width)
    case scope
    when nil then true
    when "landing_phone" then page.landing && width <= PHONE_MAX_WIDTH
    when "not_sign_in" then !page.sign_in
    end
  end

  def judge(page, width, metric, spec, metrics, held = nil)
    limit = spec["max"] || spec["min"]
    ceiling = "#{spec.key?('max') ? '<=' : '>='} #{format_value(metric, limit)}"
    value = metrics[metric]
    verdict =
      if !metrics.key?(metric) || (value.nil? && !NULLABLE.include?(metric)) then "MISSING"
      elsif value.nil? then "n/a"
      elsif !past?(spec, value, limit) then "ok"
      elsif held && !past?(spec, value, with_slack(spec, held)) then "held"
      else "OVER"
      end
    ceiling += ", held at #{format_value(metric, held)}" if held && %w[held OVER].include?(verdict)
    shown = value.nil? ? "-" : format_value(metric, value)
    Row.new(page: page.url, width: width, metric: metric, value: shown, ceiling: ceiling, verdict: verdict, raw: value)
  end

  def past?(spec, value, limit) = spec.key?("max") ? value > limit : value < limit

  # The held number widened by the ceiling's slack: a byte count moves a little
  # from one night to the next with no change behind it.
  def with_slack(spec, held)
    slack = spec.fetch("slack_pct", 0) / 100.0
    spec.key?("max") ? held * (1 + slack) : held * (1 - slack)
  end

  # The baseline after a measurement. A held number moves only toward its
  # ceiling: a drop lowers it, a row back within the ceiling loses its entry,
  # growth changes nothing. `seed` also holds rows that are past a ceiling with no
  # entry yet (the first baseline, or a new page), except under a `seed: false`
  # ceiling; without it they stay OVER.
  # An unmeasured row keeps the entry it had, and so does an entry under a metric
  # name the config does not judge (the CLI warns of each by name).
  def rebaseline(config, doc, baseline, seed: false)
    rows = evaluate(config, doc, baseline: baseline)
    kept = rows.select { |r| r.metric == "page" }.flat_map do |r|
      baseline.select { |(url, width, _), _| url == r.page && width == r.width }.to_a
    end
    unknown = baseline.reject { |(_, _, metric), _| config.ceilings.key?(metric) }
    rows.each_with_object(unknown.merge(kept.to_h)) do |row, out|
      key = [row.page, row.width, row.metric]
      spec = config.ceilings[row.metric]
      next if spec.nil?

      was = baseline[key]
      case row.verdict
      when "MISSING" then out[key] = was if was
      when "held" then out[key] = spec.key?("max") ? [was, row.raw].min : [was, row.raw].max
      when "OVER" then out[key] = was || row.raw if was || (seed && spec["seed"] != false)
      end
    end
  end

  def baseline_yaml(baseline, note)
    held = baseline.sort_by { |(url, width, metric), _| [url, width, METRICS.index(metric) || METRICS.size, metric] }
      .each_with_object({}) { |((url, width, metric), value), out| ((out[url] ||= {})[width] ||= {})[metric] = value }
    header = "# UI budget baseline: the numbers bin/ui-budget holds each page to where it is\n" \
             "# past a ceiling in config/ui_budget.yml. Written by `bin/ui-budget --record`; a\n" \
             "# number here only goes down. Raising one is a hand edit a reviewer sees.\n"
    header + YAML.dump({ "recorded" => note, "held" => held }).sub(/\A---\n/, "")
  end

  def format_value(metric, value)
    case UNITS.fetch(metric)
    when :bytes then "#{(value / 1024.0).round} KB"
    when :ratio then format("%.2fx", value)
    when :percent then value.is_a?(Integer) ? "#{value}%" : format("%.1f%%", value)
    else value.to_s
    end
  end

  def over?(rows) = rows.any? { |r| r.verdict == "OVER" }
  def missing?(rows) = rows.any? { |r| r.verdict == "MISSING" }

  # The CLI's exit status for a judged run: 1 when a row grew past its ceiling and
  # its baseline, or anything went unmeasured; else 0. A held row passes.
  def exit_code(rows) = over?(rows) || missing?(rows) ? 1 : 0

  COLUMNS = %i[page width metric value ceiling verdict].freeze

  def verdict_line(rows)
    tally = rows.map(&:verdict).tally
    pages = rows.map { |r| [r.page, r.width] }.uniq.size
    "ui-budget: #{tally.fetch('OVER', 0)} over, #{tally.fetch('MISSING', 0)} missing, " \
      "#{tally.fetch('held', 0)} held, #{tally.fetch('ok', 0)} ok across #{pages} page-width(s)"
  end

  def table(rows)
    cells = [COLUMNS.map(&:to_s)] + rows.map { |r| COLUMNS.map { |c| r[c].to_s } }
    widths = COLUMNS.each_index.map { |i| cells.map { |row| row[i].length }.max }
    lines = cells.map { |row| row.each_with_index.map { |cell, i| cell.ljust(widths[i]) }.join("  ").rstrip }
    (lines + ["", verdict_line(rows)]).join("\n") + "\n"
  end

  def markdown(rows)
    head = "| #{COLUMNS.join(' | ')} |\n|#{COLUMNS.map { '---' }.join('|')}|\n"
    body = rows.map { |r| "| #{COLUMNS.map { |c| r[c].to_s.gsub('|', '\|') }.join(' | ')} |\n" }.join
    "## UI budget\n\n#{verdict_line(rows)}\n\n#{head}#{body}"
  end
end
