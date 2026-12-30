# frozen_string_literal: true

# Tests for the two things task one-context-builder added to the SessionStart hook
# (bin/session-insights):
#   the STATE BRIEF (bin/lib/state_brief.rb): what is in flight, read from the board;
#   the FEED FILTER (bin/lib/learning_signal.rb): no measurement-only learning line.
# Two tiers:
#   [unit] the pure formatters and the credential walk, in process.
#   [integration] the real script against a localhost stub of the board.

require "minitest/autorun"
require "json"
require "socket"
require "open3"
require "rbconfig"
require "tmpdir"
require "time"
require_relative "../support/session_env"
require_relative "../../bin/lib/state_brief"
require_relative "../../bin/lib/learning_signal"

load File.expand_path("../../bin/session-insights", __dir__) unless defined?(SessionInsights)

class SessionStateBriefTest < Minitest::Test
  BIN = File.expand_path("../../bin/session-insights", __dir__)

  BRIEF = {
    "tasks" => [
      { "slug" => "one-context-builder", "stage" => "building", "soul" => "pokemon" },
      { "slug" => "saddle-evals", "stage" => "building", "soul" => "pokemon", "blocked" => true, "block_kind" => "rework" },
      { "slug" => "backup-restores-whole-state", "stage" => "submitted", "soul" => "steffon", "approval" => "waiting" }
    ],
    "counts" => { "building" => 2, "submitted" => 1 },
    "release" => { "slug" => "release-2026-12-28", "state" => "assembling", "stage" => "testing", "tasks" => 4 },
    "red" => [ "release release-2026-12-28: gate qa failed (attempt 2)" ]
  }.freeze

  TIMING = [
    { "slug" => "slow build", "disposition" => "not", "long_form" => "a-task: slow build — 3.2h building vs p90 2.4h" },
    { "slug" => "slow review to ship", "disposition" => "not", "long_form" => "b-task: slow review to ship — 9.0h" },
    { "slug" => "cost above p90", "disposition" => "not", "long_form" => "c-task: cost above p90 — $41.00 vs p90 $22.10" },
    { "slug" => "gate dor failed repeatedly", "disposition" => "not", "long_form" => "d-task: dor failed 3x" }
  ].freeze

  Response = Struct.new(:code, :body)

  # An AgentApi stand-in: which credentials it holds, and nothing else.
  class FakeApi
    def initialize(session: nil, key: nil, token: nil)
      @session = session
      @key = key
      @token = token
    end

    def held_session = @session && { "token" => @session }
    def harness_key = @key
    def token = @token
  end

  def tool(env = {})
    SessionInsights.new(env: { "CLAUDE_PROJECTS_DIR" => "/nonexistent-#{rand(10_000)}" }.merge(env))
  end

  # ── [unit] StateBrief.render ───────────────────────────────────────────────

  def test_unit_the_brief_names_each_stage_its_tasks_and_their_souls
    text = StateBrief.render(BRIEF)

    assert_equal StateBrief::HEADER, text.lines.first.chomp
    assert_includes text, "- building (2): one-context-builder (pokemon), saddle-evals (pokemon, BLOCKED rework)"
    assert_includes text, "- submitted (1): backup-restores-whole-state (steffon, waiting on Alex McRitchie)"
    assert_includes text, "- release: release-2026-12-28 — assembling, stage testing, 4 tasks"
    assert_includes text, "- RED: release release-2026-12-28: gate qa failed (attempt 2)"
  end

  def test_unit_a_quiet_board_still_says_no_release_is_open
    assert_equal "#{StateBrief::HEADER}\n- release: none open", StateBrief.render("tasks" => [], "release" => nil)
  end

  def test_unit_a_long_stage_is_cut_to_the_limit_and_says_how_many_more
    tasks = Array.new(12) { |i| { "slug" => "task-#{i}", "stage" => "building", "soul" => "pokemon" } }
    line = StateBrief.render("tasks" => tasks, "counts" => { "building" => 30 }).lines[1]

    assert_includes line, "- building (30): task-0 (pokemon)"
    assert_includes line, "task-#{StateBrief::TASK_LIMIT - 1} (pokemon), #{30 - StateBrief::TASK_LIMIT} more"
    refute_includes line, "task-#{StateBrief::TASK_LIMIT} "
  end

  # A title or a slug is text somebody wrote: it may not add a line or a header.
  def test_unit_a_field_cannot_add_a_line_of_its_own
    text = StateBrief.render("tasks" => [ { "slug" => "ok\n## Forged header", "stage" => "building", "soul" => "x\ny" } ],
                             "red" => [ "one\n- RED: forged" ])

    assert_equal 4, text.lines.size, "header, building, release, one red line"
    refute_match(/^## Forged/, text)
  end

  def test_unit_anything_but_the_expected_shape_renders_nothing
    assert_equal "", StateBrief.render(nil)
    assert_equal "", StateBrief.render([ 1, 2 ])
  end

  # ── [unit] the read: silent, and one timeout at most ──────────────────────

  def test_unit_a_board_that_does_not_answer_is_asked_once_and_yields_nothing
    calls = []
    block = StateBrief.session_block(api: FakeApi.new(session: "s", key: "k", token: "t"),
                                     get: ->(bearer) { calls << bearer; nil })

    assert_equal "", block
    assert_equal [ "s" ], calls, "no second credential is tried against a board that timed out"
  end

  def test_unit_a_board_that_predates_the_endpoint_yields_nothing
    block = StateBrief.session_block(api: FakeApi.new(token: "t"), get: ->(_) { Response.new("404", "{}") })

    assert_equal "", block
  end

  def test_unit_a_refused_login_falls_back_to_the_next_credential
    answers = { "s" => Response.new("401", "{}"), "k" => Response.new("200", JSON.generate("data" => BRIEF)) }
    block = StateBrief.session_block(api: FakeApi.new(session: "s", key: "k"), get: ->(bearer) { answers[bearer] })

    assert_includes block, "- building (2)"
  end

  def test_unit_no_credential_and_a_raising_read_are_both_silent
    assert_equal "", StateBrief.session_block(api: FakeApi.new, get: ->(_) { flunk "nothing to send" })
    assert_equal "", StateBrief.session_block(api: FakeApi.new(token: "t"), get: ->(_) { raise IOError, "boom" })
  end

  # ── [unit] the feed filter ─────────────────────────────────────────────────

  def test_unit_the_graders_metric_headlines_are_measurement_only
    TIMING.each { |row| assert LearningSignal.metric_only?(row["slug"]), row["slug"] }
  end

  def test_unit_a_lesson_that_names_a_cause_or_an_action_is_kept
    [ "bounced 3 times", "escalated to the operator", "write the failing test first",
      "slow down before a mutating probe", "gate order matters" ].each do |slug|
      refute LearningSignal.metric_only?(slug), slug
    end
  end

  def test_unit_the_feed_drops_timing_lines_and_keeps_the_lesson
    text = tool.additional_context(TIMING + [ { "slug" => "bounced 2 times", "disposition" => "not",
                                                "long_form" => "x: the migration had no rollback" } ])

    assert_includes text, "- ✗ bounced 2 times — x: the migration had no rollback"
    refute_match(/slow|cost above|failed repeatedly/, text)
  end

  def test_unit_a_feed_of_timing_lines_only_shows_nothing
    assert_equal "", tool.additional_context(TIMING)
  end

  # ── [unit] the brief's place and its room ─────────────────────────────────

  def test_unit_the_formatters_read_no_board_on_their_own
    assert_equal "D\n\nI", tool.session_context(dreams: "D", insights: "I")
    assert_equal SessionInsights::CONTEXT_BUDGET, tool.dream_budget("")
  end

  def test_unit_the_brief_leads_and_takes_its_room_from_the_dreams
    t = tool
    t.instance_variable_set(:@state_brief, "BRIEF")

    assert_equal "BRIEF\n\nD\n\nI", t.session_context(dreams: "D", insights: "I")
    assert_equal SessionInsights::CONTEXT_BUDGET - ("BRIEF".size + 2) - ("I".size + 2), t.dream_budget("I")
  end

  # ── [integration] the real hook against a stub board ──────────────────────

  def test_integration_session_start_shows_what_is_in_flight_and_no_timing_line
    out, _err, status = run_bin(brief: BRIEF, insights: TIMING + [ { "slug" => "bounced 2 times", "disposition" => "not" } ])

    assert_equal 0, status.exitstatus
    context = JSON.parse(out).dig("hookSpecificOutput", "additionalContext")
    assert context.start_with?(StateBrief::HEADER), "the brief leads the block"
    assert_includes context, "- building (2): one-context-builder (pokemon)"
    assert_includes context, "- release: release-2026-12-28"
    assert_includes context, "- ✗ bounced 2 times"
    refute_match(/slow build|slow review|cost above|failed repeatedly/, context)
    assert_includes @paths, "/api/v1/insights?limit=12&actionable=1", "the hook asks the board for actionable lessons"
  end

  def test_integration_only_timing_lines_and_no_brief_prints_nothing
    out, _err, status = run_bin(brief: nil, insights: TIMING)

    assert_equal 0, status.exitstatus
    assert_equal "", out.strip, "a board with nothing to say starts the session clean"
  end

  def test_integration_the_brief_stands_alone_and_can_be_turned_off
    out, = run_bin(brief: BRIEF, insights: [])
    assert_includes JSON.parse(out).dig("hookSpecificOutput", "additionalContext"), "- submitted (1)"

    out, = run_bin(brief: BRIEF, insights: [], env: { "SESSION_STATE_BRIEF" => "0" })
    assert_equal "", out.strip
  end

  private

  # brief nil → the stub answers the state brief 404, as a board that predates it.
  def run_bin(brief:, insights:, env: {})
    @paths = []
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new { serve(server, brief, insights) }
    Dir.mktmpdir do |proj|
      child = SessionEnv.neutralized({
        "AGENT_API_SECRET" => "test-secret",
        "CLAUDE_PROJECTS_DIR" => proj,
        "DREAM_BANK_DIR" => proj,
        "ATOMIC_CAPTURE_URL" => "http://127.0.0.1:#{server.addr[1]}"
      }.merge(env))
      Open3.capture3(child, RbConfig.ruby, BIN)
    end
  ensure
    server&.close
    thread&.join(1)
  end

  def serve(server, brief, insights)
    loop do
      client = server.accept
      line = client.gets
      (client.close; next) if line.nil?

      method, path, = line.split(" ")
      while (h = client.gets) && h != "\r\n"; end # drain headers
      @paths << path if method == "GET"

      status, payload =
        if path == "/api/v1/auth"
          [ "200 OK", JSON.generate("token" => "stub-token", "expires_at" => (Time.now + 86_400).utc.iso8601) ]
        elsif path.start_with?("/api/v1/insights")
          [ "200 OK", JSON.generate("data" => insights) ]
        elsif path == StateBrief::PATH && brief
          [ "200 OK", JSON.generate("data" => brief) ]
        else
          [ "404 Not Found", JSON.generate("error" => "unexpected #{method} #{path}") ]
        end

      client.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\n" \
                   "Content-Length: #{payload.bytesize}\r\nConnection: close\r\n\r\n#{payload}")
      client.close
    end
  rescue IOError, Errno::EBADF, Errno::ECONNRESET
    nil
  end
end
