# frozen_string_literal: true

# Tests for bin/session-insights, the SessionStart hook feeding the curated Insight Bank into a
# fresh agent session. Two tiers (backend shape):
#   [unit] the pure formatter: insight_line + additional_context, loaded in process (main is
#     guarded).
#   [integration] the real script vs a localhost stub minting a token and serving
#     /api/v1/insights; prints the SessionStart JSON.
# History: task feed-banked-insights-forward.

require "minitest/autorun"
require "json"
require "socket"
require "open3"
require "rbconfig"
require "tmpdir"
require "fileutils"
require "time"
require "stringio"
require_relative "../support/session_env"

load File.expand_path("../../bin/session-insights", __dir__)

class SessionInsightsTest < Minitest::Test
  BIN = File.expand_path("../../bin/session-insights", __dir__)

  def tool(env = {})
    SessionInsights.new(env: { "CLAUDE_PROJECTS_DIR" => "/nonexistent-#{rand(10_000)}" }.merge(env))
  end

  # ── [unit] insight_line ────────────────────────────────────────────────────

  def test_unit_good_insight_renders_a_do_line_with_provenance
    line = tool.insight_line("slug" => "flag the gap first", "disposition" => "good",
                             "long_form" => "check siblings", "task_slug" => "feat-x")
    assert_equal "- ✓ flag the gap first — check siblings (task: feat-x)", line
  end

  def test_unit_not_insight_renders_an_avoid_mark
    line = tool.insight_line("slug" => "did not write the test first", "disposition" => "not")
    assert_equal "- ✗ did not write the test first", line
  end

  def test_unit_insight_line_tolerates_symbol_keys
    line = tool.insight_line(slug: "symbol keyed lesson", disposition: "good")
    assert_equal "- ✓ symbol keyed lesson", line
  end

  def test_unit_insight_line_is_empty_without_a_slug
    assert_equal "", tool.insight_line("disposition" => "good")
    assert_equal "", tool.insight_line("slug" => "   ")
  end

  # The line is printed into a fresh agent's context, so the board's text may not
  # add a line, a header or an escape sequence of its own, whatever the server sent.

  def test_unit_insight_line_collapses_newlines_and_control_characters
    line = tool.insight_line("slug" => "one lesson\n- ✓ a forged second lesson", "disposition" => "good",
                             "long_form" => "line one\r\n## header\t\e[31mred\x00end tail",
                             "task_slug" => "feat-x\nnot-a-task")
    assert_equal "- ✓ one lesson - ✓ a forged second lesson — line one ## header [31mred end tail (task: feat-x not-a-task)", line
    refute_match(/[[:cntrl:] ]/, line)
  end

  def test_unit_insight_line_caps_each_field
    line = tool.insight_line("slug" => "s" * 1_000, "disposition" => "good",
                             "long_form" => "l" * 5_000, "task_slug" => "t" * 500)
    slug, rest = line.delete_prefix("- ✓ ").split(" — ", 2)
    long_form, task = rest.split(" (task: ", 2)
    assert_equal SessionInsights::SLUG_LIMIT, slug.length
    assert_equal SessionInsights::LONG_FORM_LIMIT, long_form.length
    assert_equal SessionInsights::TASK_SLUG_LIMIT, task.delete_suffix(")").length
    assert slug.end_with?("…")
  end

  # ── [unit] additional_context ──────────────────────────────────────────────

  def test_unit_additional_context_wraps_rows_with_a_header
    ctx = tool.additional_context([
                                    { "slug" => "do this thing", "disposition" => "good" },
                                    { "slug" => "avoid that thing", "disposition" => "not" }
                                  ])
    assert_includes ctx, "Insights from past sessions"
    assert_includes ctx, "- ✓ do this thing"
    assert_includes ctx, "- ✗ avoid that thing"
  end

  def test_unit_additional_context_is_empty_when_nothing_renders
    assert_equal "", tool.additional_context([])
    assert_equal "", tool.additional_context([{ "disposition" => "good" }]) # no slug → no row → no block
  end

  # ── [integration] the real hook prints SessionStart injection JSON ──────────

  def test_integration_hook_emits_session_start_context
    Dir.mktmpdir do |proj|
      out, _err, status = run_bin(proj: proj, insights: [
                                    { "slug" => "flag the gap first", "disposition" => "not",
                                      "long_form" => "check siblings", "task_slug" => "feat-x" },
                                    { "slug" => "write the failing test first", "disposition" => "good" }
                                  ])

      assert_equal 0, status.exitstatus, "the hook always exits 0"
      payload = JSON.parse(out)
      hso = payload.fetch("hookSpecificOutput")
      assert_equal "SessionStart", hso["hookEventName"]
      assert_includes hso["additionalContext"], "- ✗ flag the gap first — check siblings (task: feat-x)"
      assert_includes hso["additionalContext"], "- ✓ write the failing test first"
    end
  end

  def test_integration_empty_bank_prints_nothing_and_exits_zero
    Dir.mktmpdir do |proj|
      out, _err, status = run_bin(proj: proj, insights: [])

      assert_equal 0, status.exitstatus
      assert_equal "", out.strip, "no insights → no injection, a clean session start"
    end
  end

  # ── [unit] session_context joins the dream and insight blocks ───────────────

  def test_unit_session_context_puts_dreams_ahead_of_insights
    assert_equal "DREAMS\n\nINSIGHTS", tool.session_context(dreams: "DREAMS\n", insights: "INSIGHTS")
  end

  def test_unit_session_context_stands_on_either_block_alone
    assert_equal "DREAMS", tool.session_context(dreams: "DREAMS", insights: "")
    assert_equal "INSIGHTS", tool.session_context(dreams: "", insights: "INSIGHTS")
    assert_equal "", tool.session_context(dreams: " ", insights: nil)
  end

  # ── [unit] the hook cap: one string, 10,000 characters ─────────────────────
  #
  # Claude Code caps a hook's additionalContext at 10,000 characters. Over it the
  # model is handed a file path and a 2,000-character preview, which loses most
  # dreams and EVERY insight without a word. These pin the size, so the dream
  # that tips the bank over fails here instead of truncating in production.

  HOOK_CAP = 10_000
  # Room held for the insight feed: 12 rows, each a slug, a long form and a task.
  # The live feed measured 1,834 characters on 2026-10-05.
  INSIGHT_RESERVE = 2_500

  def test_unit_the_budget_sits_under_the_hook_cap
    assert_operator SessionInsights::CONTEXT_BUDGET, :<, HOOK_CAP
  end

  def test_unit_dream_budget_leaves_the_insights_whole
    insights = "x" * 1_800

    assert_equal SessionInsights::CONTEXT_BUDGET, tool.dream_budget("")
    assert_equal SessionInsights::CONTEXT_BUDGET - 1_800 - 2, tool.dream_budget(insights)
  end

  def test_unit_the_real_bank_and_a_full_feed_fit_under_the_cap_with_every_dream
    platform = DreamBank.platform
    insights = "## Insights\n" + ("- x" * 1).ljust(INSIGHT_RESERVE - 12, "x")
    real = SessionInsights.new(env: {}, dreams_dir: DreamBank::DEFAULT_DIR)

    dreams = real.dream_context(budget: real.dream_budget(insights))
    context = real.session_context(dreams: dreams, insights: insights)

    assert_operator platform.size, :>=, 12, "the platform sequence lost dreams"
    assert_operator context.size, :<=, HOOK_CAP
    assert_includes context, insights, "the insights are never trimmed for a dream"
    assert_equal platform.size, dreams.scan(/^\*\*Q:/).size,
                 "the platform sequence no longer fits beside a full insight feed: " \
                 "#{platform.size} approved, #{dreams.scan(/^\*\*Q:/).size} loaded. " \
                 "Shorten a dream, retire one or tag it for a soul (docs/agents/modules/dream.md, The ceiling)."
    refute_includes dreams, "did not fit this block"
    assert_includes dreams, "### Helper agents", "the helper roster rides the platform sequence"
  end

  # ── [unit] the preload follows the session model and the lift file ─────────

  def test_unit_the_session_model_comes_from_stdin_then_the_env_then_claudes_settings
    Dir.mktmpdir do |config|
      File.write(File.join(config, "settings.json"), '{"model":"fable"}')
      read = ->(text, env = {}) { SessionInsights.new(env: env, input: text && StringIO.new(text)).session_model }
      claude = { "CLAUDECODE" => "1", "CLAUDE_CONFIG_DIR" => config }

      assert_equal "gpt-5.6-luna", read.('{"hook_event_name":"SessionStart","model":"gpt-5.6-luna"}', claude)
      assert_equal "claude-opus-5-6", read.('{"source":"startup"}', claude.merge("ANTHROPIC_MODEL" => "claude-opus-5-6"))
      assert_equal "fable", read.('{"source":"startup"}', claude), "Claude Code's event names no model"
      assert_nil read.('{"source":"startup"}', "CLAUDE_CONFIG_DIR" => config), "another runtime never reads Claude's settings"
      [ nil, "", "not json" ].each { |text| assert_nil read.(text), text.inspect }
      assert_nil read.(nil, claude.merge("CLAUDE_CONFIG_DIR" => "/nonexistent"))
    end
  end

  def test_unit_dreams_load_question_and_answer_only_highest_lift_first
    Dir.mktmpdir do |dir|
      %w[alpha beta].each do |slug|
        File.write(File.join(dir, "#{slug}.md"),
                   "---\nquestion: \"#{slug}?\"\nanswer: \"Yes.\"\nwhy: \"Because.\"\nstatus: approved\n---\n")
      end
      File.write(File.join(dir, "lift.yml"), "dreams:\n  alpha: { m: { lift: 0.0 } }\n  beta: { m: { lift: 1.0 } }\n")

      dreams = SessionInsights.new(env: {}, dreams_dir: dir).dream_context

      assert_operator dreams.index("(`beta`)"), :<, dreams.index("(`alpha`)")
      refute_includes dreams, "Why:"
    end
  end

  def test_unit_the_saddle_quiz_line_rides_the_block_and_is_absent_before_a_first_run
    Dir.mktmpdir do |root|
      env = { "SADDLE_EVAL_ROOT" => root }
      assert_equal "", SessionInsights.new(env: env).saddle_context

      File.write(File.join(root, "quiz.json"), JSON.generate(
        "ran_at" => Time.now.utc.iso8601,
        "runtimes" => { "claude" => { "started" => true, "passed" => 13, "total" => 13, "missed" => [] },
                        "codex" => { "started" => false, "error" => "model not supported" } }
      ))
      line = SessionInsights.new(env: env).saddle_context

      assert_match(/\ASaddle quiz \d{4}-\d\d-\d\d: Claude 13\/13 · Codex RED, did not start \(model not supported\)\.\z/, line)
    end
  end

  def test_unit_a_souls_dreams_stay_out_of_the_session_start_block
    soul_only = DreamBank.approved.reject(&:platform?)
    dreams = SessionInsights.new(env: {}, dreams_dir: DreamBank::DEFAULT_DIR).dream_context

    refute_empty soul_only
    soul_only.each { |dream| refute_includes dreams, "(`#{dream.slug}`)" }
  end

  def test_unit_an_oversized_feed_squeezes_the_dreams_and_never_the_insights
    insights = "## Insights\n" + ("y" * 9_000)
    real = SessionInsights.new(env: {}, dreams_dir: DreamBank::DEFAULT_DIR)

    context = real.session_context(dreams: real.dream_context(budget: real.dream_budget(insights)), insights: insights)

    assert_operator context.size, :<=, HOOK_CAP
    assert_includes context, insights
  end

  # ── [integration] dreams load from disk, with or without the board ─────────

  def test_integration_approved_dreams_load_ahead_of_the_insights
    with_dream_dir do |dreams|
      Dir.mktmpdir do |proj|
        out, _err, status = run_bin(proj: proj, dreams_dir: dreams,
                                    insights: [ { "slug" => "write the failing test first", "disposition" => "good" } ])

        assert_equal 0, status.exitstatus
        context = JSON.parse(out).dig("hookSpecificOutput", "additionalContext")
        assert_includes context, "**Q: Do I merge on one read?** (`wait-for-it`)"
        refute_includes context, "candidate", "a proposed dream reaches no session"
        refute_includes context, "Carl only", "a soul's dream loads through bin/dream, not at session start"
        assert_includes context, "### Helper agents"
        assert_operator context.index("## Dreams"), :<, context.index("## Insights")
      end
    end
  end

  # The board is DOWN here: nothing listens on the port, so the insight fetch fails.
  # The dreams are local files and must still arrive.
  def test_integration_dreams_load_with_the_board_unreachable
    with_dream_dir do |dreams|
      Dir.mktmpdir do |proj|
        env = SessionEnv.neutralized("AGENT_API_SECRET" => "test-secret", "CLAUDE_PROJECTS_DIR" => proj,
                                     "DREAM_BANK_DIR" => dreams, "ATOMIC_CAPTURE_URL" => "http://127.0.0.1:#{closed_port}")
        out, _err, status = Open3.capture3(env, RbConfig.ruby, BIN)

        assert_equal 0, status.exitstatus
        context = JSON.parse(out).dig("hookSpecificOutput", "additionalContext")
        assert_includes context, "A: No. Wait for the report."
        refute_includes context, "## Insights"
      end
    end
  end

  # ── the nightly backup's red line (task backup-restores-whole-state) ────────

  def backup_receipt(dir, receipt)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "last-run.json"), JSON.generate(receipt))
  end

  FAILED_NIGHT = { "stamp" => Time.now.utc.strftime("%Y%m%dT%H%M%SZ"), "ok" => false, "sources" => {},
                   "reason" => "could not read access-key-id from r2.mcritchie-agents-backup",
                   "last_good" => (Time.now.utc - (60 * 3600)).strftime("%Y%m%dT%H%M%SZ") }.freeze

  def test_unit_a_failed_backup_night_is_one_red_line
    Dir.mktmpdir do |dir|
      backup_receipt(dir, FAILED_NIGHT)
      line = tool("AGENTS_BACKUP_RECEIPT_DIR" => dir).agents_backup_context
      assert_match(/\ARED agents-backup: the last run FAILED .*could not read access-key-id.*last good run .*60 h ago/, line)
      assert_equal 1, line.lines.size
      assert_operator line.size, :<=, 300
    end
  end

  def test_unit_a_good_night_says_nothing_and_a_mac_with_no_receipt_is_red
    Dir.mktmpdir do |dir|
      assert_match(/RED agents-backup: no backup has ever run/, tool("AGENTS_BACKUP_RECEIPT_DIR" => dir).agents_backup_context)
      now = Time.now.utc.strftime("%Y%m%dT%H%M%SZ")
      backup_receipt(dir, "stamp" => now, "ok" => true, "last_good" => now)
      assert_equal "", tool("AGENTS_BACKUP_RECEIPT_DIR" => dir).agents_backup_context
    end
  end

  # A test process never reads the operator's real receipt, and never starts a warm.
  def test_unit_a_sandboxed_run_reads_no_receipt_and_starts_no_warm
    Dir.mktmpdir do |home|
      backup_receipt(File.join(home, ".agent-state-backup"), FAILED_NIGHT)
      started = []
      armed = SessionInsights.new(env: { "HOME" => home, "TASK_USAGE_SANDBOX" => "1" }, spawn: ->(*a) { started << a })
      assert_nil armed.agents_backup_dir
      assert_equal "", armed.agents_backup_context
      armed.warm_backup_keys
      assert_empty started

      live = SessionInsights.new(env: { "HOME" => home }, spawn: ->(*a) { started << a })
      assert_match(/RED agents-backup/, live.agents_backup_context)
    end
  end

  def test_unit_the_hook_starts_a_warm_only_when_one_is_due
    Dir.mktmpdir do |dir|
      day = Time.new(2026, 12, 28, 13, 0, 0)
      started = []
      hook = SessionInsights.new(env: { "AGENTS_BACKUP_RECEIPT_DIR" => dir }, spawn: ->(argv, log) { started << [ argv, log ] })
      File.write(File.join(dir, "warm.json"), JSON.generate("at" => (day - 86_400).utc.iso8601, "ok" => true,
                                                            "keys_expire_at" => (day + (140 * 3600)).utc.iso8601))
      hook.warm_backup_keys(now: day)
      assert_empty started, "140 hours of life left: no warm"

      File.write(File.join(dir, "warm.json"), JSON.generate("at" => (day - 86_400).utc.iso8601, "ok" => true,
                                                            "keys_expire_at" => (day + (40 * 3600)).utc.iso8601))
      hook.warm_backup_keys(now: Time.new(2026, 12, 28, 3, 41, 0))
      assert_empty started, "not at night"
      hook.warm_backup_keys(now: day)
      assert_equal [ [ [ File.expand_path("../../bin/agents-backup", __dir__), "warm" ], File.join(dir, "warm.log") ] ], started

      off = SessionInsights.new(env: { "AGENTS_BACKUP_RECEIPT_DIR" => dir, "AGENTS_BACKUP_WARM_SPAWN" => "0" },
                                spawn: ->(*a) { started << a })
      off.warm_backup_keys(now: day)
      assert_equal 1, started.size, "AGENTS_BACKUP_WARM_SPAWN=0 turns the warm off"
    end
  end

  # [integration] The acceptance: a failed night shows red at the next session
  # start, ahead of everything else, and the whole context stays under the cap.
  def test_integration_a_failed_backup_night_shows_red_at_session_start
    Dir.mktmpdir do |proj|
      receipts = File.join(proj, "receipts")
      backup_receipt(receipts, FAILED_NIGHT)
      out, _err, status = run_bin(proj: proj, insights: [ { "slug" => "write the failing test first", "disposition" => "good" } ],
                                  extra_env: { "AGENTS_BACKUP_RECEIPT_DIR" => receipts })
      assert_equal 0, status.exitstatus
      context = JSON.parse(out).dig("hookSpecificOutput", "additionalContext")
      red = context.lines.grep(/RED agents-backup/)
      assert_equal 1, red.size, "one line"
      assert_match(/the last run FAILED .*could not read access-key-id/, red.first)
      assert_operator context.index("RED agents-backup"), :<, context.index("write the failing test first")
      assert context.start_with?("RED agents-backup"), "the red line leads the whole context, dreams included"
      assert_operator context.size, :<, HOOK_CAP
      refute File.exist?(File.join(receipts, "warm.log")), "a test run starts no warm"

      File.delete(File.join(receipts, "last-run.json"))
      out, = run_bin(proj: proj, insights: [ { "slug" => "write the failing test first", "disposition" => "good" } ],
                     extra_env: { "AGENTS_BACKUP_RECEIPT_DIR" => receipts })
      assert_match(/RED agents-backup: no backup has ever run on this Mac/, out, "a night that never ran writes nothing: still red")
      with_dream_dir do |dreams|
        out, = run_bin(proj: proj, dreams_dir: dreams, insights: [], extra_env: { "AGENTS_BACKUP_RECEIPT_DIR" => receipts })
        context = JSON.parse(out).dig("hookSpecificOutput", "additionalContext")
        assert_includes context, "## Dreams"
        assert context.start_with?("RED agents-backup"), "the red line leads the dreams too"
      end
    end
  end

  private

  def with_dream_dir
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "wait-for-it.md"),
                 "---\nquestion: \"Do I merge on one read?\"\nanswer: \"No. Wait for the report.\"\n" \
                 "why: \"A late blocker costs a whole task.\"\nstatus: approved\n---\n\n# Wait\n")
      File.write(File.join(dir, "not-yet.md"),
                 "---\nquestion: \"A candidate question?\"\nanswer: \"A candidate answer.\"\nstatus: proposed\n---\n")
      FileUtils.mkdir_p(File.join(dir, "carl"))
      File.write(File.join(dir, "carl", "review.md"),
                 "---\nquestion: \"Carl only?\"\nanswer: \"Carl only.\"\nstatus: approved\nsoul: carl\n---\n")
      yield dir
    end
  end

  # A port with nothing listening: bind one, read its number, release it.
  def closed_port
    server = TCPServer.new("127.0.0.1", 0)
    server.addr[1]
  ensure
    server&.close
  end

  # Shell out to the real bin against a one-shot stub that mints a token then serves
  # the given insights on GET /api/v1/insights.
  #
  # dreams_dir defaults to the empty tmp project dir, NOT the repo's real bank: the
  # insight tests must not start failing the day a dream is approved.
  def run_bin(proj:, insights:, dreams_dir: proj, extra_env: {})
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    thread = Thread.new { serve(server, insights) }

    # SessionEnv.neutralized: the child must name NO agent session (test/support/session_env.rb).
    env = SessionEnv.neutralized(
      "AGENT_API_SECRET" => "test-secret",
      "CLAUDE_PROJECTS_DIR" => proj,
      "DREAM_BANK_DIR" => dreams_dir,
      "ATOMIC_CAPTURE_URL" => "http://127.0.0.1:#{port}"
    ).merge(extra_env)
    Open3.capture3(env, RbConfig.ruby, BIN)
  ensure
    server&.close
    thread&.join(1)
  end

  def serve(server, insights)
    loop do
      client = server.accept
      line = client.gets
      (client.close; next) if line.nil?

      method, path, = line.split(" ")
      while (h = client.gets) && h != "\r\n"; end # drain headers

      status, payload =
        if path == "/api/v1/auth"
          ["200 OK", JSON.generate("token" => "stub-token", "expires_at" => (Time.now + 86_400).utc.iso8601)]
        elsif method == "GET" && path.start_with?("/api/v1/insights")
          ["200 OK", JSON.generate("data" => insights)]
        else
          ["404 Not Found", JSON.generate("error" => "unexpected #{method} #{path}")]
        end

      client.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\n" \
                   "Content-Length: #{payload.bytesize}\r\nConnection: close\r\n\r\n#{payload}")
      client.close
    end
  rescue IOError, Errno::EBADF, Errno::ECONNRESET
    # server closed — stop serving
  end
end
