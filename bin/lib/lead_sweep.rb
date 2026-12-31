# frozen_string_literal: true

# LeadSweep: the weekly Commercial Welding warm-lead sweep (bin/lead-sweep).
#
# One run:
#   1. GET  <base>/_studio/outreach_sweep under a tooling session: the leads CW
#      Outreach already holds and their recent headlines (skipped by --dry-run).
#   2. A headless `claude -p` on Alex McRitchie's claude.ai subscription, with
#      the SOP docs/agents/agents/alex/sops/lead-sweep.md as the method, writes
#      sweep.json in the run folder: new leads and news dated since the last
#      successful run.
#   3. Payload.validate checks that JSON. Any structural error fails the run, and
#      nothing is posted.
#   4. POST the payload (skipped by --dry-run), then write summary.md and
#      advance the state file.
#
# Everything a run produced stays in <projects>/.agents/epics/lead-sweeps/<date>/.
# Runbook: the SOP above, section "The weekly runner".

require "date"
require "fileutils"
require "json"
require "net/http"
require "open3"
require "openssl"
require "time"
require "uri"
require_relative "projects_root"
require_relative "http_retry"
require_relative "tool_session"
require_relative "../../lib/task_usage_sandbox"

module LeadSweep
  LABEL = "studio.mcritchie.lead-sweep"
  BASE_URL = "https://commercialwelding.llc"
  ENDPOINT = "/_studio/outreach_sweep"
  # The tooling session the sweep runs under (config/tools.yml): no static token.
  # The hub mints it with the soul's root key; CW checks it at the hub.
  SOUL = "hank"
  TOOL = "lead-validation-sweep"
  ROOT_KEY_SOP = "the tool-root-key SOP (`bin/sop tool-root-key`)"
  SOP_REL = "docs/agents/agents/alex/sops/lead-sweep.md"
  MAX_LEADS = 150
  MAX_NEWS = 300
  # A first run, or a lost state file, looks back this far.
  DEFAULT_LOOKBACK_DAYS = 10
  CLAUDE_TIMEOUT = 90 * 60
  KILL_GRACE = 10

  module_function

  def projects_dir(env = ENV)
    dir = env["CLAUDE_PROJECTS_DIR"].to_s.strip
    dir.empty? ? ProjectsRoot.default_projects_dir : dir
  end

  STORE = "lead-sweeps"

  # Where run folders and the state file live. The one seam: a sandboxed (test)
  # process that has not pinned LEAD_SWEEP_ROOT or CLAUDE_PROJECTS_DIR aborts
  # rather than write the operator's real <projects>/.agents.
  def out_root(env = ENV)
    TaskUsageSandbox.enforce!(store_location(env), store: STORE, env: TaskUsageSandbox.guard_env(env))
  end

  def store_location(env)
    root = env["LEAD_SWEEP_ROOT"].to_s.strip
    root.empty? ? File.join(projects_dir(env), ".agents/epics/lead-sweeps") : File.expand_path(root)
  end
  private_class_method :store_location

  def log_path(env = ENV, home: Dir.home)
    path = env["LEAD_SWEEP_LOG"].to_s.strip
    path.empty? ? File.join(home, "Library/Logs/lead-sweep.log") : path
  end

  # The SOP is the prompt. The installed tooling copy carries no SOP files, so
  # it reads the hub checkout's.
  def sop_path(repo_root = ProjectsRoot::REPO_ROOT)
    own = File.join(repo_root, SOP_REL)
    File.file?(own) ? own : File.join(ProjectsRoot.hub_checkout(repo_root), SOP_REL)
  end

  def batch_id(date) = "lead-sweep-#{date.iso8601}"

  # ---------------------------------------------------------------- state file
  # { "last_success_at", "last_batch_id", "last_since", "last_run_dir" }.
  # Written only after a POST the server accepted, so a failed run keeps the
  # window open for the next one.
  class State
    attr_reader :path

    def initialize(path)
      @path = path
    end

    def read
      return {} unless File.file?(@path)

      data = JSON.parse(File.read(@path, encoding: "UTF-8"))
      data.is_a?(Hash) ? data : {}
    rescue JSON::ParserError
      {}
    end

    # The first day a run covers: --since, else the day of the last success,
    # else DEFAULT_LOOKBACK_DAYS before today.
    def since(today:, override: nil)
      return Date.iso8601(override) if override

      last = read["last_success_at"]
      last ? Time.iso8601(last).getlocal.to_date : today - DEFAULT_LOOKBACK_DAYS
    rescue ArgumentError
      today - DEFAULT_LOOKBACK_DAYS
    end

    def record_success!(ran_at:, batch_id:, since:, run_dir:)
      save(read.merge("last_success_at" => ran_at.iso8601, "last_batch_id" => batch_id,
                      "last_since" => since.iso8601, "last_run_dir" => run_dir))
    end

    # The Mac has no error log a person reads, so `status` shows the last failure
    # beside the last success. It never moves the window.
    def record_failure!(ran_at:, reason:, run_dir:)
      save(read.merge("last_failure_at" => ran_at.iso8601, "last_failure" => reason, "last_failure_dir" => run_dir))
    end

    def save(data)
      FileUtils.mkdir_p(File.dirname(@path))
      tmp = "#{@path}.tmp"
      File.write(tmp, "#{JSON.pretty_generate(data)}\n")
      File.rename(tmp, @path)
      data
    end
  end

  # ---------------------------------------------------------------- validation
  # The CW inbox contract (commercial-welding, task outreach-sweep-inbox-endpoint).
  module Payload
    module_function

    LEAD_TEXT = %w[segment location phone hook angle opener].freeze
    # The CW models' limits (OutreachContact, OutreachNewsItem); the server answers
    # 422 past them and saves nothing, so the runner refuses first.
    CONTACT_FIELDS = { "name" => 120, "title" => 240, "phone" => 80, "email" => 200, "link" => 500, "note" => 240 }.freeze
    EMAIL = URI::MailTo::EMAIL_REGEXP
    NEWS_FIELDS = %w[published_on headline url source summary].freeze
    DATE = /\A\d{4}-\d{2}-\d{2}\z/.freeze

    Result = Struct.new(:payload, :errors, :dropped, keyword_init: true) do
      def ok? = errors.empty?
    end

    # raw: the Hash Claude wrote. Returns a Result whose payload is the POST body
    # (with batch_id and ran_at) when errors is empty. dropped lists items cut on
    # purpose (dated before `since`, or a repeat), each with its reason.
    #
    # existing: the companies CW Outreach already holds (the GET). A "new" lead
    # for one of them is not sent as a lead: its dated news goes in `news`.
    def validate(raw, batch_id:, ran_at:, today:, since:, existing: [])
      errors = []
      dropped = []
      unless raw.is_a?(Hash)
        return Result.new(payload: nil, errors: [ "the output is not a JSON object" ], dropped: [])
      end

      leads_in = raw.fetch("leads", [])
      news_in = raw.fetch("news", [])
      errors << "leads is not an array" unless leads_in.is_a?(Array)
      errors << "news is not an array" unless news_in.is_a?(Array)
      return Result.new(payload: nil, errors: errors, dropped: []) unless errors.empty?

      errors << "#{leads_in.size} leads is over the limit of #{MAX_LEADS}" if leads_in.size > MAX_LEADS
      errors << "#{news_in.size} news items is over the limit of #{MAX_NEWS}" if news_in.size > MAX_NEWS

      held = existing.to_h { |name| [ name.to_s.strip.downcase, name.to_s.strip ] }
      moved = []
      seen = {}
      leads = leads_in.each_with_index.filter_map do |row, i|
        lead = lead_row(row, "leads[#{i}]", errors, today)
        next unless lead

        key = lead["company"].downcase
        if held[key]
          moved << { "company" => held[key] }.merge(lead["news"])
          dropped << "#{lead['company']}: already in CW Outreach; its news is sent as news instead"
          next
        end
        if seen[key]
          dropped << "#{lead['company']}: a repeat of an earlier lead in this run"
          next
        end
        seen[key] = true
        lead
      end

      news = news_in.each_with_index.filter_map do |row, i|
        item = news_row(row, "news[#{i}]", errors, today)
        next unless item

        if Date.iso8601(item["published_on"]) < since
          dropped << "#{item['company']}: news dated #{item['published_on']}, before #{since.iso8601}"
          next
        end
        item
      end

      news += moved.reject { |m| Date.iso8601(m["published_on"]) < since }
      errors << "#{news.size} news items is over the limit of #{MAX_NEWS}" if news.size > MAX_NEWS && news_in.size <= MAX_NEWS
      payload = { "batch_id" => batch_id, "ran_at" => ran_at.iso8601, "leads" => leads, "news" => news }
      Result.new(payload: errors.empty? ? payload : nil, errors: errors, dropped: dropped)
    end

    def lead_row(row, at, errors, today)
      return add(errors, "#{at} is not an object") unless row.is_a?(Hash)

      company = text(row["company"])
      return add(errors, "#{at}.company is required") if company.nil?
      return add(errors, "#{at}.company is over 160 characters") if company.length > 160

      lead = { "company" => company }
      LEAD_TEXT.each do |field|
        value = row[field]
        next if value.nil?
        return add(errors, "#{at}.#{field} is not a string") unless value.is_a?(String)

        lead[field] = value.strip unless value.strip.empty?
      end
      sources = source_lines(row["sources"], "#{at}.sources", errors)
      lead["sources"] = sources if sources
      contacts = Array(row["contacts"]).each_with_index.filter_map { |c, j| contact(c, "#{at}.contacts[#{j}]", errors) }
      lead["contacts"] = contacts unless contacts.empty?
      # The dated-event rule: every new lead carries its dated news item.
      return add(errors, "#{at}.news is required (the dated event)") unless row["news"].is_a?(Hash)

      news = news_fields(row["news"], "#{at}.news", errors, today)
      return nil unless news

      lead["news"] = news
      lead
    end

    def news_row(row, at, errors, today)
      return add(errors, "#{at} is not an object") unless row.is_a?(Hash)

      company = text(row["company"])
      return add(errors, "#{at}.company is required") if company.nil?

      fields = news_fields(row, at, errors, today)
      fields && { "company" => company[0, 160] }.merge(fields)
    end

    def news_fields(row, at, errors, today)
      published = text(row["published_on"])
      return add(errors, "#{at}.published_on must be YYYY-MM-DD") unless published&.match?(DATE)

      date = begin
        Date.iso8601(published)
      rescue ArgumentError
        return add(errors, "#{at}.published_on #{published} is not a date")
      end
      return add(errors, "#{at}.published_on #{published} is in the future") if date > today

      headline = text(row["headline"])
      return add(errors, "#{at}.headline is required") if headline.nil?
      return add(errors, "#{at}.headline is over 300 characters") if headline.length > 300

      out = { "published_on" => published, "headline" => headline }
      url = text(row["url"])
      if url
        return add(errors, "#{at}.url is not an http(s) URL: #{url}") unless http_url?(url)

        out["url"] = url
      end
      source = text(row["source"])
      return add(errors, "#{at}.source is over 300 characters") if source && source.length > 300

      out["source"] = source if source
      summary = text(row["summary"])
      out["summary"] = summary if summary
      out
    end

    def contact(row, at, errors)
      return add(errors, "#{at} is not an object") unless row.is_a?(Hash)

      name = text(row["name"])
      return add(errors, "#{at}.name is required") if name.nil?

      out = {}
      CONTACT_FIELDS.each do |field, max|
        value = text(row[field])
        next if value.nil?
        return add(errors, "#{at}.#{field} is over #{max} characters") if value.length > max

        out[field] = value
      end
      return add(errors, "#{at}.link is not an http(s) URL") if out["link"] && !http_url?(out["link"])
      return add(errors, "#{at}.email is not an email address") if out["email"] && !out["email"].match?(EMAIL)

      out
    end

    # sources: one URL per line (a String) or an Array of URLs; the row format is
    # the String.
    def source_lines(value, at, errors)
      return nil if value.nil?

      lines = value.is_a?(Array) ? value.map(&:to_s) : value.to_s.split("\n")
      lines = lines.map(&:strip).reject(&:empty?).uniq
      bad = lines.reject { |l| http_url?(l) }
      return add(errors, "#{at} has a line that is not an http(s) URL: #{bad.first}") unless bad.empty?

      lines.empty? ? nil : lines.join("\n")
    end

    def http_url?(value)
      uri = URI.parse(value)
      %w[http https].include?(uri.scheme) && !uri.host.to_s.empty?
    rescue URI::InvalidURIError
      false
    end

    def text(value)
      return nil if value.nil?

      s = value.to_s.strip
      s.empty? ? nil : s
    end

    def add(errors, message)
      errors << message
      nil
    end

    # Claude's output: sweep.json when it wrote one, else the last JSON object in
    # its final text (fenced or bare).
    def extract(file_text: nil, result_text: nil)
      [ file_text, *fenced(result_text), result_text ].compact.each do |candidate|
        parsed = JSON.parse(candidate)
        return parsed if parsed.is_a?(Hash)
      rescue JSON::ParserError
        next
      end
      nil
    end

    def fenced(text)
      text.to_s.scan(/```(?:json)?\s*\n(.*?)```/m).flatten.reverse
    end
  end

  # ---------------------------------------------------------------- the inbox
  class Inbox
    Error = Class.new(StandardError)

    # session: anything with ToolSession::Client#call. It hands each request a
    # live token, mints again and retries once when CW says the session ended,
    # and raises ToolSession::Refused with the fix on a refusal a retry cannot cure.
    def initialize(base_url:, session:, open_timeout: 10, read_timeout: 60)
      @uri = URI.join(base_url, ENDPOINT)
      @session = session
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    def fetch
      call(Net::HTTP::Get.new(@uri))
    end

    def post(payload)
      request = Net::HTTP::Post.new(@uri)
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(payload)
      call(request)
    end

    private

    def call(request)
      request["Accept"] = "application/json"
      response = @session.call do |token|
        request["Authorization"] = "Bearer #{token}"
        Net::HTTP.start(@uri.host, @uri.port, use_ssl: @uri.scheme == "https",
                                              open_timeout: @open_timeout, read_timeout: @read_timeout) do |http|
          HttpRetry.call { http.request(request) }
        end
      end
      body = begin
        JSON.parse(response.body.to_s)
      rescue JSON::ParserError
        nil
      end
      return body if response.code == "200" && body.is_a?(Hash)

      raise Error, "#{request.method} #{ENDPOINT} answered #{response.code}#{reason(response.code, body)}"
    rescue ToolSession::Refused => e
      raise Error, "#{request.method} #{ENDPOINT} has no tooling session (#{e.code}): #{refusal(e)}"
    rescue SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, SocketError => e
      raise Error, "#{request.method} #{ENDPOINT} failed: #{e.class}: #{e.message}"
    end

    # The helper's own message. A root key that could not be read also names the
    # SOP that files one, because that is the only fix.
    def refusal(error)
      return error.message unless error.code == "root_key_unreadable"

      "#{error.message.chomp('.')}. Fix: run #{ROOT_KEY_SOP}; `bin/tool-root-key check #{SOUL}` shows what is filed."
    end

    def reason(code, body)
      detail = body.is_a?(Hash) ? [ body["error"], body["company"] ].compact.join(": ") : ""
      hint = { "401" => "CW refused the tooling session", "404" => "the CW app does not serve the sweep inbox",
               "413" => "the batch is too big", "422" => "a row was refused; nothing was saved" }[code]
      [ hint, detail ].reject { |s| s.nil? || s.empty? }.then { |parts| parts.empty? ? "" : " (#{parts.join('; ')})" }
    end
  end

  # ---------------------------------------------------------------- claude
  # The researcher: headless `claude -p` in the run folder. Tools are WebSearch,
  # WebFetch, Read and Write; Read and Write are allowed on the run folder only,
  # and --permission-prompts none denies anything that would ask. The child's
  # environment is an allow-list, so no API key or token reaches it: Claude bills
  # the claude.ai subscription the Mac is signed in to.
  module Researcher
    module_function

    TOOLS = %w[WebSearch WebFetch Read Write].freeze
    DENIED = %w[Bash Edit Glob Grep Task NotebookEdit].freeze
    ENV_ALLOW = %w[HOME USER LOGNAME SHELL TMPDIR TERM TZ __CF_USER_TEXT_ENCODING].freeze

    Result = Struct.new(:ok, :exit_status, :result_text, :reason, keyword_init: true)

    # The allow rules name the run folder by its absolute path. A rule's path with
    # ONE leading slash is relative to the settings root, so an absolute path takes
    # two (`//Users/...`). A bare `Read` or `Write` would allow every path, so the
    # file tools appear only in this scoped form; dontAsk denies whatever no rule
    # allows. --restricted ignores the user, project and local settings files, so
    # no ambient allow rule (e.g. a Read(//Users/...) in a settings.local.json)
    # can widen these.
    def allowed(dir)
      root = File.realpath(dir)
      [ "WebSearch", "WebFetch", "Read(/#{root}/**)", "Edit(/#{root}/**)", "Write(/#{root}/**)" ]
    end

    def settings(dir)
      { "permissions" => { "allow" => allowed(dir), "deny" => DENIED.dup, "defaultMode" => "dontAsk" },
        "enableAllProjectMcpServers" => false }
    end

    def argv(claude, dir)
      [ claude, "-p", "--safe-mode", "--restricted", "--strict-mcp-config", "--no-session-persistence",
        "--tools", TOOLS.join(","), "--allowedTools", allowed(dir).join(","), "--disallowedTools", DENIED.join(","),
        "--permission-mode", "dontAsk", "--permission-prompts", "none",
        "--settings", JSON.generate(settings(dir)), "--output-format", "stream-json", "--verbose" ]
    end

    # `claude` on the caller's PATH, as an absolute path, or nil.
    def which(name = "claude", path: ENV.fetch("PATH", ""))
      path.split(":").map { |dir| File.join(dir, name) }.find { |f| File.file?(f) && File.executable?(f) }
    end

    def env(claude, source = ENV)
      kept = ENV_ALLOW.each_with_object({}) { |name, out| out[name] = source[name] if source.key?(name) }
      kept["PATH"] = [ File.dirname(claude), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin" ].uniq.join(":")
      kept["LANG"] = "en_US.UTF-8"
      kept["LC_ALL"] = "en_US.UTF-8"
      kept
    end

    # Writes claude-stream.jsonl and claude-stderr.txt into dir. Never raises
    # for the child's own failure.
    def run(claude:, prompt:, dir:, timeout: CLAUDE_TIMEOUT, source_env: ENV)
      result_text = nil
      error = nil
      stream = File.open(File.join(dir, "claude-stream.jsonl"), "w")
      Open3.popen3(env(claude, source_env), *argv(claude, dir), chdir: dir, unsetenv_others: true,
                                                            pgroup: true) do |stdin, stdout, stderr, wait|
        begin
          stdin.write(prompt)
        rescue Errno::EPIPE
          nil
        end
        stdin.close
        err = Thread.new { stderr.read.to_s }
        reader = Thread.new do
          stdout.each_line do |line|
            stream.write(line)
            event = JSON.parse(line) rescue nil
            next unless event.is_a?(Hash) && event["type"] == "result"

            result_text = event["result"].to_s
            error = event["subtype"] if event["is_error"]
          end
        end
        timed_out = !wait.join(timeout)
        stop(wait.pid) if timed_out
        reader.join(5)
        File.write(File.join(dir, "claude-stderr.txt"), err.join(5)&.value.to_s)
        status = wait.value.exitstatus
        reason = if timed_out then "claude ran past #{timeout / 60} minutes and was stopped"
                 elsif status != 0 then "claude exited #{status}#{tail(File.read(File.join(dir, 'claude-stderr.txt')))}"
                 elsif error then "claude reported an error (#{error})"
                 end
        Result.new(ok: reason.nil?, exit_status: status, result_text: result_text, reason: reason)
      end
    rescue SystemCallError, IOError => e
      Result.new(ok: false, exit_status: 127, result_text: nil, reason: "could not run #{claude}: #{e.message}")
    ensure
      stream&.close
    end

    def stop(pid)
      Process.kill("TERM", -pid)
      sleep(KILL_GRACE)
      Process.kill("KILL", -pid)
    rescue Errno::ESRCH, Errno::EPERM
      nil
    end

    def tail(text)
      line = text.to_s.strip.lines.last.to_s.strip
      line.empty? ? "" : ": #{line[0, 200]}"
    end
  end

  # The prompt: the SOP, then this run's facts and the output contract.
  def prompt(sop_text:, today:, since:, existing:)
    <<~PROMPT
      #{sop_text.strip}

      ---

      # This run

      - Today: #{today.iso8601} (#{today.strftime('%A')}).
      - Report only events dated on or after #{since.iso8601}, or a deadline still to come.
      - Your working folder is the current directory. Write your answer there as `sweep.json`.
        Do not read or write anything outside it.
      - Limits: at most #{MAX_LEADS} leads and #{MAX_NEWS} news items. Fewer, verified leads beat many thin ones.

      ## Leads CW Outreach already holds

      Do not add these as new leads. News about one of them goes in `news`, with `company`
      spelled as below.

      ```json
      #{JSON.pretty_generate(existing)}
      ```

      ## The output: sweep.json

      ```json
      {
        "leads": [
          { "company": "≤160 chars, required", "segment": "Water / public works", "location": "City, CO",
            "phone": "303-555-0100 (main line; source page)",
            "hook": "The dated event in one or two sentences.\\nProject owner: X.",
            "angle": "Why CW fits, in one sentence.", "opener": "The quoted first line of the call.",
            "sources": "https://first-source\\nhttps://second-source",
            "contacts": [ { "name": "≤120, required", "title": "≤240", "phone": "", "email": "", "link": "https://", "note": "(confirm) when the page is older than 12 months" } ],
            "news": { "published_on": "YYYY-MM-DD, required, not in the future", "headline": "≤300, required",
                      "url": "https://", "source": "site.com", "summary": "What happened, from the page." } }
        ],
        "news": [
          { "company": "an existing lead, spelled as above", "published_on": "YYYY-MM-DD", "headline": "≤300",
            "url": "https://", "source": "site.com", "summary": "" }
        ]
      }
      ```

      Leave out a field you do not have; never invent one. When you have written sweep.json,
      answer with one line: the counts of leads and news you wrote.
    PROMPT
  end

  # ---------------------------------------------------------------- the run
  class Runner
    Outcome = Struct.new(:ok, :line, :run_dir, keyword_init: true)

    # session: the tooling session (ToolSession::Client, or anything with its
    # #call). keep_awake and notifier: lambdas the tests replace. clock: the run's Time.
    def initialize(session:, claude:, base_url: BASE_URL, root: LeadSweep.out_root, sop_path: LeadSweep.sop_path,
                   log: $stdout, keep_awake: ->(_action) { }, notifier: ->(_line) { }, clock: -> { Time.now },
                   claude_timeout: CLAUDE_TIMEOUT, source_env: ENV)
      @session = session
      @claude = claude
      @base_url = base_url
      @root = root
      @sop_path = sop_path
      @log = log
      @keep_awake = keep_awake
      @notifier = notifier
      @clock = clock
      @claude_timeout = claude_timeout
      @source_env = source_env
    end

    def state = State.new(File.join(@root, "state.json"))

    def run(dry_run: false, since: nil)
      ran_at = @clock.call
      today = ran_at.to_date
      run_dir = File.join(@root, today.iso8601)
      outcome = begin
        @keep_awake.call(:start)
        sweep(ran_at, today, run_dir, dry_run: dry_run, since_override: since)
      rescue Failure => e
        state.record_failure!(ran_at: ran_at, reason: e.message, run_dir: run_dir) unless dry_run
        Outcome.new(ok: false, line: "lead-sweep: FAILED #{today.iso8601}: #{e.message}", run_dir: run_dir)
      ensure
        @keep_awake.call(:stop)
      end
      log(outcome.line)
      @notifier.call(outcome.line)
      outcome
    end

    Failure = Class.new(StandardError)

    private

    def sweep(ran_at, today, run_dir, dry_run:, since_override:)
      since = state.since(today: today, override: since_override)
      batch = LeadSweep.batch_id(today)
      FileUtils.mkdir_p(run_dir)
      log("lead-sweep: #{batch}#{' (dry run)' if dry_run}; events since #{since.iso8601}; folder #{run_dir}")

      raise Failure, "no claude on PATH" unless @claude
      raise Failure, "the SOP is missing at #{@sop_path}" unless File.file?(@sop_path)

      existing = { "leads" => [] }
      inbox = nil
      unless dry_run
        inbox = Inbox.new(base_url: @base_url, session: @session)
        existing = guarded { inbox.fetch }
        log("lead-sweep: CW Outreach holds #{Array(existing['leads']).size} lead(s)")
      end
      write(run_dir, "existing-leads.json", JSON.pretty_generate(existing))

      text = LeadSweep.prompt(sop_text: File.read(@sop_path, encoding: "UTF-8"), today: today, since: since,
                              existing: existing)
      write(run_dir, "prompt.md", text)
      FileUtils.rm_f(File.join(run_dir, "sweep.json"))
      log("lead-sweep: claude is researching (up to #{@claude_timeout / 60} minutes)")
      result = Researcher.run(claude: @claude, prompt: text, dir: run_dir, timeout: @claude_timeout,
                              source_env: @source_env)
      raise Failure, result.reason unless result.ok

      sweep_file = File.join(run_dir, "sweep.json")
      raw = Payload.extract(file_text: File.file?(sweep_file) ? File.read(sweep_file, encoding: "UTF-8") : nil,
                            result_text: result.result_text)
      raise Failure, "claude wrote no JSON sweep (no sweep.json, no JSON in its answer)" if raw.nil?

      write(run_dir, "raw-output.json", JSON.pretty_generate(raw))
      held = Array(existing["leads"]).filter_map { |l| l["company"] if l.is_a?(Hash) }
      checked = Payload.validate(raw, batch_id: batch, ran_at: ran_at, today: today, since: since, existing: held)
      unless checked.ok?
        write(run_dir, "errors.txt", "#{checked.errors.join("\n")}\n")
        raise Failure, "the sweep JSON is invalid, nothing was posted (#{checked.errors.size} error(s), " \
                       "first: #{checked.errors.first}; all in errors.txt)"
      end
      payload = checked.payload
      write(run_dir, "payload.json", JSON.pretty_generate(payload))

      response = nil
      unless dry_run
        response = guarded { inbox.post(payload) }
        write(run_dir, "response.json", JSON.pretty_generate(response))
        state.record_success!(ran_at: ran_at, batch_id: batch, since: since, run_dir: run_dir)
      end
      write(run_dir, "summary.md", summary(batch, since, payload, checked.dropped, response, dry_run))
      Outcome.new(ok: true, line: line(batch, payload, response, dry_run), run_dir: run_dir)
    end

    def guarded
      yield
    rescue Inbox::Error => e
      raise Failure, e.message
    end

    def line(batch, payload, response, dry_run)
      found = "#{payload['leads'].size} lead(s), #{payload['news'].size} news"
      return "lead-sweep: ok #{batch} (dry run): #{found} validated, nothing posted" if dry_run

      dup = response["duplicate"] ? " (a repeat batch: nothing new saved)" : ""
      "lead-sweep: ok #{batch}: #{found} sent; #{response['leads_created'].to_i} new on the bench, " \
        "#{response['news_created'].to_i} news saved#{dup}"
    end

    def summary(batch, since, payload, dropped, response, dry_run)
      out = [ "# Lead sweep #{batch}", "",
              "- Events since: #{since.iso8601}",
              "- Leads found: #{payload['leads'].size}; news on existing leads: #{payload['news'].size}" ]
      if dry_run
        out << "- Dry run: nothing was read from or posted to CW Outreach."
      else
        out << "- CW Outreach: #{response['leads_created'].to_i} lead(s) created, " \
               "#{response['leads_existing'].to_i} already there, #{response['contacts_created'].to_i} contact(s), " \
               "#{response['news_created'].to_i} news created, #{response['news_existing'].to_i} news already there" \
               "#{response['duplicate'] ? ' (a repeat batch_id: nothing saved)' : ''}"
        unmatched = Array(response["news_unmatched"])
        out << "- News with no matching lead: #{unmatched.join('; ')}" unless unmatched.empty?
      end
      out += [ "", "## New leads", "" ]
      out += payload["leads"].map { |l| "- **#{l['company']}** (#{l.dig('news', 'published_on')}): #{l.dig('news', 'headline')}" }
      out += [ "", "## News on existing leads", "" ]
      out += payload["news"].map { |n| "- **#{n['company']}** (#{n['published_on']}): #{n['headline']}" }
      out += [ "", "## Dropped by the runner", "", *dropped.map { |d| "- #{d}" } ] unless dropped.empty?
      "#{out.join("\n")}\n"
    end

    def write(dir, name, content)
      File.write(File.join(dir, name), content.end_with?("\n") ? content : "#{content}\n")
    end

    def log(line)
      @log.puts("#{Time.now.utc.iso8601} #{line}")
      @log.flush if @log.respond_to?(:flush)
    end
  end

  # ---------------------------------------------------------------- launchd
  # `bin/lead-sweep install|uninstall|status`. The plist in config/launchd is a
  # TEMPLATE; install fills it and bootstraps it. It runs the fixed-path tooling
  # copy (<projects>/.agents/bin/lead-sweep) through a login zsh, as
  # agents-backup does, so ~/.zprofile supplies the agent vault's
  # OP_SERVICE_ACCOUNT_TOKEN and Homebrew's PATH (claude, op).
  class LaunchAgent
    TEMPLATE = File.join(ProjectsRoot::REPO_ROOT, "config/launchd/#{LABEL}.plist")

    def initialize(home: Dir.home, projects: LeadSweep.projects_dir, repo_root: ProjectsRoot::REPO_ROOT,
                   uid: Process.uid, launchctl: nil, out: $stdout, template: TEMPLATE)
      @home = home
      @projects = projects
      @repo_root = repo_root
      @uid = uid
      @launchctl = launchctl || ->(*args) { Open3.capture2e("launchctl", *args) }
      @out = out
      @template = template
    end

    def plist_path = File.join(@home, "Library/LaunchAgents/#{LABEL}.plist")
    def bin_dir = File.join(@projects, ".agents/bin")
    def log_path = File.join(@home, "Library/Logs/lead-sweep.launchd.log")
    def target = "gui/#{@uid}/#{LABEL}"

    def render
      values = { "LABEL" => LABEL, "BIN" => bin_dir, "HOME" => @home, "PROJECTS" => @projects, "LOG" => log_path }
      File.read(@template, encoding: "UTF-8").gsub(/\{\{([A-Z_]+)\}\}/) do
        key = Regexp.last_match(1)
        raise ArgumentError, "template names unknown {{#{key}}}" unless values.key?(key)

        values[key].to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;")
      end
    end

    def install
      if @repo_root.include?("/.worktrees/")
        @out.puts "refused: #{@repo_root} is a task desk. Run #{bin_dir}/lead-sweep install; nothing was installed."
        return 2
      end
      unless File.executable?(File.join(bin_dir, "lead-sweep"))
        @out.puts "refused: #{bin_dir}/lead-sweep is not installed yet (the production ship installs it); " \
                  "nothing was installed."
        return 1
      end

      FileUtils.mkdir_p(File.dirname(plist_path))
      FileUtils.mkdir_p(File.dirname(log_path))
      File.write(plist_path, render)
      @launchctl.call("bootout", target)
      output, status = @launchctl.call("bootstrap", "gui/#{@uid}", plist_path)
      unless status.success?
        @out.puts "launchctl bootstrap failed: #{output.to_s.strip}. The job is NOT loaded."
        return 1
      end
      @out.puts "installed #{plist_path}: Sundays 18:00 local; run log #{LeadSweep.log_path(ENV, home: @home)}"
      0
    end

    def uninstall
      @launchctl.call("bootout", target)
      existed = File.exist?(plist_path)
      FileUtils.rm_f(plist_path)
      @out.puts existed ? "uninstalled #{LABEL}; removed #{plist_path}" : "#{LABEL} was not installed"
      0
    end

    # 0 loaded · 1 installed but not loaded · 3 not installed. A calendar job is
    # idle between runs, so "loaded" is the healthy state, not "running".
    def status_report(state: nil)
      unless File.exist?(plist_path)
        @out.puts "#{LABEL}: not installed (no #{plist_path})"
        return 3
      end
      output, status = @launchctl.call("print", target)
      unless status.success?
        @out.puts "#{LABEL}: installed but not loaded (launchctl print failed)"
        return 1
      end
      runs = output[/^\s*runs = (\d+)/, 1]
      last_exit = output[/last exit code = (.+)$/, 1]&.strip
      @out.puts "#{LABEL}: loaded, Sundays 18:00 local#{runs ? "; #{runs} run(s)" : ''}" \
                "#{last_exit ? "; last exit #{last_exit}" : ''}"
      last = state&.read || {}
      @out.puts(last["last_success_at"] ? "last success #{last['last_success_at']} (#{last['last_batch_id']})" : "no successful run recorded yet")
      if last["last_failure_at"] && (last["last_success_at"].nil? ||
                                     Time.iso8601(last["last_failure_at"]) > Time.iso8601(last["last_success_at"]))
        @out.puts "LAST RUN FAILED #{last['last_failure_at']}: #{last['last_failure']}"
      end
      0
    end
  end
end
