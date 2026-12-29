# frozen_string_literal: true

# Tests for bin/lib/dream_bank.rb — the parser and formatter behind the dream
# bank (docs/agents/dreams/), which bin/session-insights loads at session start.
#   ruby -Itest test/lib/dream_bank_test.rb
#
#   [unit] parse, the approved filter and the context block, on fixture text.
#   [unit] the REAL bank: every tracked dream parses, and none is malformed. A
#          dream that fails to parse loads nowhere and says nothing, so this is
#          the only place a typo in a dream's frontmatter becomes visible.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "stringio"
require_relative "../../bin/lib/dream_bank"

class DreamBankTest < Minitest::Test
  DREAM = <<~MD
    ---
    question: "Do I merge on one read?"
    answer: "No.
      Wait for the report."
    why: "A late blocker costs a whole task."
    status: Approved
    source: "2026-09-23"
    ---

    # Wait for it

    ## Situation
  MD

  def test_unit_parse_reads_the_four_fields_and_folds_whitespace
    dream = DreamBank.parse(DREAM, slug: "wait-for-it")

    assert_equal "wait-for-it", dream.slug
    assert_equal "Do I merge on one read?", dream.question
    assert_equal "No. Wait for the report.", dream.answer
    assert_equal "A late blocker costs a whole task.", dream.why
    assert dream.approved?, "status is matched case-insensitively"
  end

  def test_unit_parse_keeps_the_source_and_the_story_body
    dream = DreamBank.parse(DREAM, slug: "wait-for-it")

    assert_equal "2026-09-23", dream.source
    assert_equal "# Wait for it\n\n## Situation", dream.story, "the body under the front matter, trimmed"
    refute_includes DreamBank.dream_block(dream), "Situation", "the story never reaches a CLI block"
  end

  def test_unit_parse_refuses_text_with_nothing_to_teach
    assert_nil DreamBank.parse("# no frontmatter", slug: "x")
    assert_nil DreamBank.parse("---\nquestion: \"only a question\"\nstatus: approved\n---\n", slug: "x")
    assert_nil DreamBank.parse("---\n: : not yaml [\n---\n", slug: "x")
    assert_nil DreamBank.parse("---\n- a list\n---\n", slug: "x")
  end

  def test_unit_a_dream_without_a_status_is_not_approved
    dream = DreamBank.parse("---\nquestion: \"Q?\"\nanswer: \"A.\"\n---\n", slug: "x")

    refute dream.approved?, "approval is explicit; a missing status must not load"
  end

  def test_unit_context_renders_only_approved_dreams
    approved = DreamBank.parse(DREAM, slug: "wait-for-it")
    proposed = DreamBank.parse(DREAM.sub("Approved", "proposed").sub("Do I merge", "Should I merge"), slug: "later")

    context = DreamBank.context([ proposed, approved ])

    assert_includes context, "## Dreams"
    assert context.end_with?("**Q: Do I merge on one read?** (`wait-for-it`)\nA: No. Wait for the report."),
           "question and answer only: the Why stays in the dream's file"
    refute_includes context, "Should I merge"
  end

  def test_unit_context_is_empty_when_nothing_is_approved
    proposed = DreamBank.parse(DREAM.sub("Approved", "proposed"), slug: "later")

    assert_equal "", DreamBank.context([ proposed ])
    assert_equal "", DreamBank.context([])
  end

  def test_unit_all_reads_a_directory_in_order_and_skips_the_readme
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "b-second.md"), DREAM)
      File.write(File.join(dir, "a-first.md"), DREAM.sub("Approved", "proposed"))
      File.write(File.join(dir, "README.md"), DREAM)
      File.write(File.join(dir, "broken.md"), "no frontmatter here")

      assert_equal %w[a-first b-second], DreamBank.all(dir: dir).map(&:slug)
      assert_equal %w[b-second], DreamBank.approved(dir: dir).map(&:slug)
    end
  end

  def test_unit_a_missing_directory_is_an_empty_bank
    assert_equal [], DreamBank.all(dir: "/nonexistent-dream-bank")
  end

  # ── the budget: degrade on purpose, never silently ─────────────────────────

  def three_dreams
    %w[one two three].map { |slug| DreamBank.parse(DREAM, slug: slug) }
  end

  def test_unit_context_never_carries_a_why_line
    refute_includes DreamBank.context(three_dreams), "Why:"
    assert_includes DreamBank.soul_context("carl", [ DreamBank.parse(tagged("soul: carl"), slug: "x") ]), "Why: ",
                    "a soul's own sequence keeps its Why"
  end

  # ── the preload: by lift, up to the session model's count ──────────────────

  def test_unit_preload_limit_is_25_on_fable_and_opus_and_15_elsewhere
    assert_equal [ 25, 25, 15, 15, 15 ],
                 [ "claude-fable-5-2", "claude-opus-5-6[1m]", "claude-haiku-5-5", "gpt-5.6-luna", nil ].map { |m| DreamBank.preload_limit(m) }
  end

  def test_unit_by_lift_ranks_the_session_models_lift_first_and_keeps_bank_order_in_a_tie
    lifts = { "one" => { "claude-fable-5-2" => 0.0, "claude-opus-5-6" => 1.0 }, "two" => { "claude-fable-5-2" => 1.0 },
              "three" => { "claude-fable-5-2" => 0.0 } }
    order = ->(model, table = lifts) { DreamBank.by_lift(three_dreams, table, model).map(&:slug) }

    assert_equal %w[two one three], order.("claude-fable-5-2")
    assert_equal %w[two one three], order.("claude-fable-5-2[1m]"), "a suffixed model id reads its own row"
    assert_equal %w[two one three], order.("fable"), "so does the alias Claude Code's settings hold"
    assert_equal %w[one two three], order.(nil), "no session model: the best lift any model recorded"
    assert_equal %w[one two three], order.("claude-fable-5-2", {}), "no lift file: bank order"
    assert_equal %w[one two three], order.("claude-fable-5-2", lifts.except("one")), "a dream never measured loads first"
  end

  def test_unit_platform_context_drops_the_lowest_lift_first
    lifts = { "one" => { "m" => 0.0 }, "two" => { "m" => 1.0 }, "three" => { "m" => 0.5 } }
    budget = DreamBank.render(three_dreams, why: false).size - 1

    context = DreamBank.platform_context(three_dreams, budget: budget, souls: {}, lifts: lifts)

    assert_equal "two", context.scan(/\(`(\w+)`\)/).flatten.first, "highest lift first"
    refute_includes context, "(`one`)", "the lowest lift is the first left out"
    assert_match(/\*\*[12] more approved dream\(s\) did not fit this block\.\*\*/, context)
  end

  def test_unit_platform_context_stops_at_the_models_preload_and_says_so
    many = (1..30).map { |n| DreamBank.parse(DREAM, slug: "d#{n}") }

    assert_equal 25, DreamBank.platform_context(many, souls: {}, model: "claude-opus-5-6").scan(/^\*\*Q:/).size
    small = DreamBank.platform_context(many, souls: {}, model: "claude-haiku-5-5")
    assert_equal 15, small.scan(/^\*\*Q:/).size
    assert_includes small, "**15 more approved dream(s) did not fit this block.**"
  end

  def test_unit_lifts_reads_the_banks_lift_file_and_is_empty_without_one
    Dir.mktmpdir do |dir|
      assert_equal({}, DreamBank.lifts(dir: dir))
      File.write(File.join(dir, "lift.yml"), "dreams:\n  one:\n    m: { with: 1.0, without: 0.0, runs: 1, lift: 1.0 }\n")
      assert_equal({ "one" => { "m" => 1.0 } }, DreamBank.lifts(dir: dir))
      File.write(File.join(dir, "lift.yml"), "dreams: [")
      assert_equal({}, DreamBank.lifts(dir: dir), "an unreadable file never breaks a session start")
    end
  end

  def test_unit_context_over_budget_keeps_whole_dreams_and_says_how_many_it_left_out
    brief = DreamBank.render(three_dreams, why: false)
    context = DreamBank.context(three_dreams, budget: brief.size - 1)

    assert_operator context.size, :<=, brief.size - 1, "the block never exceeds its budget"
    assert_operator context.scan(/^\*\*Q:/).size, :<, 3
    assert_match(/\*\*[12] more approved dream\(s\) did not fit this block\.\*\*/, context)
    assert_includes context, "Read `docs/agents/dreams/`"
  end

  def test_unit_context_is_empty_when_not_even_one_dream_fits
    assert_equal "", DreamBank.context(three_dreams, budget: 50)
  end

  def test_unit_the_header_says_a_dream_never_overrides_a_rule
    assert_includes DreamBank.context(three_dreams), "A dream never overrides a First Rule or an SOP."
  end

  def test_unit_the_header_tells_a_session_to_record_a_fired_dream
    assert_includes DreamBank.context(three_dreams), 'run `bin/dream fired <slug> --decision "..."`'
  end

  PROPOSED_FILE = <<~MD
    ---
    question: "Do I merge on one read?"
    answer: "No."
    status: "proposed"
    ---

    The story quotes its old front matter:
    status: proposed
  MD

  def test_unit_approve_text_flips_only_the_front_matter_status
    flipped = DreamBank.approve_text(PROPOSED_FILE)

    assert_equal PROPOSED_FILE.sub('status: "proposed"', "status: approved"), flipped
    assert_includes flipped, "\nstatus: proposed\n", "the body's line is the story's, not the status"
    assert DreamBank.parse(flipped, slug: "x").approved?
  end

  # /dreams reads the status through `parse`, which downcases it, so a `Proposed`
  # file shows an Approve button; apply-approvals must flip that same file.
  def test_unit_approve_text_flips_a_proposed_status_in_any_case
    %w[Proposed PROPOSED "Proposed"].each do |value|
      text = PROPOSED_FILE.sub('status: "proposed"', "status: #{value}")
      assert_equal "proposed", DreamBank.parse(text, slug: "x").status, "#{value}: the page reads it as proposed"

      flipped = DreamBank.approve_text(text)
      refute_nil flipped, "#{value}: apply-approvals skipped a dream the page let Alex McRitchie approve"
      assert DreamBank.parse(flipped, slug: "x").approved?, value
    end
  end

  def test_unit_approve_text_refuses_a_file_that_is_not_proposed
    assert_nil DreamBank.approve_text(DREAM.sub("status: Approved", "status: approved"))
    assert_nil DreamBank.approve_text("status: proposed\nno front matter")
    assert_nil DreamBank.approve_text(nil)
  end

  # ── tags and the two sequences ─────────────────────────────────────────────

  def tagged(extra, question: "Do I merge on one read?")
    DREAM.sub("status: Approved", "status: approved\n#{extra}").sub("Do I merge on one read?", question)
  end

  def test_unit_parse_reads_tags_as_lists
    dream = DreamBank.parse(tagged("soul: [carl, alex]\nshape: ui+db\ntopic: review"), slug: "x")

    assert_equal %w[carl alex], dream.souls
    assert_equal({ "soul" => %w[carl alex], "shape" => %w[ui+db], "topic" => %w[review] }, dream.tags)
    refute dream.platform?
    assert DreamBank.parse(DREAM, slug: "y").platform?, "a dream with no soul tag is platform"
  end

  def test_unit_rejects_unknown_tag
    assert_nil DreamBank.parse(tagged("sole: carl"), slug: "x"), "an unknown front matter key"
    assert_nil DreamBank.parse(tagged("soul: nobody"), slug: "x"), "a soul that is not on the roster"
    assert_nil DreamBank.parse(tagged("topic: Two Words"), slug: "x"), "a tag value that is not one token"
    assert_equal [ "unknown front matter key `sole`" ], DreamBank.errors({ "sole" => "carl" })
    assert_equal [ "unknown soul `nobody`" ], DreamBank.errors({ "soul" => "nobody" })
    assert_empty DreamBank.errors({ "soul" => "turf-monster", "source" => "anything at all" })
  end

  def test_unit_reads_platform_and_soul_banks
    Dir.mktmpdir do |dir|
      write(dir, "platform/universal.md", DREAM)
      write(dir, "carl/review.md", tagged("soul: [carl, alex]", question: "Carl's question?"))
      write(dir, "carl/later.md", tagged("soul: carl", question: "Proposed?").sub("status: approved", "status: proposed"))
      write(dir, "turf-monster/contest.md", tagged("soul: turf-monster", question: "A contest question?"))
      write(dir, "INDEX.md", DREAM)
      write(dir, "platform/README.md", DREAM)

      assert_equal %w[later review universal contest], DreamBank.all(dir: dir).map(&:slug)
      assert_equal %w[carl carl platform turf-monster], DreamBank.all(dir: dir).map(&:home)
      assert_equal %w[universal], DreamBank.platform(dir: dir).map(&:slug)
      assert_equal %w[review], DreamBank.soul("carl", dir: dir).map(&:slug), "a proposed dream reaches no soul"
      assert_equal %w[review], DreamBank.soul("alex", dir: dir).map(&:slug), "alex is alex"
      assert_equal %w[contest], DreamBank.soul("turf_monster", dir: dir).map(&:slug)
      assert_empty DreamBank.soul("jasper", dir: dir)
    end
  end

  def test_unit_soul_context_names_the_seat_its_role_page_and_the_task
    dream = DreamBank.parse(tagged("soul: turf-monster"), slug: "contest")
    context = DreamBank.soul_context("turf_monster", [ dream ], task: "some-task")

    assert_includes context, "## Turf Monster's dream sequence · task some-task"
    assert_includes context, "`docs/agents/agents/turf_monster/role.md`"
    assert_includes context, "A dream never overrides a First Rule or an SOP."
    assert_includes context, "**Q: Do I merge on one read?** (`contest`)"
    assert_includes context, "Why: A late blocker"
    assert_equal "", DreamBank.soul_context("carl", [])
    assert_equal "", DreamBank.soul_context("nobody", [ dream ])
  end

  def test_unit_announce_prints_a_souls_sequence_and_never_raises
    Dir.mktmpdir do |dir|
      write(dir, "carl/review.md", tagged("soul: carl"))
      io = StringIO.new

      DreamBank.announce("carl", io: io, dir: dir)
      assert_includes io.string, "## Carl's dream sequence"

      [ "jasper", "nobody", "", nil ].each do |soul|
        quiet = StringIO.new
        DreamBank.announce(soul, io: quiet, dir: dir)
        assert_equal "", quiet.string, "#{soul.inspect} has nothing to print"
      end
      DreamBank.announce("carl", io: nil, dir: dir)
    end
  end

  def test_unit_platform_context_adds_the_helper_roster_inside_the_budget
    dreams = three_dreams
    plain = DreamBank.context(dreams)
    full = DreamBank.platform_context(dreams)

    assert full.start_with?(plain), "the dreams come first, whole"
    assert_includes full, "### Helper agents"
    assert_includes full, "`carl` Lead Architect"
    assert_includes full, "`bin/dream <soul>`"
    assert_equal plain, DreamBank.platform_context(dreams, budget: plain.size), "the roster never costs a dream"
    assert_operator DreamBank.platform_context(dreams, budget: full.size).size, :<=, full.size
    assert_equal "", DreamBank.platform_context([]), "no dreams, no block"
  end

  # ── step dreams, budgets and moment cards ──────────────────────────────────

  STEP = "sop: building-sop\nstep: begin"

  def test_unit_a_step_dream_names_one_registered_sop_and_step_and_no_soul
    dream = DreamBank.parse(tagged(STEP), slug: "s")

    assert dream.step?
    assert_equal %w[building-sop begin], [ dream.sop, dream.step ]
    refute dream.platform?, "a step dream never loads at session start"
    assert_equal "sops/building-sop", dream.sequence
    assert_includes DreamBank.sop_names, "qa-release", "control: the registry was read"

    assert_equal [ "unknown sop `no-such-sop`; it is not in the SOP registry" ],
                 DreamBank.errors({ "sop" => "no-such-sop", "step" => "begin" })
    assert_equal [ "a step dream names exactly one `sop` and one `step`" ],
                 DreamBank.errors({ "sop" => "building-sop" })
    assert_equal [ "a step dream names exactly one `sop` and one `step`" ],
                 DreamBank.errors({ "sop" => "building-sop", "step" => %w[begin submit] })
    assert_equal [ "a step dream carries no `soul` tag; it loads at its SOP step" ],
                 DreamBank.errors({ "sop" => "building-sop", "step" => "begin", "soul" => "carl" })
    assert_equal [ "step value `Two Words` is not one lowercase token" ],
                 DreamBank.errors({ "sop" => "building-sop", "step" => "Two Words" })
    assert_empty DreamBank.errors({ "sop" => "building-sop", "step" => "begin" })
    assert_nil DreamBank.parse(tagged("sop: no-such-sop\nstep: begin"), slug: "x"), "an unknown sop loads nowhere"
    assert_empty DreamBank.errors({ "sop" => "no-such-sop", "step" => "begin" }, sops: []),
                 "an unreadable registry (the installed tooling tree) judges no sop"
  end

  def approved_dreams(count, extra)
    (1..count).map { |n| DreamBank.parse(tagged(extra, question: "Question #{n}?"), slug: "d#{n}") }
  end

  def test_unit_budget_errors_name_the_layer_over_its_cap
    assert_empty DreamBank.budget_errors(approved_dreams(25, "") + approved_dreams(20, "soul: carl") +
                                         approved_dreams(5, STEP))

    over = DreamBank.budget_errors(approved_dreams(26, "") + approved_dreams(21, "soul: [carl, alex]") +
                                   approved_dreams(6, STEP) + approved_dreams(5, "sop: building-sop\nstep: submit"))
    assert_equal 4, over.size, over.inspect
    assert_includes over, "layer platform holds 26 approved dreams; its budget is 25. " \
                          "A full layer means a swap, not an add: retire one before approving another."
    assert(over.any? { |line| line.start_with?("layer soul carl holds 21 approved dreams; its budget is 20.") })
    assert(over.any? { |line| line.start_with?("layer soul alex holds 21") }, "a dream counts against each soul")
    assert(over.any? { |line| line.start_with?("layer step building-sop · begin holds 6 approved dreams; its budget is 5.") })
    refute(over.any? { |line| line.include?("submit") }, "a step at its cap is not over")
  end

  def test_unit_proposed_dreams_do_not_count_against_a_budget
    proposed = (1..30).map do |n|
      DreamBank.parse(tagged("", question: "Q#{n}?").sub("status: approved", "status: proposed"), slug: "p#{n}")
    end
    assert_empty DreamBank.budget_errors(proposed)
  end

  def test_unit_moment_card_prints_the_steps_approved_dreams_short
    begin_dream = DreamBank.parse(tagged(STEP, question: "At begin, what?"), slug: "at-begin")
    other = DreamBank.parse(tagged("sop: building-sop\nstep: submit"), slug: "at-submit")
    proposed = DreamBank.parse(tagged(STEP).sub("status: approved", "status: proposed"), slug: "waiting")
    card = DreamBank.moment_card([ begin_dream, other, proposed, *three_dreams ], sop: "building-sop", step: "begin")

    assert card.start_with?("## Moment: building-sop · begin\n")
    assert_includes card, "**Q: At begin, what?** (`at-begin`)\nA: No. Wait for the report."
    refute_includes card, "Why:", "a card is question and answer only"
    refute_includes card, "at-submit"
    refute_includes card, "waiting", "a proposed dream prints nowhere"
    assert_equal "", DreamBank.moment_card(three_dreams, sop: "building-sop", step: "begin")
  end

  def test_unit_moment_prints_offline_and_never_raises
    Dir.mktmpdir do |dir|
      write(dir, "sops/qa-release/rerun.md", tagged("sop: qa-release\nstep: prepare", question: "Red CI?"))
      io = StringIO.new
      DreamBank.moment(sop: "qa-release", step: "prepare", io: io, dir: dir)
      assert_includes io.string, "## Moment: qa-release · prepare"

      quiet = StringIO.new
      DreamBank.moment(sop: "qa-release", step: "ship", io: quiet, dir: dir)
      assert_equal "", quiet.string, "no dream for the step, no card"

      broken = Object.new
      def broken.puts(*) = raise(IOError, "closed stream")
      assert_nil DreamBank.moment(sop: "qa-release", step: "prepare", io: broken, dir: dir)
      assert_nil DreamBank.moment(sop: "qa-release", step: "prepare", io: io, dir: File.join(dir, "missing"))
    end
  end

  # A deeply nested dream overflows the YAML parser with a SystemStackError, which
  # is not a StandardError. Neither moment nor announce may let it out.
  def test_unit_moment_and_announce_survive_a_dream_that_overflows_the_stack
    Dir.mktmpdir do |dir|
      depth = 20_000
      write(dir, "sops/qa-release/deep.md",
            tagged("sop: qa-release\nstep: prepare\ntopic: #{"[" * depth}#{"]" * depth}", question: "Deep?"))
      write(dir, "carl/deep.md", tagged("soul: carl\ntopic: #{"[" * depth}#{"]" * depth}", question: "Deep?"))

      assert_nil DreamBank.moment(sop: "qa-release", step: "prepare", io: StringIO.new, dir: dir)
      assert_nil DreamBank.announce("carl", io: StringIO.new, dir: dir)
      assert_equal :ok, DreamBank.after_moment(sop: "qa-release", step: "prepare", io: StringIO.new, dir: dir) { :ok }
    end
  end

  def test_unit_after_moment_prints_the_card_on_every_way_out_and_keeps_the_result
    Dir.mktmpdir do |dir|
      write(dir, "sops/qa-release/rerun.md", tagged("sop: qa-release\nstep: prepare", question: "Red CI?"))
      io = StringIO.new
      assert_equal :qa_not_green, DreamBank.after_moment(sop: "qa-release", step: "prepare", io: io, dir: dir) { :qa_not_green }
      assert_equal 1, io.string.scan("## Moment").size

      aborted = StringIO.new
      error = assert_raises(SystemExit) do
        DreamBank.after_moment(sop: "qa-release", step: "prepare", io: aborted, dir: dir) { exit 2 }
      end
      assert_equal 2, error.status, "the command's own exit stands"
      assert_includes aborted.string, "## Moment: qa-release · prepare"

      broken = Object.new
      def broken.puts(*) = raise(IOError, "closed stream")
      assert_equal :ok, DreamBank.after_moment(sop: "qa-release", step: "prepare", io: broken, dir: dir) { :ok },
                   "a card that cannot print never replaces the command's result"
    end
  end

  def test_unit_index_lists_step_dreams_under_their_sop_step
    Dir.mktmpdir do |dir|
      write(dir, "sops/building-sop/at-begin.md", tagged("#{STEP}\ntopic: author", question: "At begin?"))
      write(dir, "sops/clean-infra/reclaim.md", tagged("sop: clean-infra\nstep: reclaim", question: "Reclaim?"))
      index = DreamBank.index(dir: dir)

      assert_includes index, "## Step building-sop · begin (1)\n\nLoads at: the moment card of `bin/task begin`"
      assert_includes index, "| [`at-begin`](sops/building-sop/at-begin.md) | At begin? | topic: author | approved |"
      assert_includes index, "## Step clean-infra · reclaim (1)\n\nLoads at: no command prints this step yet"
      refute_includes index, "## Platform (1)", "a step dream is not platform"
    end
  end

  def test_unit_every_moment_names_a_registered_sop
    DreamBank::MOMENTS.each_key do |(sop, step)|
      assert_includes DreamBank.sop_names, sop
      assert_match DreamBank::TAG_VALUE, step
    end
  end

  # ── the real bank ──────────────────────────────────────────────────────────

  def bank_files
    Dir.glob(File.join(DreamBank::DEFAULT_DIR, "**", "*.md")).reject { |p| DreamBank::SKIPPED.include?(File.basename(p)) }
  end

  def test_unit_every_tracked_dream_parses_with_a_known_status
    dreams = DreamBank.all

    assert_operator dreams.size, :>=, 20, "the bank lost dreams; DEFAULT_DIR may point at the wrong place"
    assert_equal bank_files.map { |p| File.basename(p, ".md") }.sort, dreams.map(&:slug).sort,
                 "a dream file failed to parse, so it would load nowhere and say nothing"
    assert_equal dreams.map(&:slug).uniq, dreams.map(&:slug), "two dreams share a slug"
    dreams.each do |dream|
      assert_includes %w[proposed approved], dream.status, "#{dream.slug} has an unknown status"
      refute_empty dream.why, "#{dream.slug} gives no reason; a dream without its why is a rule"
    end
  end

  def test_unit_every_dream_lives_in_the_directory_its_soul_tag_names
    DreamBank.all.each do |dream|
      assert_equal dream.sequence, dream.home, "#{dream.slug} is tagged for #{dream.sequence} and filed under #{dream.home}"
    end
  end

  def test_unit_the_real_bank_has_both_sequences
    assert_operator DreamBank.platform.size, :>=, 12
    assert_operator DreamBank.soul("carl").size, :>=, 3
    assert_equal DreamBank.approved.size, DreamBank.platform.size + DreamBank.approved.reject(&:platform?).size
  end

  # Growth that would trim a soul's selected dreams, or their Why lines, fails here.
  def test_unit_every_souls_selected_dreams_fit_the_claim_budget_in_the_real_bank
    approved = DreamBank.approved
    DreamBank.roster.each_key do |soul|
      picked = DreamSelector.select(DreamSelector.task({}), approved, soul: soul).picked
      text = DreamBank.task_context(soul, approved, facts: {}, task: "some-task")

      assert_operator text.size, :<=, DreamBank::CALL_BUDGET, soul
      picked.each do |dream|
        assert_includes text, DreamBank.dream_block(dream),
                        "#{soul}: `#{dream.slug}` does not fit a claim with its Why. Shorten a dream or retire one."
      end
    end
    assert_operator DreamBank.roster.keys.count { |soul| DreamBank.soul(soul).any? }, :>=, 2, "control: souls with dreams were read"
  end

  # Going over a layer's budget fails CI, naming the layer.
  def test_unit_every_layer_of_the_real_bank_fits_its_budget
    dreams = DreamBank.all
    assert_operator dreams.count(&:approved?), :>=, 12, "control: approved dreams were read"
    assert_empty DreamBank.budget_errors(dreams)
  end

  def test_unit_the_real_bank_seeds_step_dreams_proposed
    steps = DreamBank.all.select(&:step?).to_h { |dream| [ dream.slug, [ dream.sop, dream.step ] ] }
    assert_equal %w[building-sop begin], steps["pass-the-author-at-begin"]
    assert_equal %w[clean-infra reclaim], steps["reclaim-desks-held-only-by-test-artifacts"]
  end

  # Alex McRitchie dropped this dream in chat on 2026-11-08 ("Good call on the dream"):
  # a same-SHA red then green is a defect with a cause, never a re-run.
  def test_unit_the_retired_rerun_dream_stays_out_of_the_bank
    slugs = DreamBank.all.map(&:slug)
    assert_includes slugs, "pass-the-author-at-begin", "control: the real bank was read"
    refute_includes slugs, "rerun-the-whole-run-before-ejecting"
  end

  def test_unit_index_matches_generator
    assert_equal DreamBank.index, File.read(File.join(DreamBank::DEFAULT_DIR, "INDEX.md")),
                 "docs/agents/dreams/INDEX.md is stale. Run `bin/dream index --write`."
  end

  def test_unit_index_lists_a_dream_under_every_sequence_it_loads_in
    Dir.mktmpdir do |dir|
      write(dir, "platform/universal.md", DREAM)
      write(dir, "carl/review.md", tagged("soul: [carl, alex]\ntopic: [review, merge]", question: "Carl | Alex?"))

      index = DreamBank.index(dir: dir)

      assert_includes index, "2 dreams."
      assert_includes index, "## Platform (1)"
      assert_includes index, "## Carl (1)\n\nLoads at: `bin/dream carl`"
      assert_includes index, "## Alex (1)", "the roster names the alex soul Alex"
      assert_equal 2, index.scan("| [`review`](carl/review.md) | Carl \\| Alex? | topic: review, merge | approved |").size
      refute_includes index, "## Jasper"
    end
  end

  private

  def write(dir, relative, text)
    path = File.join(dir, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end
end
