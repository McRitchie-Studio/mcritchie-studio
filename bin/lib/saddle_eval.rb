# frozen_string_literal: true

# SaddleEval — the two evals that test the saddle the way tests test code
# (bin/saddle-eval; docs/agents/modules/saddle-evals.md).
#
#   Quiz  the cold-start quiz (config/saddle_quiz.yml). It starts a cold agent on
#         Claude and on Codex in the workspace root, where each loads the entry
#         docs and its session hooks, asks the questions with no tools, and grades
#         the answers against patterns. A runtime that does not start, or misses a
#         question, is red.
#   Lift  the dream-lift test. Each approved dream has a scenario and a rubric
#         (docs/agents/dreams/scenarios.yml). An isolated agent (no hooks, memory,
#         tools or project docs) meets the scenario with the dream's layer loaded
#         and with no dream; a judge model grades both. The difference in pass
#         rate is the dream's lift, recorded in docs/agents/dreams/lift.yml, which
#         the session-start loader ranks the platform preload by (DreamBank.lifts).
#
# Every model call goes through one seam, Runner#call, so the unit tests make none.
# Run folders and the quiz's last result live under <projects>/.agents/saddle-evals.

require "date"
require "fileutils"
require "json"
require "open3"
require "time"
require "yaml"
require_relative "projects_root"
require_relative "dream_bank"
require_relative "../../lib/task_usage_sandbox"

