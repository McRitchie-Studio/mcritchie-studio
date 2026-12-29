# frozen_string_literal: true

# [unit] bin/ecosystem-build's verdict, EXECUTED. Until 2026-12-28 a red line changed
# neither the closing banner nor the exit code: a build with failed phases printed
# "Ecosystem at steady state" and exited 0. The script is sourced (which runs nothing),
# its phases are replaced by stubs, and `main` is asked for its verdict in each world.
# Every red case has a green twin that differs by one thing.
# No real phase runs here: nothing is installed, cloned or restarted.
# History: task burn-down-says-go.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "yaml"
require_relative "../../lib/app_catalog"

class EcosystemBuildVerdictTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "bin/ecosystem-build")
  PHASES = %w[
    phase_preflight phase_system_tools phase_languages phase_shell_config phase_secrets phase_repos
    phase_agent_docs phase_bundles_dbs phase_nfl_data phase_nfl_headshots phase_anchor phase_servers
    phase_env_snapshot phase_services phase_doctor
  ].freeze
  # The phases `main` stops on when they return non-zero.
  STOPPING = %w[phase_preflight phase_system_tools phase_languages phase_secrets phase_repos phase_agent_docs].freeze

  def setup
    @tmp = File.realpath(Dir.mktmpdir("ecosystem-verdict"))
    @home = File.join(@tmp, "home")
    @projects = File.join(@tmp, "projects")
    FileUtils.mkdir_p([ @home, @projects ])
  end

  def teardown = FileUtils.remove_entry(@tmp)

  # Sources the script, runs `body`, and returns [combined output, exit status].
  def bash(body, env: {})
    script = <<~SH
      source "#{SCRIPT}"
      #{body}
    SH
    base = { "HOME" => @home, "PROJECTS_DIR" => @projects, "TMPDIR" => @tmp, "OP_SERVICE_ACCOUNT_TOKEN" => nil }
    out, status = Open3.capture2e(base.merge(env), "bash", "-c", script)
    [ out, status.exitstatus ]
  end

  # `main` with every phase a green stub, except what `overrides` redefines.
  def build(overrides = "")
    stubs = PHASES.map { |name| "#{name}() { log_ok #{name}; }" }.join("\n")
    bash("#{stubs}\n#{overrides}\nmain")
  end

  # --- the exit code ----------------------------------------------------------

  def test_a_build_with_no_red_line_exits_zero_on_the_healthy_banner
    out, status = build

    assert_equal 0, status, out
    assert_match(/Ecosystem at steady state/, out)
    refute_match(/FAILED/, out)
  end

  # The acceptance: ANY failed phase. Each phase in turn logs one red line and
  # returns 0, which is how most of them fail; the build must still exit 1.
  def test_a_red_line_in_any_phase_fails_the_build
    PHASES.each do |name|
      out, status = build(%(#{name}() { log_fail "#{name} broke"; }))

      assert_equal 1, status, "#{name} logged a red line and the build exited #{status}:\n#{out}"
      assert_match(/Ecosystem build FAILED \(\d\)/, out, name) # phase_secrets runs twice (4 and 5c)
      assert_match(/✗ Phase \S+: #{name} broke/, out, "the verdict names the red line and its phase (#{name})")
      refute_match(/steady state/, out, name)
    end
  end

  def test_a_phase_that_stops_the_build_exits_one
    STOPPING.each do |name|
      out, status = build(%(#{name}() { log_fail "#{name} broke"; return 1; }))

      assert_equal 1, status, name
      assert_match(/Stopped at/, out, name)
      assert_match(/#{name} broke/, out.split("Stopped at").last, "the stop names what failed (#{name})")
      refute_match(/steady state/, out, name)
    end
  end

  # A phase that returns non-zero and says nothing must not read green either.
  def test_a_phase_that_returns_non_zero_without_a_red_line_still_fails
    out, status = build("phase_shell_config() { return 3; }")

    assert_equal 1, status, out
    assert_match(/Ecosystem build FAILED \(1\)/, out)
    assert_match(/Phase 3: returned 3/, out)
  end

  # Half the real phases log from a subshell (the per-app loops). A counter in a
  # variable dies with the subshell; the ledger is a file for that reason.
  def test_a_red_line_logged_in_a_subshell_is_counted
    out, status = build(%[phase_anchor() { ( log_fail "anchor build did not produce the program" ); return 0; }])

    assert_equal 1, status, out
    assert_match(/FAILED \(1\)/, out)
  end

  def test_every_red_line_is_counted_and_listed
    out, status = build(<<~SH)
      phase_nfl_data() { log_fail "schedule seed failed"; log_fail "rosters snapshot failed"; }
      phase_servers() { log_fail "hub HTTP 500"; }
    SH

    assert_equal 1, status
    assert_match(/FAILED \(3\)/, out)
    verdict = out.split("FAILED (3)").last
    [ "Phase 6b: schedule seed failed", "Phase 6b: rosters snapshot failed", "Phase 8: hub HTTP 500" ].each do |line|
      assert_includes verdict, line
    end
  end

  # Degraded is yellow and exits 0 (a clean checkout has no PFF grades); red wins over it.
  def test_degraded_alone_exits_zero_and_red_beats_degraded
    out, status = build(%[phase_nfl_data() { BUILD_DEGRADED+=("no PFF grades"); }])
    assert_equal 0, status, out
    assert_match(/Ecosystem up, DEGRADED/, out)

    out, status = build(%[phase_nfl_data() { BUILD_DEGRADED+=("no PFF grades"); log_fail "rosters snapshot failed"; }])
    assert_equal 1, status, out
    assert_match(/Ecosystem build FAILED \(1\)/, out)
    assert_match(/! no PFF grades/, out)
  end

  def test_the_services_phase_alone_exits_one_on_a_red_line
    stub = ->(body) { bash(%(phase_services() { #{body}; }\nmain --phase services)) }

    out, status = stub.call('log_ok "services"')
    assert_equal 0, status, out

    out, status = stub.call('log_fail "services skipped"')
    assert_equal 1, status, out
  end

  # --- the phase log ----------------------------------------------------------

  def test_each_phase_writes_its_times_and_result_to_the_run_log
    log = File.join(@tmp, "run.log")
    out, _status = bash(<<~SH, env: { "BUILD_RUN_LOG" => log })
      #{PHASES.map { |name| "#{name}() { :; }" }.join("\n")}
      phase_anchor() { log_fail "no program"; }
      main
    SH

    rows = File.readlines(log, chomp: true).map { |line| line.split("\t") }
    assert_equal %w[phase start end seconds result], rows.first
    by_phase = rows.drop(1).to_h { |row| [ row[0], row ] }
    assert_equal %w[preflight 1 2 3 4 5 5b 5c 6 6b 6c 7 8 9 10 11], by_phase.keys
    assert_equal "ok", by_phase.fetch("6")[4]
    assert_equal "failed (1)", by_phase.fetch("7")[4]
    assert_match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d{4}\z/, by_phase.fetch("7")[1])
    assert_includes out, "Phase times: #{log}"
  end

  def test_sourcing_the_script_leaves_no_ledger_and_no_log
    out, status = bash('log_fail "a red line with no build running"; echo "count=$(build_failure_count)"')

    assert_equal 0, status
    assert_includes out, "count=0"
    assert_empty Dir.glob(File.join(@tmp, "ecosystem-build-failures.*"))
    refute File.exist?(File.join(@home, "Library/Logs"))
  end

  # --- the false greens the phases themselves printed --------------------------

  def test_a_tool_that_is_missing_or_silent_is_red_not_a_check_mark
    out, status = bash(<<~SH)
      ensure_failures_file
      log_tool "Anchor" "try: cargo install anchor-cli" no-such-tool-on-this-path --version
      silent() { :; }
      log_tool "Silent" "hint" silent --version
      answering() { echo "anchor-cli 0.32.1"; }
      log_tool "Answering" "hint" answering --version
      echo "count=$(build_failure_count)"
    SH

    assert_equal 0, status
    assert_match(/✗ Anchor is not installed\s+try: cargo install anchor-cli/, out)
    assert_match(/✗ Silent is not installed/, out)
    assert_match(/✓ Answering\s+anchor-cli 0\.32\.1/, out)
    assert_includes out, "count=2"
  end

  def test_a_failed_runtime_install_is_red
    runtime = File.join(@projects, "mcritchie-studio/bin/agent-runtime")
    FileUtils.mkdir_p(File.dirname(runtime))
    verdict = lambda do |exit_code|
      File.write(runtime, "#!/bin/bash\nexit #{exit_code}\n")
      File.chmod(0o755, runtime)
      bash('ensure_failures_file; phase_agent_docs; echo "count=$(build_failure_count)"').first
    end

    green = verdict.call(0)
    assert_includes green, "count=0"
    assert_match(/✓ agent skills/, green)

    red = verdict.call(1)
    assert_includes red, "count=1"
    assert_match(/✗ bin\/agent-runtime install failed/, red)
    refute_match(/✓ agent skills/, red, "the three check marks used to print whatever the installer returned")
  end

  # --- the Brewfile and the clones ---------------------------------------------

  def test_the_brewfile_names_the_toolchain_the_system_runs_on
    out, = bash(%(brewfile_packages "#{ROOT}/Brewfile"))
    packages = out.split("\n")

    %w[ruby@3.3 postgresql@14 redis jq gh heroku 1password-cli rclone awscli stripe direnv gitleaks poppler uv gcloud-cli].each do |pkg|
      assert_includes packages, pkg
    end
    assert_equal packages.uniq, packages
    refute_match(/HOMEBREW_PKGS/, File.read(SCRIPT), "the Brewfile is the one list")
  end

  # /Users/alex/projects/.agents/bin holds a copy of the script and no Brewfile.
  def test_the_fixed_path_copy_reads_the_hub_checkouts_brewfile
    FileUtils.mkdir_p([ File.join(@tmp, "tooling/bin"), File.join(@projects, "mcritchie-studio") ])
    FileUtils.cp(SCRIPT, File.join(@tmp, "tooling/bin/ecosystem-build"))
    FileUtils.cp(File.join(ROOT, "Brewfile"), File.join(@projects, "mcritchie-studio"))
    out, = Open3.capture2e({ "HOME" => @home, "PROJECTS_DIR" => @projects }, "bash", "-c",
                           %(source "#{@tmp}/tooling/bin/ecosystem-build"; brewfile_path))

    assert_equal File.join(@projects, "mcritchie-studio/Brewfile"), out.strip
  end

  def test_phase_one_installs_from_the_brewfile_and_never_upgrades
    out, = bash(<<~SH)
      xcode-select() { return 0; }
      brew() { echo "brew $*" >> "#{@tmp}/brew.log"; case "$1 $2" in "bundle check") return 1 ;; esac; return 0; }
      phase_system_tools
    SH
    calls = File.read(File.join(@tmp, "brew.log"))

    assert_includes calls, "brew bundle install --no-upgrade --file=#{ROOT}/Brewfile"
    refute_match(/^brew install /, calls.gsub("brew install --cask google-chrome", ""), out)
    assert_includes calls, "brew list rclone"
  end

  # Every repo the app catalog names is cloned: as a sibling the build also
  # bundles, or as a clone-only checkout.
  def test_every_repo_in_the_app_catalog_is_cloned
    FileUtils.mkdir_p(File.join(@projects, "mcritchie-studio"))
    FileUtils.cp_r(File.join(ROOT, "config"), File.join(@projects, "mcritchie-studio"))
    out, = bash(<<~'SH')
      reset_repo_lists; load_satellites; load_app_repos
      printf 'sibling %s\n' "${SIBLING_REPOS[@]}"
      for row in "${CLONE_ONLY_REPOS[@]}"; do printf 'clone %s %s\n' "${row%%$'\t'*}" "${row#*$'\t'}"; done
    SH
    cloned = out.scan(/^(?:sibling|clone) (\S+)/).flatten
    catalog = YAML.safe_load_file(AppCatalog::PATH)
    named = (catalog.fetch("apps") + catalog.fetch("libraries")).select { |row| row["repo"] }

    refute_empty named
    named.each do |row|
      next if row["slug"] == "mcritchie-studio" # the hub is the checkout the script runs from

      assert_includes cloned, row["slug"], "#{row['repo']} is in the app catalog and the build does not clone it"
    end
    assert_equal cloned.uniq, cloned, "no repo is cloned twice"
    assert_includes out, "clone commercial-welding McRitchie-Studio/commercial-welding"
  end

  def test_a_clone_only_repo_is_cloned_and_a_failed_clone_is_red_without_stopping
    out, status = bash(<<~SH)
      ensure_failures_file
      SIBLING_REPOS=(sib); mkdir -p "$PROJECTS_DIR/sib/.git"
      CLONE_ONLY_REPOS=("alpha"$'\\t'"Owner/alpha" "beta"$'\\t'"Owner/beta")
      gh() {
        echo "gh $*" >> "#{@tmp}/gh.log"
        [ "$1 $2" = "auth status" ] && return 0
        [ "$1 $2 ${3:-}" = "repo clone Owner/alpha" ] && mkdir -p "$4/.git" && return 0
        return 1
      }
      phase_repos; echo "status=$? count=$(build_failure_count)"
    SH

    assert_equal 0, status, out
    assert_includes out, "status=0 count=1"
    assert_match(/✓ alpha\s+cloned \(clone only/, out)
    assert_match(/✗ beta not cloned\s+try: gh repo clone Owner\/beta/, out)
    assert File.directory?(File.join(@projects, "alpha/.git"))
  end
end
