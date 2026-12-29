# frozen_string_literal: true

# [integration] `bin/ecosystem-build --preflight`, and the full build's stop on it, on a
# simulated Mac: a throwaway HOME and projects root, and the machine's tools (xcode-select,
# brew, curl, op, claude) replaced by stubs that log every call. The real script's real
# `main` runs.
#
# What it holds: the preflight INSTALLS NOTHING (no brew call but none at all), names what
# blocks the build before the first install, exits 1 when blocked and 0 when ready, and the
# full build stops on a blocked preflight before Phase 1.
# History: task burn-down-says-go.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"

class EcosystemBuildPreflightTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "bin/ecosystem-build")
  TOKEN = "ops_stand_in_not_a_token"

  def setup
    @tmp = File.realpath(Dir.mktmpdir("ecosystem-preflight"))
    @home = File.join(@tmp, "home")
    @projects = File.join(@tmp, "projects")
    @calls = File.join(@tmp, "calls.log")
    @stubs = File.join(@tmp, "stubs")
    FileUtils.mkdir_p([ @home, File.join(@projects, "mcritchie-studio") ])
    FileUtils.touch(@calls)
  end

  def teardown = FileUtils.remove_entry(@tmp)

  # The machine, as executables in one directory. `world` switches one fact at a time.
  def write_machine(world)
    stub = lambda do |name, body|
      path = File.join(@stubs, name)
      File.write(path, "#!/bin/bash\necho \"#{name} $*\" >> \"#{@calls}\"\n#{body}\n")
      File.chmod(0o755, path)
    end
    FileUtils.rm_rf(@stubs)
    FileUtils.mkdir_p(@stubs)
    stub.call("xcode-select", world.fetch(:xcode, true) ? "exit 0" : "exit 2")
    stub.call("brew", "exit 0") if world.fetch(:brew, true)
    stub.call("curl", world.fetch(:network, true) ? "exit 0" : "exit 6")
    stub.call("op", %(echo '#{world.fetch(:vaults, '[{"name":"studio-agents"}]')}'))
    stub.call("claude", %(echo '{"loggedIn": true, "authMethod": "#{world.fetch(:claude_auth, 'claude.ai')}"}'))
  end

  # PATH is REPLACED after the script loads (it exports one of its own, which would put the
  # machine's real brew and op first): the stubs, then the system directories for jq and
  # the coreutils. Neither system directory holds brew, op or claude.
  def run_main(args, world = {})
    write_machine(world)
    env = { "HOME" => @home, "PROJECTS_DIR" => @projects, "TMPDIR" => @tmp,
            "OP_SERVICE_ACCOUNT_TOKEN" => world.fetch(:token, TOKEN) }
    script = <<~SH
      source "#{SCRIPT}"
      PATH="#{@stubs}:/usr/bin:/bin"
      phase_system_tools() { echo "PHASE ONE RAN"; }
      main #{args}
    SH
    out, status = Open3.capture2e(env, "bash", "-c", script)
    [ out, status.exitstatus ]
  end

  def calls = File.readlines(@calls, chomp: true)

  def checklist(out) = out.split("What only you can do").last

  # --- ready ------------------------------------------------------------------

  def test_a_ready_machine_exits_zero_and_says_one_pass
    out, status = run_main("--preflight")

    assert_equal 0, status, out
    assert_match(/Preflight: ready\./, out)
    assert_match(/runs in one pass/, out)
    assert_match(/✓ 1Password agent token\s+set, agent vault 'studio-agents' visible/, out)
    refute_match(/BLOCKED/, out)
  end

  def test_the_preflight_installs_nothing
    run_main("--preflight")

    assert_empty calls.grep(/^brew /), "the preflight asked Homebrew for something"
    refute(calls.any? { |line| line =~ /install|bundle|clone/ }, calls.join("\n"))
    written = Dir.glob("**/*", File::FNM_DOTMATCH, base: @home).select { |rel| File.file?(File.join(@home, rel)) }
    # The one file is the 1Password read meter's own line for the vault check (bin/lib/op-meter.sh).
    assert_equal %w[projects/.agents/op-reads.log], written, "the preflight wrote into HOME"
    assert_equal %w[mcritchie-studio], Dir.children(@projects)
  end

  # What blocks nothing is still named, once, before the build: the operator used
  # to learn about the admin token and Chrome only when the second pass ended.
  def test_a_ready_machine_still_lists_what_only_the_operator_can_do
    out, = run_main("--preflight")
    list = checklist(out)

    assert_match(/AGENT_API_SECRET/, list)
    assert_match(/bin\/setup-1pass-token --admin/, list)
    assert_match(/bin\/chrome-profiles/, list)
    refute_match(/Install Claude Code/, list, "claude is installed and signed in here")
  end

  def test_a_signed_out_claude_is_owed_and_does_not_block
    out, status = run_main("--preflight", claude_auth: "none")

    assert_equal 0, status, out
    assert_match(/claude auth login/, checklist(out))
  end

  # --- blocked: each differs from the ready machine by one fact -----------------

  def test_no_token_blocks_and_the_checklist_names_the_one_command
    out, status = run_main("--preflight", token: nil)

    assert_equal 1, status, out
    assert_match(/✗ 1Password agent token not set/, out)
    assert_match(/Preflight: BLOCKED \(1\)\..*Nothing was installed/, out)
    assert_match(/bin\/setup-1pass-token && source ~\/\.zprofile && bin\/ecosystem-build/, checklist(out))
    assert_empty calls.grep(/^op /), "no token, so no 1Password call"
  end

  def test_a_token_that_cannot_see_the_agent_vault_blocks
    out, status = run_main("--preflight", vaults: '[{"name":"studio-agents-admin"}]')

    assert_equal 1, status, out
    assert_match(/✗ 1Password agent token cannot see the 'studio-agents' vault/, out)
  end

  def test_no_homebrew_blocks
    out, status = run_main("--preflight", brew: false)

    assert_equal 1, status, out
    assert_match(/✗ Homebrew not installed/, out)
    assert_match(/Homebrew\/install/, checklist(out))
  end

  def test_no_xcode_tools_blocks
    out, status = run_main("--preflight", xcode: false)

    assert_equal 1, status, out
    assert_match(/xcode-select --install/, checklist(out))
  end

  def test_no_network_blocks
    out, status = run_main("--preflight", network: false)

    assert_equal 1, status, out
    assert_match(/✗ no network/, out)
  end

  def test_every_blocker_is_counted_and_listed_in_the_order_to_do_them
    out, status = run_main("--preflight", token: nil, brew: false, xcode: false)

    assert_equal 1, status
    assert_match(/BLOCKED \(3\)/, out)
    list = checklist(out)
    assert_operator list.index("Xcode Command Line Tools"), :<, list.index("Install Homebrew")
    assert_operator list.index("Install Homebrew"), :<, list.index("AGENT service account token")
  end

  # --- the full build ---------------------------------------------------------

  def test_the_full_build_stops_on_a_blocked_preflight_before_phase_one
    out, status = run_main("", token: nil)

    assert_equal 1, status, out
    assert_match(/Stopped at the preflight\. Nothing was installed\./, out)
    refute_match(/PHASE ONE RAN/, out)
    assert_empty calls.grep(/^brew /)
    assert_match(/bin\/setup-1pass-token/, checklist(out), "a stopped build still ends on the checklist")
  end

  # The twin: the same build with the token goes on to Phase 1. (Phase 1 is a
  # stub that returns, and the test stops the build there by making Phase 2 fail.)
  def test_the_full_build_goes_past_a_ready_preflight
    out, status = run_main("")

    assert_match(/Preflight: ready\./, out)
    assert_match(/PHASE ONE RAN/, out)
    refute_equal 0, status, "the stubbed machine has no toolchain, so the build ends red"
  end

  def test_skip_preflight_runs_the_build_without_the_preflight
    out, = run_main("--skip-preflight", token: nil)

    refute_match(/Preflight/, out)
    assert_match(/PHASE ONE RAN/, out)
  end

  def test_help_names_the_preflight_and_the_exit_code
    out, status = Open3.capture2e({ "HOME" => @home }, "bash", SCRIPT, "--help")

    assert_equal 0, status.exitstatus
    assert_match(/--preflight\s+only the preflight and the checklist: INSTALLS NOTHING/, out)
    assert_match(/Exit code: 0 only when no phase logged a red line/, out)
  end
end