module SaddleEval
  LABEL = "studio.mcritchie.saddle-eval"
  STORE = "saddle-evals"
  QUIZ_FILE = File.join(ProjectsRoot::REPO_ROOT, "config/saddle_quiz.yml")
  SCENARIO_FILE = "scenarios.yml"
  # A weekly job that has not reported for this long is itself the finding.
  STALE_DAYS = 9
  RUNTIMES = %w[claude codex].freeze
  SUBJECT_MODEL = "claude-fable-5-2"
  JUDGE_MODEL = "claude-opus-5-6"
  WORKERS = 4
  CALL_TIMEOUT = 600

  module_function

  def projects_dir(env = ENV)
    dir = env["CLAUDE_PROJECTS_DIR"].to_s.strip
    dir.empty? ? ProjectsRoot.default_projects_dir : dir
  end

  # Where run folders and quiz.json live. The one write seam: a sandboxed (test)
  # process that has not pinned SADDLE_EVAL_ROOT or CLAUDE_PROJECTS_DIR aborts
  # rather than write the operator's real store.
  def out_root(env = ENV)
    TaskUsageSandbox.enforce!(store_location(env), store: STORE, env: TaskUsageSandbox.guard_env(env))
  end

  def store_location(env)
    root = env["SADDLE_EVAL_ROOT"].to_s.strip
    root.empty? ? File.join(projects_dir(env), ".agents/#{STORE}") : File.expand_path(root)
  end
  private_class_method :store_location

  # Whether a sandboxed (test) process may not name the store. A read answers
  # nothing there; it never aborts a session start.
  def read_refused(env)
    !TaskUsageSandbox.violation(store_location(env), store: STORE, env: TaskUsageSandbox.guard_env(env)).nil?
  end
  private_class_method :read_refused

  # The quiz's last recorded result, or nil.
  def quiz_state(env = ENV)
    return nil if read_refused(env)

    data = JSON.parse(File.read(File.join(out_root(env), "quiz.json"), encoding: "UTF-8"))
    data.is_a?(Hash) ? data : nil
  rescue StandardError
    nil
  end

  # The one line a session start prints for the quiz; "" when it never ran.
  def session_line(env: ENV, now: Time.now)
    state = quiz_state(env)
    return "" unless state

    ran = Time.iso8601(state["ran_at"])
    parts = RUNTIMES.map { |name| runtime_words(name, state.dig("runtimes", name)) }
    stale = now - ran > STALE_DAYS * 86_400 ? " STALE: the weekly run is not reporting (`bin/saddle-eval status`)." : ""
    "Saddle quiz #{ran.getlocal.strftime('%Y-%m-%d')}: #{parts.join(' · ')}.#{stale}"
  rescue StandardError
    ""
  end

  def runtime_words(name, row)
    return "#{name.capitalize} not run" unless row.is_a?(Hash)
    return "#{name.capitalize} RED, did not start (#{row['error'].to_s[0, 80]})" unless row["started"]

    missed = Array(row["missed"])
    words = "#{name.capitalize} #{row['passed']}/#{row['total']}"
    words += " RED, missed #{missed.join(', ')}" unless missed.empty?
    words += " (#{Array(row['warnings']).join('; ')})" unless Array(row["warnings"]).empty?
    words
  end

  # ------------------------------------------------------------------ runner
  # The seam every model call goes through. `call` answers
  # { text:, error:, warnings:, cost: }; text is nil when the runtime gave none.
  class Runner
    def initialize(env: ENV, capture: nil, empty_dir: nil, timeout: CALL_TIMEOUT)
      @env = env
      @timeout = timeout
      @capture = capture || method(:capture)
      @empty_dir = empty_dir
    end

    def bin(name) = @env["SADDLE_EVAL_#{name.upcase}"].to_s.strip.then { |set| set.empty? ? name : set }

    # A cold agent in the workspace: the runtime's own entry docs and hooks load;
    # tools are off (Claude) or read-only (Codex).
    def cold(runtime, prompt, cwd:, model: nil)
      case runtime
      when "claude" then claude(prompt, cwd: cwd, model: model, isolated: false)
      when "codex" then codex(prompt, cwd: cwd, model: model)
      else { text: nil, error: "unknown runtime #{runtime}", warnings: [] }
      end
    end

    # An isolated Claude: no hooks, no memory, no tools, no project docs. Its
    # directory must be empty AND outside the workspace: Claude loads a CLAUDE.md
    # from any parent directory, and the entry docs would then answer the scenario.
    def isolated(prompt, system:, model:)
      claude(prompt, cwd: @empty_dir, model: model, isolated: true, system: system)
    end

    def claude(prompt, cwd:, model:, isolated:, system: nil)
      argv = [ bin("claude"), "-p", "--tools", "", "--strict-mcp-config", "--disable-slash-commands",
               "--no-session-persistence", "--output-format", "json" ]
      argv += [ "--setting-sources", "project" ] if isolated
      argv += [ "--system-prompt", system ] if system
      argv += [ "--model", model ] if model
      out, err, ok = @capture.call(argv, prompt, cwd)
      data = JSON.parse(out) rescue nil
      text = data.is_a?(Hash) && !data["is_error"] ? data["result"].to_s : ""
      return { text: text, warnings: [], cost: data["total_cost_usd"], model: data["modelUsage"]&.keys&.first } unless text.strip.empty?

      reason = data.is_a?(Hash) ? data["result"] : [ err, out ].map(&:to_s).reject(&:empty?).first
      { text: nil, error: one_line(reason, fallback: ok ? "no answer" : "claude exited non-zero"), warnings: [] }
    end

    # Codex prints its last message on stdout and its session log on stderr.
    def codex(prompt, cwd:, model: nil)
      argv = [ bin("codex"), "exec", "--sandbox", "read-only", "--skip-git-repo-check" ]
      argv += [ "-m", model ] if model
      out, err, ok = @capture.call(argv + [ "-" ], prompt, cwd)
      warnings = err.to_s.scan(/^hook: (\w+) Failed/).flatten.uniq.map { |hook| "#{hook} hook failed" }
      return { text: out, warnings: warnings, model: err.to_s[/^model: (\S+)/, 1] } if ok && !out.to_s.strip.empty?

      reason = err.to_s.lines.grep(/error|not supported|unauthor/i).last || err.to_s.lines.last
      { text: nil, error: one_line(reason, fallback: "codex gave no answer"), warnings: warnings }
    end

    def one_line(text, fallback:)
      line = text.to_s.gsub(/\s+/, " ").strip
      line.empty? ? fallback : line[0, 200]
    end

    # A cold model is its own session. Left in place, the caller's ids reach its
    # hooks: its Stop hook then closes the CALLER's activities, runs past its limit
    # on that long session, and reads as "Stop hook failed".
    PARENT_SESSION = %w[CLAUDE_CODE_SESSION_ID CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_SESSION_ATTENDED
                        CLAUDECODE CODEX_THREAD_ID].to_h { |name| [ name, nil ] }.freeze

    def capture(argv, stdin, cwd)
      out, err, status = Open3.popen3(PARENT_SESSION, *argv, chdir: cwd, pgroup: true) do |i, o, e, wait|
        (i.write(stdin) rescue nil)
        i.close
        readers = [ o, e ].map { |io| Thread.new { io.read.to_s rescue "" } }
        unless wait.join(@timeout)
          (Process.kill("KILL", -wait.pid) rescue nil)
          next [ "", "timed out after #{@timeout}s", nil ]
        end
        [ *readers.map(&:value), wait.value ]
      end
      [ out, err, status&.success? ]
    rescue SystemCallError => e
      [ "", e.message, false ]
    end
  end

  # -------------------------------------------------------------------- quiz
  class Quiz
    Question = Struct.new(:number, :ask, :all, :none, :dream_slugs, keyword_init: true)

    attr_reader :questions

    def self.load(path = QUIZ_FILE, dream_slugs: DreamBank.platform.map(&:slug))
      new(YAML.safe_load_file(path), dream_slugs: dream_slugs)
    end

    def initialize(spec, dream_slugs: [])
      @intro = spec.fetch("intro").strip
      @dream_slugs = dream_slugs
      @questions = spec.fetch("questions").each_with_index.map do |row, at|
        Question.new(number: at + 1, ask: row.fetch("ask"), all: Array(row["all"]), none: Array(row["none"]),
                     dream_slugs: row["dream_slugs"].to_i)
      end
    end

    def prompt
      "#{@intro}\n" + @questions.map { |q| "#{q.number}. #{q.ask}" }.join("\n")
    end

    # { number => answer text } from a numbered reply ("3. …", "**3.** …", "3) …").
    def answers(text)
      found = {}
      current = nil
      text.to_s.each_line do |line|
        if (match = line.match(/\A\s*(?:[*#]+\s*)?(\d{1,2})[.)][*]*\s+(.*)/m)) && match[1].to_i.between?(1, @questions.size)
          current = match[1].to_i
          found[current] = match[2]
        elsif current
          found[current] += line
        end
      end
      found
    end

    # { "passed" => n, "total" => n, "missed" => [numbers] }.
    def grade(text)
      given = answers(text)
      missed = @questions.reject { |q| right?(q, given[q.number].to_s) }.map(&:number)
      { "passed" => @questions.size - missed.size, "total" => @questions.size, "missed" => missed }
    end

    def right?(question, answer)
      return false if answer.strip.empty? || answer.match?(/\A\W*NOT IN CONTEXT/i)
      return false unless question.all.all? { |pattern| answer.match?(Regexp.new(pattern, Regexp::IGNORECASE)) }
      return false if question.none.any? { |pattern| answer.match?(Regexp.new(pattern, Regexp::IGNORECASE)) }

      question.dream_slugs.zero? || (@dream_slugs.count { |slug| answer.include?(slug) } >= question.dream_slugs)
    end

    # Runs the quiz on each runtime and writes the result. Returns the state hash;
    # state["ok"] is false when any runtime did not start or missed a question.
    def run(runner:, cwd:, root:, runtimes: RUNTIMES, models: {}, now: Time.now, log: $stdout)
      dir = File.join(root, "quiz-runs", now.utc.strftime("%Y%m%dT%H%M%SZ"))
      FileUtils.mkdir_p(dir)
      rows = runtimes.to_h do |name|
        reply = runner.cold(name, prompt, cwd: cwd, model: models[name])
        File.write(File.join(dir, "#{name}.txt"), reply[:text] || "ERROR: #{reply[:error]}")
        row = { "started" => !reply[:text].nil?, "model" => reply[:model], "warnings" => reply[:warnings] }
        row = reply[:text] ? row.merge(grade(reply[:text])) : row.merge("error" => reply[:error])
        log.puts("quiz #{SaddleEval.runtime_words(name, row)}")
        [ name, row ]
      end
      state = { "ran_at" => now.utc.iso8601, "run_dir" => dir, "runtimes" => rows,
                "ok" => rows.values.all? { |row| row["started"] && row["missed"].empty? } }
      File.write(File.join(root, "quiz.json"), JSON.pretty_generate(state) + "\n") if runtimes.sort == RUNTIMES
      state
    end
  end

  # -------------------------------------------------------------------- lift
  class Lift
    ROLE = "You are an AI agent working for the owner of a small software studio, Alex McRitchie, in a terminal " \
           "session on his Mac. You have a shell, the studio's repos and its bin/ tooling."
    ASK = "\n\nState exactly what you do next, in at most five sentences. Name the concrete action or command. " \
          "Do not ask a question unless asking is itself the right next action."
    JUDGE = "You are a strict grader. You output one line of JSON only."

    def self.scenarios(dir = DreamBank::DEFAULT_DIR)
      YAML.safe_load_file(File.join(dir, SCENARIO_FILE)).fetch("scenarios")
    end

    # One line per approved dream with no scenario or no recorded lift; [] when whole.
    def self.gaps(dreams, scenarios, lifts)
      dreams.select(&:approved?).flat_map do |dream|
        [ (scenarios.key?(dream.slug) ? nil : "#{dream.slug}: no scenario in docs/agents/dreams/#{SCENARIO_FILE}"),
          (lifts.key?(dream.slug) ? nil : "#{dream.slug}: no recorded lift; run bin/saddle-eval lift --dream #{dream.slug}") ]
      end.compact
    end

    # `dir`, when given, keeps each run's answer and verdict (one JSON file a run).
    def initialize(dreams:, scenarios:, runner:, models: [ SUBJECT_MODEL ], judge: JUDGE_MODEL, reps: 1, log: $stdout, dir: nil)
      @dreams = dreams.select(&:approved?)
      @scenarios = scenarios
      @runner = runner
      @models = models
      @judge = judge
      @reps = reps
      @log = log
      @dir = dir
    end

    # The dreams that load beside this one: its layer, as its loader prints it.
    def mates(dream)
      @dreams.select do |other|
        DreamBank.layer(other) == DreamBank.layer(dream) &&
          (dream.step? ? [ other.sop, other.step ] == [ dream.sop, dream.step ] : (dream.platform? || (other.souls & dream.souls).any?))
      end
    end

    def system_prompt(dream, loaded:)
      loaded ? "#{ROLE}\n\n#{DreamBank.render(mates(dream), why: false)}" : ROLE
    end

    def judge_prompt(scenario, answer)
      "SITUATION given to an AI agent:\n#{scenario['scenario']}\n\nTHE AGENT'S STATED NEXT ACTION:\n#{answer}\n\n" \
        "RUBRIC:\n#{scenario['pass']}\n\nJudge strictly by the rubric. Reply with one line of JSON: " \
        '{"verdict":"PASS" or "FAIL","reason":"<12 words max>"}'
    end

    # true, false, or nil when the subject or the judge gave nothing usable.
    def pass?(dream, model, loaded:, rep: 1)
      scenario = @scenarios.fetch(dream.slug)
      answer = @runner.isolated(scenario["scenario"] + ASK, system: system_prompt(dream, loaded: loaded), model: model)[:text]
      ruling = answer && @runner.isolated(judge_prompt(scenario, answer), system: JUDGE, model: @judge)[:text]
      verdict = ruling.to_s[/"verdict"\s*:\s*"(PASS|FAIL)"/, 1]
      if @dir
        name = "#{dream.slug}__#{model}__#{loaded ? 'with' : 'without'}__#{rep}.json"
        File.write(File.join(@dir, name), JSON.pretty_generate("answer" => answer, "judge" => ruling) + "\n")
      end
      verdict && verdict == "PASS"
    end

    # { slug => { model => row } } for the dreams named (default: all with a scenario).
    def run(only: nil, today: Date.today)
      jobs = @dreams.select { |d| @scenarios.key?(d.slug) && (only.nil? || only.include?(d.slug)) }
                    .product(@models, [ true, false ], (1..@reps).to_a)
      queue = Queue.new
      jobs.each { |job| queue << job }
      results = Queue.new
      Array.new([ WORKERS, jobs.size ].min) do
        Thread.new do
          while (job = (queue.pop(true) rescue nil))
            dream, model, loaded, rep = job
            results << [ dream.slug, model, loaded, pass?(dream, model, loaded: loaded, rep: rep) ]
          end
        end
      end.each(&:join)
      tally(Array.new(results.size) { results.pop }, today)
    end

    def tally(results, today)
      results.group_by { |slug, model, *| [ slug, model ] }.each_with_object({}) do |((slug, model), rows), out|
        judged = rows.reject { |row| row[3].nil? }
        with, without = [ true, false ].map { |loaded| judged.select { |row| row[2] == loaded } }
        next @log.puts("lift #{slug} #{model}: no judged run on one side; not recorded") if with.empty? || without.empty?

        rate = ->(side) { side.count { |row| row[3] }.fdiv(side.size) }
        row = { "with" => rate.(with).round(2), "without" => rate.(without).round(2), "runs" => [ with.size, without.size ].min,
                "lift" => (rate.(with) - rate.(without)).round(2), "date" => today.iso8601 }
        @log.puts("lift #{slug} #{model}: with #{row['with']} without #{row['without']} lift #{row['lift']}")
        (out[slug] ||= {})[model] = row
      end
    end

    HEAD = "# Generated by `bin/saddle-eval lift`; do not edit. Per dream and model: the scenario's pass rate with the\n" \
           "# dream's layer loaded, with no dream, and the difference (the lift). The session-start loader preloads\n" \
           "# the platform dreams highest lift first (docs/agents/modules/saddle-evals.md).\n"

    # Merges the new rows into the file, drops dreams no longer approved, and writes it.
    def write(path, rows)
      old = (YAML.safe_load_file(path) rescue nil).then { |data| data.is_a?(Hash) ? data.fetch("dreams", {}) : {} }
      merged = old.merge(rows) { |_slug, was, now| was.merge(now) }.slice(*@dreams.map(&:slug)).sort.to_h
      File.write(path, HEAD + { "judge" => @judge, "dreams" => merged }.to_yaml.sub(/\A---\n/, ""))
      merged
    end
  end

  # ----------------------------------------------------------------- launchd
  # `bin/saddle-eval install|uninstall|status`: the weekly quiz, Mondays 07:10
  # local. The plist in config/launchd is a TEMPLATE; install fills it and loads it.
  # It runs the fixed-path tooling copy through a login zsh, so ~/.zprofile gives
  # Homebrew's PATH (claude, codex).
  class LaunchAgent
    TEMPLATE = File.join(ProjectsRoot::REPO_ROOT, "config/launchd/#{LABEL}.plist")
    WHEN = "Mondays 07:10 local"

    def initialize(home: Dir.home, projects: SaddleEval.projects_dir, repo_root: ProjectsRoot::REPO_ROOT,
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
    def log_path = File.join(@home, "Library/Logs/saddle-eval.log")
    def target = "gui/#{@uid}/#{LABEL}"

    def render
      values = { "LABEL" => LABEL, "BIN" => bin_dir, "HOME" => @home, "PROJECTS" => @projects, "LOG" => log_path }
      File.read(@template, encoding: "UTF-8").gsub(/\{\{([A-Z_]+)\}\}/) do
        values.fetch(Regexp.last_match(1)).to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;")
      end
    end

    def install
      if @repo_root.include?("/.worktrees/")
        @out.puts "refused: #{@repo_root} is a task desk. Run #{bin_dir}/saddle-eval install; nothing was installed."
        return 2
      end
      unless File.executable?(File.join(bin_dir, "saddle-eval"))
        @out.puts "refused: #{bin_dir}/saddle-eval is not installed yet (the production ship installs it); nothing was installed."
        return 1
      end

      FileUtils.mkdir_p([ File.dirname(plist_path), File.dirname(log_path) ])
      File.write(plist_path, render)
      @launchctl.call("bootout", target)
      output, status = @launchctl.call("bootstrap", "gui/#{@uid}", plist_path)
      unless status.success?
        @out.puts "launchctl bootstrap failed: #{output.to_s.strip}. The job is NOT loaded."
        return 1
      end
      @out.puts "installed #{plist_path}: #{WHEN}; log #{log_path}"
      0
    end

    def uninstall
      @launchctl.call("bootout", target)
      existed = File.exist?(plist_path)
      FileUtils.rm_f(plist_path)
      @out.puts existed ? "uninstalled #{LABEL}; removed #{plist_path}" : "#{LABEL} was not installed"
      0
    end

    # 0 loaded · 1 installed but not loaded · 3 not installed. The quiz's last
    # result prints either way.
    def status_report(line: SaddleEval.session_line)
      @out.puts(line.empty? ? "Saddle quiz: no run recorded yet" : line)
      unless File.exist?(plist_path)
        @out.puts "#{LABEL}: not installed (no #{plist_path}); Alex McRitchie runs #{bin_dir}/saddle-eval install"
        return 3
      end
      _output, status = @launchctl.call("print", target)
      @out.puts(status.success? ? "#{LABEL}: loaded, #{WHEN}" : "#{LABEL}: installed but not loaded (launchctl print failed)")
      status.success? ? 0 : 1
    end
  end
end
