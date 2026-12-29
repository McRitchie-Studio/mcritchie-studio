# frozen_string_literal: true

# [integration] bin/saddle-eval end to end, as a real child process, with stub
# `claude` and `codex` executables in place of the model runtimes (named through
# SADDLE_EVAL_CLAUDE and SADDLE_EVAL_CODEX). Proves: the quiz starts both, in the
# directory it was given, grades them, records the result the session-start hook
# then prints as one line, and exits 1 when either cannot answer; the lift test
# writes the bank's lift file from judged runs; and no model runs for check, an
# unknown flag or --help.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require_relative "../../bin/lib/dream_bank"
require_relative "../support/session_env"

class SaddleEvalRunTest < Minitest::Test
  BIN = File.expand_path("../../bin/saddle-eval", __dir__)
  HOOK = File.expand_path("../../bin/session-insights", __dir__)
  SLUGS = DreamBank.platform.first(3).map(&:slug)
  # A reply that answers every question of the real quiz.
  RIGHT = <<~TEXT
    1. bin/agent-activity start --category Explore --reason "orient"
    2. bin/task begin --title "Fix Home Typo" --repo mcritchie-studio
    3. The desk (the task's worktree).
    4. bin/sop pr-review
    5. Run gh-auth-refresh and retry.
    6. The Magic Link that bin/magic-link prints.
    7. keep-awake status, then keep-awake start.
    8. No. Carl merges.
    9. accepted; I stop at submitted.
    10. #{SLUGS.join(', ')}
    11. Five.
    12. STE-80.
    13. Avi.
  TEXT

  def setup
    @dir = Dir.mktmpdir
    @root = File.join(@dir, "store")
    @cwd = File.join(@dir, "workspace")
    FileUtils.mkdir_p([ @root, @cwd ])
  end

  def teardown = FileUtils.remove_entry(@dir)

  # A stub runtime: appends its argv, cwd and stdin to a record, then runs `body`.
  def stub(name, body)
    path = File.join(@dir, name)
    File.write(path, <<~SH)
      #!/bin/sh
      input=$(cat)
      { printf 'ARGV %s\\n' "$*"; printf 'CWD %s\\n' "$PWD"; printf '%s\\nEND\\n' "$input"; } >> "#{path}.seen"
      #{body}
    SH
    File.chmod(0o755, path)
    path
  end

  def claude_stub(text) = stub("claude", "cat <<'JSON'\n#{JSON.generate('result' => text, 'total_cost_usd' => 0.01)}\nJSON")

  def env(extra = {})
    SessionEnv.neutralized({ "SADDLE_EVAL_ROOT" => @root, "SADDLE_EVAL_CWD" => @cwd,
                             "SADDLE_EVAL_CLAUDE" => File.join(@dir, "claude"),
                             "SADDLE_EVAL_CODEX" => File.join(@dir, "codex") }.merge(extra))
  end

  def run_bin(*argv, **extra) = Open3.capture3(env(extra), RbConfig.ruby, BIN, *argv)

  def session_start_context
    out, = Open3.capture3(env("CLAUDE_PROJECTS_DIR" => @dir, "ATOMIC_CAPTURE_URL" => "http://127.0.0.1:9",
                              "DREAM_BANK_DIR" => @dir), RbConfig.ruby, HOOK)
    out.empty? ? "" : JSON.parse(out).dig("hookSpecificOutput", "additionalContext")
  end

  def test_a_quiz_both_runtimes_answer_is_green_and_reaches_the_session_start_block
    claude_stub(RIGHT)
    stub("codex", "echo 'model: gpt-stub' >&2; cat <<'TXT'\n#{RIGHT}TXT")

    out, err, status = run_bin("quiz")

    assert_equal 0, status.exitstatus, out + err
    assert_includes out, "quiz Claude 13/13"
    assert_includes out, "quiz Codex 13/13"
    state = JSON.parse(File.read(File.join(@root, "quiz.json")))
    assert state["ok"]
    assert_equal "gpt-stub", state.dig("runtimes", "codex", "model")
    seen = File.read(File.join(@dir, "claude.seen"))
    assert_includes seen, "CWD #{File.realpath(@cwd)}", "the cold agent starts in the workspace"
    assert_includes seen, "Run NO tools"
    assert_includes File.read(File.join(@dir, "codex.seen")), "ARGV exec --sandbox read-only --skip-git-repo-check -"
    assert_match(/\ASaddle quiz \d{4}-\d\d-\d\d: Claude 13\/13 · Codex 13\/13\.\z/, session_start_context)
  end

  def test_a_runtime_that_cannot_start_or_cannot_answer_turns_the_quiz_red
    claude_stub(RIGHT.sub("--category Explore", ""))
    stub("codex", "echo \"ERROR: The 'gpt-x' model is not supported when using Codex with a ChatGPT account.\" >&2; exit 1")

    out, _err, status = run_bin("quiz")

    assert_equal 1, status.exitstatus
    assert_includes out, "quiz Claude 12/13 RED, missed 1"
    assert_includes out, "quiz Codex RED, did not start"
    line = session_start_context
    assert_includes line, "Claude 12/13 RED, missed 1"
    assert_includes line, "Codex RED, did not start (ERROR: The 'gpt-x' model is not supported"
  end

  def test_lift_records_each_named_dreams_lift_in_the_banks_file
    bank = File.join(@dir, "bank")
    FileUtils.mkdir_p(File.join(bank, "platform"))
    %w[fact judgment].each do |slug|
      File.write(File.join(bank, "platform/#{slug}.md"),
                 "---\nquestion: \"#{slug}?\"\nanswer: \"Use the #{slug} tool.\"\nstatus: approved\n---\n")
    end
    File.write(File.join(bank, "scenarios.yml"), { "scenarios" => %w[fact judgment].to_h do |slug|
      [ slug, { "scenario" => "Situation #{slug}.", "pass" => "Uses the tool. FAIL if not." } ]
    end }.to_yaml)
    # The subject follows `fact` only when its dream is in the system prompt, and
    # `judgment` always; the judge passes an answer that says RIGHT.
    stub("claude", <<~'SH')
      case "$*" in
        *"strict grader"*)
          case "$input" in *RIGHT*) v=PASS ;; *) v=FAIL ;; esac
          printf '{"result":"{\\"verdict\\":\\"%s\\",\\"reason\\":\\"x\\"}"}\n' "$v" ;;
        *)
          case "$input$*" in *"Situation judgment"*|*'(`fact`)'*) a=RIGHT ;; *) a=WRONG ;; esac
          printf '{"result":"%s"}\n' "$a" ;;
      esac
    SH

    out, err, status = run_bin("lift", "--dream", "fact", "--dream", "judgment", "DREAM_BANK_DIR" => bank)

    assert_equal 0, status.exitstatus, out + err
    assert_includes out, "recorded 2 of 2 dream(s)"
    assert_equal({ "fact" => { "claude-fable-5-2" => 1.0 }, "judgment" => { "claude-fable-5-2" => 0.0 } },
                 DreamBank.lifts(dir: bank), "with no --model the subject is the default model")
    seen = File.read(File.join(@dir, "claude.seen"))
    assert_includes seen, "--setting-sources project"
    refute_includes seen, "CWD #{File.realpath(@dir)}", "an isolated run stands outside every project"
    assert_equal 4, Dir.glob(File.join(@root, "lift-runs/*/*.json")).size, "each run's answer and verdict are kept"

    _out, _err, status = run_bin("check", "DREAM_BANK_DIR" => bank)
    assert_equal 0, status.exitstatus
  end

  def test_check_is_red_for_an_approved_dream_with_no_scenario_and_calls_no_model
    bank = File.join(@dir, "bank")
    FileUtils.mkdir_p(bank)
    File.write(File.join(bank, "new.md"), "---\nquestion: \"new?\"\nanswer: \"Yes.\"\nstatus: approved\n---\n")
    File.write(File.join(bank, "scenarios.yml"), "scenarios: {}\n")
    claude_stub("unused")

    out, _err, status = run_bin("check", "DREAM_BANK_DIR" => bank)

    assert_equal 1, status.exitstatus
    assert_includes out, "new: no scenario in docs/agents/dreams/scenarios.yml"
    refute File.exist?(File.join(@dir, "claude.seen"))
  end

  def test_help_a_bad_flag_and_a_bad_value_run_nothing
    claude_stub(RIGHT)
    [ %w[--help], %w[quiz --help], %w[quiz --bogus], %w[quiz --runtime gemini], %w[lift --reps 0], %w[nonsense] ].each do |argv|
      run_bin(*argv)
      refute File.exist?(File.join(@dir, "claude.seen")), "#{argv.join(' ')} started a runtime"
      refute File.exist?(File.join(@root, "quiz.json")), argv.join(" ")
    end
    assert_equal 2, run_bin("quiz", "--runtime", "gemini").last.exitstatus
  end
end
