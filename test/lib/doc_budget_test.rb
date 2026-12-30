# frozen_string_literal: true

require "test_helper"
require_relative "../../bin/lib/doc_budget"

# The ratchet's rules, each on a small tree built for the case and compared with a
# base built the same way. The live tree is held by test/docs/doc_budget_test.rb.
class DocBudgetLibTest < ActiveSupport::TestCase
  CONFIG = {
    "tree_total" => 40,
    "kinds" => { "sop" => 10, "soul" => 5 },
    "path_kinds" => { "docs/agents/domains/*.md" => "soul" },
    "outside_budget" => ["docs/agents/dreams/**/*.md"]
  }.freeze

  def body(lines, kind: "sop")
    head = kind ? ["# Page", "<!-- kind: #{kind} -->"] : ["# Page"]
    (head + Array.new(lines + (kind ? 1 : 0) - head.size, "text")).join("\n") << "\n"
  end

  def write(root, rel, text)
    path = File.join(root, "docs/agents", rel)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # A tree with big.md (20 lines, over the sop cap) and small.md (8 lines), and the
  # base read from it before the block changes anything.
  def tree(config = CONFIG)
    Dir.mktmpdir("doc-budget") do |root|
      write(root, "big.md", body(20))
      write(root, "small.md", body(8))
      yield root, { pages: DocBudget.pages(root, config), config: config }
    end
  end

  def problems(root, base, config = CONFIG) = DocBudget.problems(root, config, base)

  test "[unit] an unchanged tree holds, and the kind line is not counted" do
    tree do |root, base|
      assert_empty problems(root, base)
      assert_equal 28, DocBudget.total(base[:pages])
      assert_equal %w[docs/agents/big.md], DocBudget.over_cap(base[:pages], CONFIG).keys
    end
  end

  test "[unit] a page over its cap fails when it grows by one line" do
    tree do |root, base|
      write(root, "big.md", body(21))
      write(root, "small.md", body(7))

      assert_equal ["docs/agents/big.md grew to 21 lines, past its 20 at the merge base. It is over the 10-line cap " \
                    "for a sop page, so it may only shrink. Cut what you added."], problems(root, base)
    end
  end

  test "[unit] a page over its cap may shrink, and the smaller size is the next base" do
    tree do |root, base|
      write(root, "big.md", body(15))
      assert_empty problems(root, base)

      shrunk = { pages: DocBudget.pages(root, CONFIG), config: CONFIG }
      write(root, "big.md", body(16))
      write(root, "small.md", body(7))
      assert_match "big.md grew to 16 lines, past its 15 at the merge base", problems(root, shrunk).first
    end
  end

  test "[unit] a page under its cap may grow to the cap and no further" do
    tree do |root, base|
      write(root, "big.md", body(17))
      write(root, "small.md", body(10))
      assert_empty problems(root, base)

      write(root, "small.md", body(11))
      assert_equal ["docs/agents/small.md is 11 lines, over the 10-line cap for a sop page. Cut it, or split it."],
                   problems(root, base)
    end
  end

  test "[unit] a new page must fit its cap" do
    tree do |root, base|
      write(root, "big.md", body(5))
      write(root, "new.md", body(11))

      assert_equal ["docs/agents/new.md is 11 lines, over the 10-line cap for a sop page. Cut it, or split it."],
                   problems(root, base)
    end
  end

  test "[unit] the tree fails on growth that every page cap allows" do
    tree do |root, base|
      write(root, "new.md", body(3))

      assert_equal ["docs/agents grew by 3 lines since the merge base. To add a line, cut a line."], problems(root, base)
    end
  end

  test "[unit] the tree fails over the recorded tree_total" do
    tree do |root, base|
      assert_equal ["docs/agents is 28 lines, over the tree_total of 27 in config/doc_budgets.yml."],
                   problems(root, base, CONFIG.merge("tree_total" => 27))
    end
  end

  test "[unit] a new or edited page with no kind, an unknown kind or a late kind line fails" do
    tree do |root, base|
      write(root, "small.md", body(7, kind: nil))
      assert_match "small.md declares no kind", problems(root, base).first

      write(root, "small.md", body(8, kind: "essay"))
      assert_match "small.md declares the unknown kind `essay`", problems(root, base).first

      late = Array.new(DocBudget::KIND_WITHIN, "text") + ["<!-- kind: sop -->"]
      write(root, "small.md", late.first(8).join("\n"))
      write(root, "new.md", late.join("\n"))
      write(root, "big.md", body(1))
      assert_equal 2, problems(root, base).grep(/declares no kind/).size
    end
  end

  # A pull request in flight when the budget landed can merge a page with no kind line.
  test "[unit] a page with no kind line at the merge base is held to one at its next edit" do
    tree do |root, _base|
      write(root, "small.md", body(8, kind: nil))
      merged = { pages: DocBudget.pages(root, CONFIG), config: CONFIG }
      assert_empty problems(root, merged)

      write(root, "small.md", body(8, kind: nil).sub("text", "edit"))
      assert_match "small.md declares no kind", problems(root, merged).first
    end
  end

  test "[unit] front matter does not count against the kind line's place" do
    front = (["---"] + Array.new(40, "key: value") + ["---", "<!-- kind: sop -->", "text"]).join("\n")

    assert_equal "sop", DocBudget.page("docs/agents/a.md", front, CONFIG).kind
    assert_equal 43, DocBudget.page("docs/agents/a.md", front, CONFIG).lines
  end

  test "[unit] a path_kinds glob names the kind of a page that carries no kind line" do
    tree do |root, base|
      write(root, "big.md", body(10))
      write(root, "domains/hub.md", body(5, kind: nil))
      assert_empty problems(root, base)

      write(root, "domains/hub.md", body(6, kind: nil))
      assert_match "hub.md is 6 lines, over the 5-line cap for a soul page", problems(root, base).first
    end
  end

  test "[unit] a page outside the budget is not counted or checked" do
    tree do |root, base|
      write(root, "dreams/carl/one.md", body(500, kind: nil))
      write(root, "notes.txt", "x\n" * 500)

      assert_empty problems(root, base)
      assert_equal 28, DocBudget.total(DocBudget.pages(root, CONFIG))
    end
  end

  test "[unit] a diff that raises a cap or tree_total above the merge base's fails" do
    tree do |root, base|
      assert_equal ["the sop cap rose above the merge base's in config/doc_budgets.yml"],
                   problems(root, base, CONFIG.merge("kinds" => { "sop" => 11, "soul" => 4 }))
      assert_equal ["the soul cap rose above the merge base's in config/doc_budgets.yml"],
                   problems(root, base, CONFIG.merge("kinds" => { "sop" => 10 }))
      assert_equal ["tree_total rose above the merge base's in config/doc_budgets.yml"],
                   problems(root, base, CONFIG.merge("tree_total" => 41))
      assert_empty problems(root, base, CONFIG.merge("tree_total" => 28))
    end
  end

  test "[unit] with no merge base the check fails closed" do
    tree do |root, _base|
      assert_equal ["no merge base with origin/accepted, so the doc budget has no baseline"], problems(root, nil)
    end
  end

  test "[unit] record lowers tree_total to the tree and never raises it" do
    tree do |root, _base|
      FileUtils.mkdir_p(File.join(root, "config"))
      File.write(File.join(root, DocBudget::CONFIG_PATH), "# why\ntree_total: 40\n#{CONFIG.except("tree_total").to_yaml.delete_prefix("---\n")}")

      assert_equal 28, DocBudget.record!(root)
      assert_equal CONFIG.merge("tree_total" => 28), DocBudget.load(root)
      assert File.read(File.join(root, DocBudget::CONFIG_PATH)).start_with?("# why\n")

      write(root, "new.md", body(9))
      assert_equal 28, DocBudget.record!(root)
    end
  end
end
