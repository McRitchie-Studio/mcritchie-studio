# frozen_string_literal: true

# LeadJob: what the Commercial Welding lead jobs share. bin/lead-sweep (weekly
# warm leads), bin/research (new leads, odd days) and bin/validate (verdicts, even
# days and a website poll) each run a headless `claude -p` over data read from a
# CW endpoint and post its checked JSON back. This file holds the parts that do
# not know which job is running:
#
#   State        a job's state.json      Inbox        one CW endpoint under a session
#   Claude       the confined agent      Json         the agent's answer as a Hash
#   Lock         one run at a time       LaunchAgent  install, uninstall, status
#   Runner       the files, log and failure plumbing of a run
#   logger, keep_awake, notifier         what a script hands its runner
#
# The jobs: bin/lib/lead_sweep.rb, lead_research.rb, lead_validate.rb.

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

module LeadJob
  BASE_URL = "https://commercialwelding.llc"
  # The tooling session every lead job runs under (config/tools.yml): no static
  # token. The hub mints it with the soul's root key; CW checks it at the hub.
  SOUL = "hank"
  TOOL = "lead-validation-sweep"
  ROOT_KEY_SOP = "the tool-root-key SOP (`bin/sop tool-root-key`)"
  # A first run, or a lost state file, looks back this far.
  DEFAULT_LOOKBACK_DAYS = 10
  CLAUDE_TIMEOUT = 90 * 60
  KILL_GRACE = 10

  module_function

  def projects_dir(env = ENV)
    dir = env["CLAUDE_PROJECTS_DIR"].to_s.strip
    dir.empty? ? ProjectsRoot.default_projects_dir : dir
  end

  # Where a job's run folders and state live. The one seam: a sandboxed (test)
  # process that has not pinned the job's root variable or CLAUDE_PROJECTS_DIR
  # aborts rather than write the operator's real <projects>/.agents. store: the
  # name in TaskUsageSandbox::STORES, which is also the folder's name.
  def out_root(store:, root_env:, env: ENV)
    TaskUsageSandbox.enforce!(store_location(store, root_env, env), store: store, env: TaskUsageSandbox.guard_env(env))
  end

  def store_location(store, root_env, env)
    root = env[root_env].to_s.strip
    root.empty? ? File.join(projects_dir(env), ".agents/epics", store) : File.expand_path(root)
  end
  private_class_method :store_location

  # The SOP is the prompt. The installed tooling copy carries no SOP files, so
  # it reads the hub checkout's.
  def sop_path(rel, repo_root = ProjectsRoot::REPO_ROOT)
    own = File.join(repo_root, rel)
    File.file?(own) ? own : File.join(ProjectsRoot.hub_checkout(repo_root), rel)
  end

  # ------------------------------------------------------- what a script hands its runner
  # The log file always; the terminal too when a person runs it by hand.
  def logger(path)
    FileUtils.mkdir_p(File.dirname(path))
    file = File.open(path, "a")
    log = Object.new
    log.define_singleton_method(:puts) do |line|
      file.puts(line)
      file.flush
      $stdout.puts(line) if $stdout.tty?
    end
    log
  end

  # The shared keep-awake hold. The lease lasts 45 minutes and a run can take 90,
  # so a thread renews it. bin: the folder keep-awake is in.
  def keep_awake(bin:, by:, reason:, off: false)
    return ->(_action) { } if off

    command = File.join(bin, "keep-awake")
    quiet = { out: File::NULL, err: File::NULL }
    renewer = nil
    lambda do |action|
      if action == :start
        system(command, "start", "--by", by, "--reason", reason, "--for", "45m", **quiet)
        renewer = Thread.new do
          loop do
            sleep(20 * 60)
            system(command, "renew", "--by", by, "--for", "45m", **quiet)
          end
        end
      else
        system(command, "stop", "--by", by, **quiet)
        renewer&.kill
      end
    end
  end

  def notifier(title, off: false)
    return ->(_line) { } if off || !File.executable?("/usr/bin/osascript")

    # The line travels as an osascript ARGUMENT, never interpolated into the script.
    lambda do |line|
      system("/usr/bin/osascript", "-e", "on run argv",
             "-e", "display notification (item 2 of argv) with title (item 1 of argv)", "-e", "end run",
             title, line, out: File::NULL, err: File::NULL)
    end
  end

  # ---------------------------------------------------------------- state file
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

    def record_success!(ran_at:, batch_id:, run_dir:, since: nil)
      save(read.merge({ "last_success_at" => ran_at.iso8601, "last_batch_id" => batch_id,
                        "last_since" => since&.iso8601, "last_run_dir" => run_dir }.compact))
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

  # ---------------------------------------------------------------- one run at a time
  # An flock the kernel drops when the process ends, so a crash leaves no stale lock.
  module Lock
    module_function

    BUSY = :busy

    # Yields while holding the lock and returns the block's value, or BUSY when
    # another process still holds it after `wait` seconds.
    def hold(path, wait: 0, step: 15)
      FileUtils.mkdir_p(File.dirname(path))
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + wait
      File.open(path, File::RDWR | File::CREAT, 0o600) do |file|
        until file.flock(File::LOCK_EX | File::LOCK_NB)
          return BUSY if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

          sleep(step)
        end
        yield
      end
    end
  end

  # ---------------------------------------------------------------- the answer
  module Json
    module_function

    # Claude's output: the file when it wrote one, else the last JSON object in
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

    # The Hash in <dir>/<name>, else in the final text, else nil.
    def read(dir, name, result_text)
      file = File.join(dir, name)
      extract(file_text: File.file?(file) ? File.read(file, encoding: "UTF-8") : nil, result_text: result_text)
    end

    def http_url?(value)
      uri = URI.parse(value)
      %w[http https].include?(uri.scheme) && !uri.host.to_s.empty?
    rescue URI::InvalidURIError
      false
    end
  end

  # ---------------------------------------------------------------- the inbox
  class Inbox
    # code: CW's HTTP status as a String, or nil when no answer came.
    class Error < StandardError
      attr_reader :code

      def initialize(message, code: nil)
        super(message)
        @code = code
      end
    end

    HINTS = { "401" => "CW refused the tooling session" }.freeze

    # session: anything with ToolSession::Client#call. It hands each request a
    # live token, mints again and retries once when CW says the session ended,
    # and raises ToolSession::Refused with the fix on a refusal a retry cannot cure.
    # endpoint: the path; hints: { "404" => "what that answer means here" }.
    def initialize(base_url:, session:, endpoint:, hints: {}, open_timeout: 10, read_timeout: 60)
      @endpoint = endpoint
      @hints = HINTS.merge(hints)
      @uri = URI.join(base_url, endpoint)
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

      raise Error.new("#{request.method} #{@endpoint} answered #{response.code}#{reason(response.code, body)}",
                      code: response.code)
    rescue ToolSession::Refused => e
      raise Error, "#{request.method} #{@endpoint} has no tooling session (#{e.code}): #{refusal(e)}"
    rescue SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, SocketError => e
      raise Error, "#{request.method} #{@endpoint} failed: #{e.class}: #{e.message}"
    end

    # The helper's own message. A root key that could not be read also names the
    # SOP that files one, because that is the only fix.
    def refusal(error)
      return error.message unless error.code == "root_key_unreadable"

      "#{error.message.chomp('.')}. Fix: run #{ROOT_KEY_SOP}; `bin/tool-root-key check #{@session.soul}` shows what is filed."
    end

    def reason(code, body)
      detail = body.is_a?(Hash) ? [ body["error"], body["company"] ].compact.join(": ") : ""
      hint = @hints[code]
      [ hint, detail ].reject { |s| s.nil? || s.empty? }.then { |parts| parts.empty? ? "" : " (#{parts.join('; ')})" }
    end
  end

  # ---------------------------------------------------------------- claude
  # The agent: headless `claude -p` in the run folder. Tools are WebSearch,
  # WebFetch, Read and Write; Read and Write are allowed on the run folder only,
  # and --permission-prompts none denies anything that would ask. The child's
  # environment is an allow-list, so no API key or token reaches it: Claude bills
  # the claude.ai subscription the Mac is signed in to.
  module Claude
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

  # ---------------------------------------------------------------- the run
  # The base of each job's runner: its collaborators and the file, log and error
  # helpers. A job adds #name and #run.
  class Runner
    Outcome = Struct.new(:ok, :line, :run_dir, keyword_init: true)
    Failure = Class.new(StandardError)

    # session: the tooling session (ToolSession::Client, or anything with its
    # #call). keep_awake and notifier: lambdas the tests replace. clock: the run's Time.
    def initialize(session:, claude:, root:, sop_path:, base_url: BASE_URL, log: $stdout, keep_awake: ->(_action) { },
                   notifier: ->(_line) { }, clock: -> { Time.now }, claude_timeout: CLAUDE_TIMEOUT, source_env: ENV)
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

    private

    def preflight!
      raise Failure, "no claude on PATH" unless @claude
      raise Failure, "the SOP is missing at #{@sop_path}" unless File.file?(@sop_path)
    end

    def guarded
      yield
    rescue Inbox::Error => e
      raise Failure, e.message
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
  # StartCalendarInterval for a job that runs at one time on the given days of the month.
  def monthly_schedule(days, hour:, minute:)
    dicts = days.map do |day|
      "    <dict><key>Day</key><integer>#{day}</integer><key>Hour</key><integer>#{hour}</integer>" \
        "<key>Minute</key><integer>#{minute}</integer></dict>"
    end
    "<key>StartCalendarInterval</key>\n  <array>\n#{dicts.join("\n")}\n  </array>"
  end

  # The one template for the jobs whose schedule is rendered (research, validate).
  TEMPLATE = "studio.mcritchie.lead-job.plist"

  # `install|uninstall|status` for one launchd job. The plist in config/launchd is
  # a TEMPLATE; install fills it and bootstraps it. It runs the fixed-path tooling
  # copy (<projects>/.agents/bin/<script>) through a login zsh, as
  # agents-backup does, so ~/.zprofile supplies the agent vault's
  # OP_SERVICE_ACCOUNT_TOKEN and Homebrew's PATH (claude, op).
  class LaunchAgent
    # label: the launchd label. script: the bin/ command it runs. template: the
    # plist's file name in config/launchd. schedule: when it runs, in words.
    # run_log: the runner's own log. values: { "PLACEHOLDER" => text } for a
    # template that takes more; xml: the same for ready-made plist XML.
    def initialize(label:, script:, template:, schedule:, run_log:, values: {}, xml: {}, home: Dir.home,
                   projects: LeadJob.projects_dir, repo_root: ProjectsRoot::REPO_ROOT, uid: Process.uid,
                   launchctl: nil, out: $stdout)
      @label = label
      @script = script
      @schedule = schedule
      @run_log = run_log
      @values = values
      @xml = xml
      @home = home
      @projects = projects
      @repo_root = repo_root
      @uid = uid
      @launchctl = launchctl || ->(*args) { Open3.capture2e("launchctl", *args) }
      @out = out
      @template = File.join(ProjectsRoot::REPO_ROOT, "config/launchd", template)
    end

    def plist_path = File.join(@home, "Library/LaunchAgents/#{@label}.plist")
    def bin_dir = File.join(@projects, ".agents/bin")
    def log_path = File.join(@home, "Library/Logs/#{@label.delete_prefix('studio.mcritchie.')}.launchd.log")
    def target = "gui/#{@uid}/#{@label}"

    def render
      values = { "LABEL" => @label, "BIN" => bin_dir, "HOME" => @home, "PROJECTS" => @projects, "LOG" => log_path }.merge(@values)
      File.read(@template, encoding: "UTF-8").gsub(/\{\{([A-Z_]+)\}\}/) do
        key = Regexp.last_match(1)
        next @xml[key] if @xml.key?(key)
        raise ArgumentError, "template names unknown {{#{key}}}" unless values.key?(key)

        values[key].to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;")
      end
    end

    def install
      if @repo_root.include?("/.worktrees/")
        @out.puts "refused: #{@repo_root} is a task desk. Run #{bin_dir}/#{@script} install; nothing was installed."
        return 2
      end
      unless File.executable?(File.join(bin_dir, @script))
        @out.puts "refused: #{bin_dir}/#{@script} is not installed yet (the production ship installs it); " \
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
      @out.puts "installed #{plist_path}: #{@schedule}; run log #{@run_log}"
      0
    end

    def uninstall
      @launchctl.call("bootout", target)
      existed = File.exist?(plist_path)
      FileUtils.rm_f(plist_path)
      @out.puts existed ? "uninstalled #{@label}; removed #{plist_path}" : "#{@label} was not installed"
      0
    end

    # 0 loaded · 1 installed but not loaded · 3 not installed. A calendar job is
    # idle between runs, so "loaded" is the healthy state, not "running".
    def status_report(state: nil)
      unless File.exist?(plist_path)
        @out.puts "#{@label}: not installed (no #{plist_path})"
        return 3
      end
      output, status = @launchctl.call("print", target)
      unless status.success?
        @out.puts "#{@label}: installed but not loaded (launchctl print failed)"
        return 1
      end
      runs = output[/^\s*runs = (\d+)/, 1]
      last_exit = output[/last exit code = (.+)$/, 1]&.strip
      @out.puts "#{@label}: loaded, #{@schedule}#{runs ? "; #{runs} run(s)" : ''}" \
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
