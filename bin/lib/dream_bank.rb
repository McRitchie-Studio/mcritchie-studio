# frozen_string_literal: true

# DreamBank — reads the dream bank (docs/agents/dreams/) and renders its three
# layers. The PLATFORM sequence is every approved dream with no `soul` and no `sop`
# tag; bin/session-insights prints it at session start. A SOUL's sequence is every
# approved dream tagged with that soul; bin/dream prints it when the soul is
# invoked. A task claim prints the soul's dreams that DreamSelector ranks highest
# for the task, then the platform sequence. A STEP dream carries `sop:` and `step:`
# tags and no soul; the command that runs that SOP step prints it as a MOMENT CARD
# (DreamBank.moment) after its own key output.
#
# A dream is one worked decision from a past session: the question the session
# faced, the good answer it gave, and why that answer was right. The bank is
# tracked files, read locally: no token, no board, no network.
#
# Only `status: approved` dreams load (docs/agents/modules/dream.md).
#
# Every reader returns a value and rescues its own file errors: the callers are a
# session-start hook and claim commands that a dream may not break.

require "yaml"
require_relative "dream_selector"
require_relative "sop_registry"

module DreamBank
  DEFAULT_DIR = File.expand_path("../../docs/agents/dreams", __dir__)
  SOULS_PATH = File.expand_path("../../config/souls.yml", __dir__)
  # The checkout whose SOP files name the registered SOPs. The installed tooling
  # tree has no docs/agents/agents/, so there the registry reads empty and an
  # unknown `sop` is not judged (the hub's own test judges it).
  REPO_ROOT = File.expand_path("../..", __dir__)
  APPROVED = "approved"
  PLATFORM = "platform"
  FRONTMATTER = /\A---\s*\n(.*?)\n---\s*\n?/m
  # The bank's own pages; the reader skips them in every directory.
  SKIPPED = %w[README.md INDEX.md].freeze
  FIELDS = %w[question answer why status source].freeze
  TAGS = %w[soul repo shape risk stage topic sop step].freeze
  # A step dream's directory: docs/agents/dreams/sops/<sop>/.
  STEP_HOME = "sops"
  # The most APPROVED dreams one layer holds (docs/agents/modules/dream.md, "Budgets").
  # A full layer means a swap, not an add. Proposed dreams do not count.
  BUDGETS = { "platform" => 25, "soul" => 20, "step" => 5 }.freeze
  # The most platform dreams one session start preloads, by session model: 25 where
  # the dream-lift test measured no loss (Fable, Opus), 15 on any other model.
  # Alex McRitchie's ruling of 2026-12-28 (docs/agents/modules/dream.md, "The ceiling").
  PRELOAD = { large: 25, default: 15 }.freeze
  LARGE_MODEL = /fable|opus/i
  # The measured lift per dream and model, written by `bin/saddle-eval lift`.
  LIFT_FILE = "lift.yml"
  # The SOP steps a command prints a moment card at: [sop, step] => the command.
  MOMENTS = {
    %w[building-sop begin] => "bin/task begin",
    %w[building-sop submit] => "bin/submit, bin/submit-wait",
    %w[pr-review claim] => "bin/task review-claim acquire, bin/task claim-next-review",
    %w[qa-release prepare] => "bin/release prepare"
  }.freeze
  TAG_VALUE = /\A[a-z0-9][a-z0-9+-]*\z/
  SOUL_ALIASES = { "ray" => "alex", "xan" => "alex", "rex" => "alex" }.freeze
  # The most characters one claim's dream block takes.
  CALL_BUDGET = 6_000

  # `source` is the front matter's provenance line; `story` is the Markdown body
  # under the front matter (the /dreams page renders both; no CLI output does).
  Dream = Struct.new(:slug, :question, :answer, :why, :status, :tags, :home, :source, :story, keyword_init: true) do
    def approved?
      status == APPROVED
    end

    def complete?
      !question.empty? && !answer.empty?
    end

    def souls
      tags.fetch("soul", [])
    end

    def sop
      tags.fetch("sop", []).first
    end

    def step
      tags.fetch("step", []).first
    end

    # A step dream belongs to one SOP step, never to a session start.
    def step?
      !sop.nil?
    end

    def platform?
      souls.empty? && !step?
    end

    # The directory the dream belongs in: sops/<sop> for a step dream, else its
    # first soul, or platform.
    def sequence
      return "#{STEP_HOME}/#{sop}" if step?

      souls.first || PLATFORM
    end
  end

  module_function

  # DREAM_BANK_DIR names another bank; the tracked one is the default.
  def bank_dir(env = ENV)
    env["DREAM_BANK_DIR"].to_s.empty? ? DEFAULT_DIR : env["DREAM_BANK_DIR"]
  end

  # Every parseable dream under the directory, in path order. A file that cannot
  # be read is skipped. The roster and the registry are read once for the bank.
  def all(dir: DEFAULT_DIR, souls: roster, sops: sop_names)
    Dir.glob(File.join(dir, "**", "*.md")).sort.filter_map do |path|
      next if SKIPPED.any? { |name| File.basename(path).casecmp?(name) }

      home = File.dirname(path).delete_prefix(dir).delete_prefix("/")
      parse(read(path), slug: File.basename(path, ".md"), home: home, souls: souls, sops: sops)
    end
  rescue StandardError
    []
  end

  # The registered SOP invocations (bin/lib/sop_registry.rb); [] when the SOP files
  # cannot be read, as in the installed tooling tree.
  def sop_names(root: REPO_ROOT)
    SopRegistry.entries(root).map(&:invocation)
  rescue StandardError
    []
  end

  def read(path)
    File.read(path)
  rescue StandardError
    nil
  end

  def approved(dir: DEFAULT_DIR)
    all(dir: dir).select(&:approved?)
  end

  def platform(dir: DEFAULT_DIR)
    approved(dir: dir).select(&:platform?)
  end

  def soul(name, dir: DEFAULT_DIR)
    slug = canonical_soul(name)
    approved(dir: dir).select { |dream| dream.souls.include?(slug) }
  end

  # `turf_monster`, `alex` and `xan` name the souls.yml slugs `turf-monster` and `alex`.
  def canonical_soul(name)
    slug = name.to_s.strip.downcase.tr("_", "-")
    SOUL_ALIASES.fetch(slug, slug)
  end

  # souls.yml as { slug => record }; {} when it cannot be read.
  def roster(path: SOULS_PATH)
    YAML.safe_load_file(path).fetch("souls").to_h { |record| [ record["slug"], record ] }
  rescue StandardError
    {}
  end

  # One dream from a file's text, or nil when its front matter is unusable.
  def parse(text, slug:, home: "", souls: nil, sops: nil)
    match = FRONTMATTER.match(text.to_s)
    return nil unless match

    data = YAML.safe_load(match[1])
    return nil unless data.is_a?(Hash) && errors(data, souls: souls || roster, sops: sops || sop_names).empty?

    dream = Dream.new(slug: slug,
                      question: field(data, "question"),
                      answer: field(data, "answer"),
                      why: field(data, "why"),
                      status: field(data, "status").downcase,
                      tags: tags(data),
                      home: home.to_s,
                      source: field(data, "source"),
                      story: text.to_s[match.end(0)..].to_s.strip)
    dream.complete? ? dream : nil
  rescue StandardError
    nil
  end

  # { tag => [values] } for the tags a dream carries.
  def tags(data)
    TAGS.to_h { |tag| [ tag, Array(data[tag]).map { |value| value.to_s.strip } ] }.reject { |_, values| values.empty? }
  end

  # Why a front matter hash is refused; [] when it is sound. An unknown soul is
  # judged only while the roster can be read, an unknown SOP only while the registry
  # can be.
  def errors(data, souls: roster, sops: sop_names)
    found = (data.keys.map(&:to_s) - FIELDS - TAGS).map { |key| "unknown front matter key `#{key}`" }
    tags = tags(data)
    tags.each do |tag, values|
      values.grep_v(TAG_VALUE).each { |value| found << "#{tag} value `#{value}` is not one lowercase token" }
    end
    unless souls.empty?
      (tags.fetch("soul", []) - souls.keys).each { |name| found << "unknown soul `#{name}`" }
    end
    found + step_errors(tags, sops)
  end

  # A step dream names one registered SOP and one step, and no soul: it loads at
  # that step's command, not in a soul's sequence.
  def step_errors(tags, sops)
    sop = tags.fetch("sop", [])
    step = tags.fetch("step", [])
    return [] if sop.empty? && step.empty?

    found = []
    found << "a step dream names exactly one `sop` and one `step`" unless sop.size == 1 && step.size == 1
    found << "a step dream carries no `soul` tag; it loads at its SOP step" if tags.key?("soul")
    (sop - sops).each { |name| found << "unknown sop `#{name}`; it is not in the SOP registry" } unless sops.empty?
    found
  end

  # The approved dreams tagged for one SOP step.
  def step_dreams(dreams, sop:, step:)
    Array(dreams).select { |dream| dream.approved? && dream.sop == sop.to_s && dream.step == step.to_s }
  end

  # The layer an approved dream counts against: "platform", "soul" or "step".
  def layer(dream)
    return "step" if dream.step?

    dream.platform? ? "platform" : "soul"
  end

  # One line per layer over its budget, naming the layer, the count, the cap and the
  # fix; [] when every layer fits. Only approved dreams count. A dream tagged for
  # several souls counts against each.
  def budget_errors(dreams)
    approved = Array(dreams).select(&:approved?)
    groups = { "platform" => approved.select(&:platform?) }
    approved.reject(&:step?).flat_map(&:souls).uniq.sort.each do |soul|
      groups["soul #{soul}"] = approved.select { |dream| !dream.step? && dream.souls.include?(soul) }
    end
    approved.select(&:step?).group_by { |dream| [ dream.sop, dream.step ] }.sort.each do |(sop, step), mine|
      groups["step #{sop} · #{step}"] = mine
    end
    groups.filter_map do |name, mine|
      cap = BUDGETS.fetch(name.split.first)
      next if mine.size <= cap

      "layer #{name} holds #{mine.size} approved dreams; its budget is #{cap}. " \
        "A full layer means a swap, not an add: retire one before approving another."
    end
  end

  # The moment card for one SOP step: the approved dreams tagged for it, question
  # and answer with the slug, no Why. "" when none.
  def moment_card(dreams, sop:, step:)
    mine = step_dreams(dreams, sop: sop, step: step)
    return "" if mine.empty?

    "## Moment: #{sop} · #{step}\n" \
      "Dreams for this step, signed off by Alex McRitchie. A dream never overrides a First Rule or an SOP.\n\n" +
      mine.map { |dream| dream_block(dream, why: false) }.join("\n\n")
  end

  # Prints the moment card for one SOP step to `io`, offline. Prints nothing when
  # the step has no approved dream. Never raises, so it can never fail the command
  # that calls it. SystemStackError is rescued too: a deeply nested dream file
  # overflows the YAML parser, and it is not a StandardError. Nothing broader
  # (no bare `rescue Exception`), so an exit or an interrupt still passes through.
  def moment(sop:, step:, io: $stderr, dir: bank_dir)
    text = moment_card(approved(dir: dir), sop: sop, step: step)
    return if text.empty?

    io.puts
    io.puts(text)
    io.flush if io.respond_to?(:flush)
  rescue StandardError, SystemStackError
    nil
  end

  # Runs the block, then prints the step's moment card on EVERY way out: a normal
  # return, an abort, an exception. The block's value and exit stand; the card
  # never raises in their place.
  def after_moment(sop:, step:, io: $stderr, dir: bank_dir)
    yield
  ensure
    moment(sop: sop, step: step, io: io, dir: dir)
  end

  HEADER = "## Dreams: good answers from past sessions\n" \
           "Each dream is a decision worth repeating, signed off by Alex McRitchie. Some record what a session got " \
           "right; some record the answer a wrong call taught. Read them all before your first decision; " \
           "when a situation here matches yours, answer it the same way. A dream never overrides a First " \
           "Rule or an SOP. Why and full story: `docs/agents/dreams/platform/<slug>.md`. When a dream changes what " \
           "you do, run `bin/dream fired <slug> --decision \"...\"`.\n\n"

  # The value matches in any case, as `parse` reads it: a file that /dreams shows as
  # proposed (`status: Proposed`) is one apply-approvals can flip.
  STATUS_LINE = /^status:[ \t]*["']?(?i:proposed)["']?[ \t]*$/

  # The file's text with its front matter's `status: proposed` set to approved, or
  # nil when the front matter does not read proposed. Nothing else in the file moves.
  def approve_text(text)
    match = FRONTMATTER.match(text.to_s)
    return nil unless match && match[1].match?(STATUS_LINE)

    front = match[0].sub(STATUS_LINE, "status: #{APPROVED}")
    front + text.to_s[match.end(0)..].to_s
  end

  # The platform sequence for a session start: question and answer only, the
  # highest measured lift first, at most the session model's preload, then the helper
  # roster when both fit the budget. The roster never costs a dream.
  def platform_context(dreams, budget: nil, souls: roster, model: nil, lifts: {})
    ranked = by_lift(Array(dreams).select(&:approved?), lifts, model)
    body = context(ranked.first(preload_limit(model)), budget: budget, total: ranked.size)
    helpers = helpers_block(souls)
    return body if body.empty? || helpers.empty?

    with_helpers = "#{body}\n\n#{helpers}"
    fits?(with_helpers, budget) ? with_helpers : body
  end

  def preload_limit(model)
    PRELOAD.fetch(model.to_s.match?(LARGE_MODEL) ? :large : :default)
  end

  # { slug => { model => lift } } from the bank's lift file; {} when it cannot be read.
  def lifts(dir: DEFAULT_DIR)
    data = YAML.safe_load_file(File.join(dir, LIFT_FILE))
    data.fetch("dreams").to_h { |slug, models| [ slug, models.transform_values { |row| row["lift"].to_f } ] }
  rescue StandardError, SystemStackError
    {}
  end

  # One dream's lift on the session model (`claude-fable-5-2[1m]` and the alias
  # `fable` both read the `claude-fable-5-2` row), else the best lift any model
  # recorded, else nil (never measured).
  def lift_for(lifts, slug, model)
    mine = lifts[slug]
    return nil if mine.nil? || mine.empty?

    wanted = model.to_s
    mine.find { |name, _| !wanted.empty? && (wanted.start_with?(name) || name.include?(wanted)) }&.last || mine.values.max
  end

  # Highest lift first; bank order within a tie. A dream never measured sorts with
  # the highest, so a new one loads until the test has judged it.
  def by_lift(dreams, lifts, model)
    dreams.each_with_index.sort_by { |dream, at| [ -(lift_for(lifts, dream.slug, model) || 1.0), at ] }.map(&:first)
  end

  # Which soul does which work, and how to hand one a task.
  def helpers_block(souls = roster)
    return "" if souls.empty?

    "### Helper agents\n" \
      "Each soul has its own dream sequence: `bin/dream <soul>` prints it, and a soul launched as a subagent " \
      "reads it with its role page before it works. Brief a helper with the task slug, the desk and what is " \
      "ruled out; its report is testimony until your own tool calls confirm it.\n" +
      souls.map { |slug, record| "`#{slug}` #{record["title"]}" }.join(" · ")
  end

  # One soul's sequence with every Why, or "" when the soul is unknown or has no
  # approved dream.
  def soul_context(name, dreams, task: nil, souls: roster)
    slug = canonical_soul(name)
    record = souls[slug]
    mine = Array(dreams).select { |dream| dream.approved? && dream.souls.include?(slug) }
    return "" if record.nil? || mine.empty?

    "#{soul_heading(record, task)}\n#{soul_intro("Worked decisions for this seat", slug)}\n\n" +
      mine.map { |dream| dream_block(dream) }.join("\n\n")
  end

  def soul_heading(record, task)
    heading = "## #{record["name"]}'s dream sequence"
    task.to_s.strip.empty? ? heading : "#{heading} · task #{task}"
  end

  def soul_intro(lead, slug)
    "#{lead}, signed off by Alex McRitchie. Your skills are this sequence plus " \
      "`docs/agents/agents/#{slug.tr("-", "_")}/role.md`. When a situation here matches yours, answer it " \
      "the same way. A dream never overrides a First Rule or an SOP. " \
      "Full stories: `docs/agents/dreams/INDEX.md`."
  end

  # The dreams one claim loads: the soul's dreams that score highest against the
  # task's `facts` (the board's task JSON), then the platform sequence, then a line
  # naming how many approved dreams are not shown. The selected dreams take the
  # `budget` first: it drops the platform Why lines, then platform dreams from the
  # last up, then the selected Why lines, then selected dreams from the lowest
  # rank up. "" when the soul is unknown or has no approved dream.
  def task_context(name, dreams, facts:, task:, budget: CALL_BUDGET, limit: DreamSelector::LIMIT, souls: roster)
    slug = canonical_soul(name)
    record = souls[slug]
    selection = DreamSelector.select(DreamSelector.task(facts), Array(dreams), soul: slug, limit: limit)
    return "" if record.nil? || selection.picked.empty?

    total = selection.shown.size + selection.hidden.size
    head = "#{soul_heading(record, task)}\n#{soul_intro("The decisions for this seat that best match the task", slug)}"
    render = lambda do |picked, universals, why, platform_why|
      task_blocks(head, picked, universals, why: why, platform_why: platform_why,
                  hidden: total - picked.size - universals.size, task: task)
    end
    picked = selection.picked
    text = render.call(picked, selection.universals, true, true)
    return text if fits?(text, budget)

    selection.universals.size.downto(0) do |count|
      text = render.call(picked, selection.universals.first(count), true, false)
      return text if fits?(text, budget)
    end
    until picked.empty?
      text = render.call(picked, [], false, false)
      return text if fits?(text, budget)

      picked = picked[0...-1]
    end
    ""
  end

  def task_blocks(head, picked, universals, why:, platform_why:, hidden:, task:)
    parts = [ head ] + picked.map { |dream| dream_block(dream, why: why) }
    parts << "### Platform dreams" unless universals.empty?
    parts += universals.map { |dream| dream_block(dream, why: platform_why) }
    parts << not_shown_line(hidden, task) if hidden.positive?
    parts.join("\n\n")
  end

  def not_shown_line(count, task)
    "#{count} not shown: bin/dream list --task #{task}"
  end

  # Prints a soul's dreams to `io`: the set selected for the task when `facts`
  # holds the board's task JSON, else the whole sequence. Prints nothing when the
  # soul has none. Never raises, a stack overflow from a deeply nested file included.
  def announce(name, io: $stderr, task: nil, facts: nil, dir: bank_dir)
    text = if facts.is_a?(Hash) && !facts.empty?
      task_context(name, approved(dir: dir), facts: facts, task: task)
    else
      soul_context(name, soul(name, dir: dir), task: task)
    end
    io.puts(text) unless text.empty?
  rescue StandardError, SystemStackError
    nil
  end

  # The SessionStart block for a list of dreams, or "" when none are approved:
  # question and answer only (the Why is in each dream's file).
  #
  # `budget` is the most characters the block may take. Claude Code caps a hook's
  # additionalContext at 10,000 characters and, over that, hands the model a file
  # path and a 2,000-character preview instead: nearly every dream would be lost,
  # silently. So the block keeps as many whole dreams as fit, in the order given,
  # and one closing line names how many of `total` were left out.
  def context(dreams, budget: nil, total: nil)
    approved = Array(dreams).select(&:approved?)
    return "" if approved.empty?

    total ||= approved.size
    brief = render(approved, why: false)
    return brief if total == approved.size && fits?(brief, budget)

    truncated(approved, budget, total)
  end

  def render(dreams, why:)
    HEADER + dreams.map { |d| dream_block(d, why: why) }.join("\n\n")
  end

  def dream_block(dream, why: true)
    lines = [ "**Q: #{dream.question}** (`#{dream.slug}`)", "A: #{dream.answer}" ]
    lines << "Why: #{dream.why}" if why && !dream.why.empty?
    lines.join("\n")
  end

  def fits?(text, budget)
    budget.nil? || text.size <= budget
  end

  # Keeps whole dreams only, in the order given, and always leaves room for the
  # line that says the block is incomplete. "" when not even the header fits.
  def truncated(dreams, budget, total = dreams.size)
    kept = []
    dreams.each do |dream|
      candidate = kept + [ dream ]
      break unless fits?(render(candidate, why: false) + "\n\n" + overflow_line(total - candidate.size), budget)

      kept = candidate
    end
    return "" if kept.empty?

    render(kept, why: false) + "\n\n" + overflow_line(total - kept.size)
  end

  def overflow_line(left_out)
    "**#{left_out} more approved dream(s) did not fit this block.** " \
      "Read `docs/agents/dreams/` before your first decision."
  end

  # docs/agents/dreams/INDEX.md: every dream under each sequence it loads in.
  def index(dir: DEFAULT_DIR, souls: roster)
    dreams = all(dir: dir)
    sections = [ index_section("Platform", "every session start", dreams.select(&:platform?)) ]
    souls.each do |slug, record|
      mine = dreams.select { |dream| dream.souls.include?(slug) }
      sections << index_section(record["name"], "`bin/dream #{slug}`", mine) unless mine.empty?
    end
    dreams.select(&:step?).group_by { |dream| [ dream.sop, dream.step ] }.sort.each do |(sop, step), mine|
      command = MOMENTS[[ sop, step ]]
      loader = command ? "the moment card of `#{command}`" : "no command prints this step yet; read it on /dreams"
      sections << index_section("Step #{sop} · #{step}", loader, mine)
    end
    "# Dream index\n\n" \
      "Generated by `bin/dream index --write`; do not edit. #{dreams.size} dreams.\n\n" +
      sections.join("\n")
  end

  def index_section(name, loader, dreams)
    rows = dreams.map do |dream|
      labels = dream.tags.except("soul", "sop", "step").map { |tag, values| "#{tag}: #{values.join(", ")}" }.join("; ")
      "| [`#{dream.slug}`](#{dream.home}/#{dream.slug}.md) | #{dream.question.gsub("|", "\\|")} | #{labels} | #{dream.status} |"
    end
    "## #{name} (#{dreams.size})\n\nLoads at: #{loader}\n\n" \
      "| Dream | Question | Tags | Status |\n|---|---|---|---|\n#{rows.join("\n")}\n"
  end

  def field(data, key)
    data[key].to_s.strip.gsub(/\s+/, " ")
  end
end
