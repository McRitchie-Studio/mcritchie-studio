# frozen_string_literal: true

# [unit] bin/release finalize's live-on-prod guard and the reads under it, with the board,
# Heroku, GitHub and production stubbed in the child. The guard must not demand the CURRENT
# Heroku release be the Deploy (turf's bin/deploy sets EXPECTED_IDL_HASH after its push),
# nor read an unreadable `gh run list` as "no successful run". It asks the same
# through-config question as `bin/release cycle`'s prod verify, reads live under --dry-run,
# and retries the run list once on a credential refusal.
# History: release rel-20261029-00560a.
require_relative "release_cli_harness"

class ReleaseCliFinalizeGuardTest < ReleaseCliHarness
  FROZEN = "0988886c1f2e3d4c5b6a798877665544332211aa"

  TURF = { "repo" => "turf-monster", "kind" => "app", "members" => [],
           "prod_deploy" => { "strategy" => "repo_script", "heroku_app" => "turf-monster-mainnet",
                              "smoke_url" => "https://turf.example" } }.freeze

  CONFIG_ON_TOP = [
    { "version" => 286, "description" => "Set EXPECTED_IDL_HASH config vars", "status" => "succeeded", "current" => true },
    { "version" => 285, "description" => "Deploy 0988886c", "status" => "succeeded", "current" => false }
  ].freeze

  OTHER_DEPLOY_LIVE = [
    { "version" => 287, "description" => "Deploy deadbeef", "status" => "succeeded", "current" => true },
    { "version" => 286, "description" => "Set EXPECTED_IDL_HASH config vars", "status" => "succeeded", "current" => false },
    { "version" => 285, "description" => "Deploy 0988886c", "status" => "succeeded", "current" => false }
  ].freeze

  # A dry finalize of one release whose only app is turf-monster at FROZEN, with
  # `releases` as its Heroku history. The claim and board reads are stubbed; the
  # guard's own deploy_live_verdict and heroku_releases run for real, over a stubbed
  # `heroku` subprocess.
  def finalize_with(releases)
    setup = <<~RUBY
      def conductor(ruby, read_only: false)
        return { "slug" => "rel-x" } if ruby.include?("puts({slug: r.slug}")
        { "slug" => "rel-x", "state" => "assembled", "sealed" => true, "notes_completed" => true,
          "members_all_shipped" => false, "repos" => [#{TURF.inspect}], "qa_shas" => { "turf-monster" => #{FROZEN.inspect} } }
      end
      def conductor_claim(*a) = ReleaseClaimCli::OK
      def bounded_capture3(*argv, **_opts)
        $stdout.puts("HEROKU " + argv.join(" ")) if argv.first == "heroku"
        [#{JSON.generate(releases).inspect}, "", Struct.new(:ok) { def success? = ok }.new(true)]
      end
      def prod_up_ok?(_url) = true
      def origin_main_sha(_repo) = #{FROZEN.inspect}
    RUBY
    run_cli(["--dry-run", "--yes"], setup: setup,
                                    call: "begin; finalize('rel-x'); rescue SystemExit => e; puts('ABORTED: ' + e.message); end")
  end

  def test_finalize_passes_its_guard_with_a_config_release_on_top_of_the_deploy
    out = finalize_with(CONFIG_ON_TOP)

    assert_includes out, "HEROKU heroku releases --app turf-monster-mainnet",
                    "a dry finalize reads Heroku live; a read mutates nothing"
    assert_includes out, "1 app(s) confirmed live on prod at the frozen SHA"
    refute_includes out, "would REFUSE"
  end

  def test_finalize_still_refuses_when_a_different_sha_is_deployed_on_top
    out = finalize_with(OTHER_DEPLOY_LIVE)

    assert_includes out, "would REFUSE: NOT confirmed live on prod: turf-monster @ 0988886"
    refute_includes out, "confirmed live on prod at the frozen SHA"
  end

  # Tripwire beside the behaviour above: the guard is the tolerant post-ship form,
  # and deploy_app's re-dispatch skip is the one caller left strict.
  def test_finalize_guard_is_the_post_ship_form_and_only_the_redispatch_skip_is_strict
    src = File.read(BIN)
    assert_includes src, 'deploy_live_verdict(g, ship_sha[g["repo"]], post_ship: true, allow_dark: true)'
    strict = src.scan(/^(?!def ).*deploy_live_verdict\((?:group|g), [^)]*\)/).reject { |c| c.include?("post_ship: true") }
    assert_equal ["  deploy_live_verdict(group, frozen, allow_dark: true)"], strict,
                 "only deploy_already_live? keeps the strict read"
  end

  # --- rel-20261222-4011e2: a main-only repo and a deployed-dark app ------------

  DADS = { "repo" => "dads-app", "kind" => "app", "members" => [],
           "prod_deploy" => { "strategy" => "git_push_heroku", "remote" => "https://git.heroku.com/dads-app.git",
                              "smoke_url" => "https://greigmcritchie.com" } }.freeze
  VAULT = { "repo" => "turf-vault", "kind" => "app", "members" => [] }.freeze
  DADS_RELEASES = [
    { "version" => 8, "description" => "Deploy 0988886c", "status" => "succeeded", "current" => true },
    { "version" => 7, "description" => "Deploy 6e825e0c", "status" => "succeeded", "current" => false }
  ].freeze
  H82_PAGE = "<html><head><title>Application&#39;s dyno hours exhausted Error</title></head></html>"

  # A dry finalize of dads-app (Heroku at FROZEN, /up not 200, the router page
  # `up_body` at `up_code`) and turf-vault (no prod_deploy, main carrying FROZEN or not).
  def finalize_dark(up_code:, up_body:, vault_main_carries: true)
    setup = <<~RUBY
      def conductor(ruby, read_only: false)
        return { "slug" => "rel-x" } if ruby.include?("puts({slug: r.slug}")
        { "slug" => "rel-x", "state" => "assembled", "sealed" => true, "notes_completed" => true,
          "members_all_shipped" => false, "repos" => [#{DADS.inspect}, #{VAULT.inspect}],
          "qa_shas" => { "dads-app" => #{FROZEN.inspect}, "turf-vault" => #{FROZEN.inspect} } }
      end
      def conductor_claim(*a) = ReleaseClaimCli::OK
      def bounded_capture3(*argv, **_opts)
        [#{JSON.generate(DADS_RELEASES).inspect}, "", Struct.new(:ok) { def success? = ok }.new(true)]
      end
      def prod_up_ok?(_url) = false
      def prod_up_response(_url) = [#{up_code.inspect}, #{up_body.inspect}]
      def origin_main_sha(_repo) = #{FROZEN.inspect}
      def main_carries?(repo, _sha) = #{vault_main_carries}
    RUBY
    run_cli(["--dry-run", "--yes"], setup: setup,
                                    call: "begin; finalize('rel-x'); rescue SystemExit => e; puts('ABORTED: ' + e.message); end; " \
                                          "puts('DARK ' + dark_apps.to_json)")
  end

  def test_finalize_confirms_a_dark_h82_app_and_a_main_only_repo
    out = finalize_dark(up_code: "503", up_body: H82_PAGE)

    assert_includes out, "2 app(s) confirmed live on prod at the frozen SHA"
    assert_includes out, "dads-app DEPLOYED DARK at 0988886"
    assert_includes out, "not as smoke-passed"
    assert_match(/DARK \{"dads-app":\{"sha":"#{FROZEN}","reason":"eco_quota_h82"/, out)
    refute_includes out, "would REFUSE"
  end

  def test_finalize_refuses_a_non_h82_503
    out = finalize_dark(up_code: "503", up_body: "<html><head><title>Application Error</title></head></html>")

    assert_includes out, "would REFUSE: NOT confirmed live on prod: dads-app @ 0988886"
    assert_includes out, "answered 503"
    assert_includes out, "DARK {}"
  end

  def test_finalize_refuses_a_500
    out = finalize_dark(up_code: "500", up_body: "boom")

    assert_includes out, "would REFUSE: NOT confirmed live on prod: dads-app @ 0988886"
    assert_includes out, "answered 500"
  end

  def test_finalize_refuses_a_main_only_repo_whose_main_lacks_the_sha
    out = finalize_dark(up_code: "503", up_body: H82_PAGE, vault_main_carries: false)

    assert_includes out, "turf-vault @ 0988886 — no prod_deploy declared"
    refute_includes out, "dads-app @ 0988886 —"
  end

  # --- the hub's run-list read ------------------------------------------------

  def runs_call(first_out:, first_ok:, mint:)
    setup = <<~RUBY
      CALLS = []
      def bounded_capture2e(*argv, env: nil, **_opts)
        CALLS << (env || {}).fetch("GH_TOKEN", "ambient")
        ok = CALLS.size == 1 ? #{first_ok} : true
        out = CALLS.size == 1 ? #{first_out.inspect} : #{JSON.generate([{ 'headSha' => FROZEN, 'status' => 'completed', 'conclusion' => 'success' }]).inspect}
        [out, Struct.new(:ok) { def success? = ok }.new(ok)]
      end
      module GhAuthRetry
        def self.mint(**) = #{mint.inspect}
      end
    RUBY
    run_cli([], setup: setup,
                call: 'r = deploy_workflow_runs("prod-deploy.yml", "/tmp"); puts("RUNS " + r.to_json); puts("CALLS " + CALLS.join(","))')
  end

  def test_a_credential_refusal_on_the_run_list_is_retried_with_a_minted_token
    out = runs_call(first_out: "GraphQL: Resource not accessible by integration", first_ok: false, mint: "fresh-lane")

    assert_includes out, "CALLS ambient,fresh-lane"
    assert_includes out, FROZEN, "the retried read returns the run at the frozen SHA"
  end

  def test_an_unreadable_run_list_is_nil_not_an_empty_list
    out = runs_call(first_out: "GraphQL: Resource not accessible by integration", first_ok: false, mint: nil)

    assert_includes out, "RUNS null", "unreadable is not 'read, and none'"
    assert_includes out, "CALLS ambient"
  end

  def test_the_hub_gap_names_an_unreadable_run_list
    setup = <<~RUBY
      def deploy_workflow_runs(_wf, _path) = nil
      def prod_up_ok?(_url) = true
      def origin_main_sha(_repo) = #{FROZEN.inspect}
    RUBY
    group = { "repo" => "mcritchie-studio", "kind" => "app",
              "prod_deploy" => { "strategy" => "github_actions", "workflow" => "prod-deploy.yml" } }
    out = run_cli([], setup: setup,
                      call: "puts('VERDICT ' + deploy_live_verdict(#{group.inspect}, #{FROZEN.inspect}, post_ship: true).inspect)")

    assert_match(/VERDICT \[false, .*gh run list` read itself failed/, out)
  end

  # --- finalize-dark-apps-prod-guard: production's hub may predate record_dark_apps ---
  # rel-20261222-4011e2's finalize ran this tooling against a production hub without
  # Release::Conductor.record_dark_apps, and the whole record op aborted. The op now
  # guards that one step, and adds nothing when no app is dark.
  def test_dark_apps_record_op_is_empty_without_dark_apps
    assert_equal "", eval_helper("dark_apps_record_op")
  end

  def test_dark_apps_record_op_guards_the_call_with_respond_to
    op = eval_helper(%((dark_apps["dads-app"] = { "sha" => "c2fc028", "reason" => "eco_quota_h82" }) && dark_apps_record_op))

    assert_includes op, 'Release::Conductor.record_dark_apps(release: r, dark: {"dads-app"'
    assert_includes op, "if Release::Conductor.respond_to?(:record_dark_apps); "
  end

  def test_both_record_ops_use_the_guarded_step_and_threads_get_the_memo_first
    src = File.read(BIN)

    assert_equal 2, src.scan("dark_apps_record_op +").size, "the ship record and the finalize record"
    refute_match(/"Release::Conductor\.record_dark_apps\(release: r, dark: #\{dark_apps\.inspect\}\); "/, src,
                 "no unguarded record_dark_apps call is left in a record op")
    assert_match(/  ci_green_shas\n  dark_apps\n  @ship_live \|\|= \[\]/, src,
                 "dark_apps is made before the satellite threads start, like ship_evidence")
  end

end
