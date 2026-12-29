# frozen_string_literal: true

require "test_helper"
require "open3"
require_relative "../../bin/lib/doc_budget"

# THE DOC BUDGET. Every page under docs/agents names its kind, a kind has a line cap,
# and a page already over its cap may only shrink (config/doc_budgets.yml). The tree
# total may only shrink too. Without this, a page cut to its cap grows back one
# six-line edit at a time. The rules are unit-tested in test/lib/doc_budget_test.rb.
class DocBudgetTest < ActiveSupport::TestCase
  ROOT = Rails.root.to_s

  test "[integration] no page under docs/agents is over its budget, and the tree did not grow" do
    problems = DocBudget.problems(ROOT)

    assert_empty problems, "the doc budget is broken:\n  #{problems.join("\n  ")}\n" \
                           "Cut the page; do not raise a number in #{DocBudget::CONFIG_PATH} without Alex McRitchie's ruling."
  end

  # Not inert: one line added to a recorded page of the live tree turns the check red.
  test "[integration] the live budget goes red when a recorded page grows by one line" do
    rel, recorded = DocBudget.load(ROOT).fetch("over_budget").first

    Dir.mktmpdir("doc-budget-live") do |root|
      FileUtils.mkdir_p(File.join(root, "config"))
      FileUtils.cp_r(File.join(ROOT, "docs"), root)
      FileUtils.cp(File.join(ROOT, DocBudget::CONFIG_PATH), File.join(root, DocBudget::CONFIG_PATH))
      File.write(File.join(root, rel), "one more line\n", mode: "a")

      problems = DocBudget.problems(root)

      assert_includes problems, "#{rel} grew to #{recorded + 1} lines, past its recorded size of #{recorded}. Cut what you added."
      assert(problems.any? { |line| line.start_with?("#{DocBudget::TREE} is ") }, "the tree total did not go red")
    end
  end

  test "[integration] bin/doc-budget exits 0 on the live tree" do
    out, err, status = Open3.capture3(Rails.root.join("bin/doc-budget").to_s)

    assert status.success?, err
    assert_match(/\Adoc budget holds: \d+ pages, \d+ lines/, out)
  end

  # The caps came with the card Alex McRitchie approved. Raising one takes an edit here too.
  test "[unit] the caps per kind are the ruled ones" do
    assert_equal({ "map" => 200, "sop" => 200, "reference" => 300, "soul" => 120, "design" => 300,
                   "record" => 150, "dream" => 40 }, DocBudget.load(ROOT).fetch("kinds"))
  end
end
