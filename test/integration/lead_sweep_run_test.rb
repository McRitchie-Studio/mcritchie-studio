# frozen_string_literal: true

# [integration] bin/lead-sweep's run across its I/O boundaries: a stub `claude`
# executable (run as a real child process in the run folder, under the runner's
# allow-listed environment) and a local HTTP server standing in for BOTH the hub
# (POST /api/v1/tool_sessions, the mint) and the CW inbox (GET and POST
# /_studio/outreach_sweep under the minted session). Proves the GET reaches the
# prompt, a valid sweep is posted and advances the state file, an invalid one
# posts nothing, a refused POST fails the run and keeps the window, a session CW
# says ended is minted again ONCE, a refusal a retry cannot cure stops with the
# helper's fix, a missing root key names the tool-root-key SOP, and the script
# itself runs a --dry-run end to end with no session. No static token is read.
# The root key is a FAKE served by a stub `op` (ToolSessionSandbox).

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "socket"
require "stringio"
require "rbconfig"
require "open3"
require_relative "../../bin/lib/lead_sweep"
require_relative "../support/session_env"
require_relative "../support/tool_session_sandbox"

class LeadSweepRunTest < Minitest::Test
  include ToolSessionSandbox

  BIN = File.expand_path("../../bin/lead-sweep", __dir__)
  LIB = File.expand_path("../../bin/lib/lead_sweep.rb", __dir__)
  SESSION = "FAKE-SESSION-TOKEN"

  GOOD = {
    "leads" => [ { "company" => "Moltz Construction", "phone" => "719-221-6271",
                   "hook" => "Metro approved covers.\nProject owner: Metro Water Recovery.",
                   "sources" => "https://www.metrowaterrecovery.com/a",
                   "news" => { "published_on" => "2026-12-08", "headline" => "Metro approves covers" } } ],
    "news" => [ { "company" => "Garney Construction", "published_on" => "2026-12-09", "headline" => "Garney wins" } ]
  }.freeze

  # A minimal HTTP/1.1 server: the hub's mint and the CW inbox on one port. It
  # records each request. The mint answers 201 to the fake root key and hands out
  # FAKE-SESSION-TOKEN-<n>. The inbox accepts only the NEWEST minted token;
  # `refusals` is a queue of codes it answers 401 with first, one per request.
  class Inbox
    attr_reader :requests, :port

    def mints = requests.select { |r| r[:path] == ToolSession::MINT_PATH }
    def doors = requests.reject { |r| r[:path] == ToolSession::MINT_PATH }

    def initialize(post_status: 200, post_body: nil, refusals: [], refusal_status: 401)
      @refusals = refusals.dup
      @refusal_status = refusal_status
      @server = TCPServer.new("127.0.0.1", 0)
      @port = @server.addr[1]
      @requests = []
      @post_status = post_status
      @post_body = post_body || { "batch_id" => "x", "leads_created" => 1, "leads_existing" => 0,
                                  "contacts_created" => 0, "news_created" => 1, "news_existing" => 0,
                                  "news_unmatched" => [] }
      @thread = Thread.new { loop { serve(@server.accept) } }
    end

    def url = "http://127.0.0.1:#{@port}"

    def stop
      @thread.kill
      @server.close
    end

    private

    def serve(sock)
      line = sock.gets.to_s
      headers = {}
      while (h = sock.gets) && h != "\r\n"
        k, v = h.split(":", 2)
        headers[k.downcase] = v.to_s.strip
      end
      body = headers["content-length"] ? sock.read(headers["content-length"].to_i) : nil
      method, path = line.split(" ")
      @requests << { method: method, path: path, auth: headers["authorization"], body: body }
      status, payload = if path == ToolSession::MINT_PATH then mint(headers, body)
                        elsif @refusals.any? then [ @refusal_status, { "error" => "refused", "code" => @refusals.shift } ]
                        elsif headers["authorization"] != "Bearer #{SESSION}-#{mints.size}"
                          [ 401, { "error" => "no such session", "code" => "unknown" } ]
                        elsif method == "GET" then [ 200, { "leads" => [ { "company" => "Garney Construction" } ],
                                                            "generated_at" => "2026-12-13T00:00:00Z" } ]
                        else [ @post_status, @post_body ]
                        end
      text = JSON.generate(payload)
      sock.write("HTTP/1.1 #{status} X\r\nContent-Type: application/json\r\nContent-Length: #{text.bytesize}\r\n" \
                 "Connection: close\r\n\r\n#{text}")
    ensure
      sock.close
    end

    def mint(headers, body)
      return [ 401, { "error" => "no", "code" => "bad_root_key" } ] unless headers["authorization"] == "Bearer #{ToolSessionSandbox::FAKE_ROOT_KEY}"

      asked = JSON.parse(body)
      [ 201, { "token" => "#{SESSION}-#{mints.size}",
               "session" => { "slug" => "sess-#{mints.size}", "soul" => "hank", "tool" => asked["tool"],
                              "scope" => "cw:prospecting", "app" => "commercial-welding", "caller" => asked["caller"],
                              "expires_at" => (Time.now + 3600).utc.iso8601,
                              "label" => "hank · #{asked['tool']} · cw:prospecting · 1 hour" } } ]
    end
  end

  def setup
    sandbox_setup
    File.write(@item_file, FAKE_ROOT_KEY)
    @dir = Dir.mktmpdir("lead-sweep-run")
    @sweeps = File.join(@dir, "sweeps")
    @sop = File.join(@dir, "sop.md")
    File.write(@sop, "# The method\nResearch CW leads.\n")
  end

  def teardown
    @inbox&.stop
    FileUtils.rm_rf(@dir)
    sandbox_teardown
  end

  # The real client, against the stub hub and the stub `op`.
  def session(hub: nil)
    ToolSession::Client.new(soul: LeadSweep::SOUL, tool: LeadSweep::TOOL, caller: "the test",
                            env: sandbox_env(stub_op, "TOOL_SESSION_HUB_URL" => hub || @inbox.url))
  end

  # A stub claude: copies its prompt to prompt-seen.md, writes `sweep` (a Hash, or
  # a String written verbatim) to sweep.json in its cwd, prints a stream-json
  # result, and exits `exit_code`.
  def stub_claude(sweep, exit_code: 0)
    path = File.join(@dir, "bin", "claude")
    FileUtils.mkdir_p(File.dirname(path))
    content = sweep.is_a?(String) ? sweep : JSON.generate(sweep)
    File.write(path, <<~RUBY)
      #!#{RbConfig.ruby}
      require "json"
      File.write("prompt-seen.md", $stdin.read)
      File.write("args-seen.json", JSON.generate(ARGV))
      File.write("env-seen.json", JSON.generate(ENV.to_h))
      File.write("sweep.json", #{content.inspect})
      puts JSON.generate("type" => "assistant", "message" => {})
      puts JSON.generate("type" => "result", "subtype" => "success", "is_error" => false, "result" => "wrote it")
      exit #{exit_code}
    RUBY
    File.chmod(0o755, path)
    path
  end

  def runner(claude, session: self.session, base_url: nil)
    @log = StringIO.new
    @hold = []
    @notes = []
    LeadSweep::Runner.new(session: session, claude: claude, base_url: base_url || @inbox.url, root: @sweeps,
                          sop_path: @sop, log: @log, keep_awake: ->(a) { @hold << a }, notifier: ->(l) { @notes << l },
                          clock: -> { Time.new(2026, 12, 13, 18, 0, 0) },
                          source_env: { "HOME" => @dir, "ANTHROPIC_API_KEY" => "must-not-pass" })
  end

  def run_dir = File.join(@sweeps, "2026-12-13")
  def state = LeadSweep::State.new(File.join(@sweeps, "state.json")).read

  def test_a_good_sweep_is_fetched_researched_validated_and_posted
    @inbox = Inbox.new
    outcome = runner(stub_claude(GOOD)).run

    assert outcome.ok, outcome.line
    assert_equal %w[GET POST], @inbox.doors.map { |r| r[:method] }
    assert(@inbox.doors.all? { |r| r[:path] == "/_studio/outreach_sweep" && r[:auth] == "Bearer #{SESSION}-1" })
    posted = JSON.parse(@inbox.doors.last[:body])
    assert_equal "lead-sweep-2026-12-13", posted["batch_id"]
    assert_equal [ "Moltz Construction" ], posted["leads"].map { |l| l["company"] }
    assert_equal [ "Garney Construction" ], posted["news"].map { |n| n["company"] }

    prompt = File.read(File.join(run_dir, "prompt-seen.md"))
    assert prompt.start_with?("# The method"), "the SOP is the prompt"
    assert_includes prompt, "Garney Construction", "the GET's leads reach the prompt"
    assert_includes prompt, "on or after 2026-12-03", "a first run looks back ten days"
    env = JSON.parse(File.read(File.join(run_dir, "env-seen.json")))
    refute env.key?("ANTHROPIC_API_KEY"), "claude bills the subscription, never an API key"
    assert_equal "en_US.UTF-8", env["LANG"]
    refute_includes File.read(File.join(run_dir, "env-seen.json")), SESSION, "the session never reaches claude"

    %w[prompt.md claude-stream.jsonl raw-output.json payload.json response.json summary.md existing-leads.json].each do |f|
      assert File.file?(File.join(run_dir, f)), "#{f} missing"
    end
    assert_includes File.read(File.join(run_dir, "summary.md")), "Moltz Construction"
    assert_equal "lead-sweep-2026-12-13", state["last_batch_id"]
    assert_equal %i[start stop], @hold
    assert_match(/ok lead-sweep-2026-12-13: 1 lead\(s\), 1 news sent; 1 new on the bench/, @notes.last)
    refute_includes @log.string, SESSION
  end

  def test_invalid_output_fails_and_posts_nothing
    @inbox = Inbox.new
    bad = { "leads" => [ { "company" => "No Date Co", "news" => { "headline" => "h" } } ] }
    outcome = runner(stub_claude(bad)).run

    refute outcome.ok
    assert_match(/invalid, nothing was posted/, outcome.line)
    assert_equal %w[GET], @inbox.doors.map { |r| r[:method] }
    assert File.file?(File.join(run_dir, "errors.txt"))
    refute state.key?("last_success_at"), "a failed run keeps the window open"
    assert_match(/invalid/, state["last_failure"], "status can show the failure")
    assert_equal %i[start stop], @hold, "the hold is released on failure too"
  end

  def test_unparseable_output_and_a_crashed_claude_fail
    @inbox = Inbox.new
    refute runner(stub_claude("not json at all")).run.ok
    outcome = runner(stub_claude(GOOD, exit_code: 3)).run
    refute outcome.ok
    assert_match(/claude exited 3/, outcome.line)
    assert_equal 0, @inbox.doors.count { |r| r[:method] == "POST" }
  end

  def test_a_refused_post_fails_the_run_and_keeps_the_window
    @inbox = Inbox.new(post_status: 422, post_body: { "error" => "company is too long", "company" => "X" })
    outcome = runner(stub_claude(GOOD)).run
    refute outcome.ok
    assert_match(/answered 422 \(a row was refused; nothing was saved; company is too long: X\)/, outcome.line)
    refute state.key?("last_success_at")
  end

  def test_one_session_is_minted_with_the_root_key_and_carries_both_requests
    @inbox = Inbox.new
    assert runner(stub_claude(GOOD)).run.ok

    assert_equal 1, @inbox.mints.size, "the kept session serves the GET and the POST"
    assert_equal({ "tool" => "lead-validation-sweep", "caller" => "the test" }, JSON.parse(@inbox.mints.first[:body]))
    assert_equal [ "GET", "POST" ], @inbox.doors.map { |r| r[:method] }
    assert_equal [ "Bearer #{SESSION}-1" ] * 2, @inbox.doors.map { |r| r[:auth] }
    written = Dir[File.join(@sweeps, "**", "*")].select { |f| File.file?(f) }.map { |f| File.read(f) }.join + @log.string
    refute_includes written, SESSION, "no session token in the log or the run folder"
    refute_includes written, FAKE_ROOT_KEY, "no root key in the log or the run folder"
  end

  def test_a_session_cw_says_ended_is_minted_again_once_just_in_time
    %w[expired revoked unknown].each do |code|
      @inbox = Inbox.new(refusals: [ code ])
      outcome = runner(stub_claude(GOOD)).run
      assert outcome.ok, "#{code}: #{outcome.line}"
      assert_equal 2, @inbox.mints.size, "#{code}: one new mint"
      assert_equal [ "GET", "GET", "POST" ], @inbox.doors.map { |r| r[:method] }, code
      assert_equal "Bearer #{SESSION}-2", @inbox.doors.last[:auth], code
      @inbox.stop
      FileUtils.rm_rf(@sweeps)
      session.forget
    end
    @inbox = nil
  end

  def test_a_second_refusal_after_the_new_mint_stops_the_run
    @inbox = Inbox.new(refusals: %w[expired expired])
    outcome = runner(stub_claude(GOOD)).run
    refute outcome.ok
    assert_match(/has no tooling session \(expired\): .*after one new mint; it was not retried again/, outcome.line)
    assert_equal 2, @inbox.mints.size
    assert_equal 2, @inbox.doors.size, "no third try"
    refute File.exist?(File.join(run_dir, "prompt-seen.md")), "claude never ran"
  end

  def test_a_refusal_a_retry_cannot_cure_stops_with_the_helpers_message
    { "wrong_scope" => /carries the scope cw:prospecting, and the endpoint wants another/,
      "wrong_app" => /session is for commercial-welding, and another app was called/,
      "tool_not_registered" => %r{is not registered under hank\. Fix: add it to config/tools\.yml},
      "hub_unreachable" => /the hub could not be reached, so no session can be minted or checked/ }.each do |code, fix|
      @inbox = Inbox.new(refusals: [ code ], refusal_status: code == "hub_unreachable" ? 503 : 401)
      outcome = runner(stub_claude(GOOD)).run
      refute outcome.ok, code
      assert_match(/GET \/_studio\/outreach_sweep has no tooling session \(#{code}\)/, outcome.line)
      assert_match(fix, outcome.line)
      assert_equal 1, @inbox.mints.size, "#{code}: no new mint"
      assert_equal 1, @inbox.doors.size, "#{code}: no retry"
      refute File.exist?(File.join(run_dir, "prompt-seen.md")), "#{code}: claude never ran"
      refute state.key?("last_success_at")
      @inbox.stop
      session.forget
    end
    @inbox = nil
  end

  def test_a_hub_that_does_not_answer_the_mint_stops_the_run
    @inbox = Inbox.new
    outcome = runner(stub_claude(GOOD), session: session(hub: "http://127.0.0.1:9")).run
    refute outcome.ok
    assert_match(/has no tooling session \(hub_unreachable\): the hub could not be reached/, outcome.line)
    assert_empty @inbox.requests, "CW was never called without a session"
  end

  def test_a_missing_root_key_stops_with_a_line_naming_the_sop
    @inbox = Inbox.new
    File.delete(@item_file)
    outcome = runner(stub_claude(GOOD)).run
    refute outcome.ok
    assert_match(/has no tooling session \(root_key_unreadable\): hank's root key could not be read/, outcome.line)
    assert_includes outcome.line, "Fix: run the tool-root-key SOP (`bin/sop tool-root-key`)"
    assert_empty @inbox.requests, "no mint and no CW call without a root key"
    refute File.exist?(File.join(run_dir, "prompt-seen.md"))
    assert_equal outcome.line, @notes.last, "the operator's notification carries the same line"
  end

  def test_a_401_with_no_session_code_is_reported_as_cw_answered_it
    @inbox = Inbox.new(refusals: [ "not_a_session_code" ])
    outcome = runner(stub_claude(GOOD)).run
    assert_match(/answered 401 \(CW refused the tooling session; refused\)/, outcome.line)
    assert_equal 1, @inbox.mints.size
  end

  # The static token is gone: neither file reads 1Password for the sweep.
  def test_no_static_token_is_read
    source = File.read(BIN) + File.read(LIB)
    refute_match(/outreach-sweep-token|read_ref|OpVaults/, source)
    assert_includes File.read(BIN), "ToolSession::Client.new(soul: LeadSweep::SOUL, tool: LeadSweep::TOOL"
    tool = ToolRegistry.find(LeadSweep::TOOL)
    assert_equal [ "hank", "cw:prospecting", "commercial-welding" ], [ tool.soul, tool.scope, tool.app ]
    %w[GET POST].each { |verb| assert_includes tool.endpoints, "#{verb} #{LeadSweep::ENDPOINT}" }
  end

  def test_a_repeated_batch_is_a_success
    @inbox = Inbox.new(post_body: { "batch_id" => "lead-sweep-2026-12-13", "leads_created" => 1, "news_created" => 1,
                                    "duplicate" => true })
    outcome = runner(stub_claude(GOOD)).run
    assert outcome.ok
    assert_match(/a repeat batch: nothing new saved/, outcome.line)
  end

  def test_the_next_run_starts_at_the_last_success
    @inbox = Inbox.new
    LeadSweep::State.new(File.join(@sweeps, "state.json"))
                    .record_success!(ran_at: Time.new(2026, 12, 6, 18, 5, 0), batch_id: "lead-sweep-2026-12-06",
                                     since: Date.new(2026, 11, 26), run_dir: "/x")
    assert runner(stub_claude(GOOD)).run.ok
    assert_includes File.read(File.join(run_dir, "prompt.md")), "on or after 2026-12-06"
  end

  # The script end to end: --dry-run needs no token, makes no request, and keeps
  # the state file untouched; the stub claude is found on PATH.
  def test_the_script_dry_run_needs_no_token_and_posts_nothing
    # The script runs on the real clock, so its sweep is dated yesterday.
    day = (Date.today - 1).iso8601
    sweep = JSON.parse(JSON.generate(GOOD))
    sweep["leads"][0]["news"]["published_on"] = day
    sweep["news"][0]["published_on"] = day
    claude = stub_claude(sweep)
    log = File.join(@dir, "lead-sweep.log")
    env = SessionEnv.neutralized("PATH" => "#{File.dirname(claude)}:#{ENV.fetch('PATH')}", "LEAD_SWEEP_ROOT" => @sweeps,
            "LEAD_SWEEP_LOG" => log, "LEAD_SWEEP_KEEP_AWAKE" => "off", "LEAD_SWEEP_NOTIFY" => "off",
            "LEAD_SWEEP_BASE_URL" => "http://127.0.0.1:9", "OP_SERVICE_ACCOUNT_TOKEN" => nil)
    out, err, status = Open3.capture3(env, RbConfig.ruby, BIN, "run", "--dry-run", "--since", (Date.today - 3).iso8601)
    assert status.success?, "#{out}\n#{err}"
    assert_match(/\(dry run\): 1 lead\(s\), 1 news validated, nothing posted/, out)
    folder = Dir[File.join(@sweeps, "*")].find { |d| File.directory?(d) }
    assert File.file?(File.join(folder, "payload.json"))
    assert_includes File.read(File.join(folder, "prompt.md")), "on or after #{(Date.today - 3).iso8601}"
    refute File.exist?(File.join(@sweeps, "state.json"))
    assert_includes File.read(log), "dry run"
  end

  def test_the_script_refuses_bad_arguments_without_running
    _, _, status = Open3.capture3(SessionEnv.neutralized, RbConfig.ruby, BIN, "run", "--since", "next week")
    assert_equal 2, status.exitstatus
    _, _, status = Open3.capture3(SessionEnv.neutralized, RbConfig.ruby, BIN, "run", "--bogus")
    refute status.success?
    out, _, status = Open3.capture3(SessionEnv.neutralized, RbConfig.ruby, BIN, "--help")
    assert status.success?
    assert_includes out, "bin/lead-sweep run"
  end
end
