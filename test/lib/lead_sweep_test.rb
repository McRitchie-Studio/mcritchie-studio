# frozen_string_literal: true

# [unit] LeadSweep (bin/lead-sweep): the payload validation against the CW inbox
# contract, the state file that sets each run's window, the output extraction,
# the claude argv, and the launchd plist render, install refusals and status.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "rexml/document"
require "stringio"
require_relative "../../bin/lib/lead_sweep"

class LeadSweepTest < Minitest::Test
  TODAY = Date.new(2026, 12, 13)
  SINCE = Date.new(2026, 12, 6)
  RAN_AT = Time.utc(2026, 12, 14, 1, 0, 0)

  def lead(overrides = {})
    { "company" => "Moltz Construction", "segment" => "Water / public works", "phone" => "719-221-6271",
      "hook" => "Metro approved stainless digester covers on Dec 8.\nProject owner: Metro Water Recovery.",
      "angle" => "Stainless piping and platforms around the covers.", "opener" => "I saw Metro approved ...",
      "sources" => "https://www.metrowaterrecovery.com/a\nhttps://moltzconstruction.com/contact",
      "contacts" => [ { "name" => "Thomas Baird", "title" => "Metro Division Manager", "link" => "https://moltzconstruction.com/about/" } ],
      "news" => { "published_on" => "2026-12-08", "headline" => "Metro approves digester covers",
                  "url" => "https://www.metrowaterrecovery.com/a", "source" => "metrowaterrecovery.com" } }.merge(overrides)
  end

  def news(overrides = {})
    { "company" => "Garney Construction", "published_on" => "2026-12-09", "headline" => "Garney wins pipeline",
      "url" => "https://bizwest.com/x" }.merge(overrides)
  end

  def validate(raw)
    LeadSweep::Payload.validate(raw, batch_id: "lead-sweep-2026-12-13", ran_at: RAN_AT, today: TODAY, since: SINCE)
  end

  # ---- validation

  def test_a_good_sweep_becomes_the_post_body
    result = validate("leads" => [ lead ], "news" => [ news ])
    assert result.ok?, result.errors.inspect
    body = result.payload
    assert_equal "lead-sweep-2026-12-13", body["batch_id"]
    assert_equal RAN_AT.iso8601, body["ran_at"]
    assert_equal "Moltz Construction", body["leads"].first["company"]
    assert_equal "Thomas Baird", body["leads"].first["contacts"].first["name"]
    assert_equal "2026-12-08", body["leads"].first.dig("news", "published_on")
    assert_equal [ "Garney Construction" ], body["news"].map { |n| n["company"] }
  end

  def test_unknown_keys_are_not_sent
    result = validate("leads" => [ lead("rank" => 1, "warmth" => "hot") ])
    assert result.ok?
    refute result.payload["leads"].first.key?("rank"), "the server owns rank (bench)"
    refute result.payload["leads"].first.key?("warmth")
  end

  def test_sources_as_an_array_become_lines
    result = validate("leads" => [ lead("sources" => [ "https://a.example/1", "https://a.example/1", "https://b.example/2" ]) ])
    assert_equal "https://a.example/1\nhttps://b.example/2", result.payload["leads"].first["sources"]
  end

  def test_required_fields_fail_the_run
    {
      lead("company" => " ") => "leads[0].company is required",
      lead("company" => "x" * 161) => "over 160",
      lead("news" => nil) => "news is required",
      lead("news" => { "published_on" => "2026-12-08" }) => "headline is required",
      lead("news" => { "published_on" => "Dec 8", "headline" => "h" }) => "YYYY-MM-DD",
      lead("news" => { "published_on" => "2026-02-30", "headline" => "h" }) => "is not a date",
      lead("news" => { "published_on" => "2026-12-14", "headline" => "h" }) => "in the future",
      lead("news" => { "published_on" => "2026-12-08", "headline" => "h" * 301 }) => "over 300",
      lead("contacts" => [ { "title" => "PM" } ]) => "contacts[0].name is required",
      lead("contacts" => [ { "name" => "n" * 121 } ]) => "over 120",
      lead("contacts" => [ { "name" => "A", "title" => "t" * 241 } ]) => "over 240"
    }.each do |row, message|
      result = validate("leads" => [ row ])
      refute result.ok?, "expected #{message}"
      assert_nil result.payload, "an invalid run has no payload to post"
      assert(result.errors.any? { |e| e.include?(message) }, "#{message} not in #{result.errors.inspect}")
    end
  end

  def test_the_cw_model_limits_are_refused_first
    refute validate("leads" => [ lead("contacts" => [ { "name" => "A", "email" => "not an email" } ]) ]).ok?
    refute validate("leads" => [ lead("contacts" => [ { "name" => "A", "note" => "n" * 241 } ]) ]).ok?
    refute validate("news" => [ news("source" => "s" * 301) ]).ok?
    assert validate("leads" => [ lead("contacts" => [ { "name" => "A", "email" => "a@b.co" } ]) ]).ok?
  end

  def test_a_lead_outreach_already_holds_is_sent_as_news
    result = LeadSweep::Payload.validate({ "leads" => [ lead("company" => "MOLTZ construction") ] },
                                         batch_id: "b", ran_at: RAN_AT, today: TODAY, since: SINCE,
                                         existing: [ "Moltz Construction" ])
    assert result.ok?
    assert_empty result.payload["leads"]
    assert_equal [ "Moltz Construction" ], result.payload["news"].map { |n| n["company"] }
    assert_equal "Metro approves digester covers", result.payload["news"].first["headline"]
    assert_match(/already in CW Outreach/, result.dropped.first)
  end

  def test_urls_must_be_http_or_https
    [ lead("sources" => "javascript:alert(1)"), lead("sources" => "see the agenda"),
      lead("news" => { "published_on" => "2026-12-08", "headline" => "h", "url" => "ftp://x.example/a" }),
      lead("contacts" => [ { "name" => "A", "link" => "mailto:a@b.co" } ]) ].each do |row|
      refute validate("leads" => [ row ]).ok?, row.inspect
    end
    assert validate("leads" => [ lead("sources" => "http://plain.example/a") ]).ok?
  end

  def test_limits
    many = Array.new(151) { |i| lead("company" => "Co #{i}") }
    assert(validate("leads" => many).errors.any? { |e| e.include?("over the limit of 150") })
    assert validate("leads" => many.first(150)).ok?
    lots = Array.new(301) { news }
    assert(validate("leads" => [], "news" => lots).errors.any? { |e| e.include?("over the limit of 300") })
  end

  def test_shape_errors
    refute validate([]).ok?
    refute validate("leads" => {}).ok?
    refute validate("leads" => [ "Moltz" ]).ok?
    assert validate({}).ok?, "an empty week is a valid sweep"
  end

  def test_news_before_the_window_is_dropped_not_fatal
    result = validate("news" => [ news("published_on" => "2026-12-01"), news ])
    assert result.ok?
    assert_equal 1, result.payload["news"].size
    assert_match(/before 2026-12-06/, result.dropped.first)
  end

  def test_a_repeated_company_is_dropped
    result = validate("leads" => [ lead, lead("company" => "moltz construction") ])
    assert_equal 1, result.payload["leads"].size
    assert_match(/repeat/, result.dropped.first)
  end

  # ---- extraction

  def test_extract_prefers_the_file_then_fenced_then_bare
    assert_equal({ "leads" => [] }, LeadSweep::Payload.extract(file_text: '{"leads":[]}', result_text: "x"))
    fenced = "Done.\n```json\n{\"leads\": [1]}\n```\n"
    assert_equal({ "leads" => [ 1 ] }, LeadSweep::Payload.extract(file_text: nil, result_text: fenced))
    assert_equal({ "news" => [] }, LeadSweep::Payload.extract(file_text: "not json", result_text: '{"news":[]}'))
    assert_nil LeadSweep::Payload.extract(file_text: nil, result_text: "I wrote 3 leads.")
  end

  # ---- state file

  def test_state_window_defaults_then_follows_the_last_success
    Dir.mktmpdir do |dir|
      state = LeadSweep::State.new(File.join(dir, "state.json"))
      assert_equal TODAY - 10, state.since(today: TODAY)
      assert_equal Date.new(2026, 12, 1), state.since(today: TODAY, override: "2026-12-01")

      ran = Time.new(2026, 12, 6, 18, 30, 0)
      state.record_success!(ran_at: ran, batch_id: "lead-sweep-2026-12-06", since: Date.new(2026, 11, 26), run_dir: "/x")
      assert_equal ran.to_date, state.since(today: TODAY)
      data = state.read
      assert_equal "lead-sweep-2026-12-06", data["last_batch_id"]
      assert_equal "2026-11-26", data["last_since"]
      refute File.exist?("#{state.path}.tmp")
    end
  end

  def test_a_failure_is_recorded_without_moving_the_window
    Dir.mktmpdir do |dir|
      state = LeadSweep::State.new(File.join(dir, "state.json"))
      state.record_success!(ran_at: Time.new(2026, 12, 6, 18, 30, 0), batch_id: "b1", since: SINCE, run_dir: "/x")
      state.record_failure!(ran_at: Time.new(2026, 12, 13, 18, 2, 0), reason: "GET answered 401", run_dir: "/y")
      assert_equal Date.new(2026, 12, 6), state.since(today: TODAY)
      assert_equal "GET answered 401", state.read["last_failure"]
      assert_equal "b1", state.read["last_batch_id"]
    end
  end

  def test_a_corrupt_state_file_reads_as_empty
    Dir.mktmpdir do |dir|
      path = File.join(dir, "state.json")
      File.write(path, "{oops")
      assert_equal({}, LeadSweep::State.new(path).read)
      assert_equal TODAY - 10, LeadSweep::State.new(path).since(today: TODAY)
    end
  end

  # ---- claude

  def test_claude_argv_confines_the_file_tools_to_the_run_folder
    Dir.mktmpdir do |dir|
      root = File.realpath(dir)
      argv = LeadSweep::Researcher.argv("/opt/homebrew/bin/claude", dir)
      assert_equal "/opt/homebrew/bin/claude", argv.first
      assert_equal "WebSearch,WebFetch,Read,Write", argv[argv.index("--tools") + 1]
      allowed = argv[argv.index("--allowedTools") + 1].split(",")
      # A bare Read or Write allows every path (proved live on 2026-12-06: a Write
      # outside the folder went through), so they appear only scoped, as //abs/**.
      refute_includes allowed, "Read"
      refute_includes allowed, "Write"
      assert_includes allowed, "Read(/#{root}/**)"
      assert_includes allowed, "Edit(/#{root}/**)"
      assert_includes argv[argv.index("--disallowedTools") + 1].split(","), "Bash"
      assert_equal "dontAsk", argv[argv.index("--permission-mode") + 1]
      assert_equal "none", argv[argv.index("--permission-prompts") + 1]
      assert_includes argv, "--restricted", "ambient settings files must not widen the allow rules"
      refute_includes argv, "--model", "the model is the subscription's default"
      settings = JSON.parse(argv[argv.index("--settings") + 1])
      assert_equal allowed, settings.dig("permissions", "allow")
    end
  end

  def test_claude_env_is_an_allow_list
    env = LeadSweep::Researcher.env("/x/bin/claude", "HOME" => "/h", "ANTHROPIC_API_KEY" => "k",
                                                     "OP_SERVICE_ACCOUNT_TOKEN" => "t", "PATH" => "/evil")
    assert_equal "/h", env["HOME"]
    refute env.key?("ANTHROPIC_API_KEY")
    refute env.key?("OP_SERVICE_ACCOUNT_TOKEN")
    assert env["PATH"].start_with?("/x/bin:")
    assert_equal "en_US.UTF-8", env["LANG"]
  end

  def test_prompt_carries_the_sop_window_and_existing_leads
    text = LeadSweep.prompt(sop_text: "# SOP body", today: TODAY, since: SINCE,
                            existing: { "leads" => [ { "company" => "Garney Construction" } ] })
    assert text.start_with?("# SOP body")
    assert_includes text, "on or after 2026-12-06"
    assert_includes text, "Garney Construction"
    assert_includes text, "sweep.json"
  end

  def test_the_sop_is_registered_and_names_the_method
    path = LeadSweep.sop_path
    assert File.file?(path), path
    sop = File.read(path)
    assert_match(/<!-- registry: .+ -->/, sop)
    [ "200 WebSearch", "dated event", "(confirm)", "Reddit", "SAM.gov", "Denver Water" ].each do |needle|
      assert_includes sop, needle
    end
  end

  # ---- launchd

  class Status
    def initialize(ok) = @ok = ok
    def success? = @ok
  end

  def agent(home, launchctl: ->(*_) { [ "", Status.new(true) ] }, repo_root: "/p/.agents/tooling/abc", out: StringIO.new)
    LeadSweep::LaunchAgent.new(home: home, projects: File.join(home, "projects"), repo_root: repo_root,
                               uid: 501, launchctl: launchctl, out: out)
  end

  def test_plist_renders_a_sunday_18_00_job_on_the_fixed_path
    Dir.mktmpdir do |home|
      xml = agent(home).render
      refute_match(/\{\{/, xml)
      doc = REXML::Document.new(xml)
      dict = doc.root.elements["dict"]
      pairs = dict.elements.to_a.each_slice(2).to_h { |k, v| [ k.text, v ] }
      assert_equal "studio.mcritchie.lead-sweep", pairs["Label"].text
      args = pairs["ProgramArguments"].elements.to_a.map(&:text)
      assert_equal [ "/bin/zsh", "-lc", "exec #{home}/projects/.agents/bin/lead-sweep run" ], args
      cal = pairs["StartCalendarInterval"].elements.to_a.each_slice(2).to_h { |k, v| [ k.text, v.text.to_i ] }
      assert_equal({ "Weekday" => 0, "Hour" => 18, "Minute" => 0 }, cal)
      env = pairs["EnvironmentVariables"].elements.to_a.each_slice(2).to_h { |k, v| [ k.text, v.text ] }
      assert_equal "en_US.UTF-8", env["LANG"]
      assert_equal "en_US.UTF-8", env["LC_ALL"]
      assert_equal "false", pairs["RunAtLoad"].name
    end
  end

  def test_install_refuses_a_desk_and_a_missing_fixed_copy
    Dir.mktmpdir do |home|
      calls = []
      out = StringIO.new
      lc = ->(*args) { calls << args; [ "", Status.new(true) ] }
      assert_equal 2, agent(home, launchctl: lc, repo_root: "/p/mcritchie-studio/.worktrees/x", out: out).install
      assert_equal 1, agent(home, launchctl: lc, out: out).install
      assert_empty calls
      refute File.exist?(File.join(home, "Library/LaunchAgents/studio.mcritchie.lead-sweep.plist"))
    end
  end

  def test_install_writes_and_bootstraps_then_status_and_uninstall
    Dir.mktmpdir do |home|
      bin = File.join(home, "projects/.agents/bin")
      FileUtils.mkdir_p(bin)
      File.write(File.join(bin, "lead-sweep"), "#!/bin/sh\n")
      File.chmod(0o755, File.join(bin, "lead-sweep"))
      calls = []
      lc = ->(*args) { calls << args; [ args.first == "print" ? "runs = 2\nlast exit code = 0\n" : "", Status.new(true) ] }
      out = StringIO.new
      a = agent(home, launchctl: lc, out: out)
      assert_equal 0, a.install
      assert File.exist?(a.plist_path)
      assert_includes calls, [ "bootstrap", "gui/501", a.plist_path ]
      assert_equal 0, a.status_report
      assert_match(/loaded, Sundays 18:00 local; 2 run\(s\); last exit 0/, out.string)
      state = LeadSweep::State.new(File.join(home, "state.json"))
      state.record_failure!(ran_at: Time.now, reason: "claude exited 1", run_dir: "/y")
      a.status_report(state: state)
      assert_match(/LAST RUN FAILED .*claude exited 1/, out.string)
      assert_equal 0, a.uninstall
      refute File.exist?(a.plist_path)
      assert_equal 3, a.status_report
    end
  end
end
