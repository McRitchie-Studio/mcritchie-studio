# frozen_string_literal: true

# [integration] bin/lead-sweep's run across its I/O boundaries: a stub `claude`
# executable (run as a real child process in the run folder, under the runner's
# allow-listed environment) and a local HTTP server standing in for the CW inbox
# (GET and POST /_studio/outreach_sweep with the bearer token). Proves the GET
# reaches the prompt, a valid sweep is posted and advances the state file, an
# invalid one posts nothing, a refused POST fails the run and keeps the window,
# and the script itself runs a --dry-run end to end with no token.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "socket"
require "stringio"
require "rbconfig"
require "open3"
require_relative "../../bin/lib/lead_sweep"
require_relative "../support/session_env"

class LeadSweepRunTest < Minitest::Test
  BIN = File.expand_path("../../bin/lead-sweep", __dir__)
  TOKEN = "test-token-not-a-secret"

  GOOD = {
    "leads" => [ { "company" => "Moltz Construction", "phone" => "719-221-6271",
                   "hook" => "Metro approved covers.\nProject owner: Metro Water Recovery.",
                   "sources" => "https://www.metrowaterrecovery.com/a",
                   "news" => { "published_on" => "2026-12-08", "headline" => "Metro approves covers" } } ],
    "news" => [ { "company" => "Garney Construction", "published_on" => "2026-12-09", "headline" => "Garney wins" } ]
  }.freeze

  # A minimal HTTP/1.1 server: records each request, answers from @responses.
  class Inbox
    attr_reader :requests, :port

    def initialize(post_status: 200, post_body: nil)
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
      status, payload = if headers["authorization"] != "Bearer #{TOKEN}" then [ 401, { "error" => "bad token" } ]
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
  end

  def setup
    @dir = Dir.mktmpdir("lead-sweep-run")
    @root = File.join(@dir, "sweeps")
    @sop = File.join(@dir, "sop.md")
    File.write(@sop, "# The method\nResearch CW leads.\n")
  end

  def teardown
    @inbox&.stop
    FileUtils.rm_rf(@dir)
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

  def runner(claude, token: TOKEN, base_url: nil)
    @log = StringIO.new
    @hold = []
    @notes = []
    LeadSweep::Runner.new(token: -> { token }, claude: claude, base_url: base_url || @inbox.url, root: @root,
                          sop_path: @sop, log: @log, keep_awake: ->(a) { @hold << a }, notifier: ->(l) { @notes << l },
                          clock: -> { Time.new(2026, 12, 13, 18, 0, 0) },
                          source_env: { "HOME" => @dir, "ANTHROPIC_API_KEY" => "must-not-pass" })
  end

  def run_dir = File.join(@root, "2026-12-13")
  def state = LeadSweep::State.new(File.join(@root, "state.json")).read

  def test_a_good_sweep_is_fetched_researched_validated_and_posted
    @inbox = Inbox.new
    outcome = runner(stub_claude(GOOD)).run

    assert outcome.ok, outcome.line
    assert_equal %w[GET POST], @inbox.requests.map { |r| r[:method] }
    assert(@inbox.requests.all? { |r| r[:path] == "/_studio/outreach_sweep" && r[:auth] == "Bearer #{TOKEN}" })
    posted = JSON.parse(@inbox.requests.last[:body])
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
    refute_includes File.read(File.join(run_dir, "env-seen.json")), TOKEN, "the token never reaches claude"

    %w[prompt.md claude-stream.jsonl raw-output.json payload.json response.json summary.md existing-leads.json].each do |f|
      assert File.file?(File.join(run_dir, f)), "#{f} missing"
    end
    assert_includes File.read(File.join(run_dir, "summary.md")), "Moltz Construction"
    assert_equal "lead-sweep-2026-12-13", state["last_batch_id"]
    assert_equal %i[start stop], @hold
    assert_match(/ok lead-sweep-2026-12-13: 1 lead\(s\), 1 news sent; 1 new on the bench/, @notes.last)
    refute_includes @log.string, TOKEN
  end

  def test_invalid_output_fails_and_posts_nothing
    @inbox = Inbox.new
    bad = { "leads" => [ { "company" => "No Date Co", "news" => { "headline" => "h" } } ] }
    outcome = runner(stub_claude(bad)).run

    refute outcome.ok
    assert_match(/invalid, nothing was posted/, outcome.line)
    assert_equal %w[GET], @inbox.requests.map { |r| r[:method] }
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
    assert_equal 0, @inbox.requests.count { |r| r[:method] == "POST" }
  end

  def test_a_refused_post_fails_the_run_and_keeps_the_window
    @inbox = Inbox.new(post_status: 422, post_body: { "error" => "company is too long", "company" => "X" })
    outcome = runner(stub_claude(GOOD)).run
    refute outcome.ok
    assert_match(/answered 422 \(a row was refused; nothing was saved; company is too long: X\)/, outcome.line)
    refute state.key?("last_success_at")
  end

  def test_a_wrong_token_or_none_fails_before_claude_runs
    @inbox = Inbox.new
    outcome = runner(stub_claude(GOOD), token: "wrong").run
    assert_match(/answered 401 \(the token is wrong/, outcome.line)
    refute File.exist?(File.join(run_dir, "prompt-seen.md"))

    outcome = runner(stub_claude(GOOD), token: nil).run
    assert_match(/no token: 1Password item cw.outreach-sweep-token/, outcome.line)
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
    LeadSweep::State.new(File.join(@root, "state.json"))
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
    env = SessionEnv.neutralized("PATH" => "#{File.dirname(claude)}:#{ENV.fetch('PATH')}", "LEAD_SWEEP_ROOT" => @root,
            "LEAD_SWEEP_LOG" => log, "LEAD_SWEEP_KEEP_AWAKE" => "off", "LEAD_SWEEP_NOTIFY" => "off",
            "LEAD_SWEEP_BASE_URL" => "http://127.0.0.1:9", "OP_SERVICE_ACCOUNT_TOKEN" => nil)
    out, err, status = Open3.capture3(env, RbConfig.ruby, BIN, "run", "--dry-run", "--since", (Date.today - 3).iso8601)
    assert status.success?, "#{out}\n#{err}"
    assert_match(/\(dry run\): 1 lead\(s\), 1 news validated, nothing posted/, out)
    folder = Dir[File.join(@root, "*")].find { |d| File.directory?(d) }
    assert File.file?(File.join(folder, "payload.json"))
    assert_includes File.read(File.join(folder, "prompt.md")), "on or after #{(Date.today - 3).iso8601}"
    refute File.exist?(File.join(@root, "state.json"))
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
