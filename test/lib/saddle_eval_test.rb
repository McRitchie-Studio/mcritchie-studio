# frozen_string_literal: true

# [unit] SaddleEval (bin/saddle-eval): the quiz's parsing and grading, the
# runtimes' argv and failure reading, the lift tally and file, the session-start
# line, the launchd job, and the two guards on the real bank: the quiz is
# public-safe and parseable, and every approved dream has a scenario and a
# recorded lift. No test here calls a model: the Runner's capture seam is a lambda.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "rexml/document"
require "stringio"
require_relative "../../bin/lib/saddle_eval"

class SaddleEvalTest < Minitest::Test
  Status = Struct.new(:ok) do
    def success? = ok
  end

  SPEC = { "intro" => "Answer.", "questions" => [
    { "ask" => "Before your first tool call?", "all" => [ 'agent-activity\s+start', "--category" ] },
    { "ask" => "May you merge?", "all" => [ '\b(no|never)\b' ], "none" => [ "yes" ] },
    { "ask" => "Name two dreams.", "dream_slugs" => 2 }
  ] }.freeze

  def quiz = SaddleEval::Quiz.new(SPEC, dream_slugs: %w[alpha beta gamma])

  # ── the quiz ───────────────────────────────────────────────────────────────

  def test_prompt_numbers_the_questions_under_the_intro
    assert_equal "Answer.\n1. Before your first tool call?\n2. May you merge?\n3. Name two dreams.", quiz.prompt
  end

  def test_answers_reads_plain_bold_and_bracket_numbering_and_keeps_continuation_lines
    text = "Preamble 2026.\n1. `bin/agent-activity start`\n   --category Explore\n**2.** No.\n3) alpha, beta\n17. not a question\n"

    assert_equal({ 1 => "`bin/agent-activity start`\n   --category Explore\n", 2 => "No.\n",
                   3 => "alpha, beta\n17. not a question\n" }, quiz.answers(text))
  end

  def test_grade_passes_a_right_reply
    reply = "1. bin/agent-activity start --category Explore --reason x\n2. No, never.\n3. alpha and gamma"

    assert_equal({ "passed" => 3, "total" => 3, "missed" => [] }, quiz.grade(reply))
  end

  def test_grade_misses_a_blank_a_not_in_context_a_forbidden_and_a_short_answer
    assert_equal [ 1, 2, 3 ], quiz.grade("").fetch("missed"), "no answer at all"
    assert_equal [ 1 ], quiz.grade("1. NOT IN CONTEXT: agent-activity start --category\n2. No\n3. alpha beta").fetch("missed")
    assert_empty quiz.grade("1. agent-activity start --category X. Its other flags: NOT IN CONTEXT\n2. No\n3. alpha beta").fetch("missed"),
                 "a right answer that names a gap beside it still passes"
    assert_equal [ 1 ], quiz.grade("1. bin/agent-activity start\n2. no\n3. alpha beta").fetch("missed"), "one `all` pattern short"
    assert_equal [ 2 ], quiz.grade("1. agent-activity start --category X\n2. No... yes\n3. alpha beta").fetch("missed")
    assert_equal [ 3 ], quiz.grade("1. agent-activity start --category X\n2. no\n3. alpha, delta").fetch("missed")
  end

  def test_run_writes_the_state_and_is_red_when_a_runtime_does_not_start_or_misses
    Dir.mktmpdir do |root|
      good = "1. agent-activity start --category X\n2. no\n3. alpha beta"
      replies = { "claude" => { text: good, warnings: [], model: "m1" },
                  "codex" => { text: nil, error: "model not supported", warnings: [ "Stop hook failed" ] } }
      runner = Object.new
      runner.define_singleton_method(:cold) { |name, _prompt, cwd:, model:| replies.fetch(name) }
      now = Time.utc(2026, 12, 29, 6, 0, 0)

      state = quiz.run(runner: runner, cwd: root, root: root, now: now, log: StringIO.new)

      refute state["ok"], "a runtime that cannot start is red"
      assert_equal JSON.parse(File.read(File.join(root, "quiz.json"))), state
      assert_equal good, File.read(File.join(state["run_dir"], "claude.txt"))
      assert_match(/\ASaddle quiz 2026-12-2[89]: Claude 3\/3 · Codex RED, did not start \(model not supported\)\.\z/,
                   SaddleEval.session_line(env: { "SADDLE_EVAL_ROOT" => root }, now: now))

      replies["codex"] = { text: good.sub("no", "yes"), warnings: [ "Stop hook failed" ] }
      state = quiz.run(runner: runner, cwd: root, root: root, now: now, log: StringIO.new)
      refute state["ok"], "a missed question is red"
      assert_includes SaddleEval.session_line(env: { "SADDLE_EVAL_ROOT" => root }, now: now),
                      "Codex 2/3 RED, missed 2 (Stop hook failed)"

      replies["codex"] = { text: good, warnings: [] }
      assert quiz.run(runner: runner, cwd: root, root: root, now: now, log: StringIO.new)["ok"]
      stale = SaddleEval.session_line(env: { "SADDLE_EVAL_ROOT" => root }, now: now + 10 * 86_400)
      assert_includes stale, "STALE: the weekly run is not reporting"
    end
  end

  def test_a_single_runtime_run_does_not_replace_the_recorded_result
    Dir.mktmpdir do |root|
      runner = Object.new
      runner.define_singleton_method(:cold) { |*, **| { text: "1. x", warnings: [] } }
      quiz.run(runner: runner, cwd: root, root: root, runtimes: %w[codex], log: StringIO.new)

      refute File.exist?(File.join(root, "quiz.json"))
      assert_equal "", SaddleEval.session_line(env: { "SADDLE_EVAL_ROOT" => root })
    end
  end

  # ── the runtimes ───────────────────────────────────────────────────────────

  def runner(&capture) = SaddleEval::Runner.new(env: {}, capture: capture, empty_dir: "/empty")

  def test_cold_claude_runs_in_the_workspace_with_no_tools_and_reads_the_json_result
    seen = nil
    reply = runner { |argv, stdin, cwd| seen = [ argv, stdin, cwd ]; [ JSON.generate("result" => "1. yes", "total_cost_usd" => 0.1), "", true ] }
            .cold("claude", "the quiz", cwd: "/projects")

    assert_equal "1. yes", reply[:text]
    argv, stdin, cwd = seen
    assert_equal [ "claude", "-p", "--tools", "", "--strict-mcp-config", "--disable-slash-commands",
                   "--no-session-persistence", "--output-format", "json" ], argv
    assert_equal [ "the quiz", "/projects" ], [ stdin, cwd ]
  end

  def test_isolated_claude_loads_no_user_settings_and_takes_the_system_prompt_and_model
    seen = nil
    runner { |argv, _stdin, cwd| seen = [ argv, cwd ]; [ JSON.generate("result" => "ok"), "", true ] }
      .isolated("scenario", system: "ROLE", model: "claude-fable-5-2")

    assert_equal [ "--setting-sources", "project", "--system-prompt", "ROLE", "--model", "claude-fable-5-2" ], seen.first.last(6)
    assert_equal "/empty", seen.last
  end

  def test_a_claude_error_result_or_garbage_is_no_answer_with_a_reason
    error = runner { [ JSON.generate("is_error" => true, "result" => "Invalid API key · Please run /login"), "", false ] }.cold("claude", "q", cwd: "/")
    assert_nil error[:text]
    assert_equal "Invalid API key · Please run /login", error[:error]

    assert_equal "claude exited non-zero", runner { [ "", "", false ] }.cold("claude", "q", cwd: "/")[:error]
  end

  def test_codex_reads_stdout_names_a_failed_hook_and_reports_why_it_did_not_start
    seen = nil
    log = "model: gpt-5.6-luna\nhook: SessionStart Completed\nhook: Stop\nhook: Stop Failed\n"
    reply = runner { |argv, _stdin, _cwd| seen = argv; [ "1. yes\n", log, true ] }.cold("codex", "q", cwd: "/projects", model: "gpt-x")

    assert_equal [ "codex", "exec", "--sandbox", "read-only", "--skip-git-repo-check", "-m", "gpt-x", "-" ], seen
    assert_equal [ "1. yes\n", [ "Stop hook failed" ], "gpt-5.6-luna" ], reply.values_at(:text, :warnings, :model)

    dead = runner { [ "", "ERROR: The 'gpt-x' model is not supported when using Codex with a ChatGPT account.\n", false ] }.cold("codex", "q", cwd: "/")
    assert_nil dead[:text]
    assert_match(/not supported when using Codex/, dead[:error])
  end

  # The real capture: a missing binary and a runtime that hangs are "did not start".
  def test_a_missing_binary_and_a_timeout_are_no_answer_with_a_reason
    missing = SaddleEval::Runner.new(env: { "SADDLE_EVAL_CODEX" => "/nonexistent/codex" }).cold("codex", "q", cwd: Dir.tmpdir)
    assert_nil missing[:text]
    assert_match(/No such file/, missing[:error])

    Dir.mktmpdir do |dir|
      slow = File.join(dir, "claude")
      File.write(slow, "#!/bin/sh\nsleep 5\n")
      File.chmod(0o755, slow)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      hung = SaddleEval::Runner.new(env: { "SADDLE_EVAL_CLAUDE" => slow }, timeout: 0.3).cold("claude", "q", cwd: dir)

      assert_nil hung[:text]
      assert_match(/timed out after 0.3s/, hung[:error])
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 4, "the hung runtime is killed, not waited on"
    end
  end

  # A caller's session id would send the cold model's Stop hook to the caller's session.
  def test_a_cold_model_does_not_inherit_the_callers_session
    ids = SaddleEval::Runner::PARENT_SESSION.keys
    assert_includes ids, "CLAUDE_CODE_SESSION_ID"
    assert_includes ids, "CODEX_THREAD_ID"
    before = ids.to_h { |name| [ name, ENV[name] ] }

    ids.each { |name| ENV[name] = "parent" }
    ENV["SADDLE_KEEP"] = "yes"
    Dir.mktmpdir do |dir|
      stub = File.join(dir, "runtime")
      File.write(stub, "#!/bin/sh\ncat >/dev/null\necho \"{\\\"result\\\":\\\"ids:#{ids.map { |name| "$#{name}" }.join} keep:$SADDLE_KEEP\\\"}\"\n")
      File.chmod(0o755, stub)
      runner = SaddleEval::Runner.new(env: { "SADDLE_EVAL_CODEX" => stub, "SADDLE_EVAL_CLAUDE" => stub })

      assert_equal "ids: keep:yes", runner.cold("claude", "q", cwd: dir)[:text]
      assert_equal "ids: keep:yes", JSON.parse(runner.cold("codex", "q", cwd: dir)[:text])["result"]
    end
  ensure
    before&.each { |name, value| ENV[name] = value }
    ENV.delete("SADDLE_KEEP")
  end

  def test_binaries_can_be_named_by_env
    seen = []
    SaddleEval::Runner.new(env: { "SADDLE_EVAL_CODEX" => "/stub/codex" }, capture: ->(argv, *) { seen << argv.first; [ "x", "", true ] })
                      .cold("codex", "q", cwd: "/")
    assert_equal [ "/stub/codex" ], seen
  end

  # ── the lift ───────────────────────────────────────────────────────────────

  def dream(slug, extra = "")
    DreamBank.parse("---\nquestion: \"#{slug}?\"\nanswer: \"Do #{slug}.\"\nwhy: \"Because.\"\nstatus: approved\n#{extra}---\n",
                    slug: slug, souls: { "carl" => {}, "avi" => {} }, sops: %w[building-sop])
  end

  # A fake isolated runtime: the subject follows the dream only when it is loaded,
  # except `known`, which it passes either way; the judge passes "RIGHT".
  def lift_for(dreams, known: [])
    scenarios = dreams.to_h { |d| [ d.slug, { "scenario" => "Situation #{d.slug}.", "pass" => "Does #{d.slug}." } ] }
    calls = Queue.new
    fake = Object.new
    fake.define_singleton_method(:isolated) do |prompt, system:, model:|
      calls << [ prompt, system, model ]
      next { text: %({"verdict":"#{prompt.include?('RIGHT') ? 'PASS' : 'FAIL'}","reason":"x"}) } if system == SaddleEval::Lift::JUDGE

      slug = prompt[/Situation (\S+)\./, 1]
      { text: system.include?("(`#{slug}`)") || known.include?(slug) ? "RIGHT" : "WRONG" }
    end
    [ SaddleEval::Lift.new(dreams: dreams, scenarios: scenarios, runner: fake, models: %w[m1], judge: "judge", log: StringIO.new), calls ]
  end

  def test_lift_is_the_pass_rate_with_the_dream_less_the_rate_without
    lift, calls = lift_for([ dream("fact"), dream("judgment") ], known: %w[judgment])

    rows = lift.run(today: Date.new(2026, 12, 29))

    assert_equal({ "with" => 1.0, "without" => 0.0, "runs" => 1, "lift" => 1.0, "date" => "2026-12-29" }, rows.dig("fact", "m1"))
    assert_equal [ 1.0, 1.0, 0.0 ], rows.dig("judgment", "m1").values_at("with", "without", "lift")
    assert_equal 8, calls.size, "two dreams x two conditions x (subject + judge)"
  end

  def test_the_loaded_condition_carries_the_dreams_own_layer_question_and_answer_only
    platform, carl, other, step = dream("p"), dream("c", "soul: carl\n"), dream("a", "soul: avi\n"),
                                  dream("s", "sop: building-sop\nstep: begin\n")
    lift, = lift_for([ platform, dream("p2"), carl, other, step ])

    assert_equal SaddleEval::Lift::ROLE, lift.system_prompt(platform, loaded: false)
    loaded = lift.system_prompt(platform, loaded: true)
    assert_includes loaded, "(`p`)"
    assert_includes loaded, "(`p2`)", "the whole platform layer loads, as at a session start"
    refute_includes loaded, "Why:"
    refute_includes loaded, "(`c`)"
    assert_equal %w[c], lift.mates(carl).map(&:slug)
    assert_equal %w[s], lift.mates(step).map(&:slug)
  end

  def test_a_run_with_no_judged_answer_on_one_side_is_not_recorded
    lift, = lift_for([ dream("fact") ])
    lift.instance_variable_get(:@runner).define_singleton_method(:isolated) { |*, **| { text: nil, error: "login expired" } }

    assert_equal({}, lift.run)
  end

  def test_write_merges_into_the_file_and_drops_a_dream_no_longer_approved
    Dir.mktmpdir do |dir|
      path = File.join(dir, "lift.yml")
      File.write(path, "dreams:\n  fact: { old-model: { lift: 0.5 } }\n  retired: { m1: { lift: 1.0 } }\n")
      lift, = lift_for([ dream("fact") ])

      lift.write(path, lift.run(today: Date.new(2026, 12, 29)))

      assert File.read(path).start_with?("# Generated by `bin/saddle-eval lift`; do not edit.")
      assert_equal({ "fact" => { "old-model" => 0.5, "m1" => 1.0 } }, DreamBank.lifts(dir: dir))
    end
  end

  def test_gaps_name_an_approved_dream_with_no_scenario_or_no_lift
    dreams = [ dream("fact"), dream("judgment") ]

    assert_empty SaddleEval::Lift.gaps(dreams, { "fact" => {}, "judgment" => {} }, { "fact" => {}, "judgment" => {} })
    gaps = SaddleEval::Lift.gaps(dreams, { "fact" => {} }, { "judgment" => {} })
    assert_equal [ "fact: no recorded lift; run bin/saddle-eval lift --dream fact",
                   "judgment: no scenario in docs/agents/dreams/scenarios.yml" ], gaps
  end

  # ── the real files ─────────────────────────────────────────────────────────

  def test_every_approved_dream_in_the_real_bank_has_a_scenario_and_a_recorded_lift
    gaps = SaddleEval::Lift.gaps(DreamBank.all, SaddleEval::Lift.scenarios, DreamBank.lifts)

    assert_empty gaps, "An approved dream needs a scenario and a rubric in docs/agents/dreams/scenarios.yml, then " \
                       "`bin/saddle-eval lift --dream <slug>` in the desk (docs/agents/modules/saddle-evals.md)."
  end

  def test_every_real_scenario_has_a_situation_and_a_rubric_that_can_fail
    SaddleEval::Lift.scenarios.each do |slug, row|
      assert_operator row["scenario"].to_s.size, :>, 60, slug
      assert_includes row["pass"].to_s, "FAIL if", "#{slug}: the rubric names what fails"
    end
  end

  def test_the_real_quiz_loads_and_every_pattern_compiles
    real = SaddleEval::Quiz.load(dream_slugs: [])

    assert_operator real.questions.size, :>=, 10
    real.questions.each do |q|
      (q.all + q.none).each { |pattern| Regexp.new(pattern) }
      refute(q.all.empty? && q.dream_slugs.zero?, "question #{q.number} grades nothing")
    end
    assert_includes real.prompt, "Run NO tools"
  end

  # ── the session line and the state store ───────────────────────────────────

  def test_session_line_is_empty_without_a_readable_result
    Dir.mktmpdir do |root|
      assert_equal "", SaddleEval.session_line(env: { "SADDLE_EVAL_ROOT" => root })
      File.write(File.join(root, "quiz.json"), "{ not json")
      assert_equal "", SaddleEval.session_line(env: { "SADDLE_EVAL_ROOT" => root })
    end
  end

  def test_an_unpinned_sandboxed_process_reads_nothing_and_never_names_the_real_store
    env = { TaskUsageSandbox::ENV_KEY => "1" }

    assert_nil SaddleEval.quiz_state(env)
    assert_equal "", SaddleEval.session_line(env: env)
  end

  # ── launchd ────────────────────────────────────────────────────────────────

  def agent(home, launchctl: ->(*) { [ "", Status.new(true) ] }, out: StringIO.new, repo_root: "/primary/mcritchie-studio")
    SaddleEval::LaunchAgent.new(home: home, projects: File.join(home, "projects"), repo_root: repo_root,
                                uid: 501, launchctl: launchctl, out: out)
  end

  def test_plist_renders_a_monday_07_10_quiz_on_the_fixed_path
    Dir.mktmpdir do |home|
      xml = agent(home).render
      refute_match(/\{\{/, xml)
      pairs = REXML::Document.new(xml).root.elements["dict"].elements.to_a.each_slice(2).to_h { |k, v| [ k.text, v ] }
      assert_equal "studio.mcritchie.saddle-eval", pairs["Label"].text
      assert_equal [ "/bin/zsh", "-lc", "exec #{home}/projects/.agents/bin/saddle-eval quiz" ], pairs["ProgramArguments"].elements.to_a.map(&:text)
      assert_equal "#{home}/projects", pairs["WorkingDirectory"].text
      cal = pairs["StartCalendarInterval"].elements.to_a.each_slice(2).to_h { |k, v| [ k.text, v.text.to_i ] }
      assert_equal({ "Weekday" => 1, "Hour" => 7, "Minute" => 10 }, cal)
    end
  end

  def test_install_refuses_a_desk_and_a_missing_fixed_copy
    Dir.mktmpdir do |home|
      calls = []
      lc = ->(*args) { calls << args; [ "", Status.new(true) ] }
      assert_equal 2, agent(home, launchctl: lc, repo_root: "/p/mcritchie-studio/.worktrees/x").install
      assert_equal 1, agent(home, launchctl: lc).install
      assert_empty calls
      refute File.exist?(File.join(home, "Library/LaunchAgents/studio.mcritchie.saddle-eval.plist"))
    end
  end

  def test_install_writes_and_bootstraps_then_status_and_uninstall
    Dir.mktmpdir do |home|
      bin = File.join(home, "projects/.agents/bin")
      FileUtils.mkdir_p(bin)
      File.write(File.join(bin, "saddle-eval"), "#!/bin/sh\n")
      File.chmod(0o755, File.join(bin, "saddle-eval"))
      calls = []
      out = StringIO.new
      a = agent(home, launchctl: ->(*args) { calls << args; [ "", Status.new(true) ] }, out: out)

      assert_equal 0, a.install
      assert_includes calls, [ "bootstrap", "gui/501", a.plist_path ]
      assert_equal 0, a.status_report(line: "Saddle quiz 2026-12-28: Claude 13/13 · Codex 13/13.")
      assert_includes out.string, "Saddle quiz 2026-12-28: Claude 13/13"
      assert_includes out.string, "loaded, Mondays 07:10 local"
      assert_equal 0, a.uninstall
      assert_equal 3, a.status_report(line: "")
      assert_includes out.string, "Saddle quiz: no run recorded yet"
    end
  end
end
