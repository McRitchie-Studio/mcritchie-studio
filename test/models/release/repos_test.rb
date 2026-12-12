require "test_helper"
require Rails.root.join("bin/lib/app_profile").to_s
require Rails.root.join("bin/lib/ci_suite_workflow").to_s
require "shellwords"
require "open3"

class Release::ReposTest < ActiveSupport::TestCase
  test "classifies registered gems as :gem" do
    assert_equal :gem, Release::Repos.kind("studio-engine")
    assert_equal :gem, Release::Repos.kind("solana-studio")
    assert Release::Repos.gem?("studio-engine")
    assert Release::Repos.gem?("solana-studio")
  end

  test "classifies registered apps as :app" do
    assert_equal :app, Release::Repos.kind("mcritchie-studio")
    assert_equal :app, Release::Repos.kind("turf-monster")
    assert_equal :app, Release::Repos.kind("rolio")
    assert Release::Repos.app?("turf-monster")
    assert Release::Repos.app?("rolio")
    assert_not Release::Repos.gem?("turf-monster")
  end

  test "classifies anything outside the registry as :unknown" do
    assert_equal :unknown, Release::Repos.kind("not-a-real-repo")
    assert_equal :unknown, Release::Repos.kind(nil)
    assert_equal :unknown, Release::Repos.kind("")
    assert_not Release::Repos.gem?("not-a-real-repo")
    assert_not Release::Repos.app?("not-a-real-repo")
  end

  test "gem_repos and app_repos read the registry" do
    assert_includes Release::Repos.gem_repos, "studio-engine"
    assert_includes Release::Repos.gem_repos, "solana-studio"
    assert_includes Release::Repos.app_repos, "mcritchie-studio"
    assert_not_includes Release::Repos.gem_repos, "mcritchie-studio"
  end

  test "gem_meta returns the gem's publish metadata" do
    meta = Release::Repos.gem_meta("studio-engine")
    assert_equal "lib/studio/version.rb", meta["version_file"]
    assert_equal "studio-engine.gemspec", meta["gemspec"]
    assert_equal "bin/release-check", meta["release_check"]
  end

  test "gem_meta is nil for a non-gem" do
    assert_nil Release::Repos.gem_meta("turf-monster")
    assert_nil Release::Repos.gem_meta("nope")
  end

  test "self_gated_gem? is true only for a gem carrying a non-empty release_check" do
    # Both registered gems declare release_check: bin/release-check → self-gated.
    # solana-studio joined on 2026-08-20, when it grew a suite runner alongside
    # its Rails engine; it was the standing "not self-gated" example before that.
    assert Release::Repos.self_gated_gem?("studio-engine")
    assert Release::Repos.self_gated_gem?("solana-studio")
    # apps and unknowns are never self-gated gems.
    assert_not Release::Repos.self_gated_gem?("mcritchie-studio")
    assert_not Release::Repos.self_gated_gem?("turf-monster")
    assert_not Release::Repos.self_gated_gem?("not-a-real-repo")
    assert_not Release::Repos.self_gated_gem?(nil)
    assert_not Release::Repos.self_gated_gem?("")
  end

  # The gem-without-a-release_check branch, which no registered gem exercises
  # any more. STUBBED rather than pointed at a live repo: the branch still runs
  # for the next gem onboarded without a runner, and a test that could only work
  # while some real gem happened to lack one was testing the registry, not the
  # rule. Covers blank and whitespace-only alongside absent — `.strip.present?`
  # is what makes an empty declaration read as "no gate" rather than as one.
  test "self_gated_gem? is false for a gem whose release_check is absent or blank" do
    [nil, "", "   "].each do |declared|
      meta = { "ladder" => "three-rung", "gemspec" => "x.gemspec" }
      meta["release_check"] = declared unless declared.nil?

      Release::Repos.stub(:gem_meta, ->(_repo) { meta }) do
        assert_not Release::Repos.self_gated_gem?("some-gem"),
                   "release_check #{declared.inspect} must not count as a gate"
      end
    end
  end

  test "extract_version parses a VERSION constant assignment" do
    assert_equal "0.7.0", Release::Repos.extract_version(%(module Studio\n  VERSION = "0.7.0"\nend\n))
  end

  test "extract_version parses a gemspec version assignment" do
    assert_equal "0.4.7", Release::Repos.extract_version(%(  spec.version = "0.4.7"\n))
  end

  test "extract_version returns nil when no version is present" do
    assert_nil Release::Repos.extract_version("no version here")
    assert_nil Release::Repos.extract_version(nil)
  end

  test "gem_version is nil for a non-gem repo" do
    assert_nil Release::Repos.gem_version("turf-monster")
  end

  # --- apps as a hash: app_meta / prod_deploy / qa_app ---

  # The BESPOKE apps are pinned by name, so one arriving unreviewed fails here.
  # Apps on a deploy profile are derived instead: bin/register-app adds them,
  # and the profile guards below hold each one to its profile, so a registration
  # needs no edit to this file (app-deploy-standard).
  test "app_repos lists the registry's app hash keys" do
    assert_equal (%w[mcritchie-studio turf-monster turf-vault mcritchie-industries rolio
                     tax-studio commercial-welding alex-build colorado-commercial-cooling] + profile_repos).sort,
                 Release::Repos.app_repos.sort
  end

  # chain-ops left the app catalog on 2026-11-01 and kept a bare `ladder: blocked` row
  # only to park chain-ops-mail-from-team, a card reviewed on a live desk. That card is
  # archived, so the row went too (task ci-runs-reactive-and-once). A card naming the
  # repo now reads as unknown and the sweep refuses it, which is right for a retired repo.
  test "the retired chain-ops repo has no registry row" do
    assert_not Release::Repos.app?("chain-ops")
    assert_not_includes Release::Repos.config.fetch("apps").keys, "chain-ops"
  end

  test "app? matches the app hash keys" do
    assert Release::Repos.app?("mcritchie-studio")
    assert Release::Repos.app?("rolio")
    assert Release::Repos.app?("tax-studio")
    assert_not Release::Repos.app?("studio-engine") # a gem
    assert_not Release::Repos.app?("not-a-real-repo")
  end

  # cyvasse (epic cyvasse-revival) was registered before its Heroku app existed;
  # wire-cyvasse-production-deploy gave it the Heroku app `cyvasse` as its target.
  # git_push_heroku has no test step, so it gates like mcritchie-industries: CI's
  # full suite, verbatim, as test_cmd. It has NO QA copy (Alex McRitchie, on cost), so no
  # qa_test_cmd and a DECLARED QA exemption.
  test "[unit] cyvasse deploys to the Heroku app cyvasse by git_push_heroku" do
    assert_equal Release::Ladder::THREE_RUNG, Release::Repos.ladder("cyvasse")
    assert_includes Release::Ladder.sweepable(Release::Repos.config), "cyvasse"

    adapter = Release::Repos.prod_deploy("cyvasse")
    assert_equal "git_push_heroku", adapter["strategy"]
    assert_equal "https://git.heroku.com/cyvasse.git", adapter["remote"]
    assert_equal "main", adapter["branch"]
    # The herokuapp host until the cyvasse.mcritchie.studio CNAME resolves; the
    # ship smokes `<smoke_url>/up` AFTER the push, so a dead host aborts a live deploy.
    assert_equal "https://cyvasse-614ed5f7e99d.herokuapp.com", adapter["smoke_url"]
    assert_equal "cyvasse", Release::ShipSequence.heroku_app_for(adapter)
  end

  test "[unit] cyvasse registers CI's full suite as test_cmd and no QA gate" do
    assert_equal "bin/rails db:test:prepare test test:system", Release::Repos.test_cmd("cyvasse"),
                 "git_push_heroku runs no tests — test_cmd is the last gate and must be CI's full suite"
    assert_nil Release::Repos.qa_test_cmd("cyvasse"),
               "cyvasse has no QA app; a qa_test_cmd would make its QA exemption stale"
    assert Release::Repos.qa_evidence_exempt?("cyvasse"),
           "no cyvasse-qa by Alex McRitchie's decision (2026-09-25), so a sweep must not hold cyvasse at the QA stamp"
  end

  # dads-app (epic dads-app) is a release-managed STANDALONE: no studio-engine and
  # no database. It gates like cyvasse (git_push_heroku has no test step, so
  # test_cmd is CI's full suite, verbatim) and, like cyvasse, has no QA copy by
  # Alex McRitchie's cost decision, so no qa_test_cmd and a DECLARED QA exemption.
  test "[unit] dads-app deploys to the Heroku app dads-app by git_push_heroku" do
    assert_equal Release::Ladder::THREE_RUNG, Release::Repos.ladder("dads-app")
    assert_includes Release::Ladder.sweepable(Release::Repos.config), "dads-app"
    assert_equal :app, Release::Repos.kind("dads-app")

    adapter = Release::Repos.prod_deploy("dads-app")
    assert_equal "git_push_heroku", adapter["strategy"]
    assert_equal "https://git.heroku.com/dads-app.git", adapter["remote"]
    assert_equal "main", adapter["branch"]
    # The custom host, live over HTTPS since 2026-09-26. The ship smokes
    # `<smoke_url>/up` AFTER the push, so the value is the bare host: a trailing
    # /up would probe /up/up and abort a live deploy.
    assert_equal "https://greigmcritchie.com", adapter["smoke_url"]
    assert_equal "dads-app", Release::ShipSequence.heroku_app_for(adapter)
  end

  test "[unit] dads-app registers CI's full suite as test_cmd and no QA gate" do
    assert_equal "bin/rails test", Release::Repos.test_cmd("dads-app"),
                 "test_cmd is dads-app's CI `test` job verbatim; its system tier runs in the `system-test` job"
    assert_nil Release::Repos.qa_test_cmd("dads-app"),
               "dads-app has no QA app; a qa_test_cmd would make its QA exemption stale"
    assert Release::Repos.qa_evidence_exempt?("dads-app"),
           "no QA copy by Alex McRitchie's Eco-dyno decision (2026-09-26), so a sweep must not hold dads-app at the QA stamp"
  end

  # No ActiveRecord, so no `db:test:prepare` task: a gate string carrying it would
  # fail in dads-app's own CI before a single test ran. And NOT a joined
  # `bin/rails test test:system`: without a leading rake task, Rails 8.1's
  # TestCommand loads `test:system` as a file path and raises LoadError.
  test "[unit] dads-app's gate has no database step and no task-as-path argument" do
    argv = Shellwords.split(Release::Repos.test_cmd("dads-app"))

    assert_empty argv.grep(/\Adb:/), "dads-app has no database, so its gate must not prepare one"
    assert_empty argv.drop(2).grep(/\Atest:/),
                 "a bare `bin/rails test <task>` treats the task as a path and raises LoadError"
  end

  # The four showcase apps (task register-showcase-apps, 2026-09-26) are
  # release-managed STANDALONES registered exactly like dads-app: no studio-engine,
  # no database, git_push_heroku to a `mcr-<repo>` Heroku app, CI's `test` job as
  # test_cmd, and no QA copy by Alex McRitchie's decision. One loop, each assertion naming
  # its repo, so a failure says which app drifted.
  #
  # 10and5 and search-position (task register-two-more-showcase-apps, 2026-09-26)
  # are registered the same way. Their smoke host is still the herokuapp host:
  # their <repo>.mcritchie.studio CNAMEs and ACM certificates have not landed,
  # and swapping in a host that does not resolve would abort a live ship.
  SHOWCASE_APPS = {
    "prisoners-dilemma" => "https://prisoners-dilemma.mcritchie.studio",
    "weekly-lock" => "https://weekly-lock.mcritchie.studio",
    "rantly" => "https://rantly.mcritchie.studio",
    "portfolio" => "https://portfolio.mcritchie.studio",
    "10and5" => "https://mcr-10and5-eb8feab2def8.herokuapp.com",
    "search-position" => "https://mcr-search-position-3c91e0b95f46.herokuapp.com"
  }.freeze

  # The showcase apps already served from Cloudflare (static_cloudflare). An app
  # joins this list in the follow-up PR that flips its registry entry, which runs
  # only after `bin/static-downgrade <repo> --execute` (the runbook's cutover
  # procedure). None has yet: flipped before the bucket exists, a ship would push
  # main and then abort.
  STATIC_SHOWCASE_APPS = %w[].freeze

  test "[unit] each showcase app deploys to its mcr- Heroku app by git_push_heroku" do
    SHOWCASE_APPS.except(*STATIC_SHOWCASE_APPS).each do |repo, smoke_host|
      assert_equal Release::Ladder::THREE_RUNG, Release::Repos.ladder(repo), "#{repo} is three-rung from birth"
      assert_includes Release::Ladder.sweepable(Release::Repos.config), repo
      assert_equal :app, Release::Repos.kind(repo), "#{repo} is an app, not a gem"

      adapter = Release::Repos.prod_deploy(repo)
      assert_equal "git_push_heroku", adapter["strategy"], "#{repo} deploys by git_push_heroku"
      assert_equal "https://git.heroku.com/mcr-#{repo}.git", adapter["remote"], "#{repo}'s Heroku remote"
      assert_equal "main", adapter["branch"], "#{repo} pushes the frozen SHA onto Heroku main"
      # The custom domain once DNS points at Heroku's herokudns target and ACM has
      # issued its certificate; the herokuapp host until then. The ship smokes
      # `<smoke_url>/up` AFTER the push, so the value is the bare host: a dead host
      # or a trailing /up aborts a live deploy.
      assert_equal smoke_host, adapter["smoke_url"], "#{repo}'s smoke host is the pinned bare host, no /up"
      assert_equal "mcr-#{repo}", Release::ShipSequence.heroku_app_for(adapter), "#{repo}'s Heroku app name"
    end
  end

  test "[unit] a showcase app moved to Cloudflare serves from its own R2 bucket, its Heroku app parked" do
    on_static = SHOWCASE_APPS.keys.select { |repo| Release::Repos.prod_deploy(repo)["strategy"] == "static_cloudflare" }
    assert_equal STATIC_SHOWCASE_APPS.sort, on_static.sort,
                 "a showcase app flips to static_cloudflare only with its row here, after its downgrade has run"
    STATIC_SHOWCASE_APPS.each do |repo|
      assert_equal Release::Ladder::THREE_RUNG, Release::Repos.ladder(repo), "#{repo} keeps the three-rung ladder"
      adapter = Release::Repos.prod_deploy(repo)
      assert_equal "static_cloudflare", adapter["strategy"]
      assert_equal "mcr-#{repo}-static", adapter["bucket"], "#{repo}'s bucket"
      assert_equal "mcr-#{repo}", adapter["heroku_app"], "#{repo}'s Heroku app is named: 0 dynos for 30 days after the cutover, then deleted"
      assert_equal SHOWCASE_APPS.fetch(repo), adapter["smoke_url"], "#{repo} keeps its host"
      assert_nil adapter["remote"], "no git remote: a ship must never push a dyno nobody serves"
      assert_equal "standalone-static", Release::Repos.config.dig("apps", repo, "profile")
    end
  end

  test "[unit] each showcase app registers CI's test job as test_cmd and no QA gate" do
    SHOWCASE_APPS.each_key do |repo|
      assert_equal "bin/rails test", Release::Repos.test_cmd(repo),
                   "test_cmd is #{repo}'s CI `test` job verbatim; its system tier runs in the `system-test` job"
      assert_nil Release::Repos.qa_test_cmd(repo),
                 "#{repo} has no QA app; a qa_test_cmd would make its QA exemption stale"
      assert Release::Repos.qa_evidence_exempt?(repo),
             "no QA copy by Alex McRitchie's 2026-09-26 selection, so a sweep must not hold #{repo} at the QA stamp"
    end
  end

  test "[unit] each showcase app's gate has no database step and no task-as-path argument" do
    SHOWCASE_APPS.each_key do |repo|
      argv = Shellwords.split(Release::Repos.test_cmd(repo))

      assert_empty argv.grep(/\Adb:/), "#{repo} has no database, so its gate must not prepare one"
      assert_empty argv.drop(2).grep(/\Atest:/),
                   "#{repo}: a bare `bin/rails test <task>` treats the task as a path and raises LoadError"
    end
  end

  test "app_meta returns the app's registry metadata" do
    meta = Release::Repos.app_meta("turf-monster")
    assert_kind_of Hash, meta
    assert meta.key?("prod_deploy")
  end

  test "app_meta is nil for a non-app" do
    assert_nil Release::Repos.app_meta("studio-engine") # a gem
    assert_nil Release::Repos.app_meta("nope")
  end

  test "prod_deploy returns the github_actions adapter for mcritchie-studio" do
    # DevOps v2 Phase 2: the hub deploys through GitHub Actions (prod-deploy.yml),
    # not a local git push. smoke_url stays for the board/deploy record even though
    # the workflow (not the conductor) runs the smoke.
    adapter = Release::Repos.prod_deploy("mcritchie-studio")
    assert_equal "github_actions", adapter["strategy"]
    assert_equal "prod-deploy.yml", adapter["workflow"]
    assert_equal "https://mcritchie.studio", adapter["smoke_url"]
  end

  test "prod_deploy returns the repo_script adapter for turf-monster" do
    adapter = Release::Repos.prod_deploy("turf-monster")
    assert_equal "repo_script", adapter["strategy"]
    assert_equal "bin/deploy", adapter["command"]
    assert_equal ["--yes"], adapter["args"]
  end

  test "prod_deploy returns the Heroku URL adapter for Rolio" do
    adapter = Release::Repos.prod_deploy("rolio")
    assert_equal "git_push_heroku", adapter["strategy"]
    assert_equal "https://git.heroku.com/rolio-prod.git", adapter["remote"]
    assert_equal "main", adapter["branch"]
    assert_equal "https://rolio-prod-82e96784b462.herokuapp.com", adapter["smoke_url"]
  end

  # --- a declared deploy command must actually EXIST (the 2026-08-22 wedge) ----
  #
  # THE REGRESSION GUARD. chain-ops' entry declared `command: bin/deploy` and
  # chain-ops/bin/deploy never existed. Nothing checked, so the lie survived
  # until `bin/release ship` ran it inside rel-20260822-ae1cc1: the deploy
  # failed, the ship aborted, and it aborted AFTER push_frozen_main had already
  # advanced chain-ops' origin/main — wedging G4 and blocking turf-monster from
  # shipping in the same release. A registry entry is a PROMISE about the world;
  # this asserts the promise, for EVERY repo_script app, not just chain-ops.
  #
  # Read from `origin/release`, NOT the working tree — the same rule the ci.yml
  # drift guard follows, and the honest one here too: ship runs the command from
  # a workspace checked out at the FROZEN SHA, which comes off the release
  # branch. A script that exists only on someone's feature branch is not a
  # deploy target.
  # NO `skip` HERE, deliberately. config/rails_lane.yml ratchets the lane's skip
  # count against origin/release, so a new skip site cannot be paid for in the
  # same commit — and it should not be. Instead the test always asserts the half
  # that needs no checkout (the adapter NAMES a command) and adds the on-disk
  # half for whichever siblings are present. On the hub CI runner it still has a
  # real assertion; the load-bearing on-disk check also runs at ship time, in
  # Release::ShipSequence.missing_deploy_commands, BEFORE any main moves.
  test "every declared repo_script deploy command exists on the branch that ships" do
    root = projects_root

    missing = Release::Repos.app_repos.filter_map do |repo|
      adapter = Release::Repos.prod_deploy(repo) || {}
      next unless adapter["strategy"].to_s == "repo_script"

      command = adapter["command"].to_s
      next "#{repo} declares prod_deploy.strategy repo_script with no `command`" if command.empty?
      next if root.nil? # hub CI runner — no siblings to probe; the naming half above still ran

      path = root.join(repo)
      next unless path.join(".git").exist? # planned repo — the ladder guard owns its arrival

      _out, status = Open3.capture2e("git", "-C", path.to_s, "cat-file", "-e", "origin/release:#{command}")
      next if status.success?

      "#{repo} declares prod_deploy.command #{command}, which does not exist at origin/release"
    end

    assert_empty missing,
                 "a registry entry names a deploy command that is not there: #{missing.join('; ')}. " \
                 "Ship would abort on it at G4 — AFTER main has already advanced. Either add the real " \
                 "script or drop prod_deploy (an app with no production target is a first-class case). " \
                 "Do NOT add a no-op deploy script: that makes ship report a deploy that never happened."
  end

  # Guards the guard: if app_repos or the strategy filter ever went empty, the
  # assertion above would pass over nothing — green while checking nothing.
  test "the deploy-command guard actually has a command to check" do
    declared = Release::Repos.app_repos.count do |repo|
      (Release::Repos.prod_deploy(repo) || {})["strategy"].to_s == "repo_script"
    end

    assert_operator declared, :>=, 1, "expected at least one repo_script app for the guard to check"
  end

  # The fix in evidence. turf-vault has no Heroku app, so it declares no adapter,
  # and ship treats that as "advance main, dispatch nothing".
  test "turf-vault declares no prod_deploy because it has no production target" do
    assert_nil Release::Repos.prod_deploy("turf-vault"),
               "turf-vault has no production deployment target; declaring a bogus one is what wedged G4"
    assert Release::Repos.app?("turf-vault"), "it is still a registered app, just an undeployed one"
  end

  # --- turf-vault: a registered repo with NO production target -----------------
  #
  # The Anchor program. Registered 2026-08-31 because
  # Release::Conductor#validate_member_repos_known! aborted a live sweep on its
  # absence. These assertions pin the SHAPE of that entry, because the danger here
  # is not an absent entry (which fails loudly) but a WRONG one, which would point
  # the pipeline at a program custodying real USDC.

  test "[unit] turf-vault is a registered app so the conductor can classify a member" do
    assert_equal :app, Release::Repos.kind("turf-vault"),
                 "an :unknown kind is what aborted rel-20260831-6f1ed1 mid-sweep"
    assert Release::Repos.app?("turf-vault")
    assert_not Release::Repos.gem?("turf-vault"),
               "turf-vault has no gemspec — a `gems` row would make the conductor publish it to RubyGems"
  end

  test "[unit] turf-vault declares NO production deploy target" do
    assert_nil Release::Repos.prod_deploy("turf-vault"),
               "turf-vault is an Anchor program upgraded BY HAND through a Squads multisig " \
               "(scripts/squad-upgrade.js, gated by docs/MAINNET_LAUNCH.md). No automated path has ever " \
               "deployed it. Declaring an adapter makes `bin/release ship` attempt that act against a " \
               "program custodying real USDC — and a no-op script is worse still, because ship then " \
               "REPORTS a deploy that never happened."
    assert Release::Repos.app?("turf-vault"), "it is still a registered app — just an undeployed one"
  end

  test "[unit] turf-vault registers no Rails gate command at either gate" do
    # Both gates run inside a Rails gate workspace, which runs
    # `bin/rails db:test:prepare test:prepare` BEFORE the registered command.
    # turf-vault is Rust/Anchor and ships no bin/rails, so either key arms a gate
    # that cannot run — red at G3 (aborting an unrelated batch) or at G4 AFTER
    # push_frozen_main has already advanced origin/main.
    assert_nil Release::Repos.test_cmd("turf-vault"),
               "a G4 ship gate here would run bin/rails in a repo that has none"
    assert_nil Release::Repos.qa_test_cmd("turf-vault"),
               "a G3 pre-QA gate here would abort the whole batch sweep on ENOENT"
  end

  test "[unit] turf-vault walks the three-rung ladder it actually has" do
    assert_equal Release::Ladder::THREE_RUNG, Release::Repos.ladder("turf-vault"),
                 "anything else strands turf-vault work on `accepted` — Ladder.sweepable is three-rung only"
    assert_includes Release::Repos.three_rung_repos, "turf-vault"
  end

  # --- QA-evidence policy: DECLARED, never inferred ----------------------------

  test "[unit] turf-vault DECLARES itself exempt from QA evidence" do
    assert Release::Repos.qa_evidence_exempt?("turf-vault"),
           "an Anchor program has no dyno, no URL and no deploy — the pre-QA gate and the QA deploy " \
           "loop both skip it BY DESIGN, so a candidate records zero QA evidence for it and every " \
           "member naming it was held at `reviewed` forever (rel-20260905-d6c266, rel-20260906-90c443)"
    assert_equal Release::Repos::QA_EVIDENCE_EXEMPT, Release::Repos.qa_evidence("turf-vault")
  end

  test "[unit] a deployable app is NOT exempt just because someone forgot its QA env" do
    # THE FENCE. The cheap repair for the turf-vault hold — "ignore any repo with
    # no QA config" — would disarm the guard for every repo. Absence must never
    # grant the exemption; only a declaration does.
    %w[mcritchie-studio turf-monster mcritchie-industries].each do |repo|
      assert_not Release::Repos.qa_evidence_exempt?(repo),
                 "#{repo} deploys to a real QA app — its missing evidence must still hold a member"
      assert_equal Release::Repos::QA_EVIDENCE_REQUIRED, Release::Repos.qa_evidence(repo)
    end
  end

  test "[unit] tax-studio is NOT exempt though it too has no QA env" do
    # An app with no qa_test_cmd and no qa_environments entry, the exact config
    # shape turf-vault has. It is NOT exempt, which is the proof that the exemption
    # is read from the declaration rather than inferred from the tree. (It cannot
    # ride a sweep today: it is `planned`, and Ladder.sweepable is three-rung only.)
    assert_not Release::Repos.qa_evidence_exempt?("tax-studio")
  end

  test "[unit] an unregistered repo defaults to REQUIRED, not exempt" do
    # A slug that can never be registered (moms-app served here until it joined
    # the registry on 2026-09-28).
    assert_nil Release::Repos.config.dig("apps", "never-registered-app")
    assert_not Release::Repos.qa_evidence_exempt?("never-registered-app"),
               "a repo the registry has never heard of must fail CLOSED"
    assert_equal Release::Repos::QA_EVIDENCE_REQUIRED, Release::Repos.qa_evidence("never-registered-app")
  end

  test "[unit] an unrecognised qa_evidence value fails CLOSED to required" do
    # A typo (`exmept`) must hold the member — visible and recoverable — rather
    # than silently release it. The declared-values guard below catches the typo
    # at its source; this is what happens in the window before someone does.
    Release::Repos.stub(:meta, ->(_repo) { { "qa_evidence" => "exmept" } }) do
      assert_equal Release::Repos::QA_EVIDENCE_REQUIRED, Release::Repos.qa_evidence("turf-vault")
      assert_not Release::Repos.qa_evidence_exempt?("turf-vault")
    end
  end

  test "[unit] every declared qa_evidence value is one the reader recognises" do
    config = Release::Repos.config
    declared = (config.fetch("gems", {}).to_a + config.fetch("apps", {}).to_a).filter_map do |repo, meta|
      value = meta.is_a?(Hash) ? meta["qa_evidence"] : nil
      [ repo, value ] if value.present?
    end

    declared.each do |repo, value|
      assert_includes Release::Repos::QA_EVIDENCE_VALUES, value,
                      "#{repo} declares qa_evidence: #{value.inspect}, which the reader does not " \
                      "recognise — it would fail closed and hold every member naming #{repo}"
    end
  end

  # THE DECLARATION IS CHECKED, NOT TRUSTED — the same shape as "a planned repo
  # has not quietly been created". An exemption is only honest while the repo
  # genuinely cannot produce QA evidence. The day one gains a gate command or a QA
  # environment, this goes red and the declaration must come out so the guard
  # re-arms, instead of the exemption quietly outliving its reason.
  test "[unit] a QA-evidence-exempt repo really has no QA target to be evidenced by" do
    qa_envs = YAML.load_file(Rails.root.join("config/qa_environments.yml"))
                  .fetch("qa_environments", {}).keys

    Release::Repos.qa_evidence_exempt_repos.each do |repo|
      assert_nil Release::Repos.qa_test_cmd(repo),
                 "#{repo} is declared QA-evidence exempt but registers a qa_test_cmd — the pre-QA " \
                 "gate WOULD record a verdict for it, so the exemption is stale and must be removed"
      assert_not_includes qa_envs, repo,
                          "#{repo} is declared QA-evidence exempt but now has a qa_environments.yml " \
                          "entry — it can be QA-deployed, so it must earn its evidence like any app"
    end
  end

  # Guards the guard: every assertion above would pass vacuously over an empty list.
  test "[unit] the QA-evidence exemption guard actually has a repo to check" do
    # turf-vault is the one exemption that is not a decision (QA does not apply
    # to it). Every other exempt repo takes its exemption from its profile's
    # recorded decision, or, off a profile, from QA_EXEMPT_BY_OPERATOR_DECISION;
    # both are derived here, and a repo exempt by neither still fails this pin.
    assert_equal (%w[turf-vault] + profile_repos + QA_EXEMPT_BY_OPERATOR_DECISION.keys).sort,
                 Release::Repos.qa_evidence_exempt_repos.sort,
                 "exactly these repos are declared exempt — a third one arriving unreviewed " \
                 "is what this pin is here to surface"
  end

  # THE NARROW EXTENSION for cyvasse, and then dads-app. turf-vault's exemption
  # rests on "QA does not apply" (no deploy of any kind). A repo WITH a prod_deploy
  # could have a QA copy, so its exemption can only be an operator's decision — and
  # that decision must be named here AND quoted in config/release_repos.yml, so a
  # deployable app cannot go exempt by a one-line YAML edit that no one decided.
  #
  # Both lines are Alex McRitchie's own words. dads-app's is his cost ask (chat,
  # 2026-09-26), answered by option C, one Eco dyno with no QA copy; the registry
  # comment quotes the "C" reply beside it.
  #
  # The four showcase apps' line is the option Alex McRitchie SELECTED in an
  # AskUserQuestion prompt (chat, 2026-09-26: "Should the four showcase apps get
  # QA copies, or ship straight to production like Cyvasse and dads-app?"). The
  # option text was written by the agent; the choice was his. On 2026-09-26 he
  # asked for 10and5 and search-position to be migrated the same way, so they
  # cite the same selection: no new decision was taken.
  #
  # SINCE 2026-09-28 THESE ARE HISTORY, NOT THE GRANT. Every app above now declares
  # `profile: standalone-heroku`, and the profile carries ONE fleet decision
  # (config/app_profiles.yml → qa_decision), so the grant is read from there and
  # this list only has to name deployable exempt apps that are NOT on a profile.
  # The per-app quotes stay in release_repos.yml's comments and in the profile's
  # history.
  #
  # alex-build is on no profile, so it cites its own grant: Alex McRitchie's
  # answer in chat, 2026-10-25, to "a QA copy or a QA exemption?", verbatim.
  QA_EXEMPT_BY_OPERATOR_DECISION = { "alex-build" => "QA exeption" }.freeze

  # The fleet decision a profile carries, verbatim. Change it here and in
  # config/app_profiles.yml together.
  PROFILE_QA_DECISIONS = {
    "standalone-heroku" => "Yes to both",
    "standalone-static" => "Yes to both"
  }.freeze

  def profile_repos
    Release::Repos.config.fetch("apps", {}).select { |_repo, meta| meta.is_a?(Hash) && meta["profile"] }.keys
  end

  test "[unit] a DEPLOYABLE exempt repo is exempt only by a cited operator decision" do
    raw = File.read(Rails.root.join("config/release_repos.yml"))
    deployable_exempt = Release::Repos.qa_evidence_exempt_repos.select { |repo| Release::Repos.prod_deploy(repo) }

    assert_includes deployable_exempt, "cyvasse", "guards the guard: the list it walks is not empty"
    assert_includes deployable_exempt, "dads-app", "dads-app is exempt by decision, not by QA not applying"
    SHOWCASE_APPS.each_key do |repo|
      assert_includes deployable_exempt, repo, "#{repo} is exempt by decision, not by QA not applying"
    end
    (deployable_exempt - profile_repos).each do |repo|
      decision = QA_EXEMPT_BY_OPERATOR_DECISION[repo]
      assert decision, "#{repo} has a prod_deploy and declares qa_evidence: exempt without an operator " \
                       "decision — a deployable app must earn QA evidence unless the operator ruled otherwise"
      assert_includes raw, decision, "#{repo}'s registry comment must quote the operator decision verbatim"
    end
  end

  # The other direction: a decision cited for a repo that is no longer exempt (or no
  # longer deployable) is a stale grant waiting to be re-armed by a YAML edit.
  test "[unit] every cited operator decision belongs to a deployable exempt repo" do
    deployable_exempt = Release::Repos.qa_evidence_exempt_repos.select { |repo| Release::Repos.prod_deploy(repo) }

    assert_equal QA_EXEMPT_BY_OPERATOR_DECISION.keys.sort, (deployable_exempt - profile_repos).sort,
                 "the operator-decision list and the deployable exempt set must name the same repos"
  end

  # --- deploy profiles (config/app_profiles.yml, bin/register-app) ---
  #
  # An entry that declares `profile:` is GENERATED from that profile, and must
  # stay exactly what the profile expands to: the readers of this registry see
  # only the expanded keys, so a hand edit that drifts would change a deploy
  # while the profile, the SOP and bin/register-app still describe the old one.
  test "[unit] every entry declaring a profile is exactly that profile's expansion" do
    assert_operator profile_repos.length, :>=, 9, "guards the guard: the nine standalone apps (moms-app since 2026-09-28) declare the profile"
    profile_repos.each do |repo|
      drift = AppProfile.drift(Release::Repos.config.dig("apps", repo))
      assert_empty drift, "#{repo} drifted from profile #{Release::Repos.config.dig('apps', repo, 'profile')}: #{drift.join('; ')}"
    end
  end

  # A profile that makes its apps QA-exempt carries ONE operator decision, quoted
  # verbatim in config/app_profiles.yml. The grant is the profile's, so a profile
  # app needs no per-app quote, but the profile's own quote must be real.
  test "[unit] a QA-exempt profile carries a verbatim operator decision" do
    AppProfile.profiles.each do |name, profile|
      next unless profile.dig("entry", "qa_evidence") == Release::Repos::QA_EVIDENCE_EXEMPT

      decision = profile.dig("qa_decision", "answer")
      assert_equal PROFILE_QA_DECISIONS[name], decision,
                   "#{name} exempts its apps from QA, so it must carry the operator's decision verbatim"
      refute_empty profile.dig("qa_decision", "asked").to_s, "#{name}: record what was asked, not just the answer"
    end
    assert_equal PROFILE_QA_DECISIONS.keys.sort,
                 AppProfile.profiles.select { |_n, p| p.dig("entry", "qa_evidence") == Release::Repos::QA_EVIDENCE_EXEMPT }.keys.sort
  end

  test "[unit] the Anchor-program exemption is not a deployable app's" do
    assert_nil Release::Repos.prod_deploy("turf-vault"),
               "turf-vault is exempt because QA does not apply — it has no deploy target"
    assert_not QA_EXEMPT_BY_OPERATOR_DECISION.key?("turf-vault")
  end

  test "prod_deploy is nil for a gem or an unknown repo" do
    assert_nil Release::Repos.prod_deploy("studio-engine")
    assert_nil Release::Repos.prod_deploy("not-a-real-repo")
  end

  test "qa_app defaults to the repo slug when no qa_deploy override is set" do
    assert_equal "rolio", Release::Repos.qa_app("rolio")
    assert_equal "turf-monster", Release::Repos.qa_app("turf-monster")
    assert_equal "mcritchie-studio", Release::Repos.qa_app("mcritchie-studio")
  end

  # --- test_cmd: the conductor's pre-prod gate ---

  test "test_cmd returns the hub's pre-prod gate command" do
    assert_equal "bin/rails db:test:prepare test test:system", Release::Repos.test_cmd("mcritchie-studio")
  end

  test "test_cmd returns Rolio's pre-prod gate command" do
    # CI's full suite, verbatim — base AND system tiers. Rolio deploys via
    # git_push_heroku (no test step), so this command IS the last gate before
    # rolio production; `bin/rails test` (what it used to be) SKIPS test/system,
    # which left rolio's system tier able to regress straight into prod ungated.
    assert_equal "bin/rails db:test:prepare test test:system", Release::Repos.test_cmd("rolio")
  end

  test "test_cmd is nil for a self-gating satellite" do
    # A repo with no test_cmd self-gates: the ship reads no CI verdict for it.
    assert_nil Release::Repos.test_cmd("tax-studio")
  end

  # [unit] task faster-steadier-production-ship, part 1. turf-monster is gated on
  # CI's verdict like every other app, so its bin/deploy no longer re-runs the
  # suite (~20 min) on a SHA CI already passed. The command is CI's `test` job
  # verbatim, read from turf's own ci.yml where a clone is present.
  test "[unit] turf-monster registers CI's test job as test_cmd and declares its ci_verified_arg" do
    assert_equal "bin/rails db:test:prepare test", Release::Repos.test_cmd("turf-monster")
    assert_equal "--ci-verified", Release::Repos.prod_deploy("turf-monster")["ci_verified_arg"],
                 "the conductor tells bin/deploy CI was read green only through a declared flag"

    # Bound to turf's own ci.yml where a sibling checkout exists (not on the hub's runner,
    # where the literal above is the guard).
    ci = sibling_ci_test_command("turf-monster", anchor: "db:test:prepare")
    assert_equal ci, Release::Repos.test_cmd("turf-monster"), "test_cmd must be turf's CI `test` job verbatim" if ci
  end

  test "test_cmd is nil for a gem or an unknown repo" do
    assert_nil Release::Repos.test_cmd("studio-engine")
    assert_nil Release::Repos.test_cmd("not-a-real-repo")
  end

  # --- qa_test_cmd: Steffon's pre-QA gate (G3 Candidate) ---

  test "qa_test_cmd registers the G3 tier per app: full CI suite unless the repo's own deploy tests" do
    # The prepare-owned tier. The split is NOT "hub vs satellite" — it is "does
    # this repo's DEPLOY run the suite?":
    #   * turf-monster's bin/deploy runs the full suite pre-prod, so G3 gates on
    #     the integration SUBSET (review owns base) and ship doesn't double-test.
    #   * the HUB and ROLIO both deploy via git_push_heroku, which has NO test
    #     step — so their registered command is the LAST gate before prod and must
    #     be CI's FULL suite (base AND system tiers). It is also the G3 batch
    #     certification (90/10): ship's test_gate self-gates when the frozen SHA
    #     matches this certified run, so the suite runs once per release batch.
    assert_equal "bin/rails db:test:prepare test test:system",
                 Release::Repos.qa_test_cmd("mcritchie-studio"),
                 "the hub certifies its full suite — base AND system tiers — at G3"
    assert_equal "bin/rails db:test:prepare test test:system", Release::Repos.qa_test_cmd("rolio"),
                 "rolio is git_push_heroku — its gate must certify CI's full suite, base AND system tiers"
    assert_equal "bin/rails test test/integration", Release::Repos.qa_test_cmd("turf-monster"),
                 "turf-monster's G3 gates on its integration tier; G4 reads CI's full suite (test_cmd)"
  end

  # --- rolio's gate must cover what rolio's CI covers (the system-test gap) ---

  test "rolio's gate carries the SYSTEM tier" do
    # THE BUG THIS CLOSES. rolio HAS system tests (test/system/) and its ci.yml
    # runs them, but both registered commands were `bin/rails test` (G4) and
    # `bin/rails test test/integration` (G3) — BOTH of which SKIP test/system. With
    # git_push_heroku carrying no test step, a system-test regression could reach
    # rolio production completely ungated.
    %w[qa_test_cmd test_cmd].each do |field|
      cmd = Release::Repos.public_send(field, "rolio")
      assert_includes cmd, "test:system",
                      "rolio's #{field} must run the system tier — its deploy has no test step, so this " \
                      "command is the last gate before prod"
    end
  end

  test "rolio's ship gate names the same suite as its pre-QA gate" do
    # Both gates READ CI's verdict for the one suite CI ran; the command is recorded
    # on each gate's SOP. If test_cmd drifts from qa_test_cmd, one gate's SOP names
    # a suite CI never ran for that tree. (No skip compares the two any more.)
    assert_equal Release::Repos.qa_test_cmd("rolio"), Release::Repos.test_cmd("rolio"),
                 "rolio's G4 test_cmd and G3 qa_test_cmd must be the same string"
  end

  test "rolio's gate keeps db:test:prepare FIRST so rake runs both tiers" do
    # SHAPE TRAP — do not "simplify" this command. `test` is a real rails COMMAND,
    # so `bin/rails test test:system` parses `test:system` as a PATH and dies with
    # `LoadError: cannot load such file -- <root>/test:system`. Both tiers run only
    # because a leading NON-command (db:test:prepare) routes the line through RAKE,
    # where `test` and `test:system` are two separate tasks.
    argv = Shellwords.split(Release::Repos.qa_test_cmd("rolio"))
    assert_equal %w[bin/rails db:test:prepare test test:system], argv
    assert_equal "db:test:prepare", argv[1],
                 "a rails-COMMAND first arg would parse the later tiers as file paths"
  end

  test "rolio's gate runs rolio's CI test command verbatim" do
    # THE DRIFT GUARD. Asserting against rolio's OWN ci.yml (not a literal) means
    # changing either side alone fails HERE, at the seam. rolio's ci.yml lives in
    # the SIBLING checkout, so this binds locally and in the gate workspace (where
    # G3/G4 actually run) and skips on the hub's GitHub runner, which checks out
    # only this repo. The shape assertions above bind everywhere.
    ci = sibling_ci_test_command("rolio")
    skip "rolio checkout not present (hub CI runner) — shape guards above still bind" if ci.nil?

    assert_equal ci, Release::Repos.qa_test_cmd("rolio"),
                 "rolio's G3 gate must run rolio CI's full suite (base + system tiers), verbatim"
  end

  # --- mcritchie-industries: git_push_heroku, so it gates like rolio ---

  test "mcritchie-industries' prod_deploy is git_push_heroku onto the canonical host" do
    adapter = Release::Repos.prod_deploy("mcritchie-industries")
    assert_equal "git_push_heroku", adapter["strategy"]
    assert_equal "https://git.heroku.com/mcritchie-industries.git", adapter["remote"]
    assert_equal "main", adapter["branch"]
    assert_equal "https://east49th.com", adapter["smoke_url"]
  end

  test "every registry names the same mcritchie-industries production address as the smoke" do
    smoke = Release::Repos.prod_deploy("mcritchie-industries")["smoke_url"]
    load = ->(file) { YAML.load_file(Rails.root.join("config", file), aliases: true) }
    app = load.("apps.yml").values.grep(Array).flatten.find { |a| a.is_a?(Hash) && a["slug"] == "mcritchie-industries" }
    satellite = load.("satellites.yml").values.grep(Array).flatten.find { |s| s.is_a?(Hash) && s["slug"] == "mcritchie-industries" }
    qa = load.("qa_environments.yml").values.grep(Hash).filter_map { |h| h["mcritchie-industries"] }.first

    assert_equal [smoke] * 3, [app, satellite, qa].map { |entry| entry.fetch("production_url") }
    assert_equal "https://qa.mcritchie.industries", qa.fetch("qa_url"), "QA keeps its own host"
  end

  test "mcritchie-industries registers CI's full suite at BOTH gates" do
    # git_push_heroku has NO test step, so the registered command is the last
    # gate before production and must be CI's full suite verbatim — which for
    # this repo is `test test:system`. Same string at both gates so G4 can
    # self-gate on G3.
    %w[test_cmd qa_test_cmd].each do |field|
      assert_equal "bin/rails db:test:prepare test test:system",
                   Release::Repos.public_send(field, "mcritchie-industries"),
                   "#{field} must be mcritchie-industries CI's full suite, verbatim"
    end
  end

  # THE DRIFT GUARD for the git_push_heroku satellites, rolio-style: each app's
  # ship gate is asserted against the repo's OWN ci.yml, so when ci.yml grows a
  # tier (as mcritchie-industries' did with `test:system`) this fails at the seam
  # until the registry grows it too. Anchored on the suite step (db:test:prepare)
  # because both test jobs run `bin/rails tailwindcss:build` BEFORE the suite —
  # the bin/rails anchor would find the asset build, not the gate command.
  #
  # ONE test over both apps, deliberately: on the hub CI runner neither sibling is
  # checked out, and the lane's skip ceiling (config/rails_lane.yml) counts each
  # skipped test. A repo that IS checked out is always asserted; the test skips
  # only when none is.
  #
  # Read from origin/release, the branch that ships. cyvasse's release carried only
  # its initial commit on 2026-09-25, so until the first sweep lands ci.yml there it
  # is held against origin/accepted, the branch that will ship next, rather than
  # passed over.
  #
  # dads-app has no database, so its suite steps carry no db:test:prepare; they are
  # anchored on `bin/rails test`, which both contain and a `tailwindcss:build` step
  # does not. It SPLITS its suite across two jobs (the Rails 8.1 generator
  # default): `test` must equal its registry test_cmd, and `system-test` must run
  # `bin/rails test:system`. The ship gate reads CI's full settled verdict for the
  # frozen SHA (all five dads-app jobs), so the system tier gates production even
  # though test_cmd names only the `test` job; this guard is what keeps that job
  # from being dropped or narrowed unseen. Its release branch carried no ci.yml on
  # 2026-09-26, so it falls back to origin/accepted like cyvasse.
  #
  # The four showcase apps (register-showcase-apps, 2026-09-26) are held exactly
  # like dads-app; prisoners-dilemma also pins its Node `test_js` job. A companion
  # step is found by its own command, not the gate's anchor, so a `node` step can
  # be pinned beside `bin/rails` ones. On the day they registered, only rantly's
  # accepted carried a ci.yml (its scaffold); the other three held only a README,
  # with CI on their unmerged build PRs. Such a repo cannot be read yet, and it is
  # NOT passed over silently: the test asserts its accepted also carries no Rails
  # app, i.e. there is nothing a sweep could ship ungated. The day a build PR
  # merges, ci.yml and the app land together and the pin binds.
  #
  # 10and5 and search-position (register-two-more-showcase-apps, 2026-09-26) are
  # held the same way. On the day they registered both repos were empty (a
  # README on every rung, no ci.yml), so the same no-Rails-app assertion covers
  # them until their build PRs merge.
  GIT_PUSH_HEROKU_GATES = {
    "mcritchie-industries" => { field: :qa_test_cmd, anchor: "db:test:prepare", fallback: false },
    "cyvasse" => { field: :test_cmd, anchor: "db:test:prepare", fallback: true },
    "dads-app" => { field: :test_cmd, anchor: "bin/rails test", fallback: true,
                    companion_jobs: { "system-test" => "bin/rails test:system" } },
    "prisoners-dilemma" => { field: :test_cmd, anchor: "bin/rails test", fallback: true,
                             companion_jobs: {
                               "system-test" => "bin/rails test:system",
                               "test_js" => "node --experimental-detect-module --test test/javascript/*_test.mjs"
                             } },
    "weekly-lock" => { field: :test_cmd, anchor: "bin/rails test", fallback: true,
                       companion_jobs: { "system-test" => "bin/rails test:system" } },
    "rantly" => { field: :test_cmd, anchor: "bin/rails test", fallback: true,
                  companion_jobs: { "system-test" => "bin/rails test:system" } },
    "portfolio" => { field: :test_cmd, anchor: "bin/rails test", fallback: true,
                     companion_jobs: { "system-test" => "bin/rails test:system" } },
    "10and5" => { field: :test_cmd, anchor: "bin/rails test", fallback: true,
                  companion_jobs: { "system-test" => "bin/rails test:system" } },
    "search-position" => { field: :test_cmd, anchor: "bin/rails test", fallback: true,
                           companion_jobs: { "system-test" => "bin/rails test:system" } }
  }.freeze

  test "git_push_heroku satellites' gates run their CI test command verbatim" do
    checked = GIT_PUSH_HEROKU_GATES.filter_map do |repo, gate|
      field, anchor = gate.values_at(:field, :anchor)
      ci = sibling_ci_test_command(repo, anchor: anchor) ||
           (gate[:fallback] && sibling_ci_test_command(repo, anchor: anchor, ref: "origin/accepted"))
      unless ci
        assert_nothing_shippable_without_ci(repo)
        next
      end

      assert_equal ci, Release::Repos.public_send(field, repo), "#{repo}'s #{field} must run its CI suite, verbatim"
      (gate[:companion_jobs] || {}).each do |job, expected|
        companion = sibling_ci_test_command(repo, anchor: expected, job: job) ||
                    (gate[:fallback] && sibling_ci_test_command(repo, anchor: expected, job: job, ref: "origin/accepted"))
        assert_equal expected, companion,
                     "#{repo}'s ci.yml `#{job}` job must run #{expected} — together with `test` it covers the suite"
      end
      repo
    end
    skip "no git_push_heroku satellite checkout present (hub CI runner) — shape guards above still bind" if checked.empty?
  end

  # --- the reusable production deploy is shipped unused ---
  #
  # .github/workflows/reusable-prod-deploy.yml has no caller, and no app deploys through
  # it. Every app's production deploy strategy is pinned here, so an app moving onto
  # that workflow (or any strategy change) is an edit to this map in the PR that makes
  # it. nil: the app declares no deploy target.
  PROD_DEPLOY_STRATEGIES = {
    "mcritchie-studio" => "github_actions",
    "turf-monster" => "repo_script",
    "turf-vault" => nil,
    "rolio" => "git_push_heroku",
    "mcritchie-industries" => "git_push_heroku",
    "cyvasse" => "git_push_heroku",
    "dads-app" => "git_push_heroku",
    "prisoners-dilemma" => "git_push_heroku",
    "weekly-lock" => "git_push_heroku",
    "rantly" => "git_push_heroku",
    "portfolio" => "git_push_heroku",
    "10and5" => "git_push_heroku",
    "search-position" => "git_push_heroku",
    "tax-studio" => "repo_script",
    "moms-app" => "git_push_heroku",
    "commercial-welding" => "git_push_heroku",
    "alex-build" => "git_push_heroku",
    "voicebox" => "git_push_heroku",
    # Dormant until its Heroku apps existed, then three-rung, bespoke and shaped
    # like commercial-welding (task ccc-joins-release-ladder, 2026-12-10).
    "colorado-commercial-cooling" => "git_push_heroku"
  }.freeze

  test "every app keeps its production deploy strategy" do
    declared = Release::Repos.config.fetch("apps").transform_values do |meta|
      meta.is_a?(Hash) ? meta.dig("prod_deploy", "strategy") : nil
    end

    assert_equal PROD_DEPLOY_STRATEGIES, declared,
                 "an app's production deploy strategy changed, or an app joined or left the registry. " \
                 "Edit PROD_DEPLOY_STRATEGIES in the same PR, deliberately."
  end

  test "no registry row dispatches the reusable production deploy" do
    workflows = Release::Repos.config.fetch("apps").values.grep(Hash).filter_map { |meta| meta.dig("prod_deploy", "workflow") }

    assert_equal ["prod-deploy.yml"], workflows, "the hub's own prod-deploy.yml is the only dispatched deploy workflow"
    refute_includes Release::Repos.config.to_s, "reusable-prod-deploy"
  end

  # --- the drift guard reads BOTH ci.yml shapes (binds on the hub CI runner too) ---

  INLINE_CI = <<~YAML
    name: CI
    on: { pull_request: null, push: { branches: [main, release, accepted] } }
    jobs:
      test:
        runs-on: ubuntu-latest
        steps:
          - run: bin/rails tailwindcss:build
          - run: bin/rails db:test:prepare test test:system
      system-test:
        runs-on: ubuntu-latest
        steps:
          - run: bin/rails test:system
  YAML

  CALLER_CI = <<~YAML
    name: CI
    on: { pull_request: null, push: { branches: [main, release, accepted] } }
    jobs:
      ci:
        uses: McRitchie-Studio/mcritchie-studio/.github/workflows/reusable-ci.yml@main
        with:
          rails-shards: false
          system-setup-command: bin/rails tailwindcss:build
          system-command: bin/rails db:test:prepare test test:system
  YAML

  test "the drift guard reads an inline ci.yml's test job by anchor" do
    assert_equal "bin/rails db:test:prepare test test:system", ci_job_command(INLINE_CI, anchor: "db:test:prepare")
    assert_equal "bin/rails tailwindcss:build", ci_job_command(INLINE_CI), "the default anchor finds the first bin/rails step"
    assert_equal "bin/rails test:system", ci_job_command(INLINE_CI, anchor: "bin/rails test:system", job: "system-test")
  end

  test "the drift guard reads a caller ci.yml's suite command" do
    assert_equal "bin/rails db:test:prepare test test:system", ci_job_command(CALLER_CI, anchor: "db:test:prepare")
    assert_equal "bin/rails db:test:prepare test test:system", ci_job_command(CALLER_CI)
  end

  test "a bare caller runs the suite's default command" do
    bare = CALLER_CI.sub(/    with:.*\z/m, "")

    assert_equal "bin/rails db:test:prepare test:system", ci_job_command(bare, anchor: "db:test:prepare")
  end

  test "the drift guard stays blind, loudly, where a caller carries no such command" do
    assert_nil ci_job_command(CALLER_CI, anchor: "bin/rails test:system", job: "system-test"),
               "a companion job is not the caller's suite lane"
    assert_nil ci_job_command(CALLER_CI.sub("system-command: bin/rails db:test:prepare test test:system", "system: false")),
               "the lane switched off runs no suite"
    assert_nil ci_job_command(CALLER_CI.sub("reusable-ci.yml", "other.yml")), "a call to another workflow is unread"
    assert_nil ci_job_command(CALLER_CI, anchor: "bin/ci-shard"), "the anchor still has to match"
  end

  test "turf-monster has no system tests, so its integration subset is the right gate" do
    # Verified, not assumed: turf-monster's test/system holds only a .keep, so
    # there is no system tier to cover and bin/deploy's full suite is sufficient.
    root = projects_root
    skip "turf-monster checkout not present (hub CI runner)" if root.nil?

    system_tests = Dir[root.join("turf-monster", "test", "system", "**", "*_test.rb")]
    assert_empty system_tests,
                 "turf-monster grew system tests — its gate (bin/deploy's suite) must now cover them, the " \
                 "same gap this file closes for rolio"
  end

  # --- the branch ladder ------------------------------------------------------
  #
  # The conductor's rungs are accepted → release → main, and a repo it sweeps
  # needs both persistent branches. moms-app was created with `main` alone, so
  # every change to it reopened the question of where its PR should go — and
  # `bin/release init` could not have fixed that, because it built `release`
  # only. These assert the DECLARATION exists and MATCHES reality, so the gap
  # cannot recur by silence the way it did the first time.

  test "every registered repo declares a ladder" do
    undeclared = Release::Ladder.all(Release::Repos.config).reject do |repo|
      Release::Ladder.valid?(Release::Ladder.ladder(Release::Repos.config, repo))
    end

    assert_empty undeclared,
                 "these registry entries declare no valid `ladder:` " \
                 "(#{Release::Ladder::LADDERS.join(' | ')}): #{undeclared.join(', ')}. " \
                 "An omitted ladder is exactly the silence that let a repo ship without one."
  end

  # The declaration checked against the actual repos. Local refs only — no
  # network — so this runs the same offline everywhere, and reads `origin/*`
  # rather than local branches because the ladder lives on the remote.
  test "every three-rung repo really has both rungs" do
    root = projects_root
    skip "sibling checkouts not present (hub CI runner)" if root.nil?

    missing = Release::Ladder.sweepable(Release::Repos.config).flat_map do |repo|
      path = root.join(repo)
      next [] unless path.join(".git").exist?

      Release::Ladder::RUNGS.reject { |rung| remote_ref?(path, rung) }
                            .map { |rung| "#{repo} has no origin/#{rung}" }
    end

    assert_empty missing,
                 "a swept repo is missing a rung, so a feature PR has nowhere to land: " \
                 "#{missing.join('; ')}. Run `bin/release init` (it creates both)."
  end

  # The expiring exemption. `planned` means the repo does not exist yet; the day
  # it does, this fails and forces the declaration to be revisited — otherwise
  # `planned` quietly becomes a permanent hole, which is the failure mode the
  # whole guard exists to prevent.
  test "a planned repo has not quietly been created" do
    root = projects_root
    skip "sibling checkouts not present (hub CI runner)" if root.nil?

    config  = Release::Repos.config
    arrived = Release::Ladder.parked(config)
                             .select { |_repo, ladder| ladder == Release::Ladder::PLANNED }
                             .keys
                             .select { |repo| root.join(repo, ".git").exist? }

    assert_empty arrived,
                 "these repos are declared `planned` but are checked out now: #{arrived.join(', ')}. " \
                 "Onboard them (bin/release init) and flip the declaration to three-rung."
  end

  # Guards the guard: if the registry ever parsed to nothing, every assertion
  # above would pass over an empty list — green while checking nothing.
  test "the ladder guard actually has repos to check" do
    assert_operator Release::Ladder.sweepable(Release::Repos.config).length, :>=, 3,
                    "expected the sweepable set to hold the live repos"
  end

  private
    # The projects root holding the sibling checkouts. Resolved by ASCENDING from
    # Rails.root until a directory containing the sibling repos appears, so it works
    # from a primary checkout, an agent worktree, AND the gate workspace
    # (.worktrees/_gate), which sit at different depths. nil when absent (hub CI).
    def projects_root
      Rails.root.ascend.find { |dir| dir.join("rolio", ".git").exist? }
    end

    # Does this checkout know a remote-tracking ref for `branch`? A LOCAL read
    # (rev-parse against origin/*), never a network call, so the ladder guard
    # behaves identically on a dev Mac and in CI.
    def remote_ref?(path, branch)
      _out, status = Open3.capture2e("git", "-C", path.to_s,
                                     "rev-parse", "--verify", "--quiet", "origin/#{branch}")
      status.success?
    end

    # A registered repo whose sibling IS checked out but whose ci.yml is on neither
    # rung may be unreadable only while it has nothing to ship: no Rails app on
    # origin/accepted (the fallback rung) or origin/release. Absent checkout: no-op.
    def assert_nothing_shippable_without_ci(repo)
      root = projects_root
      return if root.nil? || !root.join(repo, ".git").exist?

      %w[origin/release origin/accepted].each do |ref|
        _out, status = Open3.capture2e("git", "-C", root.join(repo).to_s, "cat-file", "-e",
                                       "#{ref}:config/application.rb")
        assert_not status.success?,
                   "#{repo}'s #{ref} carries a Rails app but no ci.yml the drift guard can read — " \
                   "its gate would ship unpinned"
      end
    end

    # The single command a sibling repo's ci.yml `test` job runs. Located by content
    # (`bin/rails` by default; pass anchor: for a repo whose test job runs OTHER
    # bin/rails steps before the suite), not by step name, so renaming the step
    # cannot silently blind the drift guard. nil when the sibling isn't checked out.
    #
    # Read from `origin/release`, NOT the sibling's WORKING TREE. The working tree is
    # whatever branch that checkout happens to sit on — so an agent editing rolio's
    # ci.yml on a feature branch would turn THE HUB's gate red for a change that is
    # nowhere near the release. The registry gates the code that SHIPS, so it is held
    # against the branch that ships.
    def sibling_ci_test_command(repo, anchor: "bin/rails", ref: "origin/release", job: "test")
      root = projects_root
      return nil if root.nil?

      path = root.join(repo)
      raw, ok = Open3.capture2("git", "-C", path.to_s, "show", "#{ref}:.github/workflows/ci.yml",
                               err: File::NULL)
      return nil unless ok.success?

      run = ci_job_command(raw, anchor: anchor, job: job)
      assert run.present?, "#{repo}'s ci.yml `#{job}` job no longer has a #{anchor} step, and no " \
                           "reusable-ci.yml call carries one — the guard is blind"
      run
    end

    # PURE. The command a ci.yml runs for `job`, in either shape. INLINE: the `job`'s
    # own step containing `anchor`. CALLER (a job that calls the hub's reusable-ci.yml):
    # the suite command the call runs, its `system-command` input or the suite's
    # default, when it contains `anchor`. The caller shape has one suite lane, so it
    # answers for the `test` job only; a companion job stays inline or is unread.
    def ci_job_command(raw, anchor: "bin/rails", job: "test", suite_yaml: hub_suite_yaml)
      ci    = YAML.safe_load(raw, aliases: true)
      steps = ci.dig("jobs", job, "steps") || []
      run   = steps.filter_map { |s| s["run"] }.find { |c| c.include?(anchor) }
      return run.strip if run
      return nil unless job == "test"

      called = CiSuiteWorkflow.caller_suite_command(raw, suite_yaml: suite_yaml)
      called if called&.include?(anchor)
    end

    def hub_suite_yaml = Rails.root.join(CiSuiteWorkflow::SUITE_PATH).read

  test "qa_test_cmd stays flag-style so the argv parse is unambiguous" do
    # Shellwords and String#split agree on these values (no quotes) — pins the
    # behavior-preserving half of the test_cmd_argv switch at the registry.
    %w[mcritchie-studio turf-monster mcritchie-industries rolio].each do |repo|
      cmd = Release::Repos.qa_test_cmd(repo)
      assert_equal cmd.split, Shellwords.split(cmd), "#{repo} qa_test_cmd must parse identically both ways"
    end
  end

  test "qa_test_cmd is nil for planned apps without a runnable integration tier" do
    # tax-studio has no sibling checkout yet; it self-gates (the prepare gate
    # skips) until it grows the tier.
    assert_nil Release::Repos.qa_test_cmd("tax-studio")
  end

  test "qa_test_cmd is nil for a gem or an unknown repo" do
    assert_nil Release::Repos.qa_test_cmd("studio-engine")
    assert_nil Release::Repos.qa_test_cmd("not-a-real-repo")
  end

  # --- the hub's gate must cover what CI covers (the G3 system-test gap) ---

  test "CI runs both tiers the hub's G3 gate names" do
    # THE DRIFT GUARD between the registry and the workflow. The gate's command names
    # two tiers, `test` and `test:system`; CI runs the first as the sharded `rails`
    # matrix and the second as the `system` job. If either job stops running its tier,
    # the gate names a suite CI never ran, so this fails here with the job named.
    # test/lib/rails_lane_contract_test.rb asserts the shards cover the whole tree.
    argv = Shellwords.split(Release::Repos.qa_test_cmd("mcritchie-studio"))
    assert_includes argv, "test", "the gate names the base tier"
    assert_includes argv, "test:system", "the gate names the system tier"

    assert_includes ci_runs("rails"), "bin/ci-shard --shard=${{ matrix.shard }}/${{ strategy.job-total }}",
                    "reusable-ci.yml's `rails` job no longer runs the sharded base tier the gate names"
    assert_includes ci_runs("system"), "bin/rails db:test:prepare test:system",
                    "reusable-ci.yml's `system` job no longer runs the system tier the gate names"
  end

  test "the hub's ship gate names the same suite as its pre-QA gate" do
    # Both gates READ CI's verdict for the one suite CI ran; the command is recorded
    # on each gate's SOP. If test_cmd drifts from qa_test_cmd, one gate's SOP names
    # a suite CI never ran for that tree. (No skip compares the two any more.)
    assert_equal Release::Repos.qa_test_cmd("mcritchie-studio"),
                 Release::Repos.test_cmd("mcritchie-studio"),
                 "G4's test_cmd and G3's qa_test_cmd must be the same string"
  end

  test "the hub's gate keeps db:test:prepare FIRST so rake runs both tiers" do
    # SHAPE TRAP — do not "simplify" this command. `test` is a real rails COMMAND,
    # so `bin/rails test test:system` parses `test:system` as a PATH and dies with
    # `LoadError: cannot load such file -- <root>/test:system`. Both tiers run only
    # because a leading NON-command (db:test:prepare) routes the line through RAKE,
    # where `test` and `test:system` are two separate tasks.
    argv = Shellwords.split(Release::Repos.qa_test_cmd("mcritchie-studio"))
    assert_equal %w[bin/rails db:test:prepare test test:system], argv
    assert_equal "db:test:prepare", argv[1],
                 "a rails-COMMAND first arg would parse the later tiers as file paths"
  end

  private
    # The `run:` bodies of one job in the hub's suite, stripped. The jobs live in
    # reusable-ci.yml, which the hub's ci.yml calls with no `with:`, so each body is
    # read with the inputs at their defaults.
    def ci_runs(job)
      CiSuiteWorkflow.runs(CiSuiteWorkflow.as_called(Rails.root.join(CiSuiteWorkflow::SUITE_PATH).read), job)
    end
end
