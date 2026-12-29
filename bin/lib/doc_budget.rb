# frozen_string_literal: true

require "yaml"
require_relative "test_health"

# The doc budget: a line ratchet over every page (*.md) under docs/agents.
#
# A page names its kind in a `<!-- kind: sop -->` line near its top, and a kind has a
# line cap in config/doc_budgets.yml. Sizes are compared with the merge base, the one
# copy a diff cannot edit: a page over its cap may not grow, and the tree may not grow.
# bin/doc-budget runs the check; test/docs/doc_budget_test.rb holds CI to it.
module DocBudget
  CONFIG_PATH = "config/doc_budgets.yml"
  TREE = "docs/agents"
  KIND_LINE = /\A<!-- kind: (?<kind>[a-z]+) -->\s*\z/
  # The kind line sits under the H1, the registry marker or the front matter: within
  # this many lines of the top, front matter not counted.
  KIND_WITHIN = 15

  # `lines` leaves the kind line out, so naming a kind costs a page no budget.
  Page = Struct.new(:kind, :lines, :text, keyword_init: true)

  module_function

  def load(root) = YAML.safe_load_file(File.join(root, CONFIG_PATH))

  def budgeted?(rel, config)
    rel.end_with?(".md") && config.fetch("outside_budget", []).none? { |glob| File.fnmatch?(glob, rel, File::FNM_PATHNAME) }
  end

  def page(rel, text, config)
    lines = text.lines
    body = lines.first&.strip == "---" ? lines.drop(lines.drop(1).index { |line| line.strip == "---" }.to_i + 2) : lines
    declared = body.first(KIND_WITHIN).filter_map { |line| KIND_LINE.match(line)&.[](:kind) }.first
    by_path = config.fetch("path_kinds", {}).find { |glob, _| File.fnmatch?(glob, rel, File::FNM_PATHNAME) }&.last
    Page.new(kind: by_path || declared, lines: lines.size - (declared ? 1 : 0), text: text)
  end

  # { "docs/agents/x.md" => Page } for every budgeted page in the working tree.
  def pages(root, config)
    Dir.glob("#{TREE}/**/*.md", base: root).sort.select { |rel| budgeted?(rel, config) }
       .to_h { |rel| [rel, page(rel, File.read(File.join(root, rel)), config)] }
  end

  # The same at a git ref, or nil when the ref cannot be read.
  def pages_at(root, ref, config)
    listing = TestHealth.git(root, "ls-tree", "-r", "--name-only", ref, "--", TREE)
    return nil if listing.nil?

    paths = listing.lines.map(&:strip).select { |rel| budgeted?(rel, config) }
    paths.zip(TestHealth.blobs(root, paths.map { |rel| "#{ref}:#{rel}" })).to_h { |rel, text| [rel, page(rel, text.to_s, config)] }
  end

  # The merge base's pages and config, or nil when there is no merge base to read.
  def base(root, config)
    ref = TestHealth.base_ref(root)
    pages = ref && pages_at(root, ref, config)
    return nil if pages.nil?

    body = TestHealth.blobs(root, ["#{ref}:#{CONFIG_PATH}"]).first
    { pages: pages, config: body && YAML.safe_load(body) }
  end

  def total(pages) = pages.values.sum(&:lines)

  # Every way the tree breaks its budget, one sentence each; [] when it holds.
  def problems(root, config = load(root), base = base(root, config))
    return ["no merge base with #{TestHealth::BASE_BRANCH}, so the doc budget has no baseline"] if base.nil?

    now = pages(root, config)
    found = now.filter_map { |rel, page| page_problem(rel, page, base[:pages][rel], config.fetch("kinds")) }
    grew = total(now) - total(base[:pages])
    found << "#{TREE} grew by #{grew} #{grew == 1 ? "line" : "lines"} since the merge base. To add a line, cut a line." if grew.positive?
    if total(now) > config.fetch("tree_total")
      found << "#{TREE} is #{total(now)} lines, over the tree_total of #{config.fetch("tree_total")} in #{CONFIG_PATH}."
    end
    found + loosened(config, base[:config])
  end

  def page_problem(rel, page, was, kinds)
    cap = kinds[page.kind]
    if cap.nil?
      return "#{rel} declares the unknown kind `#{page.kind}`. Known kinds: #{kinds.keys.join(", ")}." if page.kind
      # A page that came in with no kind line is held to one at its next edit.
      return nil if was && was.text == page.text

      return "#{rel} declares no kind in its first #{KIND_WITHIN} lines. Add `<!-- kind: … -->` with one of: #{kinds.keys.join(", ")}."
    end
    return nil if page.lines <= [cap, was&.lines.to_i].max
    return "#{rel} is #{page.lines} lines, over the #{cap}-line cap for a #{page.kind} page. Cut it, or split it." if was.nil? || was.lines <= cap

    "#{rel} grew to #{page.lines} lines, past its #{was.lines} at the merge base. It is over the #{cap}-line cap " \
      "for a #{page.kind} page, so it may only shrink. Cut what you added."
  end

  # The numbers this diff raised above the merge base's config.
  def loosened(config, was)
    return [] if was.nil?

    raised = was.fetch("kinds", {}).select { |kind, cap| config.fetch("kinds")[kind].nil? || config.fetch("kinds")[kind] > cap }
    found = raised.keys.map { |kind| "the #{kind} cap rose above the merge base's in #{CONFIG_PATH}" }
    found << "tree_total rose above the merge base's in #{CONFIG_PATH}" if config.fetch("tree_total") > was.fetch("tree_total", config.fetch("tree_total"))
    found
  end

  # Pages over their cap: they hold their size until someone cuts them.
  def over_cap(pages, config)
    pages.select { |_rel, page| (cap = config.fetch("kinds")[page.kind]) && page.lines > cap }
  end

  # config/doc_budgets.yml with tree_total lowered to the tree. It never raises it.
  def record!(root)
    path = File.join(root, CONFIG_PATH)
    lowered = [total(pages(root, load(root))), load(root).fetch("tree_total")].min
    File.write(path, File.read(path).sub(/^tree_total: \d+$/, "tree_total: #{lowered}"))
    lowered
  end
end
