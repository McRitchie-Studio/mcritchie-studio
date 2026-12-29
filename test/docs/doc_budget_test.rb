# frozen_string_literal: true

require "test_helper"
require "open3"
require_relative "../../bin/lib/doc_budget"

# THE DOC BUDGET. Every page under docs/agents names its kind, a kind has a line cap
# (config/doc_budgets.yml), a page over its cap may only shrink, and the tree may only
# shrink. Without this, a page cut to its cap grows back one six-line edit at a time.
# The rules are unit-tested in test/lib/doc_budget_test.rb.
class DocBudgetTest < ActiveSupport::TestCase
  ROOT = Rails.root.to_s
  CONFIG = DocBudget.load(ROOT).freeze

  test "[integration] no page under docs/agents broke its budget, and the tree did not grow" do
    problems = DocBudget.problems(ROOT)

    assert_empty problems, "the doc budget is broken:\n  #{problems.join("\n  ")}\n" \
                           "Cut the page. No number in #{DocBudget::CONFIG_PATH} may rise in a pull request."
  end

  test "[unit] every budgeted page in the tree names a known kind" do
    pages = DocBudget.pages(ROOT, CONFIG)

    assert_operator pages.size, :>=, 200
    unknown = pages.reject { |_rel, page| CONFIG.fetch("kinds").key?(page.kind) }.keys
    assert_empty unknown, "these pages name no known kind: #{unknown.join(", ")}"
  end

  # Not inert: one line added to a page of the live tree that is over its cap turns
  # the check red, for the page and for the tree.
  test "[integration] the live budget goes red when a page over its cap grows by one line" do
    live = DocBudget.pages(ROOT, CONFIG)
    rel, page = DocBudget.over_cap(live, CONFIG).first

    Dir.mktmpdir("doc-budget-live") do |root|
      FileUtils.cp_r(File.join(ROOT, "docs"), root)
      File.write(File.join(root, rel), "one more line\n", mode: "a")

      problems = DocBudget.problems(root, CONFIG, { pages: live, config: CONFIG })

      assert_equal 2, problems.size, problems.join("\n")
      assert_match "#{rel} grew to #{page.lines + 1} lines, past its #{page.lines} at the merge base", problems.first
      assert_equal "docs/agents grew by 1 line since the merge base. To add a line, cut a line.", problems.last
    end
  end

  test "[integration] bin/doc-budget exits 0 on the live tree" do
    out, err, status = Open3.capture3(Rails.root.join("bin/doc-budget").to_s)

    assert status.success?, err
    assert_match(/\Adoc budget holds: \d+ pages, \d+ lines/, out)
  end

  # The caps came with the card Alex McRitchie approved. Raising one takes an edit here too.
  test "[unit] the caps per kind are the approved ones" do
    assert_equal({ "map" => 200, "sop" => 200, "reference" => 300, "soul" => 120, "design" => 300, "record" => 150 },
                 CONFIG.fetch("kinds"))
  end
end
