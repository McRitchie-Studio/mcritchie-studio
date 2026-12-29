# frozen_string_literal: true

require "test_helper"
require_relative "../../bin/lib/doc_budget"

# The ratchet's rules, each on a small tree built for the case. The live tree is held
# by test/docs/doc_budget_test.rb.
class DocBudgetLibTest < ActiveSupport::TestCase
  CONFIG = {
    "tree_total" => 30,
    "kinds" => { "sop" => 10, "dream" => 5 },
    "path_kinds" => { "docs/agents/dreams/**/*.md" => "dream" },
    "over_budget" => { "docs/agents/big.md" => 20 }
  }.freeze

  def page(root, rel, lines, kind: "sop")
    path = File.join(root, "docs/agents", rel)
    FileUtils.mkdir_p(File.dirname(path))
    head = kind ? ["# Page", "<!-- kind: #{kind} -->"] : ["# Page"]
    File.write(path, (head + Array.new(lines - head.size, "text")).join("\n") << "\n")
  end

  def tree(big: 20, small: 10)
    Dir.mktmpdir("doc-budget") do |root|
      page(root, "big.md", big)
      page(root, "small.md", small)
      yield root
    end
  end

  def problems(root, config = CONFIG) = DocBudget.problems(root, config)

  test "[unit] a tree at its recorded sizes holds" do
    tree { |root| assert_empty problems(root) }
  end

  test "[unit] a recorded page that grows by one line fails" do
    tree(big: 21, small: 9) do |root|
      assert_equal ["docs/agents/big.md grew to 21 lines, past its recorded size of 20. Cut what you added."],
                   problems(root)
    end
  end

  test "[unit] a page with no record fails once it passes its kind's cap" do
    tree(big: 19, small: 11) do |root|
      found = problems(root, CONFIG.merge("over_budget" => { "docs/agents/big.md" => 19 }))

      assert_equal 1, found.size
      assert_match "small.md is 11 lines, over the 10-line cap for a sop page", found.first
    end
  end

  test "[unit] the tree total fails on growth that every page cap allows" do
    tree(small: 5) do |root|
      page(root, "new.md", 10)

      assert_equal 1, problems(root).size
      assert_match "docs/agents is 35 lines, over its recorded total of 30. Cut 5 lines", problems(root).first
    end
  end

  test "[unit] a page with no kind, an unknown kind or a late kind line fails" do
    tree do |root|
      page(root, "small.md", 10, kind: nil)
      assert_match "small.md declares no kind", problems(root).first

      page(root, "small.md", 10, kind: "essay")
      assert_match "small.md declares the unknown kind `essay`", problems(root).first

      late = Array.new(DocBudget::KIND_WITHIN, "text") + ["<!-- kind: sop -->"]
      File.write(File.join(root, "docs/agents/small.md"), late.join("\n"))
      assert_match "small.md declares no kind", problems(root).first
    end
  end

  test "[unit] front matter does not count against the kind line's place" do
    tree(small: 5) do |root|
      front = ["---"] + Array.new(40, "key: value") + ["---", "<!-- kind: sop -->", "text"]
      File.write(File.join(root, "docs/agents/small.md"), front.join("\n"))

      assert_equal "sop", DocBudget.kind_of(root, "docs/agents/small.md", CONFIG)
    end
  end

  test "[unit] a path_kinds glob names the kind of a page that carries no kind line" do
    tree(small: 5) do |root|
      page(root, "dreams/carl/one.md", 5, kind: nil)

      assert_empty problems(root)
      page(root, "dreams/carl/one.md", 6, kind: nil)
      assert_match "one.md is 6 lines, over the 5-line cap for a dream page", problems(root).first
    end
  end

  test "[unit] a recorded page that shrank fails until its record is lowered" do
    tree(big: 15) do |root|
      assert_match "big.md shrank to 15 lines (recorded 20). Lower the record: bin/doc-budget record", problems(root).first

      lowered = DocBudget.lowered(root, CONFIG)

      assert_equal({ "docs/agents/big.md" => 15 }, lowered.fetch("over_budget"))
      assert_equal 25, lowered.fetch("tree_total")
      assert_empty problems(root, lowered)
    end
  end

  test "[unit] lowering drops the record of a page that fits its cap or is gone" do
    tree(big: 10) do |root|
      assert_match "big.md is recorded at 20 lines but fits its 10-line cap", problems(root).first
      assert_empty DocBudget.lowered(root, CONFIG).fetch("over_budget")

      FileUtils.rm(File.join(root, "docs/agents/big.md"))
      assert_match "big.md is recorded in config/doc_budgets.yml but is not a page", problems(root).first
      assert_empty DocBudget.lowered(root, CONFIG).fetch("over_budget")
    end
  end

  test "[unit] lowering never raises a number, so growth still fails after it" do
    tree(big: 25, small: 11) do |root|
      lowered = DocBudget.lowered(root, CONFIG)

      assert_equal CONFIG.slice("over_budget", "tree_total"), lowered.slice("over_budget", "tree_total")
      assert_equal 3, problems(root, lowered).size
    end
  end

  test "[unit] the baseline records every page over its cap and the tree total" do
    tree(big: 25, small: 11) do |root|
      baseline = DocBudget.baseline(root, CONFIG)

      assert_equal({ "docs/agents/big.md" => 25, "docs/agents/small.md" => 11 }, baseline.fetch("over_budget"))
      assert_equal 36, baseline.fetch("tree_total")
      assert_empty problems(root, baseline)
    end
  end

  test "[unit] the written config reads back as the same budget" do
    tree do |root|
      FileUtils.mkdir_p(File.join(root, "config"))
      DocBudget.write!(root, CONFIG)

      assert_equal CONFIG, DocBudget.load(root)
      assert File.read(File.join(root, DocBudget::CONFIG_PATH)).start_with?("# The doc budget")
    end
  end
end
