# frozen_string_literal: true

# Tests for bin/atomic-capture-hook, the Claude Code PostToolUse hook that streams each tool
# call into the atomic-capture endpoint. Two tiers (backend shape):
#   [unit] pure builders (tool_name->kind mapping, truncation, outcome detection, marker
#     derivation, full payload shape), loaded in process (main is guarded).
#   [integration] the real script, shelled against a localhost stub HTTP server, mints a token
#     then POSTs to /api/v1/agent_actions.
# History: task tool-call-capture-hook.

require "minitest/autorun"
require "json"
require "socket"
require "open3"
require "rbconfig"
require "tmpdir"
require "fileutils"
require "time"
require_relative "../support/session_env"

# Load the bin script in-process for the unit tier. The script's main is guarded
# by `$PROGRAM_NAME == __FILE__`, so loading it only defines AtomicCaptureHook.
load File.expand_path("../../bin/atomic-capture-hook", __dir__)

class AtomicCaptureHookTest < Minitest::Test
  BIN = File.expand_path("../../bin/atomic-capture-hook", __dir__)
  SESSION = "2aa216f6-7565-4bf4-bd01-70793c8ba617"

  # An env-isolated hook instance (never touches the ambient session/secret env).
  def hook(env = {})
    AtomicCaptureHook.new(env: { "CLAUDE_PROJECTS_DIR" => "/nonexistent-#{rand(10_000)}" }.merge(env))
  end

  # ── [unit] tool_name → kind mapping ──────────────────────────────────────

  def test_unit_kind_mapping_covers_the_contract
    h = hook
    {
      "Read" => "read", "Glob" => "read", "Grep" => "read",
      "Edit" => "edit", "Write" => "edit", "NotebookEdit" => "edit",
      "Bash" => "bash",
      "Task" => "delegate", "Agent" => "delegate",
      "WebFetch" => "research", "WebSearch" => "research"
    }.each do |tool, kind|
      assert_equal kind, h.map_kind(tool), "#{tool} should map to #{kind}"
    end
  end

  def test_unit_unknown_tool_falls_back_to_downcased_name
    assert_equal "mcp__foo__bar", hook.map_kind("mcp__foo__bar".upcase.downcase)
    assert_equal "somenewtool", hook.map_kind("SomeNewTool")
  end

  # ── [unit] navigation drop ───────────────────────────────────────────────
  # Navigation (a bare directory move) owns no narrated activity and is ~84% of
  # the noise, so it is DROPPED - never POSTed. A Bash call is navigation when
  # every shell segment starts with cd / pushd / popd / pwd.

  def test_unit_navigation_flags_directory_moves
    h = hook
    ["cd /Users/x", "cd ..", "  cd foo", "pushd bar", "popd", "pwd"].each do |command|
      event = { "tool_name" => "Bash", "tool_input" => { "command" => command } }
      assert h.navigation?(event), "#{command.inspect} should be navigation"
    end
  end

  def test_unit_navigation_ignores_non_nav_bash_and_other_tools
    h = hook
    ["ls -la", "git status", "cargo build", "cdless", "pwdx", "echo cd",
     "cd /repo && git status", "pwd && bin/rails test"].each do |command|
      event = { "tool_name" => "Bash", "tool_input" => { "command" => command } }
      refute h.navigation?(event), "#{command.inspect} is NOT navigation"
    end
    # Non-Bash tools are never navigation, whatever they carry.
    refute h.navigation?({ "tool_name" => "Read", "tool_input" => { "command" => "cd /x" } })
    refute h.navigation?({ "tool_name" => "Bash", "tool_input" => {} })
    refute h.navigation?({ "tool_name" => "Bash" })
  end

  # ── [unit] narration drop ────────────────────────────────────────────────
  # A Bash call whose invocation IS `bin/agent-activity` / `bin/atomic-event`
  # (the self-narration CLI) is DROPPED like navigation - it is the activity
  # machinery, not work. Precise: only an INVOCATION, never a mention.

  def test_unit_narration_flags_agent_activity_invocations
    h = hook
    [
      "bin/atomic-event start --category Explore --reason x",
      "/Users/alex/projects/mcritchie-studio/bin/atomic-event next --outcome y --category Edit --reason z",
      "./bin/atomic-event end",
      "  bin/atomic-event close-open",
      "bin/agent-activity start --category Explore --reason x",
      "./bin/agent-activity next --outcome y --category Edit --reason z",
      "FOO=bar bin/atomic-event start --category Edit --reason z",           # inline ENV= prefix
      "ATOMIC_CAPTURE_URL=http://x /abs/bin/atomic-event end"                # ENV= + abs path
    ].each do |command|
      event = { "tool_name" => "Bash", "tool_input" => { "command" => command } }
      assert h.narration?(event), "#{command.inspect} should be narration (dropped)"
    end
  end

  def test_unit_narration_ignores_mentions_and_lookalikes_and_real_work
    h = hook
    [
      "grep atomic-event bin/",          # searching for it, not running it
      "cat bin/atomic-event",            # reading the file
      "echo bin/atomic-event",           # printing the string
      "bin/atomic-events-report",        # a different script (suffix)
      "bin/atomic-event-foo",            # not the bin (trailing chars)
      "ls -la",
      "git status",
      "bin/rails test"
    ].each do |command|
      event = { "tool_name" => "Bash", "tool_input" => { "command" => command } }
      refute h.narration?(event), "#{command.inspect} is NOT narration — must be kept"
    end
    # Non-Bash tools are never narration, whatever they carry (a real edit of the file).
    refute h.narration?({ "tool_name" => "Edit", "tool_input" => { "command" => "bin/atomic-event start" } })
    refute h.narration?({ "tool_name" => "Bash", "tool_input" => {} })
    refute h.narration?({ "tool_name" => "Bash" })
  end

  # ── [unit] compound-command drop rule (the deterministic-capture fix) ──────
  # The drop decision is PER SEGMENT: a call is dropped only when EVERY segment is
  # navigation or narration. A `cd X && <work>` KEEPS the work - the fix for the
  # observed bug where a leading `cd` ate the whole command.

  def test_unit_droppable_only_when_every_segment_is_overhead
    h = hook
    [
      "cd /repo",                                             # bare nav
      "cd /a && cd /b",                                       # nav + nav
      "bin/atomic-event start --category Edit --reason x",    # bare narration
      "bin/agent-activity start --category Edit --reason x",   # canonical bare narration
      "cd /repo && bin/agent-activity next --outcome y --category Edit --reason z" # nav + narration
    ].each do |command|
      event = { "tool_name" => "Bash", "tool_input" => { "command" => command } }
      assert h.droppable?(event), "#{command.inspect} is pure overhead → dropped"
    end

    [
      "cd /repo && git commit -m x",                          # the regression: work behind a cd
      "cd /wt/app && bin/agent-worktree finish app task --push --pr",
      "bin/agent-activity next --outcome y --category Edit --reason z && bin/task update t --checks x",
      "git status && cd /elsewhere"                           # work first, nav second
    ].each do |command|
      event = { "tool_name" => "Bash", "tool_input" => { "command" => command } }
      refute h.droppable?(event), "#{command.inspect} carries real work → captured"
    end

    # Non-Bash / empty commands are never droppable.
    refute h.droppable?({ "tool_name" => "Edit", "tool_input" => { "command" => "cd /x" } })
    refute h.droppable?({ "tool_name" => "Bash", "tool_input" => {} })
    refute h.droppable?({ "tool_name" => "Bash" })
  end

  def test_unit_navigation_and_narration_predicates_require_all_segments
    h = hook
    refute h.navigation?({ "tool_name" => "Bash", "tool_input" => { "command" => "cd /x && git commit" } }),
           "a work segment means the command is not PURE navigation"
    assert h.navigation?({ "tool_name" => "Bash", "tool_input" => { "command" => "cd /x && pushd /y" } }),
           "a chain of only directory moves is pure navigation"
    refute h.narration?({ "tool_name" => "Bash", "tool_input" => { "command" => "bin/atomic-event end && git push" } }),
           "a work segment means the command is not PURE narration"
  end

  # ── [unit] tool-result paging drop ───────────────────────────────────────
  # Claude Code spills a too-large tool output to
  # ~/.claude/projects/<session>/tool-results/<random>.txt; the agent Reads it
  # back to page through the rest. That Read is the agent re-reading its OWN
  # output = pure paging plumbing, DROPPED like nav/narration. Every OTHER read —
  # a real source/doc file — is CAPTURED (keeping its #425 synthesized label), and
  # a Bash call is untouched by this rule.

  def test_unit_droppable_drops_reads_of_tool_result_paging_files
    h = hook
    [
      "/Users/alex/.claude/projects/dcb98/tool-results/bahoohhc0.txt",
      "/home/agent/.claude/projects/sess/tool-results/deadbeef.txt",
      "tool-results/abc123.txt",                       # relative, dir at path start
      "/x/tool-results/nested/page-2.txt"              # nested under the dir
    ].each do |path|
      event = { "tool_name" => "Read", "tool_input" => { "file_path" => path } }
      assert h.tool_result_paging_read?(event), "#{path.inspect} is a paging read"
      assert h.droppable?(event), "#{path.inspect} paging read → dropped"
    end
  end

  def test_unit_real_reads_and_other_tools_survive_the_paging_rule
    h = hook
    [
      "/Users/alex/projects/mcritchie-studio/bin/atomic-capture-hook",
      "/repo/app/models/task.rb",
      "/repo/docs/tool-results.md",                    # a FILE named tool-results, not a dir
      "/repo/my-tool-results/notes.txt"                # sibling dir, not a tool-results boundary
    ].each do |path|
      event = { "tool_name" => "Read", "tool_input" => { "file_path" => path } }
      refute h.tool_result_paging_read?(event), "#{path.inspect} is a real read → kept"
      refute h.droppable?(event), "#{path.inspect} real read → captured"
    end
    # A NON-Read tool pointed at a tool-results path is not a paging read (only Read
    # pages), and Bash is entirely untouched by this rule.
    refute h.tool_result_paging_read?({ "tool_name" => "Grep",
                                        "tool_input" => { "file_path" => "/x/tool-results/a.txt" } })
    refute h.tool_result_paging_read?({ "tool_name" => "Bash",
                                        "tool_input" => { "command" => "cat /x/tool-results/a.txt" } })
    refute h.tool_result_paging_read?({ "tool_name" => "Read", "tool_input" => {} })
    refute h.tool_result_paging_read?({ "tool_name" => "Read" })
  end

  # ── [unit] deterministic activity attribution (open-activity marker) ─────
  # build_payload stamps agent_activity_id from the local marker bin/agent-activity
  # writes, so the action pins to the activity open at tool-call time - not whatever the
  # server finds open when this async POST lands.

  def test_unit_build_payload_stamps_the_open_activity_from_the_marker
    Dir.mktmpdir do |proj|
      write_open_activity_marker(proj, SESSION, 4242)
      event = { "session_id" => SESSION, "tool_name" => "Bash",
                "tool_input" => { "command" => "git status" }, "tool_response" => {} }

      payload = hook("CLAUDE_PROJECTS_DIR" => proj).build_payload(event)

      assert_equal 4242, payload["agent_activity_id"], "the action pins to the open activity the marker records"
    end
  end

  def test_unit_build_payload_open_activity_is_nil_without_a_marker
    Dir.mktmpdir do |proj|
      event = { "session_id" => SESSION, "tool_name" => "Bash",
                "tool_input" => { "command" => "git status" }, "tool_response" => {} }

      payload = hook("CLAUDE_PROJECTS_DIR" => proj).build_payload(event)

      assert_nil payload["agent_activity_id"], "no marker => nil => the server derives the activity"
    end
  end

  # ── [unit] serialization + truncation ────────────────────────────────────

  def test_unit_serialize_json_encodes_non_strings
    h = hook
    assert_equal "{\"a\":1}", h.serialize({ "a" => 1 })
    assert_equal "already a string", h.serialize("already a string")
    assert_equal "", h.serialize(nil)
  end

  def test_unit_truncate_caps_bytes_and_marks_dropped
    h = hook
    out = h.truncate("x" * 5000)
    assert_operator out.bytesize, :<=, AtomicCaptureHook::MAX_FIELD_BYTES + 64
    assert_includes out, "truncated 5000 bytes"
  end

  def test_unit_truncate_leaves_short_values_untouched
    assert_equal "small", hook.truncate("small")
  end

  # ── [unit] outcome detection ─────────────────────────────────────────────

  def test_unit_outcome_defaults_to_ok
    h = hook
    assert_equal "ok", h.outcome_for("plain output")
    assert_equal "ok", h.outcome_for({ "stdout" => "fine", "stderr" => "a warning", "interrupted" => false })
    assert_equal "ok", h.outcome_for({ "error" => nil })
  end

  def test_unit_outcome_flags_explicit_failures
    h = hook
    assert_equal "error", h.outcome_for({ "error" => "boom" })
    assert_equal "error", h.outcome_for({ "is_error" => true })
    assert_equal "error", h.outcome_for({ "success" => false })
    assert_equal "error", h.outcome_for({ "interrupted" => true })
  end

  def test_unit_outcome_reads_codex_exit_status_only_from_the_header
    h = hook
    assert_equal "error", h.outcome_for("Chunk ID: abc\nWall time: 0.1\nProcess exited with code 2\nOutput:\nfailed\n")
    assert_equal "ok", h.outcome_for("Chunk ID: abc\nWall time: 0.1\nProcess exited with code 0\nOutput:\nProcess exited with code 2\n")
  end

  # ── [unit] marker derivation ─────────────────────────────────────────────

  def test_unit_marker_from_session_file
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION,
                            "task_slug" => "foo-task", "stage" => "building", "mascot" => "pidgeotto")
      marker = hook("CLAUDE_PROJECTS_DIR" => proj).resolve_marker(cwd: nil, session_id: SESSION)
      assert_equal "foo-task", marker["task_slug"]
      assert_equal "building",  marker["stage"]
      assert_equal "pidgeotto", marker["mascot"]
    end
  end

  def test_unit_desk_wins_task_and_stage_but_base_mascot_is_the_session
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "session-task", "mascot" => "ekans")
      desk = File.join(proj, "wt")
      nested = File.join(desk, "deep", "nested")
      FileUtils.mkdir_p(nested)
      File.write(File.join(desk, ".agent-context.json"), JSON.generate(
        "task_record_slug" => "ctx-task", "task_slug" => "ignored",
        "stage" => nil, "mascot" => "caterpie"
      ))
      marker = hook("CLAUDE_PROJECTS_DIR" => proj).resolve_marker(cwd: nested, session_id: SESSION)
      assert_equal "ctx-task", marker["task_slug"], "the worktree desk slug should win and walk up"
      assert_nil marker["stage"], "a blank desk stage stays nil (no false claim)"
      # The BASE mascot is the session's OWN Pokémon — NOT the desk's .agent-context.json
      # mascot (the bound task's builder mascot), which would FLIP the base when a
      # session works a task built by a different soul (Shellder→Sandshrew).
      assert_equal "ekans", marker["mascot"], "the base mascot stays the session's own, not the desk/task mascot"
    end
  end

  def test_unit_base_mascot_falls_back_to_desk_when_the_session_has_none
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "session-task") # no session mascot yet
      desk = File.join(proj, "wt")
      FileUtils.mkdir_p(desk)
      File.write(File.join(desk, ".agent-context.json"),
                 JSON.generate("task_record_slug" => "ctx-task", "mascot" => "caterpie"))
      marker = hook("CLAUDE_PROJECTS_DIR" => proj).resolve_marker(cwd: desk, session_id: SESSION)
      assert_equal "caterpie", marker["mascot"], "with no session mascot, fall back to the desk (never regress to nil)"
    end
  end

  def test_unit_missing_marker_yields_nils
    marker = hook.resolve_marker(cwd: "/nope", session_id: "")
    assert_nil marker["task_slug"]
    assert_nil marker["stage"]
    assert_nil marker["mascot"]
  end

  # ── [unit] model derivation ──────────────────────────────────────────────
  # Claude Code does NOT ship the model in the PostToolUse stdin payload or any
  # env var; it IS in the transcript (assistant lines carry message.model) that the
  # payload's transcript_path points at. So the hook derives it from there — a real
  # model only, never fabricated.

  def test_unit_model_nil_when_no_source_available
    assert_nil hook.resolve_model({}), "no model field and no transcript ⇒ nil"
    assert_nil hook.resolve_model("transcript_path" => "/nonexistent-#{rand(10_000)}.jsonl")
  end

  def test_unit_model_prefers_a_direct_payload_field
    assert_equal "claude-direct", hook.resolve_model("model" => "claude-direct")
    assert_equal "claude-nested", hook.resolve_model("message" => { "model" => "claude-nested" })
  end

  def test_unit_model_reads_the_newest_assistant_line_from_the_transcript
    Dir.mktmpdir do |proj|
      path = File.join(proj, "transcript.jsonl")
      File.write(path, [
        JSON.generate("type" => "assistant", "message" => { "model" => "claude-old-4-1", "role" => "assistant" }),
        JSON.generate("type" => "user", "message" => { "role" => "user", "content" => "no model here" }),
        JSON.generate("type" => "assistant", "message" => { "model" => "claude-opus-4-8", "role" => "assistant" }),
        JSON.generate("type" => "user", "message" => { "role" => "user", "content" => "tool_result" })
      ].join("\n") + "\n")

      assert_equal "claude-opus-4-8", hook.read_model_from_transcript(path),
                   "the most recent assistant model wins"
      assert_equal "claude-opus-4-8", hook.resolve_model("transcript_path" => path)
    end
  end

  def test_unit_build_payload_stamps_the_transcript_model
    Dir.mktmpdir do |proj|
      path = File.join(proj, "transcript.jsonl")
      File.write(path, JSON.generate("type" => "assistant", "message" => { "model" => "claude-opus-4-8" }) + "\n")
      event = {
        "session_id" => SESSION, "cwd" => "/nope", "transcript_path" => path,
        "tool_name" => "Read", "tool_input" => {}, "tool_response" => {}
      }
      payload = hook("CLAUDE_PROJECTS_DIR" => proj).build_payload(event, now: Time.utc(2026, 6, 30, 12, 0, 0))
      assert_equal "claude-opus-4-8", payload["model"]
    end
  end

  # ── [unit] full payload shape ────────────────────────────────────────────

  def test_unit_build_payload_maps_the_whole_event
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION,
                            "task_slug" => "tool-call-capture-hook", "stage" => "building", "mascot" => "caterpie")
      write_open_activity_marker(proj, SESSION, 909)
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Edit",
        "tool_input" => { "file_path" => "/x", "old_string" => "a", "new_string" => "b" },
        "tool_response" => { "ok" => true }
      }
      payload = hook("CLAUDE_PROJECTS_DIR" => proj).build_payload(event, now: Time.utc(2026, 6, 30, 12, 0, 0))
      assert_equal SESSION, payload["session_id"]
      assert_equal "edit", payload["kind"]
      assert_equal "tool-call-capture-hook", payload["task_slug"]
      assert_equal "building", payload["stage"]
      assert_equal "caterpie", payload["mascot"]
      assert_equal 909, payload["agent_activity_id"]
      assert_equal "agent", payload["actor"]
      assert_equal "ok", payload["outcome"]
      assert_equal "2026-06-30T12:00:00Z", payload["occurred_at"]
      assert_includes payload["input"], "file_path"
      assert_includes payload["output"], "ok"
      # No transcript on this event → zero usage and no source turn.
      assert_equal 0, payload["tokens_in"]
      assert_equal 0, payload["tokens_out"]
      assert_equal 0, payload["cache_read_tokens"]
      assert_nil payload["source_turn_uuid"]
      # A hook can't know these — they stay absent (capture fills defaults).
      refute payload.key?("seq")
      refute payload.key?("event_slug")
      refute payload.key?("cost"), "the hook never sends cost — capture DERIVES it server-side"
    end
  end

  def test_unit_build_payload_reads_the_legacy_open_span_marker
    Dir.mktmpdir do |proj|
      write_open_activity_marker(proj, SESSION, 808, legacy: true)
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Read", "tool_input" => {}, "tool_response" => {}
      }

      payload = hook("CLAUDE_PROJECTS_DIR" => proj).build_payload(event, now: Time.utc(2026, 6, 30, 12, 0, 0))
      assert_equal 808, payload["agent_activity_id"]
    end
  end

  # ── [unit] usage extraction (tokens + source turn) ───────────────────────
  # The PostToolUse payload carries no usage, but the transcript's assistant line
  # (the one with message.model) also carries message.usage and a uuid. The hook
  # reads model + usage + uuid from that ONE line and stamps tokens on the action.

  def test_unit_turn_usage_splits_fresh_from_cache_read
    h = hook
    usage = {
      "input_tokens" => 1200,
      "cache_creation_input_tokens" => 300,
      "cache_read_input_tokens" => 4500,
      "output_tokens" => 800
    }
    result = h.turn_usage(usage)
    assert_equal 1500, result[:tokens_in], "tokens_in = FRESH input + cache_creation (no cache_read)"
    assert_equal 800, result[:tokens_out]
    assert_equal 4500, result[:cache_read_tokens], "cache_read is carried apart for costing only"
  end

  def test_unit_turn_usage_is_zero_for_missing_or_non_hash
    h = hook
    zero = { tokens_in: 0, tokens_out: 0, cache_read_tokens: 0 }
    assert_equal(zero, h.turn_usage(nil))
    assert_equal(zero, h.turn_usage("nope"))
    assert_equal(zero, h.turn_usage({}))
  end

  def test_unit_reads_usage_and_uuid_from_the_newest_model_bearing_line
    Dir.mktmpdir do |proj|
      path = File.join(proj, "transcript.jsonl")
      File.write(path, [
        JSON.generate("type" => "assistant", "uuid" => "turn-old",
                      "message" => { "model" => "claude-opus-4-8", "usage" => { "input_tokens" => 1 } }),
        JSON.generate("type" => "assistant", "uuid" => "turn-new",
                      "message" => { "model" => "claude-opus-4-8[1m]",
                                     "usage" => { "input_tokens" => 2000, "cache_read_input_tokens" => 500, "output_tokens" => 900 } }),
        JSON.generate("type" => "user", "message" => { "role" => "user", "content" => "tool_result" })
      ].join("\n") + "\n")

      turn = hook.read_assistant_turn_from_transcript(path)
      assert_equal "claude-opus-4-8[1m]", turn["model"], "the newest model-bearing line wins"
      assert_equal "turn-new", turn["uuid"]
      usage = hook.turn_usage(turn["usage"])
      assert_equal 2000, usage[:tokens_in], "fresh input only — cache_read is excluded"
      assert_equal 900, usage[:tokens_out]
      assert_equal 500, usage[:cache_read_tokens]
    end
  end

  # ── [unit] PreToolUse lane — the derived, turn-keyed span open ────────────

  def test_unit_assistant_preamble_joins_the_turns_text_blocks
    parsed = { "message" => { "content" => [
      { "type" => "text", "text" => "Found it. Now let me check the table." },
      { "type" => "tool_use", "name" => "Bash", "input" => {} }
    ] } }
    assert_equal "Found it. Now let me check the table.", hook.assistant_preamble(parsed)
    assert_nil hook.assistant_preamble("message" => { "content" => [] })
    assert_nil hook.assistant_preamble({})
  end

  def test_unit_read_assistant_turn_includes_the_preamble_text
    Dir.mktmpdir do |proj|
      path = File.join(proj, "transcript.jsonl")
      File.write(path, JSON.generate(
        "type" => "assistant", "uuid" => "turn-7",
        "message" => { "model" => "claude-opus-4-8",
                       "content" => [{ "type" => "text", "text" => "Checking the schema now." }],
                       "usage" => { "input_tokens" => 1 } }
      ) + "\n")
      turn = hook.read_assistant_turn_from_transcript(path)
      assert_equal "turn-7", turn["uuid"]
      assert_equal "Checking the schema now.", turn["text"]
    end
  end

  def test_unit_pre_tool_detects_the_pretooluse_lane
    assert hook.pre_tool?("hook_event_name" => "PreToolUse")
    refute hook.pre_tool?("hook_event_name" => "PostToolUse")
    refute hook.pre_tool?({})
  end

  def test_unit_build_turn_open_payload_carries_turn_uuid_and_preamble
    Dir.mktmpdir do |proj|
      path = File.join(proj, "transcript.jsonl")
      File.write(path, JSON.generate(
        "type" => "assistant", "uuid" => "turn-99",
        "message" => { "model" => "claude-opus-4-8",
                       "content" => [{ "type" => "text", "text" => "A recap. Now the real intent." }],
                       "usage" => {} }
      ) + "\n")
      event = {
        "session_id" => SESSION, "cwd" => "/nope", "transcript_path" => path,
        "hook_event_name" => "PreToolUse", "tool_name" => "Read", "tool_input" => {}
      }
      payload = hook("CLAUDE_PROJECTS_DIR" => proj).build_turn_open_payload(event)
      assert_equal SESSION, payload["session_id"]
      assert_equal "turn-99", payload["turn_uuid"]
      assert_equal "A recap. Now the real intent.", payload["preamble"]
      assert_nil payload["task_slug"], "no marker → nil task"
    end
  end

  def test_unit_build_payload_stamps_tokens_and_source_turn_uuid
    Dir.mktmpdir do |proj|
      path = File.join(proj, "transcript.jsonl")
      # A long-session-shaped turn: small fresh input + cache_creation, a HUGE
      # cache_read (re-read context). Fresh tokens stay small; cache_read is carried
      # apart so cost can price it cheaply rather than at the full input rate.
      File.write(path, JSON.generate(
        "type" => "assistant", "uuid" => "turn-42",
        "message" => { "model" => "claude-opus-4-8",
                       "usage" => { "input_tokens" => 3000, "cache_creation_input_tokens" => 1000,
                                    "cache_read_input_tokens" => 304_000, "output_tokens" => 250 } }
      ) + "\n")
      event = {
        "session_id" => SESSION, "cwd" => "/nope", "transcript_path" => path,
        "tool_name" => "Read", "tool_input" => {}, "tool_response" => {}
      }
      payload = hook("CLAUDE_PROJECTS_DIR" => proj).build_payload(event, now: Time.utc(2026, 7, 1, 12, 0, 0))
      assert_equal "claude-opus-4-8", payload["model"]
      assert_equal 4000, payload["tokens_in"], "FRESH input + cache_creation only"
      assert_equal 250, payload["tokens_out"]
      assert_equal 304_000, payload["cache_read_tokens"], "cache_read is stamped apart, not lumped into tokens_in"
      assert_equal "turn-42", payload["source_turn_uuid"]
    end
  end

  # ── [unit] Codex normalization (provider adapter) ────────────────────────

  def test_unit_codex_direct_event_normalizes_to_the_canonical_payload_shape
    event = {
      "thread_id" => SESSION,
      "cwd" => "/nope",
      "tool_name" => "exec_command",
      "tool_input" => { "cmd" => "git status --short" },
      "tool_response" => "Process exited with code 0\n M bin/atomic-capture-hook\n"
    }

    normalized = hook("CODEX_THREAD_ID" => SESSION).normalize_event(event)
    assert_equal SESSION, normalized["session_id"]
    assert_equal "codex", normalized["llm_provider"]
    assert_equal "Bash", normalized["tool_name"]
    assert_equal "git status --short", normalized.dig("tool_input", "command")

    payload = hook.build_payload(normalized, now: Time.utc(2026, 7, 7, 12, 0, 0))
    assert_equal "bash", payload["kind"]
    assert_equal "git status --short", payload["key_method"]
    assert_equal "ok", payload["outcome"]
    assert_includes payload["output"], "Process exited with code 0"
  end

  def test_unit_codex_transcript_fallback_extracts_tool_and_last_turn_usage
    Dir.mktmpdir do |home|
      path = write_codex_transcript(home, SESSION,
                                    command: "bin/rails test test/lib/atomic_capture_hook_test.rb",
                                    output: "Process exited with code 1\n1 failure\n")
      event = { "thread_id" => SESSION, "cwd" => "/nope" }

      normalized = hook("HOME" => home, "CODEX_THREAD_ID" => SESSION).normalize_event(event)
      assert_equal path, normalized["transcript_path"]
      assert_equal "Bash", normalized["tool_name"]
      assert_equal "bin/rails test test/lib/atomic_capture_hook_test.rb", normalized.dig("tool_input", "command")
      assert_equal "turn-codex-1", normalized["source_turn_uuid"]

      payload = hook("HOME" => home, "CODEX_THREAD_ID" => SESSION)
        .build_payload(normalized, now: Time.utc(2026, 7, 7, 12, 0, 0))
      assert_equal "gpt-5-codex", payload["model"]
      assert_equal 500, payload["tokens_in"], "Codex input_tokens excludes cached_input_tokens for fresh spend"
      assert_equal 42, payload["tokens_out"]
      assert_equal 1000, payload["cache_read_tokens"]
      assert_equal "turn-codex-1", payload["source_turn_uuid"]
      assert_equal "error", payload["outcome"], "non-zero Codex exec output is an error"
    end
  end

  # ── [integration] real script POSTs to the endpoint ──────────────────────

  def test_integration_hook_mints_token_and_posts_action
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION,
                            "task_slug" => "tool-call-capture-hook", "stage" => "building", "mascot" => "caterpie")
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Bash",
        "tool_input" => { "command" => "ls -la" },
        "tool_response" => { "stdout" => "total 0", "interrupted" => false }
      }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })

      auth = requests.find { |r| r[:method] == "POST" && r[:path] == "/api/v1/auth" }
      refute_nil auth, "expected a POST /api/v1/auth to mint a token"
      assert_equal "test-secret", JSON.parse(auth[:body])["secret"]

      post = requests.find { |r| r[:method] == "POST" && r[:path] == "/api/v1/agent_actions" }
      refute_nil post, "expected a POST /api/v1/agent_actions"
      assert_equal "Bearer stub-token", post[:headers]["authorization"]

      body = JSON.parse(post[:body])
      assert_equal SESSION, body["session_id"]
      assert_equal "bash", body["kind"]
      assert_equal "tool-call-capture-hook", body["task_slug"]
      assert_equal "building", body["stage"]
      assert_equal "caterpie", body["mascot"]
      assert_equal "agent", body["actor"]
      assert_equal "ok", body["outcome"]
      assert_includes body["input"], "ls -la"
      assert_includes body["output"], "total 0"
      refute_nil body["occurred_at"]
    end
  end

  # The hook presents a login the harness session holds; an action records the
  # `agent` lane, so the login only authenticates the call.
  def test_integration_hook_presents_a_held_login_and_mints_no_shared_token
    Dir.mktmpdir do |proj|
      AdminLogin.write(SESSION, proj, { "soul" => "alex", "session" => "sess-admin", "token" => "ADMIN-TOKEN",
                                        "expires_at" => (Time.now + 3600).utc.iso8601 }, env: { "CLAUDE_PROJECTS_DIR" => proj })
      event = { "session_id" => SESSION, "cwd" => "/nope", "tool_name" => "Bash",
                "tool_input" => { "command" => "ls -la" }, "tool_response" => { "stdout" => "total 0", "interrupted" => false } }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })

      post = requests.find { |r| r[:path] == "/api/v1/agent_actions" }
      assert_equal "Bearer ADMIN-TOKEN", post[:headers]["authorization"]
      assert_equal "agent", JSON.parse(post[:body])["actor"]
      assert_equal "bin/atomic-capture-hook", post[:headers]["x-agent-caller"]
      assert_nil requests.find { |r| r[:path] == "/api/v1/auth" }
    end
  end

  # Degraded mode: the shared token off and no login. The hook sends nothing.
  def test_integration_hook_in_degraded_mode_sends_nothing
    Dir.mktmpdir do |proj|
      event = { "session_id" => SESSION, "cwd" => "/nope", "tool_name" => "Bash",
                "tool_input" => { "command" => "ls -la" }, "tool_response" => { "stdout" => "total 0", "interrupted" => false } }

      assert_empty run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj, "AGENT_LEGACY_TOKEN" => "off" })
      # Control: the same event with the shared token on is posted.
      refute_empty run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })
    end
  end

  def test_integration_codex_transcript_event_posts_action_with_usage
    Dir.mktmpdir do |proj|
      Dir.mktmpdir do |home|
        write_session_marker(proj, SESSION,
                              "task_slug" => "standardize-llm-logging", "stage" => "building", "mascot" => "caterpie")
        write_codex_transcript(home, SESSION,
                               command: "bin/rails test test/lib/atomic_capture_hook_test.rb",
                               output: "Process exited with code 0\n56 runs, 0 failures\n")
        event = { "thread_id" => SESSION, "cwd" => "/nope" }
        requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj, "HOME" => home, "CODEX_THREAD_ID" => SESSION })

        post = requests.find { |r| r[:method] == "POST" && r[:path] == "/api/v1/agent_actions" }
        refute_nil post, "expected Codex transcript fallback to POST /api/v1/agent_actions"
        body = JSON.parse(post[:body])
        assert_equal SESSION, body["session_id"]
        assert_equal "bash", body["kind"]
        assert_equal "standardize-llm-logging", body["task_slug"]
        assert_equal "gpt-5-codex", body["model"]
        assert_equal 500, body["tokens_in"]
        assert_equal 1000, body["cache_read_tokens"]
        assert_equal "turn-codex-1", body["source_turn_uuid"]
        assert_includes body["input"], "bin/rails test"
      end
    end
  end

  def test_integration_secret_is_redacted_in_the_posted_body
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "redact-secrets-from-capture-hook")
      secret = "s3cr3t-VALUE-do-not-leak-9F2xQ"
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Bash",
        "tool_input" => { "command" => "bin/secret agents 'Agent API Secret' AGENT_API_SECRET" },
        "tool_response" => { "stdout" => "AGENT_API_SECRET=#{secret}\n" }
      }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })

      post = requests.find { |r| r[:method] == "POST" && r[:path] == "/api/v1/agent_actions" }
      refute_nil post, "expected a POST /api/v1/agent_actions"
      refute_includes post[:body], secret,
                      "a secret must NOT reach the wire — redaction happens before the POST"
      assert_match(/redact/i, JSON.parse(post[:body])["output"].to_s, "the field is marked redacted")
    end
  end

  def test_integration_no_session_id_skips_the_post
    Dir.mktmpdir do |proj|
      event = { "cwd" => "/nope", "tool_name" => "Read", "tool_input" => {}, "tool_response" => {} }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })
      assert_empty requests, "a hook event without a session_id must POST nothing"
    end
  end

  def test_integration_navigation_is_dropped_no_post
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "x")
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Bash",
        "tool_input" => { "command" => "cd /Users/alex/projects" },
        "tool_response" => { "stdout" => "" }
      }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })
      assert_empty requests, "a navigation Bash call must POST nothing — not even a token mint"
    end
  end

  def test_integration_agent_activity_narration_is_dropped_no_post
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "x")
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Bash",
        "tool_input" => { "command" => "bin/atomic-event start --category Explore --reason orient" },
        "tool_response" => { "stdout" => "atomic-event: opened Explore · orient" }
      }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })
      assert_empty requests, "a bin/atomic-event narration call must POST nothing — not even a token mint"
    end
  end

  def test_integration_compound_cd_and_work_is_captured_with_the_open_activity
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "x")
      write_open_activity_marker(proj, SESSION, 909)
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Bash",
        "tool_input" => { "command" => "cd /repo && git commit -m x" },
        "tool_response" => { "stdout" => "[feat abc123] x" }
      }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })

      post = requests.find { |r| r[:method] == "POST" && r[:path] == "/api/v1/agent_actions" }
      refute_nil post, "work behind a leading cd must be captured, not dropped whole"
      body = JSON.parse(post[:body])
      assert_equal 909, body["agent_activity_id"]
      assert_includes body["input"], "git commit"
    end
  end

  def test_integration_always_exits_zero_even_when_endpoint_is_down
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "x")
      event = { "session_id" => SESSION, "tool_name" => "Read", "tool_input" => {}, "tool_response" => {} }
      # Point at a closed port — delivery fails, but the hook must still exit 0.
      _out, _err, status = Open3.capture3(
        base_env(proj).merge("ATOMIC_CAPTURE_URL" => "http://127.0.0.1:1"),
        RbConfig.ruby, BIN, stdin_data: JSON.generate(event)
      )
      assert_equal 0, status.exitstatus, "the hook must always exit 0"
    end
  end

  # ── [unit] secret redaction (audit 2026-07-02 high finding #6) ───────────
  # tool_input / tool_response are the sole source of AgentAction.input/output,
  # which render on the PUBLIC /mason/heartbeat surface. The hook must never ship a
  # secret off the machine. Two layers: whole-field suppression for secret-reading
  # commands/files (a bare value has no key to match), and pattern redaction for
  # KEY=VALUE + known credential formats everywhere.
  SECRET = "s3cr3t-VALUE-do-not-leak-9F2xQ"

  def payload_for(tool_name:, tool_input:, tool_response:)
    hook.build_payload(
      { "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => tool_name, "tool_input" => tool_input, "tool_response" => tool_response },
      now: Time.utc(2026, 7, 3, 12, 0, 0)
    )
  end

  def test_unit_redact_suppresses_output_of_secret_reading_commands
    [
      "bin/secret agents 'Agent API Secret' AGENT_API_SECRET",
      "op read op://studio-agents/Agent API Secret/AGENT_API_SECRET",
      "printenv AGENT_API_SECRET",
      "gh auth token",
      "heroku config:get SECRET_KEY_BASE -a mcritchie-studio",
      "cat .env",
      "cat /Users/alex/projects/mcritchie-studio/.env",
      "head -1 config/credentials.yml.enc"
    ].each do |command|
      payload = payload_for(tool_name: "Bash",
                            tool_input: { "command" => command },
                            tool_response: "AGENT_API_SECRET=#{SECRET}\n")
      refute_includes payload["output"].to_s, SECRET,
                      "output of a secret-reading command must be suppressed: #{command}"
      assert_match(/redact/i, payload["output"].to_s, "the suppressed field is marked: #{command}")
    end
  end

  # bin/secret's metadata subcommands print names and times, never a value: their
  # output stays legible (layer-2 pattern redaction still runs on it).
  def test_unit_bin_secret_metadata_subcommands_are_not_suppressed
    ["bin/secret status", "bin/secret refresh github.agent", "bin/secret prewarm"].each do |command|
      payload = payload_for(tool_name: "Bash",
                            tool_input: { "command" => command },
                            tool_response: "github.agent: served cached fallback — expires in 26 min\n")
      assert_includes payload["output"].to_s, "served cached fallback", command
    end
    payload = payload_for(tool_name: "Bash",
                          tool_input: { "command" => "bin/secret get github.agent" },
                          tool_response: "#{SECRET}\n")
    refute_includes payload["output"].to_s, SECRET, "get still prints a value and stays suppressed"
  end

  # A metadata subcommand no longer blanks a compound command, so a value read in a
  # command substitution or subshell must be caught at its own occurrence.
  def test_unit_bin_secret_read_inside_substitution_stays_suppressed
    ['bin/secret status && echo "$(bin/secret get github.agent)"', "bin/secret status; echo `bin/secret get x`",
     "bin/secret refresh x;(bin/secret get x)", 'echo "$(bin/secret agents item)"'].each do |command|
      payload = payload_for(tool_name: "Bash", tool_input: { "command" => command }, tool_response: "#{SECRET}\n")
      refute_includes payload["output"].to_s, SECRET, command
    end
  end

  def test_unit_redact_suppresses_reads_of_secret_files
    [
      { "file_path" => "/Users/alex/projects/mcritchie-studio/.env" },
      { "file_path" => "/Users/alex/.aws/credentials" },
      { "file_path" => "config/master.key" },
      { "file_path" => "/home/x/.ssh/id_rsa" },
      { "file_path" => "certs/server.pem" }
    ].each do |input|
      payload = payload_for(tool_name: "Read", tool_input: input,
                            tool_response: "AGENT_API_SECRET=#{SECRET}\nSTRIPE_KEY=#{SECRET}")
      refute_includes payload["output"].to_s, SECRET,
                      "reading #{input['file_path']} must not store its contents"
    end
  end

  def test_unit_redact_masks_key_value_secrets_anywhere
    command = "AGENT_API_SECRET=#{SECRET} STRIPE_SECRET_KEY=#{SECRET} bin/rails runner x"
    payload = payload_for(tool_name: "Bash", tool_input: { "command" => command },
                          tool_response: %(export DATABASE_PASSWORD="#{SECRET}"))
    refute_includes payload["input"].to_s, SECRET, "KEY=VALUE secrets in the command are redacted"
    refute_includes payload["output"].to_s, SECRET, "KEY=VALUE secrets in the output are redacted"
    # the KEY names survive — only the value is masked (still a legible trajectory)
    assert_includes payload["input"].to_s, "AGENT_API_SECRET"
  end

  def test_unit_redact_masks_json_quoted_key_secrets
    # tool_input/tool_response are JSON.generate'd BEFORE redaction, so a structured
    # tool response (an MCP tool, a nested hash) with a secret-named key arrives as
    # "KEY":"VALUE" — the key's CLOSING quote sits before the ':'. This must redact.
    h = hook
    [
      %({"access_token":"#{SECRET}"}),
      %({"api_key":"#{SECRET}"}),
      %({"AGENT_API_SECRET":"#{SECRET}"}),
      %({"result":{"auth_token":"#{SECRET}"}}) # nested
    ].each do |json|
      out = h.redact_secrets(json)
      refute_includes out, SECRET, "JSON-serialized secret must be masked: #{json}"
      assert_includes out, "[redacted]"
    end

    # end-to-end through a real structured tool_response (serialize → redact → store)
    payload = payload_for(tool_name: "mcp__vault__read", tool_input: { "path" => "prod" },
                          tool_response: { "access_token" => SECRET, "nested" => { "api_key" => SECRET } })
    refute_includes payload["output"].to_s, SECRET, "a structured secret never reaches the stored field"
  end

  def test_unit_redact_masks_known_credential_formats
    {
      "stripe" => "sk_live_#{"a" * 24}",
      "aws"    => "AKIA#{"B" * 16}",
      "github" => "ghp_#{"c" * 36}",
      "bearer" => "Authorization: Bearer #{"d" * 40}",
      "pem"    => "-----BEGIN RSA PRIVATE KEY-----\nMIIEabc123\n-----END RSA PRIVATE KEY-----"
    }.each do |label, blob|
      payload = payload_for(tool_name: "Bash", tool_input: { "command" => "echo hi" },
                            tool_response: "leaked #{blob} here")
      secret_core = blob[/(sk_live_\S+|AKIA\S+|ghp_\S+|d{40}|MIIEabc123)/] || blob
      refute_includes payload["output"].to_s, secret_core, "#{label} credential must be redacted"
    end
  end

  # Audit 2026-12-28 finding A6, shape one: JSON nested in a JSON string. A tool
  # response that carries a JSON document as a STRING is serialized with every inner
  # quote escaped, so the key reads `\"api_key\":\"VALUE\"`. The old pattern masked
  # the backslash and left the value.
  def test_unit_redact_masks_a_key_in_escaped_quotes_inside_json
    h = hook
    inner = JSON.generate("api_key" => SECRET, "name" => "ok")
    twice = JSON.generate("body" => JSON.generate("stdout" => inner))
    [JSON.generate("stdout" => inner), twice, %({\"auth_token\": \"#{SECRET}\"})].each do |json|
      out = h.redact_secrets(json)
      refute_includes out, SECRET, "an escaped-quote secret must be masked: #{json.gsub(SECRET, "<secret>")}"
      assert_includes out, "[redacted]"
    end
    assert_includes h.redact_secrets(JSON.generate("stdout" => inner)), "ok", "the next field survives the mask"

    payload = payload_for(tool_name: "mcp__heroku__config", tool_input: { "app" => "x" },
                          tool_response: { "stdout" => inner })
    refute_includes payload["output"].to_s, SECRET, "end to end: serialize, redact, store"
  end

  # Finding A6, shape two: a Heroku key with no key name beside it. The current format
  # carries the HRKU- prefix and is masked anywhere. The older format is a plain UUID,
  # which no pattern can tell from a session id, so the commands that print one have
  # their whole output suppressed.
  def test_unit_redact_masks_a_bare_heroku_format_value
    key = "HRKU-#{"aB3_" * 15}"
    payload = payload_for(tool_name: "Bash", tool_input: { "command" => "bin/some-script" },
                          tool_response: "using #{key} for the call\n")
    refute_includes payload["output"].to_s, key, "a bare HRKU- value is masked with no key name beside it"
    assert_includes payload["output"].to_s, "for the call", "the text around it survives"

    legacy = "0f8fad5b-d9cb-469f-a165-70867728950e"
    ["heroku auth:token", "heroku authorizations:create -d agent", "cd x && heroku auth:token"].each do |command|
      payload = payload_for(tool_name: "Bash", tool_input: { "command" => command }, tool_response: "#{legacy}\n")
      refute_includes payload["output"].to_s, legacy, "the output of `#{command}` is suppressed whole"
    end
  end

  # The other bare formats in the shared list (bin/lib/secret_patterns.rb).
  def test_unit_redact_masks_the_shared_bare_formats
    {
      "1password" => "ops_#{"e" * 60}", "anthropic" => "sk-ant-#{"f" * 40}", "google" => "GOCSPX-#{"g" * 28}",
      "solana keypair" => "[#{(1..64).to_a.join(",")}]"
    }.each do |label, blob|
      payload = payload_for(tool_name: "Bash", tool_input: { "command" => "echo hi" }, tool_response: "got #{blob} ok")
      refute_includes payload["output"].to_s, blob, "#{label} must be redacted"
    end
  end

  def test_unit_redact_leaves_ordinary_content_untouched
    # No false positives: env-ish non-secrets, normal file reads, plain output.
    command = "RAILS_ENV=test PORT=3007 bin/rails test"
    payload = payload_for(tool_name: "Bash", tool_input: { "command" => command },
                          tool_response: "5 runs, 0 failures\ndef insight_source\n  agent_action\nend")
    assert_includes payload["input"].to_s, "RAILS_ENV=test", "a non-secret KEY=VALUE is preserved"
    assert_includes payload["input"].to_s, "PORT=3007"
    assert_includes payload["output"].to_s, "0 failures", "ordinary output passes through"
    assert_includes payload["output"].to_s, "insight_source"
  end

  def test_unit_redact_runs_before_truncate_so_no_secret_prefix_leaks
    # A secret near the 3KB cut must not survive as a truncated prefix.
    filler = "x" * 2990
    payload = payload_for(tool_name: "Read", tool_input: { "file_path" => "notes.txt" },
                          tool_response: "#{filler}AGENT_API_SECRET=#{SECRET}")
    refute_includes payload["output"].to_s, SECRET
  end

  private

  def write_session_marker(projects_dir, session_id, attrs)
    sessions = File.join(projects_dir, ".agents", "sessions")
    FileUtils.mkdir_p(sessions)
    File.write(File.join(sessions, "#{session_id}.json"), JSON.generate(attrs))
  end

  def write_open_activity_marker(projects_dir, session_id, id, legacy: false)
    sessions = File.join(projects_dir, ".agents", "sessions")
    FileUtils.mkdir_p(sessions)
    suffix = legacy ? "open-span" : "open-activity"
    path = File.join(sessions, "#{session_id}.#{suffix}")
    File.write(path, "#{id}\n")
    path
  end

  def write_codex_transcript(home, session_id, command:, output:)
    dir = File.join(home, ".codex", "sessions", "2026", "07", "07")
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "codex-#{session_id}.jsonl")
    lines = [
      {
        "type" => "session_meta",
        "payload" => { "session_id" => session_id, "model" => "gpt-5-codex" }
      },
      {
        "type" => "response_item",
        "payload" => {
          "type" => "function_call",
          "call_id" => "call-codex-1",
          "name" => "exec_command",
          "arguments" => JSON.generate("cmd" => command),
          "internal_chat_message_metadata_passthrough" => { "turn_id" => "turn-codex-1" }
        }
      },
      {
        "type" => "response_item",
        "payload" => {
          "type" => "function_call_output",
          "call_id" => "call-codex-1",
          "output" => output,
          "internal_chat_message_metadata_passthrough" => { "turn_id" => "turn-codex-1" }
        }
      },
      {
        "type" => "event_msg",
        "payload" => {
          "type" => "token_count",
          "model" => "gpt-5-codex",
          "info" => {
            "last_token_usage" => {
              "input_tokens" => 1500,
              "cached_input_tokens" => 1000,
              "output_tokens" => 42
            }
          }
        }
      }
    ]
    File.write(path, lines.map { |line| JSON.generate(line) }.join("\n") + "\n")
    path
  end

  # SessionEnv.neutralized: the child must name NO agent session unless a case opts
  # one in (it merges on top) — bin/atomic-capture-hook resolves session identity.
  # See test/support/session_env.rb.
  def base_env(projects_dir)
    SessionEnv.neutralized(
      "AGENT_API_SECRET" => "test-secret",
      "ATOMIC_CAPTURE_FOREGROUND" => "1", # run inline so the stub observes the POST
      "CLAUDE_PROJECTS_DIR" => projects_dir
    )
  end

  # Shell out to the real hook against a one-shot stub HTTP server; returns the
  # recorded requests.
  def run_hook(event, env: {})
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    requests = []
    thread = Thread.new { serve(server, requests) }

    full_env = base_env(env.fetch("CLAUDE_PROJECTS_DIR")).merge(env).merge(
      "ATOMIC_CAPTURE_URL" => "http://127.0.0.1:#{port}"
    )
    Open3.capture3(full_env, RbConfig.ruby, BIN, stdin_data: JSON.generate(event))
    requests
  ensure
    server&.close
    thread&.join(1)
  end

  def serve(server, requests)
    loop do
      client = server.accept
      line = client.gets
      (client.close; next) if line.nil?

      method, path, = line.split(" ")
      headers = {}
      while (h = client.gets) && h != "\r\n"
        k, v = h.split(":", 2)
        headers[k.strip.downcase] = v.strip if v
      end
      len = headers["content-length"]
      body = len ? client.read(len.to_i) : ""
      requests << { method: method, path: path, headers: headers, body: body }

      status, payload = response_for(method, path)
      client.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\n" \
                   "Content-Length: #{payload.bytesize}\r\nConnection: close\r\n\r\n#{payload}")
      client.close
    end
  rescue IOError, Errno::EBADF, Errno::ECONNRESET
    # server closed — stop serving
  end

  def response_for(method, path)
    return ["200 OK", JSON.generate("token" => "stub-token", "expires_at" => (Time.now + 86_400).utc.iso8601)] if path == "/api/v1/auth"
    return ["201 Created", JSON.generate("data" => { "id" => 1 })] if method == "POST" && path == "/api/v1/agent_actions"

    ["404 Not Found", JSON.generate("error" => "unexpected #{method} #{path}")]
  end

  # PUBLIC — everything below sat under the `private` above, and Minitest only collects
  # PUBLIC test methods, so these EIGHT tests were defined and never run. The file
  # reported 53 green while silently skipping them (found by the dead-test sweep in
  # PR #549, which caught the same shape in atomic_event_cli_test and
  # agent_worktree_test). They cover the capture hook's summary/key_method derivation
  # and its SECRET REDACTION — a redaction test that never runs is worse than none,
  # because the suite reports it as covered.
  public

  # ── [unit] bash summary + key_method derivation ──────────────────────────

  def test_unit_bash_events_derive_summary_and_key_method
    event = { "tool_name" => "Bash",
              "tool_input" => { "command" => "bin/task list 2>/dev/null | head -60",
                                "description" => "List board tasks to find the two slugs" } }
    h = hook

    assert_equal "List board tasks to find the two slugs", h.bash_summary(event)
    assert_equal "bin/task list 2>/dev/null | head -60", h.bash_key_method(event)

    payload = h.build_payload(event, now: Time.utc(2026, 7, 4, 12, 0, 0))
    assert_equal "bin/task list 2>/dev/null | head -60", payload["key_method"]
    assert_equal "bash", payload["key_method_lang"]
    assert_equal "List board tasks to find the two slugs", payload["summary"]
  end

  # key_method stays BASH-ONLY (nil for other tools), as does bash_summary (the
  # Bash-specific helper). But the payload SUMMARY is now SYNTHESIZED for non-Bash
  # tools — from the tool's own param (here the Edit's file basename), NEVER the
  # `description` key (that is Bash-only), so DELEGATE/READ/EDIT rows read.
  def test_unit_non_bash_events_have_no_key_method_but_get_a_synthesized_summary
    event = { "tool_name" => "Edit", "tool_input" => { "file_path" => "/a/b/config.rb", "description" => "not a bash description" } }
    h = hook

    assert_nil h.bash_summary(event), "the Bash-only summary helper stays nil for non-Bash"
    assert_nil h.bash_key_method(event)
    payload = h.build_payload(event, now: Time.utc(2026, 7, 4, 12, 0, 0))
    assert_nil payload["key_method"]
    assert_nil payload["key_method_lang"]
    assert_equal "Edit config.rb", payload["summary"], "synthesized from the file basename, not the description"
  end

  def test_unit_bash_key_method_is_secret_redacted_like_input
    event = { "tool_name" => "Bash",
              "tool_input" => { "command" => "STRIPE_SECRET_KEY=sk_live_abc123 bin/rails runner Job.run",
                                "description" => "Run the job with the STRIPE_SECRET_KEY=sk_live_abc123 env" } }
    h = hook

    refute_includes h.bash_key_method(event), "sk_live_abc123", "the command's secret VALUE is masked"
    assert_includes h.bash_key_method(event), "STRIPE_SECRET_KEY", "the KEY survives so the line stays legible"
    refute_includes h.bash_summary(event), "sk_live_abc123", "the description is pattern-redacted too"
  end

  # ── [unit] non-Bash label synthesis (the blank-row fix) ───────────────────
  # Every non-Bash tool used to render a blank goal ("READ —", "DELEGATE —").
  # action_summary now synthesizes a concise label from the tool's most
  # meaningful param. Bash stays routed to bash_summary (unchanged).

  def test_unit_action_summary_synthesizes_a_label_per_tool_kind
    h = hook
    {
      # Read/Edit/Write/NotebookEdit → "<Tool> <basename>"
      [{ "tool_name" => "Read",  "tool_input" => { "file_path" => "/a/b/task-board-api.md" } }] => "Read task-board-api.md",
      [{ "tool_name" => "Edit",  "tool_input" => { "file_path" => "bin/atomic-capture-hook" } }] => "Edit atomic-capture-hook",
      [{ "tool_name" => "Write", "tool_input" => { "file_path" => "/tmp/x/foo.rb" } }]           => "Write foo.rb",
      [{ "tool_name" => "NotebookEdit", "tool_input" => { "notebook_path" => "/n/analysis.ipynb" } }] => "NotebookEdit analysis.ipynb",
      # Grep → quoted pattern; Glob → the pattern
      [{ "tool_name" => "Grep", "tool_input" => { "pattern" => "def build_payload" } }] => %(Grep "def build_payload"),
      [{ "tool_name" => "Glob", "tool_input" => { "pattern" => "**/*.rb" } }]            => "Glob **/*.rb",
      # Task/Agent (delegate) → the subagent description (the biggest win)
      [{ "tool_name" => "Task",  "tool_input" => { "description" => "Explore api issue", "subagent_type" => "Explore" } }] => "Explore api issue",
      [{ "tool_name" => "Agent", "tool_input" => { "description" => "Review the PR diff" } }]                              => "Review the PR diff",
      # WebFetch → url; WebSearch → quoted query
      [{ "tool_name" => "WebFetch",  "tool_input" => { "url" => "https://example.com/x", "prompt" => "summarize" } }] => "WebFetch https://example.com/x",
      [{ "tool_name" => "WebSearch", "tool_input" => { "query" => "rails 8.1 release notes" } }]                      => %(WebSearch "rails 8.1 release notes"),
      # AskUserQuestion → the first question header
      [{ "tool_name" => "AskUserQuestion", "tool_input" => { "questions" => [{ "header" => "Deploy target", "question" => "Where to?" }] } }] => "Deploy target"
    }.each do |(event), expected|
      assert_equal expected, h.action_summary(event), "#{event['tool_name']} should synthesize #{expected.inspect}"
    end
  end

  def test_unit_action_summary_is_nil_safe_when_the_param_is_missing
    h = hook
    [
      { "tool_name" => "Read",  "tool_input" => {} },
      { "tool_name" => "Grep",  "tool_input" => {} },
      { "tool_name" => "Glob",  "tool_input" => { "pattern" => "" } },
      { "tool_name" => "Task",  "tool_input" => {} },
      { "tool_name" => "WebFetch", "tool_input" => {} },
      { "tool_name" => "WebSearch", "tool_input" => nil },
      { "tool_name" => "AskUserQuestion", "tool_input" => { "questions" => [] } },
      { "tool_name" => "SomeNewTool", "tool_input" => { "whatever" => "x" } }, # unmapped → no label
      { "tool_name" => "Read" } # no tool_input key at all
    ].each do |event|
      assert_nil h.action_summary(event), "#{event['tool_name']} with no usable param must yield nil (no fabricated label)"
    end
  end

  def test_unit_action_summary_keeps_bash_exactly_as_bash_summary
    # Bash is routed to bash_summary UNCHANGED: description present → that string;
    # description absent → nil (the command is NOT synthesized into a summary).
    h = hook
    with_desc = { "tool_name" => "Bash",
                  "tool_input" => { "command" => "ls -la", "description" => "List the files" } }
    no_desc   = { "tool_name" => "Bash", "tool_input" => { "command" => "ls -la" } }

    assert_equal "List the files", h.action_summary(with_desc)
    assert_equal h.bash_summary(with_desc), h.action_summary(with_desc)
    assert_nil h.action_summary(no_desc), "a Bash call with no description stays nil, as before"
  end

  def test_unit_action_summary_redacts_secrets_in_the_synthesized_label
    # The synthesized label lands on the PUBLIC heartbeat surface, so a secret in a
    # searched pattern / fetched URL is pattern-redacted just like any stored text.
    h = hook
    grep = { "tool_name" => "Grep", "tool_input" => { "pattern" => "AGENT_API_SECRET=s3cr3t-do-not-leak" } }
    refute_includes h.action_summary(grep), "s3cr3t-do-not-leak", "a secret in the pattern is masked"
    assert_includes h.action_summary(grep), "AGENT_API_SECRET", "the key survives so the row stays legible"
  end

  # ── [integration] a non-Bash action carries the synthesized summary ───────

  def test_integration_non_bash_action_posts_the_synthesized_summary
    Dir.mktmpdir do |proj|
      write_session_marker(proj, SESSION, "task_slug" => "label-non-bash-capture-actions")
      event = {
        "session_id" => SESSION, "cwd" => "/nope",
        "tool_name" => "Task",
        "tool_input" => { "description" => "Explore api issue", "subagent_type" => "Explore",
                          "prompt" => "find the nil guard" },
        "tool_response" => { "ok" => true }
      }
      requests = run_hook(event, env: { "CLAUDE_PROJECTS_DIR" => proj })

      post = requests.find { |r| r[:method] == "POST" && r[:path] == "/api/v1/agent_actions" }
      refute_nil post, "expected a POST /api/v1/agent_actions for the delegate action"
      body = JSON.parse(post[:body])
      assert_equal "delegate", body["kind"]
      assert_equal "Explore api issue", body["summary"],
                   "the DELEGATE row carries the subagent description end-to-end"
    end
  end
end
