# frozen_string_literal: true

require "yaml"

# The doc budget: a line ratchet over every page under docs/agents.
#
# Each page declares one kind in a `<!-- kind: sop -->` line near its top. A kind has
# a line cap in config/doc_budgets.yml. A page over its cap is recorded there with its
# size, and that size may only fall. The tree total is recorded the same way. So a
# full page forces an edit, not an add. bin/doc-budget checks and records;
# test/docs/doc_budget_test.rb holds the live tree to it in CI.
module DocBudget
  CONFIG_PATH = "config/doc_budgets.yml"
  TREE = "docs/agents"
  KIND_LINE = /\A<!-- kind: (?<kind>[a-z]+) -->\s*\z/
  # The kind line sits under the H1, the registry marker or the front matter: within
  # this many lines of the top, front matter not counted.
  KIND_WITHIN = 15
  RECORD = "bin/doc-budget record"

  HEADER = <<~TEXT
    # The doc budget for docs/agents. Rule and commands: docs/agents/modules/docs-maintenance.md.
    #
    #   kinds        line cap per page kind; a page names its kind in `<!-- kind: … -->`
    #   path_kinds   the kind of a tool-owned page that cannot carry a kind line
    #   over_budget  pages over their cap, with their recorded size; a size only falls
    #   tree_total   lines in every page together; it only falls
    #
    # `bin/doc-budget record` lowers the numbers after a cut. It never raises one:
    # raising a number here needs Alex McRitchie's ruling.
  TEXT

  module_function

  def load(root) = YAML.safe_load_file(File.join(root, CONFIG_PATH))

  def pages(root)
    Dir.glob("#{TREE}/**/*.md", base: root).sort
  end

  def line_count(root, rel) = File.foreach(File.join(root, rel)).count

  def sizes(root) = pages(root).to_h { |rel| [rel, line_count(root, rel)] }

  # The kind a page declares, or nil. A path_kinds glob wins over the page's own line.
  def kind_of(root, rel, config)
    by_path = config.fetch("path_kinds", {}).find { |glob, _| File.fnmatch?(glob, rel, File::FNM_PATHNAME) }
    return by_path.last if by_path

    lines = File.readlines(File.join(root, rel))
    lines = lines.drop(lines.drop(1).index { |line| line.strip == "---" }.to_i + 2) if lines.first&.strip == "---"
    lines.first(KIND_WITHIN).filter_map { |line| KIND_LINE.match(line)&.[](:kind) }.first
  end

  # Every way the tree breaks its budget, one sentence each; [] when it holds.
  def problems(root, config = load(root))
    sizes = sizes(root)
    recorded = config.fetch("over_budget", {})
    found = sizes.filter_map { |rel, size| page_problem(rel, size, kind_of(root, rel, config), config, recorded[rel]) }
    found += (recorded.keys - sizes.keys).map { |rel| "#{rel} is recorded in #{CONFIG_PATH} but is not a page. Run #{RECORD}." }
    total = sizes.values.sum
    if total > config.fetch("tree_total")
      found << "#{TREE} is #{total} lines, over its recorded total of #{config.fetch("tree_total")}. " \
               "Cut #{total - config.fetch("tree_total")} lines: to add a line, cut a line."
    end
    found
  end

  def page_problem(rel, size, kind, config, recorded)
    cap = config.fetch("kinds")[kind]
    if cap.nil?
      return "#{rel} declares no kind in its first #{KIND_WITHIN} lines. Add `<!-- kind: … -->` " \
             "with one of: #{config.fetch("kinds").keys.join(", ")}." if kind.nil?
      return "#{rel} declares the unknown kind `#{kind}`. Known kinds: #{config.fetch("kinds").keys.join(", ")}."
    end
    if recorded.nil?
      return nil if size <= cap
      return "#{rel} is #{size} lines, over the #{cap}-line cap for a #{kind} page. Cut it, or split it."
    end
    return "#{rel} grew to #{size} lines, past its recorded size of #{recorded}. Cut what you added." if size > recorded
    return "#{rel} is recorded at #{recorded} lines but fits its #{cap}-line cap. Drop the record: #{RECORD}." if size <= cap
    return "#{rel} shrank to #{size} lines (recorded #{recorded}). Lower the record: #{RECORD}." if size < recorded

    nil
  end

  # The config after a cut: sizes that fell are lowered, records for pages that now
  # fit or are gone are dropped, and the tree total falls to the tree. Nothing rises
  # and no page is added, so a page that grew still fails the check.
  def lowered(root, config = load(root))
    sizes = sizes(root)
    over = config.fetch("over_budget", {}).filter_map do |rel, recorded|
      size = sizes[rel]
      cap = config.fetch("kinds")[kind_of(root, rel, config)] if size
      next if size.nil? || (cap && size <= cap)

      [rel, [size, recorded].min]
    end
    config.merge("over_budget" => over.to_h, "tree_total" => [sizes.values.sum, config.fetch("tree_total")].min)
  end

  # The config that records the tree as it stands. It can raise a number, so it is
  # for the first record and for a raise Alex McRitchie ruled on.
  def baseline(root, config)
    sizes = sizes(root)
    over = sizes.select do |rel, size|
      cap = config.fetch("kinds")[kind_of(root, rel, config)]
      cap && size > cap
    end
    config.merge("over_budget" => over, "tree_total" => sizes.values.sum)
  end

  def dump(config)
    body = %w[kinds path_kinds].map { |key| { key => config.fetch(key, {}) }.to_yaml.delete_prefix("---\n") }
    over = { "over_budget" => config.fetch("over_budget", {}).sort.to_h }.to_yaml.delete_prefix("---\n")
    "#{HEADER}\ntree_total: #{config.fetch("tree_total")}\n\n#{body.join("\n")}\n#{over}"
  end

  def write!(root, config) = File.write(File.join(root, CONFIG_PATH), dump(config))
end
