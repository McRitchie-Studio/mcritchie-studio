#!/usr/bin/env ruby
# frozen_string_literal: true

# bin/release — deterministic Deploy-workflow CLI for the McRitchie Studio
# release pipeline. Encodes what used to be hand-run `heroku run rails runner`
# one-liners + ad-hoc git, so the "Prepare release" and "Run Deployment" kickoff
# commands run the same way no matter who (or which agent) runs them.
#
# The record lifecycle lives in the tested Release::Conductor; this CLI owns the
# git + deploy mechanics around it and stops for human judgment on a merge
# conflict (it never auto-resolves).
#
# The integration branch is PERSISTENT: every repo keeps a single `release`
# branch that feature PRs merge INTO. The souls split the pipeline (2026-07-22):
# Carl reviews (review-only, stops at `reviewed`, merges to `accepted`); AVI owns
# the whole middle — his self-healing `prepare` SWEEPS the reviewed queue (+ any
# assembled stragglers) onto the candidate, merges their PRs into `release`,
# deploys QA, and flips members `reviewed → assembled` ONLY on QA-green; STEFFON
# ships. The task's `merged` column ("release"/"main"/nil) is the git-location
# crash-recovery signal: an interrupted Avi run skips re-merging a `merged:
# release` task; an interrupted Steffon run skips re-ff'ing a `merged: main` one.
#
# Usage:
#   bin/release init [--dry-run]
#     One-time (idempotent) per repo: create the persistent `release` branch from
#     `origin/main` in every gem + app repo that doesn't already have one.
#
#   bin/release merge <task-slug> [<task-slug> ...] [--override] [--prod] [--dry-run]
#     The SWEEP primitive (prepare runs this same sweep for the whole queue).
#     ACCEPTED-LADDER SEMANTIC NARROWING: review already merged each feat PR into
#     `accepted`, so `merge <slug>` no longer touches the named task's feat PR — it
#     PROMOTES all of `accepted` onto `release` (per repo a fast-forward when
#     `release` is contained in `accepted`, the batch PR only when it has diverged;
#     promote_accepted_to_release!) and records the NAMED slugs' membership in a
#     SINGLE `heroku run` (membership + merged:"release"; the STAGE stays `reviewed`
#     — it flips to `assembled` only on prepare's QA-green). It therefore lands
#     EVERY reviewed change on `accepted`, not just the named one — use it to force
#     a specific reviewed task onto the RC ahead of the sweep. A named task with no
#     code on `accepted` (merged:"") ABORTS (review must land its PR first); a task
#     already `merged: release/main` skips the promote (crash recovery) but still
#     records. Promote is idempotent + fail-closed (accepted level with release →
#     skip the PR, still record).
#     REVIEW-GATE GUARD: before the promote, every requested task must be sweepable
#     (`reviewed`, or an `assembled` straggler) — anything else ABORTS the whole run
#     (naming which task is in which stage). `--override` is the explicit escape
#     hatch: it sweeps the task anyway AND records a `review_bypassed` event on the
#     task's audit spine (the same spine `bin/task move` writes) — never silent.
#
#   bin/release prepare [--task SLUG ...] [--slug rel-YYYY-MM-DD-name] [--skip-gauntlet] [--prod] [--dry-run]
#     Avi's SELF-HEALING qa-release — the whole middle of the pipeline:
#       1. DETECT the work: every `reviewed` task + any `assembled` straggler not
#          riding the current RC (nothing + no active release → idempotent no-op).
#       2. Ensure a candidate exists (Release.current_or_open!).
#       2b. PIN: read each member repo's `accepted` head once, right after detection
#          (pin_swept_shas!). The guards, the promote, the record
#          (metadata["swept_shas"]) and the stale-tree gate all use that SHA, so a
#          merge onto `accepted` after it waits for the next release.
#       3. PROMOTE + RECORD: review already merged each feat PR into `accepted`, so
#          the sweep PROMOTES the pinned `accepted` SHA onto `release`, ONE promote per repo
#          (promote_accepted_to_release!): a FAST-FORWARD ref push when `release` is
#          contained in `accepted`, the batch PR only when `release` has diverged (a
#          `reviewed` member with no code on `accepted` is a HELD anomaly, warned +
#          left behind), then records membership + merged:"release" in ONE `heroku
#          run`. Stages stay `reviewed`.
#       4c. MERGE-FORWARD: make origin/release CONTAIN origin/main in every app
#          AND gem repo (a hotfix pushed straight to main must never be reverted
#          by the release). Merged in a detached workspace, never the primary,
#          BEFORE the gate — so the SHA the gate certifies is the SHA that
#          deploys — and BEFORE the gem publish, so gems publish the post-merge
#          tree. Aborts loudly on a conflict or a push that did not take. A
#          merge-forward commit is then carried onto `accepted` (a fast-forward).
#       4d. GEM MEMBERS — prepare publishes the FINAL x.y.z (tagged v<x.y.z>) only
#          after the pre-publish gate (every swept app's CI green on its promoted
#          tree, and the gem tip's own CI green), and
#          consumers lock it before the pre-QA gate, so the ship deploys the SHAs QA
#          gated with no re-lock (Release::GemFlow; docs/agents/system/gem-release-flow.md).
#          A red QA that changes the gem burns x.y.z: the next prepare allocates the
#          next patch. RELEASE_GEM_FLOW=candidate restores the older flow below, in
#          which prepare publishes a RELEASE CANDIDATE (x.y.z.rcN) and `ship` the final.
#          Preflight EVERY swept gem (fail-closed fetch, version bumped,
#          stranded-work guard, changelog rollable, a swept consumer declares it,
#          a readable RubyGems listing; then no stray, unshipped or burned lock in
#          any consumer: ANY failure aborts with nothing published), THEN publish each
#          candidate (reusing one tagged at the release tip) + commit each
#          consumer's Gemfile and lock bump onto origin/accepted and fast-forward
#          origin/release to it — BEFORE the gate and QA, so `release` never
#          carries a commit `accepted` lacks. The version commit carries
#          version_file + Gemfile.lock + the CHANGELOG rolled into the allocated
#          version.
#       5. PRE-QA GATE: run each app's registry `qa_test_cmd` (the integration +
#          e2e-smoke tier) on origin/release BEFORE deploying; a regression aborts
#          with eject guidance (`bin/release eject` the offender, keep the rest).
#       6. Deploy origin/release to QA (qa-server deploy → wait-for-boot /up
#          smoke → post_deploy hooks), every app CONCURRENTLY (run_qa_deploys), each
#          line prefixed [<repo>]; all join before the flip.
#       7. QA-GREEN → flip the swept members `reviewed → assembled`
#          (Release::Conductor.qa_green!; merged stays "release") + assemble the
#          RC. A QA failure leaves them `reviewed` — the next run self-heals.
#       8. DEVNET GAUNTLET (a release carrying turf-monster or turf-vault): on Turf's
#          deploy thread as soon as Turf QA boots (before the flip), run
#          Turf Monster's contest-rehearsal on QA unattended, check the settle's
#          token deltas, record devnet_gauntlet complete or fail (which `ship`
#          reads). A red run exits 4 with no Steffon handoff; a release that
#          already has one runs no second contest; `--skip-gauntlet` runs none.
#     `--task` narrows the sweep to the named slugs (operator curation). A named
#     `assembled` MEMBER of the active release is a RE-FREEZE: nothing is promoted or
#     swept for it, and the run re-gates, re-deploys QA and re-records qa_shas from
#     each repo's `release` tip (after a fix lands on `release`).
#
#   bin/release eject <task-slug> [--feedback "…"] [--prod] [--dry-run]
#     BLOCK-ON-REGRESSION: pull ONE offending task off the candidate (the pre-QA
#     gate caught it) — detaches it (release_slug + merged cleared) and blocks it
#     for rework with the feedback note, leaving the REST of the RC riding. Then
#     revert its merge commit on `release` (printed guidance) and re-run
#     `bin/release prepare`.
#
#   bin/release ship [--by NAME] [--mode ask|timed|auto|cleared] [--clearance "<Alex McRitchie's words>"] [--cleared-by NAME] [--prod] [--dry-run]
#     Steffon's production-deploy: promotes the QA-green (assembled) RC to production:
#     under the default final flow each gem is already live and every consumer locks
#     it, so the next three acts find nothing to do; under the candidate flow,
#     publish each gem's FINAL version (contents compared with the candidate QA ran,
#     then the served checksum confirmed), re-lock each consumer to it in a commit
#     of Gemfile + Gemfile.lock, read CI for that commit, then
#     ff main → release branch per repo, push origin (stamping each repo's members
#     `merged: "main"` — assembled+main = prod-in-flight), deploy to Heroku, smoke
#     /up, run any member's post_deploy_cmd on the PROD app (aborts on non-zero),
#     re-lock every live engine app the release did not carry to the final on its
#     `accepted` (in parallel, best-effort; the next full prepare carries each one
#     whose `accepted` holds only lock bumps, Release::LockOnlyConsumers),
#     stamp deployed_sha + flip to shipped (shipped+main = done).
#
#   bin/release rollback [<release>] [--mode ask|auto] [--by NAME] [--dry-run] [--yes]
#     Redeploy the previous shipped SHA of every app the release deployed (the
#     newest shipped release by default). A PLAN unless production authority is
#     given (--mode ask confirms; --mode auto or --yes proceeds). Refuses a release
#     whose shipped SHA adds db/migrate files the previous SHA lacks, naming them.
#     Moves no ref: main keeps the release's code. Records a `rollback` release
#     event and a red seal. Gems stay published. See `rollback` below.
#
#   bin/release cycle --clearance "<Alex McRitchie's words>" [--yes] [--wait-for-1password[=MINUTES]]
#     The whole release as ONE resumable command (bin/lib/release_cycle.rb): prepare →
#     QA verify (each QA app /up and / answer 200; a Turf release's devnet gauntlet on
#     the record for the Turf SHAs on QA) → ship --mode cleared → prod verify (/up and /,
#     and each app runs its frozen SHA) → archive. Enters at the board's
#     current stage, so a re-run resumes. Mints the agent token for prepare/archive and
#     the deployer token for ship (fresh per act), keeps the Mac awake, re-runs a step
#     once on a transient GitHub network failure or a stale-tree refusal, and re-runs
#     prepare once when ship refuses for a missing gauntlet. Refuses without
#     --clearance, and stands down (exit 10) when another session holds the claim.
#
#   bin/release archive [--prod] [--dry-run] [--yes]
#     The DevOps loop's CONCLUSION (shipped → archived): archive every shipped
#     task that ISN'T a member of the last shipped release (those members stay
#     `shipped` as the board's read-only "Last Release"), then reclaim the
#     merged/shipped feature worktrees. Idempotent — a re-run archives nothing
#     new and reclaims nothing left. --dry-run previews the archivable plan + the
#     worktree-reclaim list (the reclaim tool's own dry-run), mutating nothing.
#
#   bin/release retro [release-slug] [--worked "…"] [--friction "…"] [--followup "…"]
#                     [--file-tasks] [--yes] [--dry-run]
#     The post-ship "review & learn" step — completely NON-BLOCKING (archive does
#     not depend on it). Defaults to the current/most-recently-shipped release.
#     AUTO-GATHERS the release record (members + kinds, per-member submitted→shipped
#     cycle timing from TaskEvents, rework rounds, reviewers, recorded checks_run)
#     and PROMPTS a few judgment questions (what worked / what caused friction /
#     follow-ups). --worked/--friction/--followup (repeatable) supply answers from
#     args; --yes runs fully non-interactive (no TTY). WRITES a durable doc at
#     .agents/epics/retros/retro-<slug>.md (private). Follow-ups file into the TRIAGE INBOX
#     by default (`bin/triage file`, promoted to tasks only by the operator on
#     /triage); --file-tasks opens board tasks directly instead (explicit opt-in).
#     Writes NO agent-memory store — the doc (+ findings) is the record.
#     --dry-run previews the gathered record + doc path, writing nothing.
#
# Targets:
#   default        record ops run on PRODUCTION via `heroku run rails runner`
#                  (the board IS production). On a non-dry run `prepare` also fires
#                  a REAL `bin/qa-server deploy` and `ship` a REAL prod deploy —
#                  use --dry-run to preview safely.
#   --local        the OLD behavior: record ops run against the local db. That db
#                  is stale, so the board won't reflect production — dev/testing
#                  only.
#   --prod         accepted but a no-op (production is now the default).
#   --dry-run      print the plan; execute nothing
#
# The board is production, so record ops default to production. Git push to
# `heroku` always deploys prod (that IS the deploy), so `ship` asks to confirm
# first.

require "json"
require_relative "../app/models/release/gem_version"
require_relative "../app/models/release/changelog"
require "base64"
require "open3"
require "yaml"
require "tmpdir"
require "shellwords"
require "fileutils" # primary_checkout_lock_path mkdir_p's the fixed lock dir
require_relative "lib/release_step_timings"

# Pure release DECISION logic (adapter dispatch, hub-first ordering, gem
# publish/repin) lives in the unit-tested Release::ShipSequence +
# Release::GemfileRepin models so this CLI stays I/O-only. Both files are
# dependency-free Ruby (no Rails), so they load standalone here — keeping the
# string/version/ordering decisions in one tested place instead of mirrored in
# the shell. GemfileRepin first: ShipSequence references it at call time.
# Release::Cli holds the pure ARGV-parsing helpers (also Rails-free) the flag
# handling below routes through.
require_relative "../app/models/release/ladder"
require_relative "../app/models/release/accepted_certification"
require_relative "../app/models/release/gemfile_repin"
require_relative "../app/models/release/gem_candidate"
require_relative "../app/models/release/gem_flow"
require_relative "../app/models/release/lock_drift"
require_relative "../app/models/release/ship_sequence"
require_relative "../app/models/release/member_containment"
require_relative "../app/models/release/parallel_deploy"
require_relative "../app/models/release/devnet_gauntlet"
require_relative "../app/models/release/devnet_gauntlet_run"
require_relative "../app/models/release/engine_migration_install"
require_relative "../app/models/release/engine_consumers"
require_relative "../app/models/release/lock_only_consumers"
require_relative "../lib/app_catalog"
require_relative "../app/models/release/post_deploy"
require_relative "../app/models/release/merge_plan"
# SweepPlan is the pure per-task sweep partition (record onto the RC / held anomaly)
# behind prepare's self-healing sweep + merge, plus the batch-PR base assertion.
# Rails-free.
require_relative "../app/models/release/trains"
require_relative "../app/models/release/sweep_plan"
require_relative "../app/models/release/ship_in_flight" # prepare never sweeps onto a release being shipped
require_relative "../app/models/release/preflight" # every read-only refusal, before prepare's first write
# PromotePlan decides fast-forward or batch PR for the promote, the carry of
# `release` back onto `accepted`, and which branch a consumer lock bump lands on.
require_relative "../app/models/release/promote_plan"
require_relative "../app/models/release/artifact_commit"
require_relative "../app/models/release/retro" # retro_docs_dir: Release::Retro.private_dir
require_relative "../app/models/release/cli"
# Production authority (`ship --mode ask|timed|auto|cleared`) and the operator windows
# it reads its default and its length from — both Rails-free, like Cli.
require_relative "../app/models/devops/windows"
require_relative "lib/ship_authority"
require_relative "lib/projects_root"
require_relative "lib/local_services"
require_relative "lib/bounded_command" # the record-op deadline (run_record_op)
require_relative "lib/one_password_wait" # --wait-for-1password, and OpMeter for the hang hint
require_relative "lib/gem_served_wait" # publish → lock-push wait (GemServedWait)
require_relative "lib/ship_pr_access" # ship preflight: repos the ship identity cannot read PRs in
require_relative "lib/static_cloudflare" # the static_cloudflare prod_deploy strategy
# `status` prints PROGRAM DRIFT: on-chain programs behind their source (program_drift_report).
require_relative "lib/program_drift"
# Every command a refusal here hands the operator comes through the one remedy helper.
require_relative "lib/remedy"
# The qa-release prepare moment card (docs/agents/modules/dream.md, "Moment cards").
require_relative "lib/dream_bank"
RELEASE_SELF_CMD = Remedy.command("release", __dir__).freeze
RELEASE_TASK_CMD = Remedy.command("task", __dir__).freeze
# Sizes how long a gate holds a PENDING CI verdict from the workflows that produce it
# (task gem-gate-outwaits-consumer-ci). Pure and Rails-free; see ci_poll_budget_for.
require_relative "lib/ci_poll_budget"
# A red release CI verdict: stop and record it (`ci_red`), or the one named infra
# re-run (bundler's gem-resolution error, the RubyGems CDN race). Pure; see poll_ci_verdict.
require_relative "lib/ci_rerun"
# CleanCheck is the pure verdict behind the `deploy-with-task` clean-LADDER GUARD
# (`bin/release status --clean-only`): given BOTH rungs the expedite walks — work
# riding `release` (board + release-ahead-of-main git count) and work parked on
# `accepted` (board + accepted-ahead-of-release git count) — it decides clean vs
# dirty and builds the refusal + `full-cycle` offer. Rails-free → unit-tested.
require_relative "../app/models/release/clean_check"
require_relative "../app/models/release/gh_failure"
# The retry POLICY for a cheap, idempotent `gh` READ: a credential-class failure
# re-mints and retries at once, everything else keeps the bounded sleep-retry. It
# reads GhFailure's classifier, so it loads after it. Rails-free → unit-tested.
require_relative "../app/models/release/gh_read_retry"
# ONE producer for the `bin/qa-server deploy` command line — printed both as the
# step that runs it and as the remedy an operator re-runs, which is how the remedy
# lost its `--yes`. Rails-free → unit-tested.
require_relative "../app/models/release/qa_deploy_command"
require_relative "../app/models/release/runner_gem_wait"
# The mint-once-and-retry recovery this lane's gh calls ride (bin/lib/ci_status.rb
# already requires it for the CI reads; named here because dispatch_and_watch is
# now a first-class caller and a transitive require is not a dependency).
require_relative "lib/gh_auth_retry"
# StaleTreeCheck is the pure verdict behind prepare's STALE-TREE GATE (step 3b):
# AFTER the accepted→release promote it asserts that every three-rung repo in the
# candidate's deploy plan has `release` carrying `accepted`, and builds the
# refusal + the filled-in recovery when one does not. It reuses CleanCheck's rung
# comparison (so the two guards can never disagree about "which repos are ahead"),
# so it loads AFTER it. Rails-free → unit-tested.
require_relative "../app/models/release/merge_subject"
require_relative "../app/models/release/stale_tree_check"
# SmokeSeal builds the post-ship 🟢/🔴 verdict + the EXACT rollback guidance the
# red-seal alert prints (step 5c). Rails-free, so the alert comes from the SAME
# source the notes/board read on prod.
require_relative "../app/models/release/smoke_seal"
# RollbackPlan is the pure plan behind `bin/release rollback`: the previous shipped SHA
# per app, the redeploy per strategy, and every refusal (schema ahead, a later
# release, no prior SHA). Rails-free.
require_relative "../app/models/release/rollback_plan"
# ProdSmoke resolves the prod base URL for the seal smoke (bin/prod-smoke shares it).
require_relative "../app/models/release/prod_smoke"
# SealRetry is the seal's ONE caller-side boot-window retry (step 5c): first
# failure waits ~30s, retries once; only a persisting failure seals red.
# Caller-side so bin/prod-smoke stays single-shot. Rails-free → unit-tested.
require_relative "../app/models/release/seal_retry"
# SealRun composes that retry with SmokeSeal into the recorded verdict (+ the
# summary's retry note), so step 5c's behavior is testable on real objects.
require_relative "../app/models/release/seal_run"
# SealTree decides WHERE the seal runs (the ship workspace at the frozen SHA, never
# the primary) and when it is UNSEALED rather than red (rel-20260925-3b1f5c).
require_relative "../app/models/release/seal_tree"
# GateRuby pins the SHIP WORKSPACE's own commands (bundle check/install, the DB
# probe, db:test:prepare, and a repo_script deploy's pre-prod suite) to CI's ruby
# (mise 3.3.11) so a host whose shell `ruby` is brew's ruby@3.3 doesn't diverge
# from CI — they run with mise's ruby bin dir leading PATH, so `env ruby` == CI's
# ruby. No release GATE runs a suite any more (G3 and G4 read CI's verdict for the
# tree); the workspace serves the gem build and the repo_script deploys.
# Rails-free → unit + integration tested.
require_relative "../app/models/release/gate_ruby"
require_relative "../app/models/release/gate_env"
require_relative "../app/models/release/gate_workspace"
# Deploy-side usage capture: read the conductor's LOCAL session transcript and
# diff it against the per-(session, slug) baseline (shared verbatim with bin/task
# + bin/reviewer-select) so reviewed→assembled / assembled→shipped flips carry
# the model/token/cost the agent actually burned. Plain Ruby (no Rails).
require_relative "../lib/agent_session_usage"
require_relative "../lib/task_usage_baseline"
require_relative "../lib/task_usage_sandbox"
require_relative "lib/session_identity"
# The regenerable-artifact sweep's summary contract — `archive` drives
# bin/clean-artifacts as a step and parses its tagged JSON line for the Exit Seam.
require_relative "lib/artifact_sweep"
# The frozen-doc retirement's summary contract — `archive` drives
# bin/archive-docs as a step and parses its tagged JSON line for the Exit Seam.
# Also its FAILURE contract (DocsArchive.failure_report): the sweep's non-zero exit
# is one bit with several causes, so the beat reports what actually failed.
require_relative "lib/docs_archive"
# The two pruners' summary contracts — `archive` drives bin/prune-session-markers
# and bin/prune-branches as steps and parses their tagged JSON lines.
require_relative "lib/marker_prune"
require_relative "lib/branch_prune"
# Repo NAME → checkout DIRECTORY. The registry's hyphenated name is not always the
# directory on disk: studio-engine's consumer-ci checks each consumer out at its
# UNDERSCORED matrix label, so `repo_path` looks for the checkout instead of
# assuming its name. See bin/lib/repo_checkout.rb.
require_relative "lib/repo_checkout"
# The per-RELEASE conductor claim (release-conductor-claims) — the assembler
# (prepare) and deployer (ship) locks, on the release record now, spoken over the
# fast HTTP AgentApi. Loaded for its exit-code constants (STOOD_DOWN/OK); the CLI's
# own `$PROGRAM_NAME == __FILE__` guard keeps a plain `require` from dispatching.
require_relative "lib/release_claim_cli"
# The shared lease math (ClaimLease) — only the TTL constant, for the stand-down copy.
require_relative "../lib/claim_lease"
# GitHub CI's verdict for a COMMIT — the same source bin/dor-check reads for a PR,
# asked about the release-tip SHA the pre-QA/ship gate certifies (CiStatus.for_sha).
# Since DevOps v2 Phase 3 CI IS the G3/G4 verdict (ci_pass?), not a cross-check.
require_relative "lib/ci_status"
# The SHARED argument guard (bin/lib/cli_arg_guard.rb) — help from ANY position
# exits without acting, and an argument no subcommand accounts for REFUSES rather
# than being silently dropped into a promote. The dictionary it reads lives in
# Release::Cli::COMMANDS, beside the parsers that consume those same flags.
require_relative "lib/cli_arg_guard"
# The LOCAL presence claim a sweep/ship publishes beside the board claim it already
# takes. The board claim answers "is a release live" REMOTELY; this answers "is this
# machine saturated" LOCALLY, and only the second decides whether a peer may launch a
# suite. Slice 4 of docs/agents/system/agent-presence.md.
require_relative "lib/release_presence"
require_relative "lib/release_cycle" # `bin/release cycle`: the whole release, resumable
require_relative "lib/qa_on_merge" # `bin/release qa-on-merge`: a reviewed merge starts a QA release
require_relative "lib/release_announce" # `bin/release announce`: smoke production, then post the release on Slack

APP = "mcritchie-studio"
HEROKU_REMOTE = "heroku"

# THE HUB CHECKOUT this script runs from, and its bin/. Every hub tool bin/release
# spawns is named through hub_bin, never as a bare "bin/<tool>": a bare path is
# resolved against the CALLER's cwd, so a prepare run from /Users/alex/projects
# failed all three QA deploys with ENOENT ("could not run bin/qa-server: No such
# file or directory", rel-20261110-208612). A "bin/<tool>" that runs with chdir: a
# repo's own checkout (bin/rails, bin/bundle) is that repo's binstub and stays
# relative. The --local conductor's `rails runner` is the one hub tool that needs a
# full Rails app, which the fixed-path tooling install is not, so it names the hub
# CHECKOUT (repo_path(APP)) instead. test/lib/release_hub_bin_paths_test.rb holds
# the class.
HUB_ROOT = File.expand_path("..", __dir__).freeze

def hub_bin(name) = File.join(HUB_ROOT, "bin", name)

# The self-narration CLI this deploy lane opens+closes role activities through.
# Same bin the session narrates with — which the capture hook drops from raw
# actions, so only the resulting activity shows on the heartbeat.
AGENT_ACTIVITY = File.expand_path("agent-activity", __dir__)

# The persistent per-repo integration branch (same name in every repo). Mirrors
# Release::BRANCH on the record side — feature PRs merge into it, QA deploys from
# it, ship fast-forwards it into main.
RELEASE_BRANCH = "release"

# The accepted-ladder's first rung (same name in every repo). Review MERGES each
# feat PR into `accepted` (the board derives merged:"accepted"); the sweep then promotes ALL
# of `accepted` onto `release` per repo: a fast-forward when `release` is contained in
# `accepted`, the batch PR only when it has diverged (promote_accepted_to_release!, which
# uses this as the batch PR's `--head`). KEPT — that head needs the branch name.
# (Phase 3 Slice 4 retired the release→accepted base-retarget stopgap that used to
# live here; Phase 4 deleted its last remnant.)
ACCEPTED_BRANCH = "accepted"
# How far back down accepted's history to look for a shipped tree when explaining a
# refused advance (tree_absorbed_by_accepted?). The absorbed commit sits a few merges
# back on a live ladder; the bound keeps the read cheap on a deep repo.
ACCEPTED_TREE_SCAN = 200

# The pause between per-task board flips in a BATCH (ship's member flips, archive's
# task-by-task sweep). Purely an operator-facing cadence: each flip is its own commit
# and its own /deployments broadcast, so this is the interval at which a watching
# operator sees the cards move, one after another, down the column. Half a second
# reads as a flow; the batch used to land as a single frame's worth of vanishing cards.
#
# It MIRRORS Release::BOARD_FLIP_CADENCE rather than reading it: the value is
# interpolated into a payload that runs on the DEPLOYED code (heroku run), and a live
# prod that predates the constant would NameError on the ship it is running.
BOARD_FLIP_CADENCE = 0.8

# The producer/consumer repo registry (config/release_repos.yml) — tells the CLI
# which members are gems (published producer-first, no app branch) vs apps. Same
# single source of truth Release::Repos reads on the record side.
# The gem CI map, shared with GithubWorkflowRun::GEM_CI_WORKFLOWS — see
# lib/gem_ci_workflows.rb for why the list lives there rather than on the model.
require_relative "../lib/gem_ci_workflows"

RELEASE_REPOS =
  begin
    YAML.load_file(File.expand_path("../config/release_repos.yml", __dir__)) || {}
  rescue StandardError
    {}
  end

# Every ecosystem repo — gems, apps, AND this hub — is checked out as a SIBLING
# at the projects root. Its DIRECTORY NAME, however, is not guaranteed to be its
# registry name (see repo_path below): studio-engine's consumer lane checks each
# consumer out under the underscored matrix label. `repo_path` resolves that sibling
# path .worktrees-aware, so paths resolve whether bin/release runs from a primary
# checkout (…/projects/mcritchie-studio/bin) or (defensively) a worktree
# (…/projects/mcritchie-studio/.worktrees/<wt>/bin). Mirrors bin/qa-server's
# default_projects_dir, which climbs out of .worktrees to the real projects root.
#
# `projects_root` is pure given its app_root argument (so it's unit-testable for
# both checkout shapes); it defaults to this script's own app root. A PROJECTS_DIR
# env override wins (mirrors bin/qa-server) so a non-default checkout layout can
# point the sibling-repo resolution at the right root.
#
# The climb itself is ProjectsRoot's (bin/lib/projects_root.rb), the one resolver the
# whole bin/ stack shares. This used to carry its own copy, which knew the primary and
# the .worktrees layouts but not the FIXED-PATH TOOLING install
# (<projects>/.agents/tooling/<sha>/, bin/install-agent-docs): run from there it
# resolved <projects>/.agents/tooling as the projects root, so every sibling repo, the
# release lock dir and the task-usage store pointed at directories that do not exist —
# and a release run from the fixed path could not see one run from the hub.
def projects_root(app_root = File.expand_path("..", __dir__))
  return File.expand_path(ENV["PROJECTS_DIR"]) if ENV["PROJECTS_DIR"].to_s != ""

  ProjectsRoot.default_projects_dir(app_root)
end

# The sibling CHECKOUT PATH for any ecosystem repo (a gem, an app, or the hub).
#
# It RESOLVES the directory rather than naming it. `File.join(projects_root, repo)`
# was right for every layout the operator's machine has, and wrong for the one CI
# uses: studio-engine's consumer-ci checks each consumer out at
# `path: ${{ matrix.consumer }}` — the UNDERSCORED label (`mcritchie_studio`) — so
# the hyphenated registry name pointed at nothing, `bin/archive-docs --repo=` was
# handed the miss, and `git -C` raised DocsArchive::CommandFailed. RepoCheckout
# tries the canonical spelling FIRST and falls back to the canonical name when no
# spelling is on disk, so both the projects-root layout and a genuinely absent
# sibling behave exactly as before.
def repo_path(repo)
  RepoCheckout.resolve(projects_root, repo)
end

# Every registered ecosystem repo — gems AND apps — from the release registry.
# The set `init` seeds the persistent `release` branch in.
def release_repo_slugs
  Release::Ladder.sweepable(RELEASE_REPOS)
end

# A gem's declared version, read locally from its version_file. The authoritative
# read at publish time (member_plan's version can be nil when run via `--prod`,
# where the sibling repo isn't checked out). Returns "" if it can't be resolved.
def gem_version_local(repo)
  meta = RELEASE_REPOS.dig("gems", repo) || {}
  version_file = meta["version_file"].to_s
  return "" if version_file.empty?

  path = File.join(repo_path(repo), version_file)
  return "" unless File.exist?(path)

  File.read(path)[/version\s*=\s*["']([\w.\-]+)["']/i, 1].to_s
end

# URLs come from the QA registry (config/qa_environments.yml) — single source of
# truth, so the CLI doesn't drift from the deploy config. Load the FULL map so
# the per-repo prepare loop can report each app's QA review URL (keyed by the
# qa-server app), not just the hub's.
QA_ENVIRONMENTS =
  begin
    YAML.load_file(File.expand_path("../config/qa_environments.yml", __dir__))
        .fetch("qa_environments", {})
  rescue StandardError
    {}
  end
QA_REGISTRY = QA_ENVIRONMENTS[APP] || {}
PROD_URL = QA_REGISTRY["production_url"] || "https://mcritchie.studio"

# The QA review URL for a qa-server app key (the group's `qa_app`). "" when the
# app isn't registered — the summary just omits a link and falls back to the key.
def qa_url_for(app)
  (QA_ENVIRONMENTS[app] || {})["qa_url"].to_s
end

# Whether an app is registered in config/qa_environments.yml — i.e. has a QA
# target to deploy to. A repo can be a registered app in release_repos.yml yet
# have NO QA env (tax-studio); prepare warns + skips its QA deploy
# rather than aborting the whole release. (validate_members! already aborts on a
# fully-unknown repo; this is the softer "registered app, no QA env" case.)
def qa_registered?(app)
  QA_ENVIRONMENTS.key?(app.to_s)
end

# The command line as typed, kept before the global flags below consume it: the
# --wait-for-1password supervisor re-runs the step with exactly this line, minus
# its own flag (bin/lib/one_password_wait.rb).
RELEASE_ARGV = ARGV.dup.freeze
DRY = Release::Cli.take_flag(ARGV, "--dry-run")
# Production is the DEFAULT target now (the board IS production) — pass --local to
# opt into the old, stale-local-db behavior. `--prod` is still consumed so the old
# flag stays a harmless no-op.
Release::Cli.take_flag(ARGV, "--prod")
PROD = !Release::Cli.take_flag(ARGV, "--local")
ASSUME_YES = Release::Cli.take_flag(ARGV, "--yes")
# THE RELEASE TRAIN this run drives (release-trains-design.md §2). Global like the
# flags above: consumed at load, before the argument guard reads the line. Absent →
# the hub, and every snippet this CLI sends the board is then exactly what it sent
# before trains existed (rel_current & co. render the bare `Release.current`). A bare
# or unknown `--train` is refused at dispatch (TRAIN_ERROR), never read as the hub.
RELEASE_TRAINS =
  begin
    Release::Trains.config
  rescue StandardError => e
    TRAINS_CONFIG_ERROR = "config/release_trains.yml is unreadable (#{e.message})"
    {}
  end
TRAIN, TRAIN_ERROR = Release::Trains.take_flag(ARGV, RELEASE_TRAINS)
# The FIRST-CLASS override for a ship test gate the operator believes is a false
# negative. It replaces the old registry-blanking trick, which silently DISARMED
# the gate; this one demands `--reason`, confirms, and records a RED gate SOP. See
# test_gate.
SKIP_TEST_GATE = Release::Cli.take_flag(ARGV, "--skip-test-gate")
# OPT-IN: prepare and ship wait out a hung 1Password and resume the step
# (bin/lib/one_password_wait.rb). Global like the flags above, so the argument
# guard never sees it; any other subcommand refuses it at dispatch.
WAIT_FOR_1PASSWORD, WAIT_FOR_1PASSWORD_ERROR =
  begin
    [OnePasswordWait.take!(ARGV), nil]
  rescue OnePasswordWait::BadMinutes => e
    [nil, e.message]
  end

# THE ARGUMENT GUARD — runs before the dispatcher can reach a single subcommand.
#
# Until 2026-08-31 this CLI accounted for no argument it did not recognise. The
# BARE form was safe by accident: `bin/release --help` shifts "--help", matches no
# `when`, and prints usage. But in SUBCOMMAND position the same flag vanished —
#
#     bin/release prepare --yes --help
#
# shifted "prepare", dispatched, and every parser downstream (take_flag,
# opt_value, opt_values) consumed only the flags it knew, so `--help` matched
# nothing and the REAL sweep ran: `accepted` promoted onto `release` in every
# repo, batch PRs merged, membership written to the PRODUCTION board, QA deployed
# — with ASSUME_YES set, so no prompt stood in the way. `ship` is a rung worse
# still: it pushes `main` and publishes gems, and a RubyGems version can never be
# re-pushed.
#
# The same defect class cost this ecosystem four times before (PR #974, PR #980,
# bin/devops-shift, bin/archive-docs) and each fix was private, so the next script
# inherited nothing. This one is not private: it is the SHARED guard, reading the
# SHARED dictionary in Release::Cli::COMMANDS.
#
# INJECTABLE (out:/err:/exiter:) so the verdict for every subcommand can be proven
# in a unit test WITHOUT running a release. That is not a nicety — the thing under
# test is a command that promotes branches and publishes software when probed, so
# "just run it and see" is the one experiment that must never be performed.
def guard_argv!(argv = ARGV, out: $stdout, err: $stderr, exiter: nil)
  spec = Release::Cli.guard_args(argv.first)
  # Not a subcommand at all (a bare `--help`, a typo, an empty line): fall through
  # to the dispatcher's `else`, which prints usage and exits 1 exactly as before.
  return nil unless spec

  CliArgGuard.guard!(argv.drop(1), out: out, err: err, exiter: exiter, **spec)
end

def abort!(msg) = abort("✗ #{msg}#{op_hang_hint}")

# THE MISLEADING-401 GUARD (release-survives-1password-hang). When 1Password
# hangs, the read that hung is usually a child's (gh-token under git's credential
# helper, bin/secret), and what reaches this process is that child's next error:
# a GitHub 401, an exit 9. Every bounded `op` attempt that runs out is logged as
# `timeout` in .agents/op-reads.log by whichever process made it, so an abort
# during prepare/ship/archive checks that log for timeouts since the run began and,
# when there are any, names the real cause under the reported one. "" otherwise,
# and always "" outside a real dispatch ($release_started_at unset).
def op_hang_hint
  return "" unless $release_started_at

  count = OpMeter.timeouts_since($release_started_at)
  return "" if count.zero?

  "\n✗ #{OpMeter::HUNG_LINE} (#{count} `op` attempt#{'s' unless count == 1} timed out during this run; " \
    "`bin/op-reads` lists them. The failure above may be that, not what it says.)"
end

# `bin/release prepare|ship --wait-for-1password[=MINUTES]`: run the step as a
# child and, when it fails on a hung 1Password, wait for it and run it again.
def supervise_for_1password!(step)
  unless %w[prepare ship].include?(step)
    abort!("#{OnePasswordWait::FLAG} applies to `bin/release prepare` and `bin/release ship` only. Nothing ran.")
  end

  child = RELEASE_ARGV.reject { |a| a == OnePasswordWait::FLAG || a.start_with?("#{OnePasswordWait::FLAG}=") }
  say("#{OnePasswordWait::FLAG}: running `bin/release #{child.join(' ')}`; if 1Password stops answering, " \
      "waiting up to #{WAIT_FOR_1PASSWORD} minutes for it and resuming.")
  OnePasswordWait.supervise(step: step, minutes: WAIT_FOR_1PASSWORD, run_step: -> { run_release_child(child) })
end

# The step, as a child on this terminal (same process group, so a ship's confirm
# prompt and Ctrl-C both reach it). Its exit status, or 128+signal.
def run_release_child(argv)
  pid = Process.spawn(RbConfig.ruby, File.expand_path(__FILE__), *argv)
  _, status = Process.wait2(pid)
  status.exitstatus || (128 + status.termsig.to_i)
rescue Interrupt
  # The child shares the terminal's group and took the same Ctrl-C: let it finish.
  Process.wait2(pid) if pid
  raise
end
def say(msg) = puts(msg)

# A discrete deploy operation: printed to the release log AND — inside a role span
# (prepare/ship) — self-reported as ONE AgentAction so the Remote deploy span shows
# genuine rows. bin/release's real work runs as SUBPROCESSES of a single Bash tool
# call, invisible to the PostToolUse capture hook, so without this the span reads
# "No raw actions attributed". Gated on $role_span_open so steps OUTSIDE a span
# (status/merge reads) don't spawn a report with nothing to attribute to.
def step(msg)
  puts("→ #{msg}")
  agent_action(msg) if $role_span_open
end

# THE ACT'S STEP CLOCK (bin/lib/release_step_timings.rb, task release-sub-hour-pipeline).
# time_step opens a phase; the first call also arranges the at_exit report, so an act
# that aborts mid-phase still prints what it spent where. A dry run times nothing.
def step_clock = ($step_clock ||= ReleaseStepTimings::Clock.new)

def time_step(name, release: nil)
  return if DRY

  unless $step_clock_reporting
    $step_clock_reporting = true
    at_exit { report_step_timings }
  end
  $step_clock_release = release.to_s unless release.to_s.empty?
  step_clock.mark(name)
end

# Prints the act's two timing lines and RECORDS them: one JSON line appended to
# <release results dir>/steps.jsonl ({release, steps, at}), the same dir the cycle's
# RESULT summary lands in, so a prepare or ship run on its own leaves its durations too,
# and one `step_timings` ReleaseEvent on the board (record_step_timings_event).
def report_step_timings
  return if $step_clock_reported || !$step_clock&.any?

  $step_clock_reported = true
  $step_clock.close
  puts($step_clock.human_line)
  puts($step_clock.machine_line)
  $stdout.flush
  record_step_timings($step_clock.seconds)
  record_step_timings_event($step_clock.seconds, $step_clock.human_line)
rescue StandardError
  nil
end

# THE BOARD COPY (task devops-sub-hour-follow-ups). steps.jsonl lives on the machine
# that ran the act; the board is where /deployments and the next session look. So the
# act's durations also land as ONE `step_timings` ReleaseEvent on its release
# (status completed, source conductor): metadata {act, steps: {phase => seconds}}
# and the human line as its message. It stamps no stage
# (Release::EVENT_STAGE_STAMPS has no row for it). Best-effort, like the file:
# record_release_event warns and continues on a board fault, so timing can never fail
# an act. An act that never named its release (a prepare that found nothing to sweep)
# records the file line only.
STEP_TIMINGS_EVENT = "step_timings"

def record_step_timings_event(seconds, human_line)
  release = $step_clock_release.to_s
  return if DRY || release.empty? || seconds.empty?

  act = ($release_act || seconds.keys.first).to_s
  at = Time.now.utc.iso8601
  record_release_event(release, STEP_TIMINGS_EVENT, "completed",
                       message: human_line, metadata: { "act" => act, "steps" => seconds },
                       idempotency_key: "#{release}:#{STEP_TIMINGS_EVENT}:#{act}:#{at}")
end

def record_step_timings(seconds)
  dir = release_results_dir
  FileUtils.mkdir_p(dir)
  File.open(File.join(dir, "steps.jsonl"), "a") do |f|
    f.puts(JSON.generate("release" => $step_clock_release, "steps" => seconds, "at" => Time.now.utc.iso8601))
  end
rescue StandardError
  nil
end

# Loud banner printed at the top of prepare/ship when --local opted out of the
# production board. The local db is stale, so a release run against it won't
# reflect production — only useful for dev/testing.
def warn_local!
  return if PROD

  say("⚠ --local: record ops run against the STALE local DB — the board won't reflect production; use the default for real releases.")
end

# THE COMMAND DEADLINES. Every subprocess on the release path runs through
# BoundedCommand: a deadline, then SIGKILL to the child's whole process group.
# Open3 and system() have no deadline, Timeout.timeout raises into this thread
# and leaves the child running, and an `alarm`/SIGALRM bound is no bound at all
# for `op`, which ignores SIGALRM (observed 2026-10-27). Three bounds, each a
# positive number of seconds from the environment or its default:
#
#   RELEASE_COMMAND_DEADLINE     (3600) a working step: a push, a bundle, a suite,
#                                a gem build or push, a deploy script.
#   RELEASE_READ_DEADLINE        (300)  a read: git_capture, a gh view or list, a
#                                git show, a heroku releases list.
#   RELEASE_POST_DEPLOY_DEADLINE (1800) one post_deploy `heroku run` (a backfill
#                                can run long; a hung client must not run forever).
#
# RELEASE_RECORD_OP_DEADLINE (300, run_record_op) bounds a board record op, and
# RELEASE_ARCHIVE_STEP_DEADLINE (archive_step_deadline) the archive's steps.
COMMAND_DEADLINE_ENV = "RELEASE_COMMAND_DEADLINE"
COMMAND_DEFAULT_DEADLINE = 3600
READ_DEADLINE_ENV = "RELEASE_READ_DEADLINE"
READ_DEFAULT_DEADLINE = 300
POST_DEPLOY_DEADLINE_ENV = "RELEASE_POST_DEPLOY_DEADLINE"
POST_DEPLOY_DEFAULT_DEADLINE = 1800

# Seconds from ENV[name] when it is a positive number, else the default.
def env_deadline(name, default)
  value = Float(ENV[name].to_s, exception: false)
  value&.positive? ? value : default
end

def command_deadline = env_deadline(COMMAND_DEADLINE_ENV, COMMAND_DEFAULT_DEADLINE)
def read_deadline = env_deadline(READ_DEADLINE_ENV, READ_DEFAULT_DEADLINE)
def post_deploy_deadline = env_deadline(POST_DEPLOY_DEADLINE_ENV, POST_DEPLOY_DEFAULT_DEADLINE)

# The line a killed command leaves behind: it names the command, the bound and
# the variable that sets it, so a kill never reads as the command's own failure.
def deadline_kill_line(argv, deadline, env_name)
  name = Array(argv).reject { |a| a.is_a?(Hash) }.first(3).join(" ")
  "✗ `#{name}` gave no answer within #{deadline.round}s and was killed with its process group " \
    "(#{env_name} sets the bound)"
end

# Open3.capture2e, bounded: [stdout+stderr, BoundedCommand::Result]. The result
# answers success?/exitstatus like the Process::Status it replaces. `env:` is the
# child's overlay (a nil value unsets the key). Raises SystemCallError when the
# binary cannot start, exactly as Open3 did.
def bounded_capture2e(*argv, deadline: read_deadline, deadline_env: READ_DEADLINE_ENV, env: nil, **opts)
  out, result = BoundedCommand.capture2e(env || {}, *argv, deadline: deadline, **opts)
  out = "#{out}#{out.end_with?("\n") || out.empty? ? '' : "\n"}#{deadline_kill_line(argv, deadline, deadline_env)}\n" if result.timed_out?
  [out, result]
end

# Open3.capture3, bounded: [stdout, stderr, BoundedCommand::Result].
def bounded_capture3(*argv, deadline: read_deadline, deadline_env: READ_DEADLINE_ENV, env: nil, **opts)
  out, err, result = BoundedCommand.capture3(env || {}, *argv, deadline: deadline, **opts)
  err = "#{err}#{deadline_kill_line(argv, deadline, deadline_env)}\n" if result.timed_out?
  [out, err, result]
end

# Run a shell command. In dry-run, print it and skip. `chdir:` runs it in
# another directory (used for gem-repo builds/tags). `env:` is an optional
# environment overlay merged into the child — the ship workspace passes it so the
# spawned bundle/probe/deploy-suite resolve `env ruby` to mise, see NO agent
# session, and boot against the workspace's private test DB (see gate_env /
# Release::GateEnv). A nil
# VALUE in that overlay UNSETS the key in the child (Process.spawn semantics) —
# that is how the session scrub reaches every grandchild the suite spawns. A
# blank/nil overlay leaves the argv exactly as-is. Returns [stdout, ok?].
#
# BOUNDED. The child runs under BoundedCommand with `deadline:` (default
# command_deadline) and is killed with its whole process group when it passes,
# which reads as a failure (ok false) with a line saying so. An uncaptured child
# streams stdout+stderr through $stdout as it arrives: inside a parallel deploy
# that is the prefixing writer (Release::ParallelDeploy), which line-buffers per
# thread, so a satellite's lines still arrive whole and tagged.
def sh(*cmd, capture: false, chdir: nil, env: nil, deadline: nil, deadline_env: nil)
  printable = "#{chdir ? "(cd #{chdir}) " : ''}#{cmd.join(' ')}"
  if DRY
    puts "  [dry-run] #{printable}"
    return ["", true]
  end
  opts = chdir ? { chdir: chdir } : {}
  deadline_env ||= COMMAND_DEADLINE_ENV
  deadline ||= command_deadline
  if capture
    out, result = bounded_capture2e(*cmd, deadline: deadline, deadline_env: deadline_env, env: env, **opts)
    [out, result.success?]
  else
    # stdin is /dev/null, as in capture2e: the child runs in its own process group,
    # so a read of a terminal stops it on SIGTTIN until the deadline kill. A prompt
    # (an OTP, a credential) now fails at once instead of hanging silently.
    begin
      result = BoundedCommand.run(env || {}, cmd, deadline: deadline, pgroup: true, stream: $stdout,
                                                  err: [:child, :out], in: File::NULL, **opts)
    rescue SystemCallError => e
      say("  could not run #{cmd.first}: #{e.message}")
      return ["", false]
    end
    say("  #{deadline_kill_line(cmd, deadline, deadline_env)}") if result.timed_out?
    ["", result.success?]
  end
end

# Dispatch a GitHub Actions workflow (`gh workflow run`) and WATCH it to
# completion; returns true iff the run concluded SUCCESSFULLY. The DevOps v2
# Phase-2 deploy mechanic for the hub: prepare fires qa-deploy.yml, ship fires
# prod-deploy.yml. The `production` Environment's required-reviewer approval was
# REMOVED (2026-07-20), so a prod run now deploys straight through with no pause;
# the watch still HOLDS on any live status (see run_concluded_success?) should a
# deployment-protection gate ever be re-added. DRY short-circuits before any `gh`.
#
# FINDING THE RUN ID is the one subtlety. `gh workflow run` prints nothing that
# identifies the run it created, and `gh run list --limit 1` alone is a trap: a
# PRIOR concluded run of the same workflow (prod deploys repeat, so one usually
# exists) is the newest until ours registers, and watching THAT would read a
# stale verdict → a false-green deploy. GitHub run ids increase monotonically, so
# we snapshot the newest id BEFORE dispatch and poll (the run takes a couple
# seconds to register) until a run with a STRICTLY GREATER id appears — that run
# is unambiguously ours (Release::ShipSequence.new_run_id owns that pure choice).
#
# FAILS CLOSED on a gh that won't answer. A run-list read answers nil on a `gh run
# list` FAILURE (distinct from 0 = "no runs exist yet"): a transient failure of
# the PRE-dispatch snapshot must NOT read as before_id=0, or the poll could latch
# a pre-existing run. So we retry the snapshot, ABORT if it never answers, and in
# the poll SKIP a nil read rather than compare it.
#
# THREE OUTCOMES, not two — and the third is why this method aborts as well as
# returns. `true`/`false` answer "did the run we created conclude green?", which
# presumes a run was created at all. A dispatch that GitHub accepts and then
# silently drops produces no run, and folding that into `false` made a
# never-deployed app read as a boot failure downstream (see the abort below). So:
#   * true   — a run appeared and concluded successfully.
#   * false  — a run appeared (or gh could not be baselined) and did not go green;
#              the caller decides what that means for its lane.
#   * ABORT  — no run was found for the dispatch. Never a return value, because
#              there is no honest deploy verdict to report and every downstream
#              reading of `false` would describe the wrong system. TWO messages,
#              because "no run found" has two causes and they are OPPOSITE facts:
#              GitHub answered and holds no run (the deploy did not run), or GitHub
#              never answered at all (nothing is known). See the abort below.
def dispatch_and_watch(workflow, inputs = {}, chdir: nil)
  return true if DRY

  # THE SNAPSHOT RETRIES BY CAUSE, not by clock (Release::GhReadRetry). This loop
  # used to be five reads three seconds apart, each re-running the same command
  # with the same environment — which cleared neither measured instance
  # (rel-20260922-7210bd, rel-20260922-a299ae), because the cause was the one thing
  # a sleep cannot fix: bin/release inherits GH_TOKEN from the shell that launched
  # it, App installation tokens live ~1h BY DESIGN, and a sweep outlives one. A
  # credential-class refusal now re-mints and retries AT ONCE; everything else
  # keeps the bounded sleep-retry, which is the class a sleep can clear.
  # The minter is CiStatus's (mint_held_gh_token), not a bare GhAuthRetry.mint, so
  # the token it recovers is held, aged and re-minted for the dispatch and the watch.
  snapshot = Release::GhReadRetry.call(sleeper: ->(s) { sleep s }, minter: -> { mint_held_gh_token }) do |token|
    run_list_read(workflow, chdir: chdir, token: token)
  end
  # Carry the recovered credential to the REST of the lane — the dispatch and the
  # watch ride the same dead token otherwise (see $gh_lane_token).
  $gh_lane_token = snapshot.token if snapshot.token
  say("  ↻ #{workflow}: the ambient GitHub credential was refused — re-minted and retried.") if snapshot.reminted?
  before_id = snapshot.ok? ? snapshot.out.strip.to_i : nil
  if before_id.nil?
    # SAY IT, don't just return, and SAY WHAT GH SAID. These snapshot reads are
    # `capture: true`, so gh's own error is swallowed and the bare `return false`
    # reached the operator only as prepare's "never returned /up 200" — a BOOT
    # verdict about an app this method never dispatched to. The abort further down
    # fixed that for one cause of a missing run; this line covers the cause that
    # stays a return.
    #
    # The REFUSAL ITSELF IS CORRECT AND STAYS: without a baseline this method
    # cannot tell its own dispatched run from a prior one, so dispatching anyway
    # would read someone else's verdict. What changes is that the operator is now
    # handed gh's words and the remedy those words support (Release::GhFailure) —
    # "the read never answered" and "gh said HTTP 401: Bad credentials" select
    # completely different next moves, and only the second one is true.
    # NAME THE FAILURE THE WAY IT HAPPENED. "never answered" was accurate while
    # gh's output was discarded; now that the output is QUOTED directly below, a
    # `HTTP 401: Bad credentials` under a headline saying nothing answered is a
    # self-contradiction — and a message that argues with itself is the defect
    # this whole path exists to retire, not a cosmetic slip. Both spellings keep
    # the "NOTHING WAS DEPLOYED" phrase, which is the string the runbook's
    # boot-failure row tells the reader to scroll up and look for.
    lead = Release::GhFailure.silent?(snapshot.out) ? "never answered" : "FAILED"
    say(Release::GhFailure.failure_message(
          headline: "  ⚠ #{workflow}: `gh run list` #{lead}, so there is no baseline to tell our run " \
                    "from a prior one — NOT dispatching. NOTHING WAS DEPLOYED; this is not a boot failure.",
          output: snapshot.out,
          fallback: "Re-run `bin/release prepare` — the sweep is idempotent and resumes over the " \
                    "already-merged PRs. The read is cheap and read-only, so a retry costs nothing."
        ))
    return false # gh never answered — do not watch a stale run
  end

  # OUR RUN, BY NAME (guard-catalog row 7.4). The dispatch carries a fresh
  # correlation id that the workflow's `run-name` stamps into the run's title, and
  # the poll below selects the run carrying it — so a concurrent dispatch of the
  # same workflow (another conductor, a hand run, a rollback) can never be watched
  # in place of ours. The baseline above stays: it is the credential probe and the
  # second belt in new_run_id. It never selects a run on its own.
  cid = dispatch_correlation_id
  args = Release::ShipSequence.dispatch_argv(workflow, (inputs || {}).merge(Release::ShipSequence::CORRELATION_INPUT => cid))
  # NOT SAFE TO REPEAT BLIND: a second dispatch is a second deploy. On a credential
  # refusal, gh_write_once re-mints and asks GitHub (dispatch_state) whether a run
  # carrying our correlation id exists before it dispatches again.
  dispatch_out, dispatched, dispatch_outcome =
    gh_write_once(*args, chdir: chdir, state: -> { dispatch_state(workflow, cid, before_id, chdir: chdir) })
  say(dispatch_out.strip) unless dispatch_out.to_s.strip.empty?
  # :unmintable keeps the old reading below: with no fresh token, gh's refusal stands.
  if !dispatched && dispatch_outcome == :unknown
    say("  ⚠ #{workflow}: `gh workflow run` was refused on credentials and GitHub could not be read " \
        "afterwards, so it is NOT KNOWN whether a run was created. Look for a #{workflow} run titled " \
        "`[#{cid}]` on the Actions tab before you dispatch again.")
    return false
  end
  if !dispatched && Release::ShipSequence.correlation_input_rejected?(dispatch_out)
    # NO CORRELATION, NO DISPATCH. A workflow without the input cannot stamp the id
    # into its run name, so its run could not be told from another dispatcher's. A
    # 422 creates no run, and there is no re-dispatch without the id.
    say("  ⚠ #{workflow} on the default branch does not declare the `correlation_id` input (HTTP 422, no run " \
        "created), so its run could not be told from another dispatch's — NOT re-dispatching without it. " \
        "NOTHING WAS DEPLOYED; this is not a boot failure. Add the input and a `run-name` carrying " \
        "`[${{ inputs.correlation_id }}]` to #{workflow} on the default branch (the hub's qa-deploy.yml is " \
        "the reference), then re-run.")
    return false
  end
  unless dispatched
    # Same reason as above: `gh`'s error IS printed here (this call is not captured),
    # but the return still lands downstream as a boot verdict, so name the fact.
    say("  ⚠ #{workflow}: `gh workflow run` FAILED (its error is above) — " \
        "NOTHING WAS DEPLOYED; this is not a boot failure.")
    return false
  end

  run_id = nil
  # DID THE LAST READ SEE GITHUB? A nil `run_id` at the end of this poll has two
  # causes and they are opposite facts (see the abort below), so the poll has to
  # remember which one it met. Set by whether a read SUCCEEDED, never by the run id:
  # a read that answers and shows no new run has still OBSERVED GitHub, and that is
  # the distinction the abort turns on.
  #
  # PLAIN ASSIGNMENT, AND THE `=` IS THE GUARD. Accumulating here (`= true unless
  # ...`, which this was) answers "did ANY read ever succeed", and that is not the
  # question the abort asks. The message it selects claims GitHub holds no run —
  # a statement about the run list NOW — so only the MOST RECENT observation can
  # support it. A read taken ~0s after the dispatch answers and shows no new run
  # simply because registration has not happened yet; it is evidence of nothing.
  # Under accumulation that one read licensed the "deploy NEVER RAN" message, plus
  # its re-dispatch remedy, for the rest of the poll however badly `gh` failed
  # afterwards — and on prod-deploy.yml that orders a SECOND PRODUCTION DEPLOY
  # while the first may be in flight. Reachable on ordinary infrastructure, not an
  # exotic race: App installation tokens expire ~hourly BY DESIGN and this poll is
  # ~60s wide, so read-1-answers-then-all-fail is a routine token expiry.
  # Pinned by test_a_read_that_succeeds_before_the_list_goes_unreadable_does_not_claim_never_ran.
  saw_a_read = false
  20.times do
    latest_id = correlated_run_id(workflow, cid, chdir: chdir)
    saw_a_read = !latest_id.nil?
    # nil (a transient list failure) is SKIPPED, never compared to before_id.
    run_id = Release::ShipSequence.new_run_id(before_id, latest_id)
    break if run_id

    sleep 3
  end

  # NO RUN FOUND FOR THE DISPATCH IS A HARD ABORT, not a false return — and WHICH
  # abort depends on whether GitHub was ever readable.
  #
  # `gh workflow run` can accept a dispatch, exit 0, print nothing, and leave
  # GitHub with no run at all — measured on rel-20260907-14cff2. Returning false
  # here (what this used to do, silently) made the QA deploy indistinguishable from
  # a slow dyno: prepare's caller folded it into the boot-failure bucket and told
  # the operator "never returned /up 200 — QA is NOT green: retry `bin/qa-server
  # deploy`". The app was healthy; it had simply never been redeployed, so the
  # remedy pointed at the wrong system and the sweep had to be re-run whole.
  #
  # TWO CAUSES, TWO MESSAGES — and this is the sharp edge. `run_id` is nil when the
  # poll's reads ANSWERED and none showed a run newer than the snapshot (GitHub
  # genuinely holds none), and ALSO when they FAILED (correlated_run_id nil →
  # new_run_id nil), where nothing about the deploy was observed at all. Which of
  # the two the poll ended on is decided by its LAST read — not by whether some
  # earlier read happened to succeed, because a read taken before GitHub could have
  # registered the run says nothing about whether a run exists. Collapsing the two
  # printed "the deploy NEVER RAN … the app is still serving its OLD tree" and
  # handed the operator the dispatch command to re-run — over an unreadable `gh`,
  # on prod-deploy.yml, while that deploy may be IN FLIGHT. That is a second
  # production deploy ordered on the strength of a read that never succeeded: the
  # same class of confident-and-wrong operator message this abort exists to retire,
  # reintroduced at a different trigger. The header above already treats nil-vs-value
  # as load-bearing for the PRE-dispatch snapshot; it is no less load-bearing here,
  # where it drives a positive factual claim rather than a fail-closed skip.
  # `saw_a_read` is the only thing that separates them, so the honest message when
  # the last read failed reports the OBSERVATION (unknown) and makes the remedy a
  # CHECK — "re-run the dispatch" is safe only once you know no run exists, which is
  # exactly what a run list that would not answer could not establish.
  #
  # WHAT THIS DOES **NOT** MAKE TRUE. prepare's `/up` boot-failure diagnosis is still
  # reachable with NOTHING deployed — the two `return false`s above (no baseline, and
  # a dispatch gh itself refused) hand prepare a false `qa_ok`, and because prepare's
  # `qa_ok &&=` SHORT-CIRCUITS, the /up poll is never issued, so "never returned /up
  # 200" would describe a request nobody made. Those stay returns (they are ordinary
  # gh failures with ordinary remedies, on a dispatch that provably did not happen),
  # but each now SAYS "NOTHING WAS DEPLOYED" above the summary, which is the line the
  # runbook's boot-failure row tells the reader to look for.
  #
  # Correct on BOTH callers. prepare aborts with the release left `assembling` and
  # its members `reviewed` — exactly the state a re-run resumes from (the sweep skips
  # already-merged PRs), so the abort costs a re-run and never a wedged release. ship
  # aborted on a false return anyway; it now aborts one step earlier, with the
  # workflow, the SHA, and the dispatch command in hand instead of "deploy failed —
  # check the run" for a run that does not exist to be checked.
  #
  # ONE TELEMETRY ROW IS DELIBERATELY GIVEN UP. Aborting here skips deploy_app's
  # `gate_sop("deploy:<repo>", …, ok)` row for this repo, which a `false` return used
  # to record before ship abort!ed anyway. The G4 gate still closes FAILED — ship's
  # `rescue SystemExit` does that with
  # `record_gate_close(rel_slug, "g4_ship", false, metadata: { "aborted" => true })`
  # (in ship's `rescue SystemExit`; named, not line-numbered, because a line number
  # in a comment is wrong the next time anything above it moves) — so what is lost is
  # one per-app SOP row, not the verdict.
  # Keeping it would mean threading a third return value through both callers and
  # duplicating this abort at each, to preserve a row that says "deploy failed" about
  # a deploy that never started. The abort's own message carries strictly more than
  # the row did. prepare's QA lane loses nothing: it never recorded a gate_sop for
  # the dispatch.
  if run_id.nil?
    abort!(saw_a_read ?
             Release::ShipSequence.undispatched_run_abort(workflow, inputs) :
             Release::ShipSequence.unreadable_run_list_abort(workflow, inputs))
  end

  # A WATCH CAN OUTLIVE ITS TOKEN (about an hour). gh_sh re-mints an aging HELD
  # token before the watch starts (the token a lane starts with is not held, so it is
  # replaced only on a refusal); a token that dies mid-watch makes the watch exit
  # non-zero, and the poll below resumes on a fresh token (gh_sh_refreshing).
  _, watched = gh_sh("gh", "run", "watch", run_id.to_s, "--exit-status", chdir: chdir)
  return true if watched

  # Don't trust the WATCH's exit alone. Seen LIVE (Phase 2 validation, run
  # 29440752482): a transient GitHub HTTP 500 killed `gh run watch` mid-watch while
  # the run itself SUCCEEDED (prod deployed, /up 200). Returning the watch's exit
  # would then ABORT a ship that actually shipped — an operator-facing false
  # negative. So a failed watch is not a verdict: re-query the run's REAL
  # conclusion and let THAT decide (fails closed if the run genuinely failed or
  # becomes unobservable).
  say("  ⚠ `gh run watch` exited non-zero for run #{run_id} — re-querying the run's real conclusion (a transient watcher failure is not a failed deploy)")
  run_concluded_success?(run_id, chdir: chdir)
end

# The run's REAL conclusion, straight from GitHub, for when `gh run watch` could
# not report it (a transient watcher failure — an HTTP 500 mid-watch — must never
# be read as a failed deploy). MIRRORS `gh run watch`: it FOLLOWS the run to its
# GitHub-side conclusion, however long that takes, on `gh run view --json
# status,conclusion`, and lets Release::ShipSequence.run_watch_verdict decide each
# read (:success / :failed / :pending — pure, unit-tested).
#
# WHY IT IS NOT A SHORT WALL-CLOCK BUDGET (the bug this closes, run 29450907913):
# a prod-deploy run can sit in a LIVE non-terminal status — `waiting` (a
# deployment-protection gate), `queued`, or `in_progress` — far longer than a short
# poll budget. (Historically the `production` Environment's required reviewer held a
# run `waiting` for as long as the operator took to click — 3h34m live — before that
# approval was removed on 2026-07-20.) The old fallback polled only 20×5s=100s for
# `completed` and failed the ship CLOSED over a run that was simply still live.
# Reading any live status is affirmative proof the run is alive, so the watcher
# HOLDS on it (unbounded, exactly as `gh run watch` would; GitHub's own job timeout
# concludes a truly hung run).
#
# FAILS CLOSED on exactly two things — a redundant re-verify beats a false green:
#   * a TERMINAL non-success (:failed) → promptly, over one poll.
#   * an UNOBSERVABLE run — `gh run view` erroring or returning no status for
#     `unreadable_limit` CONSECUTIVE polls (a genuine stuck-timeout with no state
#     progress: the "never-appearing" run). A single successful live read resets
#     the streak, so an approval pause of any length never trips it.
def run_concluded_success?(run_id, chdir: nil, poll: 10, unreadable_limit: 30)
  # A CONDUCTOR PARKED ON A GITHUB ACTIONS POLL CONSUMES NOTHING. That distinction is
  # cost #4 of docs/agents/system/agent-presence.md — two idle `bin/submit` processes in a
  # CI wait read as competing certs and nearly held off a launch — and `phase: waiting` is
  # the field the reader already honours for it (weight 0). The claim stays COUNTED, so
  # this sweep's process group is still ATTRIBUTED rather than falling back into the
  # reader's `backstop`; it simply costs a peer nothing while it sleeps.
  ReleasePresence.with_phase(phase: ReleasePresence::PHASE_WAITING,
                             weight: ReleasePresence::WEIGHT_IDLE) do
    poll_until_concluded(run_id, chdir: chdir, poll: poll, unreadable_limit: unreadable_limit)
  end
end

# The poll itself, extracted so the presence transition above wraps ONE call rather than
# re-indenting this loop around a block. `return` inside the block returns from
# `run_concluded_success?` either way, so the verdict semantics are unchanged.
def poll_until_concluded(run_id, chdir:, poll:, unreadable_limit:)
  unreadable = 0
  last_status = nil
  loop do
    # gh_sh_refreshing: this poll is where a watch that outlived its token resumes,
    # so a read re-mints when aging and once more on a credential refusal.
    out, ok = gh_sh_refreshing("gh", "run", "view", run_id.to_s, "--json", "status,conclusion",
                               "--jq", "[.status, .conclusion] | @tsv", chdir: chdir)
    status, conclusion = ok ? out.strip.split("\t", 2) : [nil, nil]

    # A read we could not make (gh errored) OR that returned no status is an
    # UNOBSERVED poll — it counts toward the stuck-timeout, never toward a verdict.
    if status.to_s.strip.empty?
      unreadable += 1
      if unreadable >= unreadable_limit
        say("  ⚠ run #{run_id} unobservable for #{unreadable} consecutive polls — failing closed")
        return false
      end
      sleep poll
      next
    end
    unreadable = 0

    case Release::ShipSequence.run_watch_verdict(status, conclusion)
    when :success
      say("  run #{run_id} concluded: success")
      return true
    when :failed
      say("  run #{run_id} concluded: #{conclusion} — failing closed")
      return false
    else # :pending — the run is still live; hold, exactly as `gh run watch` would
      if status != last_status
        note = Release::ShipSequence.approval_pause?(status) ?
                 "WAITING on a deployment protection gate — holding (a protection pause is not a failure)" :
                 "#{status} — holding"
        say("  run #{run_id} #{note}")
      end
    end

    last_status = status
    sleep poll
  end
end

# The id of the run THIS dispatch created — the newest workflow_dispatch run whose
# title carries `[<cid>]` — 0 when none does yet, nil when `gh run list` FAILED.
# The nil-vs-0 distinction is load-bearing (see dispatch_and_watch): a caller must
# not read a transient failure as "no runs". jq `// empty` yields "" when no run
# matches, which `to_i` maps to the genuine 0. `--limit 20` is the window a
# concurrent dispatch could push ours down.
def correlated_run_id(workflow, cid, chdir: nil)
  out, ok = gh_sh_refreshing("gh", "run", "list", "--workflow", workflow, "--event", "workflow_dispatch",
                              "--limit", "20", "--json", "databaseId,displayTitle",
                              "--jq", Release::ShipSequence.correlated_run_jq(cid), chdir: chdir)
  return nil unless ok

  out.strip.to_i
end

# Did a refused dispatch create its run anyway? gh_write_once's `state` for the
# dispatch. Reads the correlated run up to DISPATCH_STATE_READS times, 3s apart, the
# window the poll below grants registration: [:done, ""] on our run, [:absent, ""]
# when the LAST read answered with none, [:unknown, ""] when it failed.
DISPATCH_STATE_READS = 20
def dispatch_state(workflow, cid, before_id, chdir: nil)
  latest = nil
  DISPATCH_STATE_READS.times do |i|
    sleep 3 if i.positive?
    latest = correlated_run_id(workflow, cid, chdir: chdir)
    return [:done, ""] if Release::ShipSequence.new_run_id(before_id, latest)
  end
  [latest.nil? ? :unknown : :absent, ""]
end

# A fresh correlation id per dispatch. A method of its own so a test can pin it.
def dispatch_correlation_id = Release::ShipSequence.correlation_id

# The raw `[out, ok]` of the newest-run-id read, WITHOUT the nil-folding above.
# dispatch_and_watch's pre-dispatch snapshot needs gh's words to classify the
# failure and to print them. With no `token` it rides gh_fresh_env (the lane's held
# token, re-minted when aging), not the ambient one.
def run_list_read(workflow, chdir: nil, token: nil)
  sh("gh", "run", "list", "--workflow", workflow, "--limit", "1",
     "--json", "databaseId", "--jq", ".[0].databaseId // empty",
     chdir: chdir, capture: true, env: token ? gh_token_env(token) : gh_fresh_env)
end

# THE LANE'S RECOVERED CREDENTIAL, or nil. Set only when a `gh` call in the
# workflow-dispatch lane was refused on credentials and a fresh App installation
# token was minted to replace it (Release::GhReadRetry). Every later `gh` call in
# that lane carries it.
#
# CARRYING IT IS NOT AN OPTIMISATION. bin/release inherits GH_TOKEN from the shell
# that launched it and never refreshes it, so when that token expires mid-sweep it
# is dead for the WHOLE lane, not for one read. Minting for the baseline snapshot
# and then dispatching with the ambient credential would recover the read and fail
# the very next call on the credential we had just proven dead — a partial
# correction that leaves the operator with a stranger failure than the one it fixed.
#
# NOW A FALLBACK. The snapshot mints through CiStatus (mint_held_gh_token), so the
# recovered token is CiStatus's held one, which ages and re-mints; gh_write_env
# prefers it. This copy is read only when nothing is held.
$gh_lane_token = nil

# The env overlay that hands `gh` a specific credential, or {} for the ambient one.
# `sh` merges a leading Hash into the child's environment without touching argv.
def gh_token_env(token)
  token.to_s.strip.empty? ? {} : { "GH_TOKEN" => token }
end

# ONE bounded `gh` read with the shared refresh (GhAuthRetry.with_refresh, task
# secret-silos-phase-two): a credential refusal mints the lane's token once and
# the read runs once more; any other failure returns untouched. The refresh is
# logged as `auth-refresh` in bin/op-reads, never the token. Returns [out, status]
# like bounded_capture2e; a refresh that cannot mint, or a second refusal, returns
# the refused answer for the caller to judge. +permission_refreshes+ false keeps a
# 403 "resource not accessible" as the answer (a missing grant, not a stale token).
def gh_read_refreshing(argv, permission_refreshes: true, **opts)
  status = nil
  out, = GhAuthRetry.with_refresh(say: ->(line) { say("  #{line}") }, permission_refreshes: permission_refreshes) do |token|
    o, status = bounded_capture2e(*argv, env: gh_token_env(token), **opts)
    [o, status.success?]
  end
  [out, status]
rescue AuthRefresh::StillRefused, AuthRefresh::RefreshFailed => e
  say("  #{e.message.lines.first.to_s.strip}")
  [Array(e.result).first.to_s, status]
end

# A `gh` call in the workflow-dispatch lane: identical to `sh`, except it carries
# the lane's freshest credential (gh_fresh_env). It does NOT retry: the watch streams
# and is backed by a refreshing poll, and the dispatch goes through gh_write_once.
def gh_sh(*cmd, capture: false, chdir: nil)
  sh(*cmd, capture: capture, chdir: chdir, env: gh_fresh_env)
end

# The env for a `gh` call that may run long after the lane's token was minted:
# CiStatus's held token is re-minted first when it is aging (50 minutes), then
# gh_write_env picks held, lane or ambient. CiStatus holds a token only after a mint
# in this process (a refusal's, or the dispatch snapshot's), so the token the lane
# STARTS with is never re-minted by age: its first credential refusal replaces it. A token minted here is minted under
# GhIdentity.resolve (GH_APP_ITEM), the lane bin/release-cycle's step_env set, so a
# ship re-mints the deployer and a prepare the agent. Never print the Hash.
def gh_fresh_env
  CiStatus.mint_gh_token! if CiStatus.gh_token_aging?
  gh_write_env
end

# Mint CiStatus's held token now and hand it back, or nil: the dispatch snapshot's
# minter, so the token it recovers is the one the rest of the lane ages and re-mints.
def mint_held_gh_token
  CiStatus.mint_gh_token! ? CiStatus.gh_token_env["GH_TOKEN"] : nil
end

# After a credential refusal: mint once and return true, or say WHY no fresh token
# came and return false. Three causes, three messages. A mint inside the 60s floor
# that SUCCEEDED means the refused call already rode a token minted seconds ago, so
# the refusal is not an expiry, and GhAuthRetry.last_error (an older failure) is not
# quoted as its reason.
def remint_after_refusal(label)
  return true if CiStatus.mint_gh_token!

  mint = CiStatus.last_mint || {}
  reason = GhAuthRetry.last_error.strip.lines.last.to_s.strip
  if mint[:result] == :floored && mint[:attempt_ok]
    say("  ⚠ `#{label}` was refused on credentials on a token minted #{mint[:attempt_age_s]}s ago, so this " \
        "is not an expired token; not minting again inside #{CiStatus::MINT_RETRY_FLOOR_S}s. Check the " \
        "GitHub App's access to this repo.")
  elsif mint[:result] == :floored
    say("  ⚠ `#{label}` was refused on credentials, and the last mint, #{mint[:attempt_age_s]}s ago, failed" \
        "#{reason.empty? ? '' : " (#{reason})"}; not minting again inside #{CiStatus::MINT_RETRY_FLOOR_S}s")
  else
    say("  ⚠ `#{label}` was refused on credentials and no fresh token could be minted" \
        "#{reason.empty? ? '' : " (#{reason})"}")
  end
  false
end

# A `gh` WRITE that outlives one App token. It rides CiStatus's held token, the one
# the CI reads keep fresh (re-minted at 50 minutes and after a 401), so the write and
# the reads around it share ONE credential: re-minted first when it is aging, and on
# a credential refusal minted once more and retried once. With no held token it
# falls back to the lane's ($gh_lane_token) or the ambient one, as gh_sh does.
#
# Why: rel-20261105-9199b4's prepare outlived its ambient GH_TOKEN (about an hour).
# Every CI read re-minted and passed, but the gate's `gh run rerun` (now only the infra re-run) rode
# the dead ambient token and was refused ("Try authenticating with: gh auth login").
# A refused write did nothing, so the retry cannot double the action. The token is
# never printed.
#
# FOR READS AND FOR WRITES SAFE TO REPEAT (a re-run of a failed run). A write that is
# not (a merge, a PR create, a workflow dispatch) goes through gh_write_once instead.
def gh_sh_refreshing(*cmd, chdir: nil)
  env = gh_fresh_env
  out, ok = sh(*cmd, capture: true, chdir: chdir, env: env)
  return [out, ok] if ok || !CiStatus.gh_auth_refusal?(out, token: env["GH_TOKEN"])

  label = cmd.first(3).join(" ")
  return [out, ok] unless remint_after_refusal(label)

  say("  ↻ `#{label}`: the GitHub credential had expired — minted a fresh one and retried.")
  sh(*cmd, capture: true, chdir: chdir, env: gh_write_env)
end

# A `gh` WRITE that must not run twice: [out, ok, outcome]. It rides gh_fresh_env.
# A non-credential failure returns as is, never retried. A credential refusal mints
# once, then asks `state` (a lambda) what GitHub holds, because gh's 401 cannot say
# WHICH of its requests was refused. `state` answers [:done, out] (the write took
# effect: not repeated, ok), [:absent, _] (nothing happened: retried once) or
# [:unknown, _] (unreadable: not repeated, failed). Outcome: :ran, :unmintable,
# :done, :retried or :unknown. The token is never printed.
def gh_write_once(*cmd, state:, chdir: nil)
  env = gh_fresh_env
  out, ok = sh(*cmd, capture: true, chdir: chdir, env: env)
  return [out, ok, :ran] if ok || !CiStatus.gh_auth_refusal?(out, token: env["GH_TOKEN"])

  label = cmd.first(3).join(" ")
  return [out, false, :unmintable] unless remint_after_refusal(label)

  found, done_out = state.call
  case found
  when :done
    say("  ↷ `#{label}` was refused on credentials, but GitHub shows it took effect — not repeating it.")
    [done_out.to_s, true, :done]
  when :absent
    say("  ↻ `#{label}`: refused on credentials and GitHub shows it did not happen — minted a fresh " \
        "token and retried once.")
    retried_out, retried_ok = sh(*cmd, capture: true, chdir: chdir, env: gh_write_env)
    [retried_out, retried_ok, :retried]
  else
    say("  ⚠ `#{label}` was refused on credentials and GitHub's state could not be read, so it is NOT " \
        "repeated: a blind retry could do it twice. Check GitHub, then re-run.")
    [out, false, :unknown]
  end
end

# CiStatus's held token, else the lane's recovered one, else {} (the ambient login).
def gh_write_env
  held = CiStatus.gh_token_env
  held.empty? ? gh_token_env($gh_lane_token) : held
end

# The SHELL-SAFE `rails runner` payload for a conductor snippet. The snippet is
# wrapped (`require 'json'`), Base64-encoded, and shipped as
# `eval(Base64.urlsafe_decode64("<blob>"))` — so the command line carries ONLY a
# url-safe Base64 literal (alphabet [A-Za-z0-9_-]=, zero shell metacharacters,
# zero nested/escaped quotes) the remote runner decodes + evals.
#
# This closes the paren/quote ship-blocker at the SHARED seam, so EVERY conductor
# caller is shell-safe: record_post_deploy_check interpolated `cmd.inspect` into
# the snippet, and a seed-54-style post_deploy_cmd
# (`bin/rails runner "load Rails.root.join(%q(...)).to_s"`) arrived as escaped
# quotes + parens. `heroku run` re-quotes its remote command, and that re-quoting
# ATE the \"-escaping — exposing the `(` as a remote `bash: syntax error near
# unexpected token '('`, which made `conductor` hit abort! ("record op returned
# no JSON") and aborted prepare BEFORE assemble! (and would abort ship after the
# prod-deploy + gem-publish). The Base64 bootstrap is structurally identical to
# the proven-safe `Base64.urlsafe_decode64("…")` literal retro_record_ruby
# already rides through `heroku run`. Pure (no Rails) → unit-tested standalone.
def conductor_payload(ruby)
  wrapper = "require 'json'; #{ruby}"
  blob = Base64.urlsafe_encode64(wrapper)
  "eval(Base64.urlsafe_decode64(#{blob.inspect}))"
end

# This conductor's local SESSION id (Claude or Codex), or nil. Used to tag the
# deployment with the agent working it — see with_conductor_session.
def conductor_session_id
  conductor_session_identity.first
end

def conductor_session_identity
  id, provider = SessionIdentity.identity
  [id, provider || "claude"]
end

# Prefix a conductor snippet with the local session id so the prod `rails runner`
# can stamp the deployment's Pokémon mascot (Release stamps the SESSION's mascot —
# the agent running bin/release). The session lives in THIS shell's env, which does
# NOT cross the `heroku run` boundary, so we pass it in-band. `Current.try(:…=)` so
# an older prod that predates the attribute ignores it instead of erroring mid-ship
# — the stamp is best-effort, never load-bearing for a release op. A session-less
# run (no env var) returns the snippet untouched. Pure → unit-tested standalone.
def with_conductor_session(ruby)
  sid = conductor_session_id
  return ruby unless sid

  "Current.try(:conductor_session_id=, #{sid.inspect}); #{ruby}"
end

# --- deploy-lane self-narration (best-effort) -------------------------------
# Open+close an AgentActivity around a release phase, stamped with the ROLE
# soul the board already attributes that phase to — Avi assembles (prepare),
# Steffon ships — so the heartbeat's deploy activities match the board's stage timeline.
# Narrated through bin/agent-activity (the SAME path the session narrates with,
# which the capture hook DROPS from raw actions, so only the resulting activity
# shows). BEST-EFFORT + NON-FATAL: telemetry must never break a release, so a
# missing bin, a down endpoint, or any error is swallowed. Skipped under
# --dry-run (a preview narrates nothing) and when no conductor session is
# resolvable (nothing to attribute the activity to).

# True while bin/release holds an OPEN role span (open_role_span … close_role_span),
# so step() knows to self-report its actions into it. Off-span steps skip the
# report — there's no span to attribute them to.
$role_span_open = false

# Fire one bin/agent-activity subcommand, best-effort. The command itself always
# exits 0; we still swallow everything and redirect its stdout/stderr so the
# narration never disturbs the release log or aborts the run.
def agent_activity(*args)
  return if DRY
  return unless conductor_session_id # no session → nothing to narrate

  BoundedCommand.run(nil, [AGENT_ACTIVITY, *args], deadline: AGENT_ACTIVITY_DEADLINE, pgroup: true,
                                                   in: File::NULL, err: File::NULL)
rescue StandardError
  nil
end

# Narration is best-effort: one post, never worth holding a release step for.
AGENT_ACTIVITY_DEADLINE = 30

# Self-report ONE off-box action into the open role span, so the Remote deploy
# span carries real rows for work the PostToolUse hook can't see (git / gh /
# `heroku run` all run as subprocesses of ONE Bash tool call). Thin shell-out to
# the narration CLI's `action` verb — inert under --dry-run and with no conductor
# session (agent_activity guards both), and a no-op when no activity is open (the
# verb self-checks the open-activity marker).
def agent_action(summary, key_method: nil, kind: nil, event_slug: nil, result_slug: nil, duration_ms: nil)
  args = ["action", "--summary", summary.to_s]
  args += ["--key-method", key_method.to_s] if key_method
  # Verdict-only tag fields — a graded test-scope run carries them; a plain step
  # (or a START emit) passes them nil and they never reach the POST body.
  args += ["--kind", kind.to_s] if kind
  args += ["--event-slug", event_slug.to_s] if event_slug
  args += ["--result-slug", result_slug.to_s] if result_slug
  args += ["--duration-ms", duration_ms.to_s] if duration_ms
  agent_activity(*args)
end

def open_role_span(agent, reason)
  $role_span_open = true
  agent_activity("start", "--category", "Remote", "--reason", reason, "--agent", agent)
end

def close_role_span(outcome)
  agent_activity("end", "--outcome", outcome)
  $role_span_open = false
end

# --- per-RELEASE conductor claim (release-conductor-claims) -------------------
# The QA-assemble (`assembler`) and prod-deploy (`deployer`) locks live on the
# RELEASE RECORD now, not on a per-ROLE devops shift (bin/devops-shift acquire
# steffon|avi). Because the lock turns over each release, a stale/ghost claim can
# never strand a global lane again — the anti-stranding property the shift lease
# lacked. It runs through the FAST HTTP AgentApi (bin/lib/release_claim_cli.rb),
# NEVER a per-heartbeat `heroku run`: a ship holds the deployer claim for many
# minutes, so the lease is renewed by a cheap DETACHED renewer over HTTP.
#
# FAIL-OPEN posture (ClaimLease's): a telemetry hiccup (no board, no session id,
# error) NEVER wedges a real release — the run proceeds unclaimed. But a live
# DIFFERENT holder (exit 10) DOES stand us down: that is the collision the claim
# exists to prevent. A same-instance re-acquire is a no-op renew, so an interrupted
# ship re-run RESUMES its deployer claim instead of standing itself down.
RELEASE_CLAIM_CLI = File.expand_path("lib/release_claim_cli.rb", __dir__)

# Shell out to the claim CLI over the fast HTTP path and return its exit code
# (0 held, 10 stood down, else fail-open/nil), echoing its ✅/🛑 line into the
# release log. Best-effort — any error returns nil so the caller fails OPEN.
# Inert under --dry-run (a preview holds no claim).
def conductor_claim(*args)
  return nil if DRY

  out, err, status = bounded_capture3(RbConfig.ruby, RELEASE_CLAIM_CLI, *args)
  msg = [out, err].map(&:to_s).join.strip
  say(msg.gsub(/^/, "  ")) unless msg.empty?
  status&.exitstatus
rescue StandardError => e
  warn("  conductor-claim #{args.first} error (#{e.class}: #{e.message}) — proceeding without a claim (fail-open)")
  nil
end

# The claims this run currently holds — a LIST of { slug:, role: }, not a single slot,
# because a fresh-create prepare briefly holds TWO assembler claims at once: the
# `__forming__` SENTINEL (which guards the accepted→release promote before any release
# record exists) plus the real (rel_slug) claim it hands off to. Each (role, slug) is a
# distinct board row with its own detached renewer, tracked independently here.
def held_conductor_claims
  @conductor_claims ||= []
end

def holding_conductor_claim?(role, slug)
  held_conductor_claims.any? { |c| c[:role] == role && c[:slug] == slug }
end

# Take the role's claim on the release, or ABORT (stand down) if a DIFFERENT live
# instance holds it. Idempotent per (role, slug): a re-acquire of one we already hold
# this run is a no-op (so we never start a second renewer for it), and a same-instance
# re-acquire of one held by an EARLIER run of this session is a renew, never a
# stand-down (an interrupted ship/finalize resumes). A blank slug (no release identity
# resolved yet) is a fail-open skip — there is nothing to guard. On stand-down,
# `span_close` (optional) closes any open role span before aborting so the heartbeat
# activity resolves.
def acquire_conductor_claim!(role, slug, span_close: nil)
  s = slug.to_s.strip
  return if s.empty? # no release identity yet → nothing to guard (fail-open)
  return if holding_conductor_claim?(role, s) # already held this run → no second renewer

  case conductor_claim("acquire", s, "--role", role)
  when ReleaseClaimCli::STOOD_DOWN
    span_close&.call
    abort!("#{role} claim for #{s} is held by another live release conductor — standing down (see the holder " \
           "above). Its lease lapses within ~#{ClaimLease::DEFAULT_TTL_SECONDS}s of that session stopping; re-run then.")
  when ReleaseClaimCli::OK
    held_conductor_claims << { slug: s, role: role }
  end
  # any other code (nil / CANT_RUN) → fail-open: proceed unclaimed
end

# Drop conductor claims this run holds, stopping each one's detached renewer. With NO
# args it drops EVERY held claim (clean completion or an abort rescue — this is what
# frees a still-held sentinel on a mid-prepare abort). With role:/slug: it drops just
# that one — the SENTINEL HAND-OFF: once the real (rel_slug) claim is held, the forming
# sentinel is released by (role, slug) so the real claim is never touched.
# Best-effort + idempotent — nothing matching ⇒ no-op.
def release_conductor_claim!(role: nil, slug: nil)
  targets =
    if role && slug
      s = slug.to_s.strip
      held_conductor_claims.select { |c| c[:role] == role && c[:slug] == s }
    else
      held_conductor_claims.dup
    end
  targets.each do |c|
    conductor_claim("release", c[:slug], "--role", c[:role])
    held_conductor_claims.delete(c)
  end
end

# --- test-scope telemetry (best-effort) --------------------------------------
# Every test scope this CLI runs is a logged, GRADEABLE unit: run_test_scope
# emits one START and one COMPLETED/FAILED AgentAction per run through the same
# self-report path step() uses (agent_action → bin/agent-activity action). The
# scope registry (config/devops_test_suites.yml `release_scopes:`) declares each
# scope's stable key + phase/tier/host/blocks metadata. Telemetry is BEST-EFFORT
# + NON-FATAL by the step()/agent_action contract: gated on $role_span_open
# (outside a role span there is no activity to attribute to), inert under
# --dry-run and without a conductor session (agent_activity guards both), and
# any telemetry error is swallowed — only the COMMAND result is load-bearing.
#
# ReleaseEvent channel note: ReleaseEvent::STEPS whitelists step names
# (inclusion validation), so per-scope telemetry deliberately stays on the
# AgentAction channel — inventing new release-event steps would be rejected by
# the model (and pollute the /deployments tracker if whitelisted). The gates'
# existing release-event pairs (ship_gate, qa_smoke, prod_smoke, …) are
# unchanged.

# The release-scope registry: scope key → {phase, tier, host, blocks, mutates}.
# Missing file / malformed YAML degrades to {} — the registry enriches
# telemetry; it must never break the CLI.
TEST_SCOPES =
  begin
    (YAML.load_file(File.expand_path("../config/devops_test_suites.yml", __dir__)) || {})
      .fetch("release_scopes", {})
  rescue StandardError
    {}
  end

def scope_meta(key) = TEST_SCOPES[key.to_s] || {}

# Lenient result-count parsing — nil when nothing recognizable (that's fine;
# the summary just omits counts):
#   minitest    "141 runs, 320 assertions, 0 failures, 0 errors" — SUMMED across
#               summary lines (`rails test test:system` prints one per lane)
#   playwright  "12 passed" (+ "2 failed" when present)
#   /up probe   a bare 3-digit http code body ("200")
def parse_test_counts(out)
  text = out.to_s
  runs = text.scan(/(\d+) runs?, (\d+) assertions?, (\d+) failures?, (\d+) errors?/)
  if runs.any?
    sums = runs.transpose.map { |col| col.sum(&:to_i) }
    return format("%d runs, %d assertions, %d failures, %d errors", *sums)
  end
  if (passed = text[/(\d+) passed/, 1])
    failed = text[/(\d+) failed/, 1]
    return failed ? "#{passed} passed, #{failed} failed" : "#{passed} passed"
  end
  code = text.strip
  return "http #{code}" if code.match?(/\A\d{3}\z/)

  nil
end

# Emit one test-scope AgentAction, best-effort. Keeps step()'s $role_span_open
# gating; any error is swallowed (agent_action already swallows its own — this
# belt-and-suspenders covers the summary plumbing too).
def scope_action(summary, key_method: nil, kind: nil, event_slug: nil, result_slug: nil, duration_ms: nil)
  if $role_span_open
    agent_action(summary, key_method: key_method, kind: kind, event_slug: event_slug,
                 result_slug: result_slug, duration_ms: duration_ms)
  end
rescue StandardError
  nil
end

# Run ONE registered test scope: emit START, run the command via sh() with the
# call site's exact capture:/chdir: (or the given block — wait_for_boot's /up
# poll is one scope but many curls; a block must return [out, ok]), then emit
# COMPLETED/FAILED carrying {scope key, repo/host, pass|fail, counts, duration,
# command}. Returns [out, ok] exactly like sh(), so call sites keep their exact
# abort!/non-blocking behavior. A command that RAISES (Open3 ENOENT etc.) still
# emits the FAILED action, then RE-RAISES — the call site's rescue semantics
# (production_smoke_seal degrades it to a red seal) stay untouched.
#
# The VERDICT emit (COMPLETED/FAILED only — never START) is TAGGED to make the run
# a first-class GRADEABLE unit in /mason/pipeline: kind="test_scope", event_slug=the
# scope key, result_slug=pass|fail, duration_ms=the wall-clock. These ride the same
# best-effort self-report path; a bare START stays untagged so the pipeline's
# `kind:"test_scope" AND result_slug present` filter never surfaces it.
POST_DEPLOY_SCOPES = %w[qa_post_deploy prod_post_deploy].freeze

def run_test_scope(key, *cmd, capture: false, chdir: nil, repo: nil, label: nil, env: nil, &block)
  meta  = scope_meta(key)
  where = repo.to_s.empty? ? meta["host"].to_s : repo.to_s
  printable = (label || cmd.join(" ")).to_s
  scope_action("test scope #{key} START · #{where} · #{printable}")
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  begin
    # Pass `env:` to sh ONLY when the caller set an overlay (the gate ruby pin) —
    # non-gate scopes call sh with the exact original keywords, so a strict sh
    # stub (or any caller that predates env:) is untouched.
    kw = { capture: capture, chdir: chdir }
    kw[:env] = env if env && !env.empty?
    # A post_deploy hook is one `heroku run` that may run a long backfill: it gets
    # its own bound (RELEASE_POST_DEPLOY_DEADLINE), not the working-step one.
    if POST_DEPLOY_SCOPES.include?(key.to_s)
      kw[:deadline] = post_deploy_deadline
      kw[:deadline_env] = POST_DEPLOY_DEADLINE_ENV
    end
    # THE WORKING PHASE, published locally for this scope's exact duration, AT THE COST
    # THE REGISTRY DECLARES. This is the choke point every conductor-run test scope
    # passes through — the G3 pre-QA gate and the ship's frozen-SHA test gate alike — so
    # one wrap covers all of them, and a scope added later is covered without anyone
    # remembering to.
    #
    # THE WEIGHT COMES FROM `meta`, NOT FROM A CONSTANT HERE. Half of these scopes do not
    # run on this machine at all: `qa_up_smoke` and `prod_up_smoke` are curl polls, and
    # `qa_post_deploy`/`prod_post_deploy` are `heroku run` — a remote dyno does the work
    # while this process holds a socket. Publishing `suite` for them told a peer the box
    # was saturated by a `curl`, which is the same class of wrong answer, in the opposite
    # direction, as the silence that made this module necessary. `scope_weight` reads
    # `host`/`tier` off the registry row so the fact lives beside the scope's other
    # metadata; see its comment for why it is not a keyword at this call site.
    # A deploy THREAD (prepare's concurrent QA deploys, ship's satellites) skips the
    # phase: ReleasePresence keeps ONE phase stack, and concurrent pushes and pops
    # would scramble it (deploy_presence_phase states the same rule).
    run = -> { block ? block.call : sh(*cmd, **kw) }
    out, ok = if Release::ParallelDeploy.current_repo
                run.call
              else
                ReleasePresence.with_phase(phase: ReleasePresence::PHASE_WORKING,
                                           weight: ReleasePresence.scope_weight(meta), &run)
              end
  rescue StandardError => e
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    gate_sop(key, printable, false, (elapsed * 1000).round)
    scope_action("test scope #{key} FAILED · #{where} · fail · #{e.class}: #{e.message} · " \
                 "#{format('%.1fs', elapsed)} · #{printable}", key_method: printable,
                 kind: "test_scope", event_slug: key.to_s, result_slug: "fail",
                 duration_ms: (elapsed * 1000).round)
    raise
  end
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  gate_sop(key, printable, ok, (elapsed * 1000).round)
  begin
    parts = ["test scope #{key} #{ok ? 'COMPLETED' : 'FAILED'}", where, ok ? "pass" : "fail"]
    counts = parse_test_counts(out)
    parts << counts if counts
    parts << format("%.1fs", elapsed)
    parts << printable
    scope_action(parts.join(" · "), key_method: printable,
                 kind: "test_scope", event_slug: key.to_s, result_slug: ok ? "pass" : "fail",
                 duration_ms: (elapsed * 1000).round)
  rescue StandardError
    nil # telemetry never breaks a release — the command result below is what matters
  end
  [out, ok]
end

# Invoke a Release::Conductor snippet — locally, or on prod via `heroku run`.
# The snippet must `puts` a single JSON line; we return the parsed Hash. The
# snippet rides as a shell-safe Base64 bootstrap (see conductor_payload) so any
# quotes/parens/&& in it survive heroku's remote re-quoting intact.
#
# WRITES are suppressed in --dry-run (printed, not run). A read_only: query still
# runs in dry-run — a read mutates nothing, so it honors "execute nothing" while
# letting a dry-run PREVIEW the real plan. read_only goes straight to Open3 so
# it bypasses sh's own dry-run gate.
# --- the release train (release-trains-design.md §2) ---------------------------
# The board lookups every snippet names, rendered for TRAIN. On the hub each renders
# the bare pre-train call (`Release.current`), so a hub run sends the board the same
# Ruby it always did; another train names itself (`Release.current("turf-monster")`).
def hub_train? = TRAIN.to_s == Release::Trains::HUB
def rel_current = hub_train? ? "Release.current" : "Release.current(#{TRAIN.inspect})"
def rel_last_shipped = hub_train? ? "Release.last_shipped" : "Release.last_shipped(#{TRAIN.inspect})"
def rel_current_or_open = hub_train? ? "Release.current_or_open!" : "Release.current_or_open!(#{TRAIN.inspect})"
# The `, train: "<slug>"` keyword for a conductor call; "" on the hub.
def train_kwarg = hub_train? ? "" : ", train: #{TRAIN.inspect}"
# This train's forming sentinel: the bare `__forming__` on the hub.
def forming_slug = ReleaseClaimCli.forming_slug(TRAIN)
# A snippet sent for a non-hub train first proves the deployed board can route
# trains. Task A's `Release.current(train)` predates the train-scoped conductor
# (`sweep!(…, train:)`, `sweep_candidates(train:)`), so an older board would raise
# an ArgumentError halfway through a write; this refuses before the first one.
TRAIN_BOARD_GUARD = "raise 'the production board predates release trains (task B): ship it before --train' " \
                    "unless Task.method_defined?(:release_train); "
# The train an arbitrary repo list rides, judged from the CLI's OWN config, so a
# hold works against a board that predates trains.
def train_for_repos(repos) = Release::Trains.train_for(repos, RELEASE_TRAINS)

def refuse_bad_train!
  error = defined?(TRAINS_CONFIG_ERROR) ? TRAINS_CONFIG_ERROR : TRAIN_ERROR
  return unless error

  warn "bin/release: #{error}. Nothing was run."
  exit 1
end

# `held = [...]` — the repos ANOTHER train's active release holds, read in the same
# board call as the sweep's candidates so the plan can HOLD a task naming one BEFORE
# the promote (release-trains-design.md §2). respond_to?-guarded: a board that
# predates the read has no other train, so it answers [] there.
def held_repos_ruby
  arg = hub_train? ? "" : "(#{TRAIN.inspect})"
  "held = (Release::Conductor.respond_to?(:repos_held_by_other_trains) ? " \
    "Release::Conductor.repos_held_by_other_trains#{arg} : []); "
end

# The snippet as it is sent for TRAIN: unchanged on the hub, guarded on any other.
def train_guarded(ruby) = hub_train? ? ruby : TRAIN_BOARD_GUARD + ruby

# THE RECORD-OP DEADLINE. On 2026-10-27 one `heroku run` record op hung for 26
# minutes: the one-off dyno was already gone (`heroku ps` listed none), but the CLI
# client kept waiting on its rendezvous socket, and `bin/release ship` froze right
# after the CI gate until a human killed the client. Open3.capture2e has no
# deadline. A healthy record op takes 20 to 60 seconds (a cold dyno boot plus one
# Rails runner), so five minutes is generous and still bounds the worst case.
#
# On expiry the child's whole PROCESS GROUP gets SIGKILL (BoundedCommand,
# pgroup: true): `heroku` is a launcher script whose node process would otherwise
# outlive a kill of the launcher alone. The caller then takes the existing
# "record op failed" abort, which every best-effort write already rescues
# (record_release_event, record_gate_open/close, record_deploy_intent) and every
# deploy-critical write already treats as fatal. macOS ships no `timeout`
# binary, so the bound is Ruby's, not a shell wrapper's.
RECORD_OP_DEADLINE_ENV = "RELEASE_RECORD_OP_DEADLINE"
RECORD_OP_DEFAULT_DEADLINE = 300

# Seconds: RELEASE_RECORD_OP_DEADLINE when it is a positive number (tests shorten
# it), else the default.
def record_op_deadline
  value = Float(ENV[RECORD_OP_DEADLINE_ENV].to_s, exception: false)
  value&.positive? ? value : RECORD_OP_DEFAULT_DEADLINE
end

# One record-op child, bounded. Returns [combined stdout+stderr, success, timed_out].
def run_record_op(cmd, deadline: record_op_deadline)
  result = BoundedCommand.run(nil, cmd, deadline: deadline, pgroup: true, err: [:child, :out])
  [result.out.to_s, result.success?, result.timed_out?]
end

# THE SHIP'S HEROKU TOKEN, read ONCE, at the first real PROD `heroku` call. On
# PROD every board op is a `heroku run` (#conductor) and ShipAuthority polls on a
# timer, so a run makes dozens to hundreds of `heroku` calls. No profile exports
# HEROKU_API_KEY (credentials.md, "Heroku tokens resolve at use time"), and
# bin/shims/heroku would otherwise spend a 1Password read on each one: enough to
# exhaust the shared hourly quota mid-ship, and a board write that fails after the
# release->main fast-forward leaves the ship half done (Carl, PR 2271). So the
# first call resolves it and exports it: every later call, and every child (git's
# heroku credential helper, post_deploy's `heroku run`), inherits it and the shim
# reads nothing. The first board op precedes every mutation, so an Unresolved
# refuses before anything is written. Lazy, not at dispatch, so a path that never
# reaches Heroku (a --local run, a stubbed step, a dry run that prints) reads
# nothing. Nor when the `heroku` on PATH is not the shim (the real CLI with its
# own login, a test's fake): only the shim spends a read per call. A caller's own
# HEROKU_API_KEY is kept.
def ensure_heroku_token!
  return if $heroku_token_ready

  require_relative "lib/heroku_token"
  # Only the shim reads 1Password per call; any other `heroku` brings its own auth.
  unless HerokuToken.shim_on_path?
    $heroku_token_ready = true
    return
  end

  HerokuToken.export_once!(:agents)
  $heroku_token_ready = true
rescue HerokuToken::Unresolved => e
  abort!("no Heroku token for the PROD board: #{e.message} Nothing was done.")
end

# A step that is not a ship (the archive) runs its record ops under its own bound:
# inside the block, every conductor call takes +deadline+ seconds, named by
# +env_name+ in a kill. Scoped, not a conductor keyword, so the signature every
# test stub copies is unchanged.
def with_record_op_deadline(deadline, env_name)
  saved = @record_op_deadline_override
  @record_op_deadline_override = [deadline, env_name]
  yield
ensure
  @record_op_deadline_override = saved
end

def conductor(ruby, read_only: false)
  ruby = train_guarded(ruby)
  payload = conductor_payload(with_conductor_session(ruby))
  cmd = PROD ? ["heroku", "run", "-a", APP, "--no-tty", "rails", "runner", payload]
             : [File.join(repo_path(APP), "bin", "rails"), "runner", payload]
  if DRY && !read_only
    puts "  [dry-run] #{PROD ? 'heroku run ' : ''}rails runner: #{ruby}"
    return {}
  end
  ensure_heroku_token! if PROD
  deadline, deadline_env = @record_op_deadline_override || [record_op_deadline, RECORD_OP_DEADLINE_ENV]
  out, ok, timed_out = run_record_op(cmd, deadline: deadline)
  if timed_out
    abort!("record op failed: no answer within #{deadline.round}s, so the " \
           "#{PROD ? '`heroku run` client' : 'rails runner'} was killed (#{deadline_env} sets the bound). " \
           "Whether the write landed is unknown. Re-running is safe: a board write re-applies to the same " \
           "state, and release notes Discord already took are skipped, never posted twice.\n#{out}")
  end
  abort!("record op failed:\n#{out}") unless ok
  line = out.lines.reverse.find { |l| l.strip.start_with?("{") }
  abort!("record op returned no JSON:\n#{out}") unless line
  JSON.parse(line)
end

# Record a deploy-lane crew-ticker intent on the board — a COSMETIC write that only
# paints the live /deployments "who's on it now" badge; nothing the deploy depends on.
# So it is BEST-EFFORT: conductor() abort!s (→ SystemExit) on ANY non-zero heroku-run
# exit, and a transient prod-board outage (e.g. the documented 2026-06-25 essential-PG
# "too many connections" incidents) on this cosmetic ticker must WARN and CONTINUE —
# it must NEVER abort a real `prepare`/`ship`. Mirrors bin/reviewer-select's best-effort
# review-intent write (rescue SystemExit, StandardError → warn → continue, ~lines 325-326).
# Scoped narrowly to the intent write ONLY — every deploy-critical conductor() call stays
# FATAL, so real deploy errors still abort.
def record_deploy_intent(label, ruby)
  conductor(ruby)
rescue SystemExit, StandardError => e
  say("  ⚠ #{label} not recorded — crew-ticker board write failed (#{e.message}); deploy continues (cosmetic only)")
end

# --- release-grain gate runs (G3 Candidate / G4 Ship) -----------------------
# Attempt-aware GateRun records for the two release-owned testing gates, written
# through the model's open!/close! funnel via conductor snippets. The window is
# bracketed by record_gate_open/record_gate_close; every test SOP run inside it
# is COLLECTED by the one-line gate_sop hook in run_test_scope (zero extra
# round-trips — the sops ride the close payload). ALL gate writes are
# BEST-EFFORT: a board blip must never abort a prepare/ship (mirrors
# record_release_event), and --dry-run suppresses them via conductor's own gate
# (the plan still prints). $gate_sops is nil outside a gate window, so ordinary
# test scopes (e.g. a straggler run) collect nothing.
$gate_sops = nil

# A CI verdict's `ci_red` / `ci_infra_rerun` read OUTSIDE a gate window. Prepare's gem
# CI gate (validate_gems_for_qa → gem_ci_failure) and its pre-publish gate run before
# G3 opens, so gate_sop dropped their reds and the release record never carried them.
# They are held here instead: the next record_gate_open takes them into its window,
# and a prepare that aborts before G3 opens records them on a failed g3_candidate
# attempt (record_held_ci_sops!). Task consumers-await-gem-propagation.
$held_ci_sops = []

# Record a CI-verdict SOP: on the open gate window, else held for the next one.
def ci_gate_sop(sop, cmd, ok)
  return gate_sop(sop, cmd, ok) if $gate_sops

  $held_ci_sops << { "sop" => sop.to_s, "cmd" => cmd.to_s, "result" => ok ? "pass" : "fail" }
rescue StandardError
  nil
end

# A prepare that aborts before G3 opened still records the CI reds it read: one failed
# g3_candidate attempt carrying them, so `ci_red` is on the release record as the SOPs
# say. Best-effort, like every gate write.
def record_held_ci_sops!(release_slug)
  return if release_slug.to_s.empty? || $held_ci_sops.empty?

  record_gate_open(release_slug, "g3_candidate", actor: "avi")
  record_gate_close(release_slug, "g3_candidate", false, metadata: { "aborted" => true, "phase" => "before_pre_qa" })
end

# Push one executed-SOP entry onto the open gate window (no-op outside one).
# String keys + scalar values only, so the buffer embeds .inspect-safe in the
# Base64 conductor payload. Never raises — collection must not break the run.
def gate_sop(sop, cmd, ok, duration_ms = nil)
  return unless $gate_sops

  entry = { "sop" => sop.to_s, "cmd" => cmd.to_s, "result" => ok ? "pass" : "fail" }
  entry["duration_ms"] = duration_ms.to_i if duration_ms
  $gate_sops << entry
rescue StandardError
  nil
end

# Open (or re-enter — GateRun.open! reuses the in-flight attempt) the release's
# gate attempt and start collecting SOPs. Best-effort + dry-run-suppressed.
def record_gate_open(release_slug, key, actor: nil)
  $gate_sops = $held_ci_sops
  $held_ci_sops = []
  actor_ruby = actor.to_s.empty? ? "nil" : actor.to_s.inspect
  conductor(
    "run = GateRun.open!(subject_type: 'release', subject_slug: #{release_slug.inspect}, " \
    "key: #{key.inspect}, actor: #{actor_ruby}, source: 'conductor'); " \
    "puts({ gate: run.key, attempt: run.attempt }.to_json)"
  )
rescue SystemExit, StandardError => e
  say("  ⚠ gate #{key} not opened — board write failed (#{e.message}); deploy continues")
end

# Close the gate attempt with its verdict + the collected SOPs, and stop
# collecting. Best-effort + dry-run-suppressed: callers in a SystemExit rescue
# MUST still re-raise after this — the close never masks an abort.
def record_gate_close(release_slug, key, success, metadata: {})
  sops = $gate_sops || []
  $gate_sops = nil
  # bin/release runs Rails-FREE, so no ActiveSupport .presence here — normalize
  # the metadata by hand (a non-Hash or nil becomes {}).
  meta = metadata.is_a?(Hash) ? metadata : {}
  conductor(
    "run = GateRun.close!(subject_type: 'release', subject_slug: #{release_slug.inspect}, " \
    "key: #{key.inspect}, success: #{success ? 'true' : 'false'}, sops: #{sops.inspect}, " \
    "source: 'conductor', metadata: #{meta.inspect}); " \
    "puts({ gate: run.key, attempt: run.attempt, success: run.success }.to_json)"
  )
rescue SystemExit, StandardError => e
  say("  ⚠ gate #{key} not closed — board write failed (#{e.message}); deploy continues")
end

def record_release_event(release_slug, step_name, status, attrs = {})
  conductor(release_event_ruby(release_slug, step_name, status, attrs))
rescue SystemExit, StandardError => e
  say("  ⚠ release event #{step_name}:#{status} not recorded (#{e.message}); deploy continues")
end

# The conductor snippet that records one release event (record_release_event's,
# shared with the gauntlet's strict record).
def release_event_ruby(release_slug, step_name, status, attrs = {})
  attrs = attrs.dup
  attrs[:source] ||= "conductor"
  attrs[:idempotency_key] ||= [
    release_slug, step_name, status, attrs[:repo], attrs[:app], attrs[:sha], attrs[:url]
  ].compact.join(":")

  payload = attrs.map { |key, value| "#{key}: #{value.inspect}" }.join(", ")
  "r = Release.find_by!(slug: #{release_slug.inspect}); " \
    "Release::Conductor.record_event!(release: r, step: #{step_name.inspect}, status: #{status.inspect}, #{payload}); " \
    "puts({ release_event: #{step_name.inspect}, status: #{status.inspect} }.to_json)"
end

# --- the devnet gauntlet, run by prepare (Release::DevnetGauntletRun) ----------
# A release carrying turf-monster or turf-vault ships only with a completed
# `devnet_gauntlet` event on it (Release::DevnetGauntlet, read by `ship`). That
# rehearsal used to be a manual step after prepare, and on 2026-10-28 `ship` refused
# rel-20261028-6b946d for want of it. Prepare now runs it once QA is green: every
# step of turf-monster's `bin/qa-contest-rehearsal` unattended (--cosign agent), the
# payout arithmetic from the settle transaction, then the event, complete or fail.
#
#   RELEASE_GAUNTLET_STEP_DEADLINE (1200) bounds one rehearsal step (play runs ~4 min).
#   RELEASE_GAUNTLET_DEADLINE (1800)      bounds the whole run (a green one takes ~10 min).
#   RELEASE_DEVNET_RPC_URL                the devnet RPC getTransaction reads.
#   RELEASE_GAUNTLET_DRIVER               the driver to run instead of turf-monster's
#                                         own (test/support/outbound_seams.rb seals it);
#                                         set, no turf-monster tree is cut for it.
#
# The driver is the RELEASE's: it runs from a temporary detached worktree of
# turf-monster at the SHA prepare deployed to QA (with_gauntlet_tree), never the
# primary checkout on main, so a release that changes the driver is tested by its
# own driver. The worktree is a throwaway in a temp dir, removed when the run
# ends, green or red. On a red (or a raise) the driver's state file
# (GAUNTLET_MANIFEST: the contest, its cast, how far it got) is copied out to the
# primary's tmp/qa-rehearsal first, so a devnet contest left open can be resumed or
# closed by hand. A tree a killed run left behind (it holds copies of the primary's
# .env files) is swept, state kept, when the next run cuts its own.
#
# The overall deadline starts BEFORE the tree is cut: the cut's fetch and
# `bundle install` spend the same budget the rehearsal steps do.
GAUNTLET_SKIP_FLAG = "--skip-gauntlet"
GAUNTLET_STEP_DEADLINE_ENV = "RELEASE_GAUNTLET_STEP_DEADLINE"
GAUNTLET_STEP_DEFAULT_DEADLINE = 1200
GAUNTLET_DEADLINE_ENV = "RELEASE_GAUNTLET_DEADLINE"
GAUNTLET_DEFAULT_DEADLINE = 1800
# The release's turf-monster tree is a throwaway, so it is cut in a fresh temp dir
# with this prefix, never under turf-monster/.worktrees/: DeskRoot reads anything
# there as a managed desk (test/docs/throwaway_worktrees_outside_managed_root_docs_test.rb).
GAUNTLET_TREE_PREFIX = "gauntlet-turf-monster-"
# The gitignored env files the driver's Rails boot reads, copied from the primary
# so the release tree boots with the primary's env (bin/agent-worktree copies the
# same pair into every desk).
GAUNTLET_TREE_ENV_FILES = %w[.env .env.development .env.local .env.development.local].freeze
DEVNET_RPC_ENV = "RELEASE_DEVNET_RPC_URL"
DEVNET_RPC_DEFAULT = "https://api.devnet.solana.com"
GAUNTLET_DRIVER = "bin/qa-contest-rehearsal"
GAUNTLET_DRIVER_ENV = "RELEASE_GAUNTLET_DRIVER"
GAUNTLET_MANIFEST = "tmp/qa-rehearsal/current.json"
# Where a red run's state file is kept, in the turf-monster primary (gitignored tmp/).
GAUNTLET_STATE_KEEP_DIR = "tmp/qa-rehearsal"
# EventUsage::FIELDS, as the string keys capture_move_usage answers with.
GAUNTLET_USAGE_FIELDS = %w[model tokens_in tokens_out cost].freeze
# The hub's Bundler and Ruby load-path settings must not leak into turf-monster's
# own boot (a nil value unsets the key in the child).
GAUNTLET_ENV_SCRUB = %w[BUNDLE_GEMFILE BUNDLE_BIN_PATH BUNDLER_SETUP BUNDLER_VERSION RUBYOPT RUBYLIB]
                     .to_h { |k| [k, nil] }.freeze

def gauntlet_step_deadline = env_deadline(GAUNTLET_STEP_DEADLINE_ENV, GAUNTLET_STEP_DEFAULT_DEADLINE)
def gauntlet_deadline = env_deadline(GAUNTLET_DEADLINE_ENV, GAUNTLET_DEFAULT_DEADLINE)
# The monotonic clock the gauntlet's overall deadline is read on (DevnetGauntletRun's).
def gauntlet_clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
# Where the throwaway turf-monster trees are cut, and swept from.
def gauntlet_tmp_root = Dir.tmpdir
# A leftover tree older than this is a killed run's: a live one ends inside its
# deadline (the cut included), so twice the deadline cannot be a run in flight.
def gauntlet_tree_stale_after = gauntlet_deadline * 2

# The step of prepare after QA green: run the gauntlet when the release owes one.
# Returns :not_required, :skipped, :dry, :recorded (one is already on the release),
# :completed, :red (a red step, recorded `fail`) or :unrecorded (a green run whose
# record did not land). The last two make prepare exit PREPARE_GAUNTLET_RED_EXIT.
# It never aborts: the release has already assembled on QA, and an abort here would
# report the run as failing before QA green.
#
# `shas` is { repo => sha } QA runs now (prepare's qa_shas). The record carries the
# Turf repos' SHAs, and only a green record for exactly those counts as done: new
# Turf code on QA earns a new gauntlet (Release::DevnetGauntlet.covers?).
def prepare_devnet_gauntlet!(rel_slug, repos, skip: false, shas: {})
  turf = Release::DevnetGauntlet.turf_repos(Array(repos).map { |g| g["repo"] })
  return :not_required if turf.empty?

  turf_shas = turf.to_h { |r| [r, shas.to_h[r].to_s] }

  say("")
  if skip
    say("⚠ #{GAUNTLET_SKIP_FLAG}: no devnet gauntlet ran for #{turf.join(', ')}. `bin/release ship` still refuses " \
        "this release until one is recorded (or Alex McRitchie's words ride #{Release::DevnetGauntlet::SKIP_FLAG}).")
    return :skipped
  end
  if DRY
    tree = turf_shas["turf-monster"].to_s.empty? ? repo_path("turf-monster") : "turf-monster@#{turf_shas['turf-monster'][0, 7]}"
    say("  [dry-run] devnet gauntlet for #{turf.join(', ')}: (cd #{tree}, deadline #{gauntlet_deadline.round}s) " \
        "#{Release::DevnetGauntletRun::STEPS.map { |_, argv| "#{GAUNTLET_DRIVER} #{argv.join(' ')}" }.join(' → ')}")
    return :dry
  end
  if devnet_gauntlet_recorded?(rel_slug, turf, turf_shas)
    say("✓ devnet gauntlet already recorded on #{rel_slug} for #{turf_shas.map { |r, sha| "#{r}@#{sha[0, 7]}" }.join(', ')}; " \
        "not running a second contest")
    return :recorded
  end
  blank = turf_shas.select { |_, sha| sha.empty? }.keys
  say("  ⚠ no QA SHA for #{blank.join(', ')}: this gauntlet cannot be bound to that code, so ship will refuse it") if blank.any?

  step("devnet gauntlet: Turf Monster contest-rehearsal on QA (devnet), unattended, for #{turf.join(', ')}")
  usage_key = "release:#{rel_slug}:#{Release::DevnetGauntlet::STEP}"
  seed_gauntlet_usage(usage_key)
  warm_gauntlet_secrets!
  started = Time.now
  clock_started = gauntlet_clock # before the tree is cut: the cut spends the overall budget too
  result = with_gauntlet_tree(turf, turf_shas) { |root| devnet_gauntlet_runner(root, started_at: clock_started).call }
  metadata = result.metadata.merge("repos" => turf, "shas" => turf_shas, "seconds" => (Time.now - started).round)
  attrs = gauntlet_event_attrs(capture_move_usage(usage_key), metadata, result)

  if result.ok?
    say("✓ devnet gauntlet green: contest #{metadata['contest']} · settle #{metadata['settle_signature']} · " \
        "close #{metadata['close_signature']}")
    return :completed if record_gauntlet_event!(rel_slug, "completed", attrs)

    # Loud, not "deploy continues": a green run with no record leaves ship refusing.
    say("✗ the green devnet gauntlet was NOT recorded on #{rel_slug}, so `bin/release ship` will refuse it. " \
        "Record it: POST /api/v1/releases/current/events/#{Release::DevnetGauntlet::STEP}/complete with metadata " \
        "#{metadata.slice('contest', 'settle_signature', 'close_signature').to_json} (task-board-api.md).")
    return :unrecorded
  end

  recorded = record_gauntlet_event!(rel_slug, "failed", attrs)
  say("✗ devnet gauntlet RED at step `#{result.step}`: #{result.reason}")
  say("  #{recorded ? 'Recorded' : 'Could NOT record'} devnet_gauntlet fail on #{rel_slug}. `bin/release ship` " \
      "refuses it until a green gauntlet is recorded: fix forward, or eject the Turf task " \
      "(`bin/release eject <task> --feedback \"…\"`), then re-run `bin/release prepare`.")
  :red
end

# The gauntlet's record, strict: true when the board took it, false (and why) when not.
def record_gauntlet_event!(rel_slug, status, attrs)
  conductor(release_event_ruby(rel_slug, Release::DevnetGauntlet::STEP, status, attrs))
  true
rescue SystemExit, StandardError => e
  say("  ⚠ release event #{Release::DevnetGauntlet::STEP}:#{status} not recorded (#{e.message})")
  false
end

# Has the release a green gauntlet for the Turf code QA runs now? A re-run of
# prepare must not run a second contest for the same code, and must run one for new
# code. It reads the same newest-terminal-event fragment the ship reads, and the
# same rule (Release::DevnetGauntlet.covers?). An unreadable board answers false:
# one more devnet contest is cheaper than a ship refused for the lack of one.
def devnet_gauntlet_recorded?(rel_slug, turf, shas)
  out = conductor(
    "r = Release.find_by!(slug: #{rel_slug.inspect}); puts({ #{Release::DevnetGauntlet::SNAPSHOT_RUBY} }.to_json)",
    read_only: true
  )
  out.is_a?(Hash) && Release::DevnetGauntlet.covers?(out[Release::DevnetGauntlet::STEP], turf: turf, shas: shas)
rescue SystemExit, StandardError => e
  say("  ⚠ could not read whether #{rel_slug} has a devnet gauntlet (#{e.message}); running one")
  false
end

# The event's attrs. Usage comes from this session's transcript across the run
# (seeded before it, captured after), never typed: with all four fields it is an
# agent event (EventUsage), without them the conductor's own, like every other
# event bin/release writes. The key carries the contest, so a later green run is a
# new row, not a replay of an earlier red one; and the Turf SHAs, so a red on NEW
# code at the same step and duration as an earlier red is its own row, not
# swallowed as a replay of the old one.
def gauntlet_event_attrs(usage, metadata, result)
  shas = metadata["shas"].to_h.sort.map { |repo, sha| "#{repo}@#{sha}" unless sha.to_s.empty? }.compact
  attrs = { actor: "turf_monster", metadata: metadata,
            message: result.ok? ? "contest-rehearsal green on QA (devnet)" : "red at #{result.step}: #{result.reason}",
            idempotency_key: ["devnet_gauntlet", result.ok? ? "completed" : "failed",
                              metadata["contest"] || metadata["failed_step"], metadata["seconds"], *shas]
                             .compact.join(":") }
  usage = usage.is_a?(Hash) ? usage : {}
  full = GAUNTLET_USAGE_FIELDS.all? { |f| !usage[f].to_s.strip.empty? }
  attrs[:source] = full ? "agent" : "conductor"
  GAUNTLET_USAGE_FIELDS.each { |f| attrs[f.to_sym] = usage[f] unless usage[f].to_s.strip.empty? }
  attrs
end

def seed_gauntlet_usage(key)
  session, provider = conductor_session_identity
  return if session.to_s.empty?

  TaskUsageBaseline.new(session: session, provider: provider, dir: release_usage_dir).seed(key)
rescue StandardError
  nil
end

def devnet_gauntlet_runner(root, started_at: nil)
  Release::DevnetGauntletRun.new(
    driver: ->(argv, budget) { run_gauntlet_step(root, argv, budget: budget) },
    manifest: -> { JSON.parse(File.read(File.join(root, GAUNTLET_MANIFEST))) },
    transaction: ->(signature) { devnet_transaction(signature) },
    say: ->(line) { say(line) },
    deadline: gauntlet_deadline, deadline_env: GAUNTLET_DEADLINE_ENV,
    clock: -> { gauntlet_clock }, started_at: started_at
  )
end

# Yields the turf-monster tree the driver runs from: a temporary detached worktree
# at the turf-monster SHA prepare deployed to QA, removed when the block returns
# (or raises). Answers the block's Result, or a red one at step `tree` when the
# release's tree cannot be cut: a gauntlet run by another tree's driver would be
# recorded as this release's, which is the defect this exists to close.
#
# Two cases run from the primary instead, and say so: an overridden driver
# (GAUNTLET_DRIVER_ENV: not turf-monster's driver, so there is no tree of it to
# pin, and a sealed test child never writes turf-monster's .git), and a release
# without turf-monster (turf-vault alone: QA's turf-monster is not this release's
# code, so there is no release tree of it).
def with_gauntlet_tree(turf, shas)
  primary = repo_path("turf-monster")
  sha = shas.to_h["turf-monster"].to_s.strip
  return yield(primary) unless ENV[GAUNTLET_DRIVER_ENV].to_s.strip.empty?

  unless turf.include?("turf-monster")
    say("  turf-monster is not on this release: the driver runs from the primary checkout (#{primary})")
    return yield(primary)
  end
  return gauntlet_tree_red("no QA SHA for turf-monster, so there is no release tree to run the driver from") if sha.empty?

  sweep_stale_gauntlet_trees(primary)
  path = Dir.mktmpdir(GAUNTLET_TREE_PREFIX, gauntlet_tmp_root)
  result = nil
  begin
    error = cut_gauntlet_tree(primary, path, sha)
    return gauntlet_tree_red(error) if error

    say("  gauntlet driver: turf-monster@#{sha[0, 7]} (#{path}), the tree prepare deployed to QA")
    result = yield(path)
  ensure
    # A red, or a raise (result still nil): the contest may be open on devnet.
    keep_gauntlet_state(primary, path, sha[0, 7]) unless result.respond_to?(:ok?) && result.ok?
    remove_gauntlet_tree(primary, path)
  end
end

# Copies a run's state file (GAUNTLET_MANIFEST) out of its tree into the primary's
# GAUNTLET_STATE_KEEP_DIR, under a name of its own (never over current.json, which
# a hand-run rehearsal in the primary may be using), and says how to use it.
# Answers the kept path, or nil when the run left no state.
def keep_gauntlet_state(primary, path, label)
  source = File.join(path, GAUNTLET_MANIFEST)
  return nil unless File.file?(source)

  dir = File.join(primary, GAUNTLET_STATE_KEEP_DIR)
  FileUtils.mkdir_p(dir)
  kept = File.join(dir, "release-gauntlet-#{label}-#{Time.now.utc.strftime('%Y%m%dT%H%M%SZ')}-#{Process.pid}.json")
  FileUtils.cp(source, kept)
  say("  kept the gauntlet's devnet state: #{kept}. To resume or close its contest by hand, copy it to " \
      "#{File.join(dir, 'current.json')} and run the next `#{GAUNTLET_DRIVER}` step from turf-monster " \
      "(docs/agents/agents/turf_monster/sops/contest-rehearsal.md).")
  kept
rescue SystemCallError => e
  say("  ⚠ could not keep the gauntlet's state file #{source} (#{e.message}); it goes with the tree")
  nil
end

# Removes the trees a killed run left in gauntlet_tmp_root (a SIGKILL skips the
# ensure): each holds copies of the primary's .env files, and may hold the state
# of a contest left open. State kept first, then the tree removed. A tree younger
# than gauntlet_tree_stale_after may be a run in flight, and is left alone.
def sweep_stale_gauntlet_trees(primary)
  cutoff = Time.now - gauntlet_tree_stale_after
  Dir.glob(File.join(gauntlet_tmp_root, "#{GAUNTLET_TREE_PREFIX}*")).each do |stale|
    next unless File.directory?(stale) && File.mtime(stale) < cutoff

    say("  sweeping a stale gauntlet tree a killed run left behind: #{stale}")
    keep_gauntlet_state(primary, stale, "stale")
    remove_gauntlet_tree(primary, stale)
  end
rescue SystemCallError => e
  say("  ⚠ could not sweep stale gauntlet trees (#{e.message})")
end

# Cuts `path` as a detached worktree of `primary` at `sha` and readies it for the
# driver. Answers nil, or why it could not.
def cut_gauntlet_tree(primary, path, sha)
  sh("git", "-C", primary, "worktree", "prune", capture: true) # a killed run's leftover registration
  _, present = sh("git", "-C", primary, "cat-file", "-e", "#{sha}^{commit}", capture: true)
  sh("git", "-C", primary, "fetch", "--quiet", "origin", sha, capture: true) unless present
  out, ok = sh("git", "-C", primary, "worktree", "add", "--detach", path, sha, capture: true)
  return "could not cut a turf-monster worktree at #{sha[0, 7]} (`git worktree add --detach`): #{out.to_s.strip}" unless ok

  GAUNTLET_TREE_ENV_FILES.each do |name|
    source = File.join(primary, name)
    FileUtils.cp(source, File.join(path, name)) if File.file?(source)
  end
  bundle_gauntlet_tree(path)
end

# The release may change turf-monster's Gemfile.lock: install what it pins. Answers
# nil, or why the bundle is unsatisfied.
# Through the tree's own bundler (suite_bundle_argv: its bin/bundle binstub when it
# has one), as every other release tree's bundle runs; a bare `bundle` resolves to
# whatever the conductor's PATH holds. Bounded by the gauntlet's overall deadline.
def bundle_gauntlet_tree(path)
  bundle = suite_bundle_argv(path)
  bound = { deadline: gauntlet_deadline, deadline_env: GAUNTLET_DEADLINE_ENV }
  return nil if sh(*bundle, "check", capture: true, chdir: path, env: GAUNTLET_ENV_SCRUB, **bound)[1]

  out, ok = sh(*bundle, "install", "--quiet", capture: true, chdir: path, env: GAUNTLET_ENV_SCRUB, **bound)
  ok ? nil : "`#{bundle.join(' ')} install` failed in the release's turf-monster tree: #{out.to_s.lines.last.to_s.strip}"
end

def remove_gauntlet_tree(primary, path)
  sh("git", "-C", primary, "worktree", "remove", "--force", path, capture: true) if File.exist?(path)
  FileUtils.rm_rf(path)
  sh("git", "-C", primary, "worktree", "prune", capture: true)
rescue SystemCallError => e
  say("  ⚠ could not remove the gauntlet's turf-monster tree #{path} (#{e.message}); remove it by hand")
end

def gauntlet_tree_red(reason)
  Release::DevnetGauntletRun::Result.new(ok: false, step: "tree", reason: reason,
                                         metadata: { "steps" => {}, "failed_step" => "tree", "reason" => reason })
end

# One rehearsal step from the release's turf-monster tree, streamed to this log
# and captured for the check. Bounded like every child on the release path, by
# the step's own deadline or what the overall one leaves, whichever is shorter.
# The Heroku token prepare exported (ensure_heroku_token!) reaches the driver's
# `heroku run` through the inherited environment.
# --- the gauntlet's wallets come from the secret cache (soul-secret-sets) ------
# On the night of 2026-11-08 a release waited four hours on one live
# `op item get solana.mack.agent` inside the driver (turf-monster's KeyStore). The
# two wallets the driver signs with are Avi's soul set (config/soul_secret_sets.yml):
# prepare warms that set first, bounded and never fatal, and the driver's PATH
# starts with bin/shims/op-cache, whose `op item get` answers from the cache. A
# stalled 1Password after the warm no longer stops the gauntlet.
GAUNTLET_SOUL = "avi"
GAUNTLET_WARM_DEADLINE = 90
GAUNTLET_OP_SHIM_DIR = File.join(__dir__, "shims", "op-cache")

# The real `op`, for the shim's pass-through: SECRET_OP_BIN, else the first `op`
# on PATH that is not the shim, else Homebrew's.
def gauntlet_real_op(env = ENV)
  named = env["SECRET_OP_BIN"].to_s.strip
  return named unless named.empty?

  env["PATH"].to_s.split(File::PATH_SEPARATOR).each do |dir|
    next if dir.empty? || File.expand_path(dir) == File.expand_path(GAUNTLET_OP_SHIM_DIR)

    path = File.join(dir, "op")
    return path if File.file?(path) && File.executable?(path)
  end
  "/opt/homebrew/bin/op"
end

# The driver's environment: the Bundler scrub, plus the op shim first on PATH.
def gauntlet_child_env(env = ENV)
  path = [GAUNTLET_OP_SHIM_DIR, env["PATH"].to_s].reject(&:empty?).join(File::PATH_SEPARATOR)
  GAUNTLET_ENV_SCRUB.merge("PATH" => path, "MCR_OP_SHIM_SOUL" => GAUNTLET_SOUL,
                           "MCR_OP_SHIM_REAL" => gauntlet_real_op(env))
end

# Warm Avi's set before the gauntlet: a fresh entry costs no 1Password read; a
# stale one is read once, bounded. Never fatal: a failed warm leaves the driver
# its shim, which reads 1Password on a miss. Not in a sandboxed (test) process
# unless the test asks (RELEASE_GAUNTLET_WARM=1): a test must never reach a real read.
def warm_gauntlet_secrets!
  return if DRY

  require_relative "../lib/task_usage_sandbox"
  sandboxed = ENV["RAILS_ENV"] == "test" || TaskUsageSandbox.active?(TaskUsageSandbox.guard_env(ENV))
  return if sandboxed && ENV["RELEASE_GAUNTLET_WARM"] != "1"

  result = BoundedCommand.run(nil, [File.join(__dir__, "secret"), "warm", GAUNTLET_SOUL],
                              deadline: GAUNTLET_WARM_DEADLINE, pgroup: true, stream: $stdout,
                              err: [:child, :out], in: File::NULL)
  return if result.success?

  say("  ⚠ the gauntlet's wallets did not all warm#{result.timed_out? ? " within #{GAUNTLET_WARM_DEADLINE}s" : ''}; " \
      "the driver reads 1Password for any it lacks")
rescue SystemCallError => e
  say("  ⚠ could not warm the gauntlet's wallets (#{e.message}); the driver reads 1Password for any it lacks")
end

def run_gauntlet_step(root, argv, budget: nil)
  ensure_heroku_token! if PROD
  driver = ENV[GAUNTLET_DRIVER_ENV].to_s.strip
  cmd = [driver.empty? ? File.join(root, GAUNTLET_DRIVER) : driver, *argv]
  deadline = gauntlet_step_deadline
  bound_env = GAUNTLET_STEP_DEADLINE_ENV
  deadline, bound_env = budget, GAUNTLET_DEADLINE_ENV if budget && budget < deadline
  result = BoundedCommand.run(gauntlet_child_env, cmd, deadline: deadline, pgroup: true, stream: $stdout,
                                                       err: [:child, :out], in: File::NULL, chdir: root)
  out = result.out.to_s
  out += "\n#{deadline_kill_line([GAUNTLET_DRIVER, *argv], deadline, bound_env)}\n" if result.timed_out?
  [out, result.success?]
rescue SystemCallError => e
  ["could not run #{GAUNTLET_DRIVER}: #{e.message}", false]
end

# devnet getTransaction's `result` for the settle signature. Retries a few times:
# a just-confirmed transaction can take a moment to be served, and the public RPC
# rate-limits.
def devnet_transaction(signature, attempts: 4)
  require "net/http"
  uri = URI(ENV[DEVNET_RPC_ENV].to_s.strip.empty? ? DEVNET_RPC_DEFAULT : ENV[DEVNET_RPC_ENV].strip)
  body = { jsonrpc: "2.0", id: 1, method: "getTransaction",
           params: [signature, { encoding: "json", commitment: "confirmed", maxSupportedTransactionVersion: 0 }] }
  last = nil
  attempts.times do |i|
    sleep(3 * i) if i.positive?
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = 15
    http.read_timeout = 30
    res = http.post(uri.request_uri, JSON.generate(body), "Content-Type" => "application/json")
    data = JSON.parse(res.body.to_s) rescue nil
    last = data.is_a?(Hash) ? (data["error"] || "HTTP #{res.code}") : "HTTP #{res.code}"
    return data["result"] if data.is_a?(Hash) && data["result"]
  rescue StandardError => e
    last = e.message
  end
  raise "devnet getTransaction(#{signature}) gave no transaction after #{attempts} tries: #{last.inspect}"
end

# --- deploy-side usage capture (best-effort) --------------------------------
# The conductor flips task stages on PROD via `heroku run`, where there is NO
# local transcript — so we capture the per-transition usage delta HERE (locally,
# in the release conductor's own session) and thread model/tokens/cost into the
# conductor snippet, which sets Current.task_event_* before the flip so the
# resulting TaskEvent carries usage. Mirrors bin/task's autofill: diff the
# session's cumulative totals against the baseline seeded at the matching
# `bin/task intent`, then advance the baseline. Resolves the same baseline dir as
# bin/task (honors TASK_USAGE_DIR; else <projects>/.agents/task-usage).
def release_usage_dir
  pinned = ENV["TASK_USAGE_DIR"].to_s.strip
  # Same live-store fallback bin/task carries, so it takes the same fail-closed
  # sandbox guard (lib/task_usage_sandbox.rb): under TASK_USAGE_SANDBOX an
  # unpinned run aborts rather than writing the operator's real cost store. The raw
  # fallback is the guard's ARGUMENT, not a local handed to it afterwards — see
  # bin/task#usage_dir and test/lib/state_store_containment_test.rb.
  TaskUsageSandbox.enforce!(
    pinned.empty? ? File.join(projects_root, ".agents", "task-usage") : pinned,
    store: "task-usage"
  )
end

# The captured per-transition usage for one task slug, or {} when there's no
# session / transcript / delta. String keys + scalar values, so it's safe inside
# the Ruby-literal conductor snippet (Base64-encoded by conductor_payload).
def capture_move_usage(slug)
  session, provider = conductor_session_identity
  return {} if session.to_s.empty?

  capture = TaskUsageBaseline.new(session: session, provider: provider, dir: release_usage_dir).capture_delta(slug)
  return {} unless capture

  usage = {}
  usage["model"] = capture.model if capture.model
  if capture.usage?
    usage["tokens_in"]  = capture.tokens_in
    usage["tokens_out"] = capture.tokens_out
    usage["cost"]       = format("%.4f", capture.cost) if capture.cost
  end
  usage
rescue StandardError
  {}
end

# The { slug => usage } map for a set of slugs (slugs with no capturable usage
# are dropped, keeping the snippet small). A no-op in --dry-run: capture_delta
# ADVANCES the baseline, and a dry-run must mutate nothing.
def move_usage_map(slugs)
  return {} if DRY

  Array(slugs).each_with_object({}) do |slug, map|
    usage = capture_move_usage(slug)
    map[slug] = usage unless usage.empty?
  end
end

# Thin wrappers over the pure, unit-tested Release::Cli parsers — they consume
# from this process's ARGV so the subcommands read the same way as before.
def opt_values(flag) = Release::Cli.opt_values(ARGV, flag)
def opt_value(flag)  = Release::Cli.opt_value(ARGV, flag)

def confirm(prompt)
  return true if ASSUME_YES || DRY

  # A non-interactive shell (no TTY) has no human to answer the prompt. The old
  # code read `$stdin.gets` → nil (EOF) → "" casecmp "y" → FALSE, so callers that
  # `return unless confirm(...)` (prepare) SILENTLY no-op'd — "looked like it ran
  # but nothing deployed", the SOP's flagged "dangerous one". Fail LOUDLY instead:
  # abort with the --yes escape hatch so a hands-off run must OPT IN to skipping
  # the gate rather than silently skipping the ACTION. This makes prepare's confirm
  # path consistent with ship/archive (which already `abort! unless confirm`).
  # --yes/--dry-run returned above, so they never reach here — the bypass is intact.
  abort!("non-interactive shell — pass --yes to run this non-interactively") unless $stdin.tty?

  $stdout.print("#{prompt} [y/N] ")
  answer = $stdin.gets
  # EOF (Ctrl-D) on an otherwise-interactive stdin: still no answer — abort, never
  # fold it into a false that a caller mistakes for a deliberate "no".
  abort!("EOF on stdin — pass --yes to run this non-interactively") if answer.nil?
  answer.strip.casecmp("y").zero?
end

# THE SHIP-AUTHORITY SEAM — how `ship` takes production authority, in the mode the
# launch chose (ShipAuthority; bin/lib/ship_authority.rb). `ask` is the confirm
# prompt above, `timed` (the config default) posts the request on the release and
# waits on the operator window, `auto` (`--yes` alone) proceeds on green. Every
# mode records the same two ship_authorized events, so the tracker's Confirming →
# Confirmed stamps and the /deployments Approve button see one shape. The reader
# is one prod-board read per poll, BEST-EFFORT on the way (a blip retries) and
# FAIL-CLOSED at the lapse (an unreadable release at the window end refuses).
def ship_authority!(rel_slug, by, mode, clearance: nil, cleared_by: nil)
  reader = lambda do |blockers:|
    conductor(
      "r = Release.find_by!(slug: #{rel_slug.inspect}); s = r.ship_authorization_state; " \
      "puts(s.slice('granted', 'granted_by', 'granted_via')" \
      ".merge('blockers' => (#{blockers ? 'true' : 'false'} && !s['granted'] ? r.ship_window_lapse_blockers : [])).to_json)",
      read_only: true
    )
  rescue SystemExit, StandardError => e
    say("  ⚠ ship-authority read failed (#{e.message}); retrying")
    nil
  end
  # A timed run keys its request, grant, and lapse on its own window end
  # (ShipAuthority.idempotency_key), so a re-run posts a FRESH request, and neither
  # the old grant nor the old lapse can answer it. The grant key matches the one
  # Release#grant_ship_authorization! derives, so the web Approve and ship's own
  # completion stay one row. A cleared run keys both rows on its own `cleared_at`.
  # ask/auto carry neither and keep the default key.
  recorder = lambda do |status, metadata|
    attrs = { actor: by, metadata: metadata }
    key = ShipAuthority.idempotency_key(rel_slug, status, metadata)
    attrs[:idempotency_key] = key if key
    record_release_event(rel_slug, ShipAuthority::STEP, status, attrs)
  end
  result = ShipAuthority.take!(
    mode: mode, release_slug: rel_slug, minutes: Devops::Windows.minutes("production"), dry: DRY,
    recorder: recorder, reader: reader, confirmer: ->(prompt) { confirm(prompt) }, say: ->(line) { say(line) },
    clearance: clearance, cleared_by: cleared_by
  )
  say("  ship authority: #{result} (--mode #{mode})")
rescue ShipAuthority::Refused => e
  abort!(e.message)
end

# Poll <url>/up until it returns 200 (the dyno booted) or the attempts run out,
# sleeping `delay`s between tries. Returns true on a 200, false on timeout. This
# closes the /up-smoke race in `prepare`: `bin/qa-server deploy` returns once the
# push is accepted, but a slow dyno may still be booting, so the release would
# record QA + assemble against an app that isn't serving yet.
#
# An empty url (an app with no QA review url) returns true — there's nothing to
# smoke. A dry-run prints the plan and returns true (executes nothing).
def wait_for_boot(url, attempts: 30, delay: 5)
  return true if url.to_s.empty?
  if DRY
    step("wait for boot: poll #{url}/up until 200 (≤ #{attempts}×#{delay}s)")
    return true
  end

  step("wait for boot: #{url}/up (≤ #{attempts}×#{delay}s)")
  attempts.times do |i|
    code, = sh("/usr/bin/curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "#{url}/up", capture: true)
    if code.to_s.strip == "200"
      say("  /up → 200 (booted after #{i + 1} poll#{i.zero? ? '' : 's'})")
      return true
    end
    break if i == attempts - 1

    sleep(delay)
  end
  say("  ⚠ /up never returned 200 after #{attempts} polls — dyno may still be booting")
  false
end

# --- post-deploy command hook ----------------------------------------------
# Run each release member's declared `devops.post_deploy_cmd` via `heroku run` on
# the just-deployed app — the QA heroku app on `prepare` (target: :qa), the
# production app on `ship` (target: :prod). The {task, app, cmd} plan + the
# QA-vs-prod target resolution are the unit-tested Release::PostDeploy.plan; this
# CLI owns only the `heroku run` I/O, the abort-on-failure, and the checks_run
# record. Commands are expected IDEMPOTENT, so a re-run after a failure just
# re-runs them (partial-deploy semantics: the release stays recoverable).
#
# Aborts the WHOLE pipeline on the first non-zero exit (so a bad backfill stops
# the release instead of shipping past it). A declared command with no resolvable
# target app (e.g. a gem, or an app missing from qa_environments.yml) is a hard
# abort — a declared command must never silently no-op. --dry-run PRINTS the
# command + target app and executes nothing.
def run_post_deploy(repos, target:)
  plan = Release::PostDeploy.plan(repos, qa_environments: QA_ENVIRONMENTS, target: target,
                                         qa_exempt_repos: Release::PostDeploy.qa_exempt_repos(RELEASE_REPOS))
  return if plan.empty?

  phase  = target == :qa ? "QA" : "prod"
  subcmd = target == :qa ? "prepare" : "ship"
  say("")
  step("post-deploy hooks (#{phase}): #{plan.size} command(s)")
  plan.each do |entry|
    task = entry["task"]
    app  = entry["app"]
    cmd  = entry["cmd"]
    # Members that declared the SAME work (in either the rails or the rake spelling)
    # were folded into this one entry by Release::PostDeploy.dedupe — one dyno, but
    # the [post-deploy] check is still stamped on EVERY one of them below, so a
    # folded member never loses its record.
    tasks = Array(entry["tasks"])
    tasks = [task] if tasks.empty?
    label = tasks.join(", ")
    # A repo DECLARING `qa_evidence: exempt` has no QA app by decision, so its QA
    # post-deploy is SKIPPED — loudly, per entry, never dropped. Only PostDeploy.plan
    # sets "skip", and only at :qa for a declared repo; the command still runs on
    # production at ship. Every other blank app falls through to the abort below.
    if entry["skip"] == Release::PostDeploy::SKIP_QA_EXEMPT
      say("  post-deploy #{label} (#{entry['repo']}): SKIPPED at QA — #{entry['repo']} declares " \
          "qa_evidence: exempt in config/release_repos.yml (no QA app); `#{cmd}` runs on production at ship")
      next
    end
    # Unroutable declared command (a gem, or an app missing from qa_environments)
    # is a HARD abort, never a silent no-op. Intentionally BEFORE the DRY gate: a
    # dry-run must surface this misconfig (it would block the real run) rather than
    # preview past it.
    abort!("task #{label} (#{entry['repo']}) declares a post_deploy_cmd but has no #{phase} app in " \
           "config/qa_environments.yml#{target == :prod ? ' or its prod_deploy' : ''} — register one or " \
           "clear devops.post_deploy_cmd") if app.empty?

    # One canonical argv drives BOTH the preview and the real run, so --dry-run
    # prints exactly what executes. It is built by the unit-tested
    # Release::PostDeploy.heroku_argv — `--exit-code` (the flag that makes a failing
    # remote command turn this hook red) is asserted there rather than trusted here.
    heroku_argv = Release::PostDeploy.heroku_argv(app: app, cmd: cmd)
    printed = heroku_argv.join(" ")

    if DRY
      say("  [dry-run] post-deploy #{label}: #{printed}")
      next
    end

    step("post-deploy #{label}: #{printed}")
    post_deploy_scope = target == :qa ? "qa_post_deploy" : "prod_post_deploy"
    out, ok = run_test_scope(post_deploy_scope, *heroku_argv, capture: true, repo: app, label: "#{label}: #{cmd}")
    print(out)
    tasks.each { |slug| record_post_deploy_check(task: slug, app: app, cmd: cmd, ok: ok) }
    # In ship, add successful runs to the partial-ship "what's live" trail.
    @ship_live << "post-deploy `#{cmd}` on #{app} (#{label})" if ok && defined?(@ship_live) && @ship_live
    abort!("post-deploy command failed for #{label} on #{app}: `#{cmd}` — fix it, then re-run " \
           "`#{RELEASE_SELF_CMD} #{subcmd}` (the command is idempotent; a re-run resumes)") unless ok
  end
end

# Stamp the [post-deploy] outcome on the member task's checks_run via the board
# conductor (read-merge-write, idempotent — see Release::Conductor). A board WRITE,
# so it routes through `conductor` (suppressed under --dry-run; run_post_deploy
# never reaches here in dry-run, but the gate keeps it safe).
def record_post_deploy_check(task:, app:, cmd:, ok:)
  conductor(
    "c = Release::Conductor.record_post_deploy_check(" \
    "task_slug: #{task.inspect}, app: #{app.inspect}, cmd: #{cmd.inspect}, ok: #{ok.inspect}); " \
    "puts({ task: #{task.inspect}, checks: c.size }.to_json)"
  )
end

# --- gem publishing (producer-first) ---------------------------------------
# Build + push one gem, then tag its repo. Each failure aborts loudly with the
# fix, never swallowed — a half-published release is worse than a stopped one.
def publish_gem(repo, version, before_push: nil, resume: "bin/release ship")
  path = repo_path(repo)
  abort!("gem repo not found at #{path} — clone it as a sibling at the projects root") unless DRY || Dir.exist?(path)

  meta    = RELEASE_REPOS.dig("gems", repo) || {}
  gemspec = meta["gemspec"].to_s.empty? ? "#{repo}.gemspec" : meta["gemspec"]
  artifact = File.join(Dir.tmpdir, "release-#{repo}-#{version}.gem")

  # 1. Gate on the gem's own release-check (--build = syntax + unit + build) when
  #    it ships one, so a red gem never gets pushed.
  gem_release_check!(repo)

  # 2. Build the push artifact at a known path.
  step("gem build: #{repo} #{gemspec} → #{artifact}")
  _, built = sh("gem", "build", gemspec, "--output", artifact, chdir: path)
  abort!("gem build failed for #{repo} #{version} — aborting before push") unless built || DRY

  # The ship's last look at the artifact: it aborts here, with nothing pushed.
  before_push&.call(artifact) unless DRY

  # 3. Push to RubyGems.
  step("gem push: #{artifact}")
  _, pushed = sh("gem", "push", artifact)
  abort!("gem push failed for #{repo} #{version}. Nothing downstream deployed. Check `gem signin` first, then " \
         "re-run `#{resume}`: it resumes. If RubyGems says the version exists but the listing does not " \
         "show it, it was yanked and can never be pushed again: the RELEASE owns the version, not any PR, so " \
         "commit an advanced #{meta['version_file']} directly onto #{repo}'s `accepted` (a PR editing it is " \
         "refused by bin/dor-check), then re-run prepare.") unless pushed || DRY

  # 4. Tag the gem repo so the published version is reproducible from git.
  tag = "v#{version}"
  step("git tag #{tag} in #{repo}")
  sh("git", "-C", path, "tag", "-a", tag, "-m", "Release #{repo} #{tag}")
  _, tagged = sh("git", "-C", path, "push", "origin", tag, capture: true)
  # NON-FATAL on purpose: the gem is already live, so aborting here would strand
  # this sweep's consumer lock bumps and QA for a publish that succeeded. But it
  # is no longer quiet: the tag is the record every later allocation reads, and
  # without it on origin the next sweep from any clone lacking it REFUSES this gem
  # (Release::GemVersion.allocation) rather than skipping it forever.
  if tagged || DRY
    say("  (tag #{tag} push ok)") unless DRY
  else
    say("  ⚠ tag #{tag} did NOT reach origin — push it now: git -C #{path} push origin #{tag}. Until it " \
        "lands, a sweep from any clone without it REFUSES #{repo} (/tasks/untagged-gem-publish-strands-work)")
  end
end

# The gem's own release-check (--build), run in its primary at the checked-out tip.
def gem_release_check!(repo)
  path = repo_path(repo)
  rc = gem_meta_for(repo)["release_check"]
  return unless rc && (DRY || File.exist?(File.join(path, rc)))

  step("gem check: #{repo} #{rc} --build")
  _, ok = run_test_scope("gem_release_check", rc, "--build", chdir: path, repo: repo, label: "#{rc} --build")
  abort!("#{repo} release-check failed — fix before publishing (nothing pushed)") unless ok || DRY
end

# Build and push one gem's RELEASE CANDIDATE (x.y.z.rcN) from `tip`, then tag it.
# The tree at `tip` declares the final x.y.z and stays that way: the candidate's
# version is written into the gem's ship workspace for the build and put back. A
# candidate can be published again under the next number, so a failure here costs
# a re-run and no version.
def publish_gem_candidate(repo, tip, final, candidate)
  path         = repo_path(repo)
  meta         = gem_meta_for(repo)
  gemspec      = meta["gemspec"].to_s.empty? ? "#{repo}.gemspec" : meta["gemspec"]
  version_file = meta["version_file"].to_s
  artifact     = File.join(Dir.tmpdir, "release-#{repo}-#{candidate}.gem")

  return if DRY

  checkout_detached(repo, tip)
  gem_release_check!(repo)
  restore_gem_primary(repo)

  with_ship_workspace(repo) do
    workspace = ship_workspace!(repo, tip)
    ws_version = File.join(workspace, version_file)
    original   = File.exist?(ws_version) ? File.read(ws_version) : ""
    rewritten  = Release::GemCandidate.rewrite_version(original, final, candidate)
    abort!("#{repo}: #{version_file} at #{short(tip)} does not declare exactly #{final} — refusing to build " \
           "candidate #{candidate} from it. NOTHING was published") if rewritten.nil?

    begin
      File.write(ws_version, rewritten)
      step("gem build (candidate): #{repo} #{gemspec} at #{candidate} → #{artifact}")
      _, built = sh("gem", "build", gemspec, "--output", artifact, chdir: workspace)
      abort!("gem build failed for #{repo} #{candidate} — NOTHING was published") unless built
    ensure
      File.write(ws_version, original)
    end
  end

  built_version = gem_artifact_version(artifact)
  abort!("#{repo}: the candidate build carries version #{built_version.inspect}, not #{candidate} — refusing " \
         "to push it. NOTHING was published") unless built_version == candidate

  step("gem push (candidate): #{artifact} — a prerelease; the final #{final} is pushed by `bin/release ship`")
  _, pushed = sh("gem", "push", artifact)
  abort!("gem push failed for #{repo} candidate #{candidate}. No final version was pushed and nothing was " \
         "bumped or deployed. Check `gem signin`, then re-run `bin/release prepare`: it publishes the next " \
         "free candidate number.") unless pushed

  # Tagged AFTER the push, so a tag always names a candidate that was published.
  tag = Release::GemCandidate.tag(candidate)
  sh("git", "-C", path, "tag", "-a", tag, "-m", "Candidate #{repo} #{candidate}", tip, capture: true)
  _, tagged = sh("git", "-C", path, "push", "origin", tag, capture: true)
  say("  ⚠ tag #{tag} did NOT reach origin — a sweep from another clone publishes a fresh candidate " \
      "instead of reusing #{candidate}: git -C #{path} push origin #{tag}") unless tagged
end

# THE FINAL FLOW's prepare publish: build x.y.z from `tip`, push it, tag v<x.y.z>,
# and confirm RubyGems serves the bytes this run built. The same publish_gem the
# ship used, run before the pre-QA gate, so the artifact QA bundles is the one
# production runs. Irreversible: a red QA after this burns x.y.z and the next
# prepare allocates the next patch (docs/agents/system/gem-release-flow.md).
def publish_gem_final_for_qa(repo, tip, final)
  return if DRY

  checkout_detached(repo, tip)
  pushed_sha = nil
  begin
    publish_gem(repo, final, resume: "bin/release prepare", before_push: lambda do |artifact|
      built = gem_artifact_version(artifact)
      abort!("#{repo}: the build at #{short(tip)} carries version #{built.inspect}, not #{final} — refusing to " \
             "push it. NOTHING was published") unless built == final
      pushed_sha = Digest::SHA256.file(artifact).hexdigest
    end)
  ensure
    restore_gem_primary(repo)
  end
  await_published_gems!({ repo => final })
  confirm_published_checksum!(repo, final, pushed_sha)
end

# The version a built .gem declares, or "" when it cannot be read.
def gem_artifact_version(artifact)
  Gem::Package.new(artifact).spec.version.to_s
rescue StandardError
  ""
end

# --- init ------------------------------------------------------------------
# One-time, idempotent: create the persistent `release` branch from origin/main
# in every gem + app repo that doesn't already have one. Re-runnable — a repo
# that already has origin/release is skipped.
def init
  say("Init the persistent ladder branches — #{Release::Ladder::RUNGS.join(' + ')}#{DRY ? ' — DRY RUN' : ''}")
  release_repo_slugs.each do |repo|
    path = repo_path(repo)
    unless DRY || Dir.exist?(path)
      say("  - #{repo}: SKIP (not checked out at #{path})")
      next
    end

    sh("git", "-C", path, "fetch", "origin", "--quiet")

    # BOTH rungs, not just `release`. This used to create `release` alone, which
    # is the two-rung model the ladder replaced — and it is why an app could be
    # "initialized" and still have nowhere for a feature PR to land (feature PRs
    # target `accepted`). moms-app is the case that surfaced it.
    Release::Ladder::RUNGS.each do |rung|
      # Existence is a read — check it for real outside dry-run; in dry-run we
      # always PREVIEW the push so the plan is visible.
      unless DRY
        _, exists = sh("git", "-C", path, "rev-parse", "--verify", "--quiet", "origin/#{rung}", capture: true)
        if exists
          say("  - #{repo}: origin/#{rung} already exists — skip")
          next
        end
      end

      step("push #{rung} branch in #{repo}: origin/main → origin/#{rung}")
      _, pushed = sh("git", "-C", path, "push", "origin", "origin/main:refs/heads/#{rung}")
      say("  - #{repo}: created origin/#{rung} from origin/main") if pushed || DRY
    end
  end

  # Say what was NOT touched and why. A silently short list is how a repo that
  # needed the ladder got skipped without anyone noticing.
  Release::Ladder.parked(RELEASE_REPOS).each do |repo, ladder|
    say("  - #{repo}: not swept (ladder: #{ladder})")
  end

  say("")
  say("✓ Ladder branches ready#{DRY ? ' (DRY RUN — nothing executed)' : ''}.")
end

# --- merge -----------------------------------------------------------------
# The SWEEP primitive, accepted-ladder edition. Review already merged each feat PR
# into `accepted` (merged:"accepted"), so this no longer merges per-task feat PRs:
# it PROMOTES all of `accepted` onto the persistent `release` branch via ONE batch
# PR per repo (promote_accepted_to_release!) and records the NAMED slugs' membership
# in ONE `heroku run` (membership + merged:"release"; stages don't move — the
# `reviewed`→`assembled` flip is prepare's QA-green step, and an `assembled`
# straggler keeps its stage). A named task with no code on `accepted` (merged:"")
# ABORTS (review must land it first); a task already `merged: release/main` skips
# the promote (crash recovery) but still records.
#
# BATCHED + crash-safe: the resolve is ONE read and the record is ONE write (single
# dyno spin-up). The promote is git-FIRST and fail-closed (a conflict/missing
# checkout aborts before anything is recorded); it's idempotent — accepted level
# with release → skip the PR, and a gh-merge failure falls back to pr_merged? (an
# interrupted prior run merged it), so the half-state self-heals rather than wedging.

# The one-shot read snippet that resolves EVERY merge slug's PR + `merged`
# git-location AND runs the review-gate screen in a SINGLE conductor call (one
# heroku-run spin-up for the whole batch). Pure string builder (slugs are
# alnum/hyphen, safe under .inspect — same as the existing single-slug
# `slug.inspect` literals; `override` is a bare bool literal). The screen is a
# PURE read (Release::Conductor.screen_merge writes nothing), so it's safe inside
# this read-only resolve and previews under --dry-run. Emits ONE JSON line:
#   { "tasks": [ { slug, pr_url, repo, stage, merged, repos, pr_urls } |
#                { slug, missing: true } ],
#     "screen": { rows:[…], blocked:[…], overridden:[…], missing:[…], proceed: } }
#
# `repos`/`pr_urls` are the task's FULL release identity (Task#release_repos /
# #release_pr_urls), emitted here for exactly the reason sweep_detect_ruby emits
# them — and their absence is what made `merge` carry three multi-repo guards
# that could never fire. WITHOUT them Release::SweepPlan.normalize falls back to
# `[row["repo"]]`, repo_coverage_gap's `size < 2` guard passes every row, and
# `plan["blocked"]` is permanently empty. `repo`/`pr_url` remain the primary, for
# the sweep line and crash recovery.
#
# The active release (`Release.current`) rides this same read so `merge` can take its
# assembler claim on the SAME slug `prepare` would, BEFORE its promote — the real
# rel_slug isn't known until sweep! records. (A comment must NOT interrupt the
# backslash-continued string literal below, or only the last fragment survives.)
# DERIVED, NOT STAMPED (devops-v3 piece 4a): `merged` is Task#merged_rung — the
# rung GitHub places the PR's merge commit on, falling back to the stamp — and
# `pr_url`/`pr_urls` fill an unrecorded PR from the task branch. Each read is
# guarded by respond_to? because the snippet runs on the DEPLOYED conductor, which
# may predate the derived readers; there it reads the stamps exactly as before.
def batch_resolve_ruby(slugs, override: false)
  "slugs = #{slugs.inspect}; " \
  "rows = slugs.map { |s| t = Task.find_by(slug: s); " \
  "t ? { slug: t.slug, pr_url: (t.respond_to?(:pr_url_or_derived) ? t.pr_url_or_derived : t.devops_url('pr')).to_s, repo: t.release_repo.to_s, stage: t.stage, " \
  "merged: (t.respond_to?(:merged_rung) ? t.merged_rung : t.merged).to_s, kind: t.release_kind.to_s, repos: t.release_repos, pr_urls: (t.respond_to?(:derived_release_pr_urls) ? t.derived_release_pr_urls : t.release_pr_urls) } " \
  ": { slug: s, missing: true } }; " \
  "screen = Release::Conductor.screen_merge(slugs, override: #{override ? 'true' : 'false'}); " \
  "cur = #{rel_current}; " \
  "#{held_repos_ruby}" \
  "puts({ tasks: rows, screen: screen, release: (cur ? { slug: cur.slug } : nil), held_repos: held }.to_json)"
end

# The one-shot write snippet that sweeps EVERY slug in a SINGLE `heroku run` — N
# membership writes on one dyno, instead of a cold `heroku run` per PR. sweep! is
# idempotent/crash-safe (see Release::Conductor: an already-`merged` member is
# untouched, never regressed), so a re-run is safe. `override` threads the
# audited review-gate bypass through to sweep! — harmless for already-sweepable
# members (records no skip); an unreviewed member is flipped to `reviewed` with
# the `review_bypassed` audit event stamped on that transition. No usage map:
# the sweep writes NO stage transition (the reviewed→assembled flip — and its
# usage capture — happens at prepare's QA-green step).
#
# TRANSACTIONAL, and it runs validate_members! — the same shape
# batch_sweep_with_plan_ruby has always had, for the same reason. `merge` records
# straight into the release without prepare's repo plan, so before this it was the
# ONE write path with no member validation behind it: an unknown repo, or a
# multi-repo member with an incomplete PR record, was recorded unchallenged. A
# validate_members! raise rolls the whole sweep back, so a refusal leaves the
# members exactly as it found them (the gh promote above already landed; the next
# run self-heals through pr_merged?).
# Emits ONE JSON line: { "swept": [...], "slug": <last release>, "state" }.
def batch_sweep_ruby(slugs, override: false)
  "out = Release.transaction { slugs = #{slugs.inspect}; " \
  "results = slugs.map { |s| r = Release::Conductor.sweep!(Task.find_by!(slug: s), override: #{override ? 'true' : 'false'}#{train_kwarg}); " \
  "{ task: s, release: r.slug, state: r.state } }; " \
  "last = results.last; " \
  "Release::Conductor.validate_members!(Release.find_by!(slug: last[:release])) if last; " \
  "{ swept: results, slug: (last && last[:release]), state: (last && last[:state]) } }; " \
  "puts(out.to_json)"
end

# Is this PR already merged on GitHub? The gh-side crash-recovery read: when a
# prior run merged the PR but died before the record write (so `merged` is still
# nil), the next run's `gh pr merge` fails — this read distinguishes "already
# merged, carry on" from a genuine merge failure. Read-only; goes straight to
# Open3 (runs even in --dry-run).
def pr_merged?(pr_url)
  pr_state(pr_url) == "MERGED"
end

# The PR's GitHub state ("OPEN", "MERGED", "CLOSED"), or nil when gh cannot answer.
# Rides gh_fresh_env, and re-mints once on a credential refusal (a read).
def pr_state(pr_url)
  argv = ["gh", "pr", "view", pr_url, "--json", "state", "-q", ".state"]
  env = gh_fresh_env
  out, status = bounded_capture2e(*argv, env: env)
  if !status.success? && CiStatus.gh_auth_refusal?(out, token: env["GH_TOKEN"]) && remint_after_refusal("gh pr view")
    out, status = bounded_capture2e(*argv, env: gh_write_env)
  end
  status.success? && !out.strip.empty? ? out.strip : nil
end

# The batch PR's `gh pr merge`, pinned to `merge_head` when one is known: [out, ok].
# NOT SAFE TO REPEAT BLIND, so gh_write_once: a credential refusal re-mints and reads
# the PR's state (pr_merge_state) before any retry.
def merge_batch_pr(pr_url, merge_head)
  out, ok, = gh_write_once("gh", "pr", "merge", pr_url, "--merge",
                           *(merge_head.to_s.empty? ? [] : ["--match-head-commit", merge_head]),
                           state: -> { pr_merge_state(pr_url) })
  [out, ok]
end

# gh_write_once's `state` for the batch-PR merge: MERGED is done, OPEN is absent
# (retry, still pinned by --match-head-commit), anything else is unknown.
def pr_merge_state(pr_url)
  case pr_state(pr_url)
  when "MERGED" then [:done, ""]
  when "OPEN" then [:absent, ""]
  else [:unknown, ""]
  end
end

# Review-gate guard for the sweep (`bin/release merge` + `prepare`). The
# DECISION (which slugs are blocked vs overridden) is
# Release::Conductor.screen_merge's — this only renders it: it ABORTS the whole
# run when any requested task isn't sweepable (`reviewed`, or an `assembled`
# straggler) and no --override was given, naming exactly which task is in which
# stage and how to override; or prints a loud OVERRIDE banner for the bypassed
# tasks (whose skip sweep! records on the audit spine). A `nil`/empty screen
# (e.g. a stub-less dry preview) is a no-op. Both lists carry the offending
# task's actual stage, pulled from screen rows, so the operator sees "task X is
# in stage Y" without re-reading the board.
def enforce_review_gate!(screen)
  rows  = Array(screen["rows"])
  stage = ->(slug) { (rows.find { |r| r["slug"] == slug } || {})["stage"] || "unknown" }

  blocked = Array(screen["blocked"])
  if blocked.any?
    named = blocked.map { |slug| "#{slug} (#{stage.call(slug)})" }.join(", ")
    abort!("review gate: #{named} #{blocked.size == 1 ? 'is' : 'are'} not sweepable (`reviewed`/`assembled`) — " \
           "get the PR(s) through review first, or pass --override to sweep anyway " \
           "(the skip is recorded as a `review_bypassed` audit event).")
  end

  overridden = Array(screen["overridden"])
  return if overridden.empty?

  named = overridden.map { |slug| "#{slug} (#{stage.call(slug)})" }.join(", ")
  say("  ⚠ OVERRIDE: sweeping #{named} past the review gate — recording a `review_bypassed` audit event per task.")
end

# The repo column of a sweep/task transcript line. A single-repo row renders
# EXACTLY as it always did (its one repo); a MULTI-repo row names every repo it
# carries, comma-separated. The operator reading a transcript is the last human
# who can catch a half-ship before it is recorded, and printing only the primary
# is what made the 2026-08-13 run look complete: the line said "mcritchie-studio"
# for a task that also carried turf-monster. Falls back to the singular when the
# plural is absent (an older/stubbed read).
def sweep_line_repos(row)
  repos = row["repos"]
  repos = [] unless repos.is_a?(Array)
  repos = repos.map(&:to_s).reject(&:empty?).uniq
  repos.size > 1 ? repos.join(", ") : row["repo"].to_s
end

# The merged-stamp value review writes when a feat PR lands on `accepted` — the
# git-location "code is on accepted" ticket the sweep promotes. Same string as the
# branch name, kept as its own const so the merged-state compare reads as intent.
ACCEPTED_MERGED = "accepted"

# Promote each repo's `accepted` branch onto its `release` branch — the accepted-
# ladder's SECOND rung (it replaces the sweep's N per-feat-PR merges). Review already
# merged each feat PR into `accepted` and stamped merged:"accepted"; this lands ALL
# of that accumulated work onto `release`, ONE promote PER REPO. Git-side +
# fail-closed PER repo:
#   * `git -C <path> fetch`, then ahead = rev-list origin/release..origin/accepted.
#   * ahead == 0 (accepted level with release — nothing new, or a prior run already
#     promoted): SKIP the promote. The caller STILL records membership + deploys —
#     the reviewed members must ride THIS RC even when the code already landed.
#   * ahead > 0 and `release` CONTAINED in the `accepted` head (Release::PromotePlan):
#     FAST-FORWARD — push that head to `release` by ref (fast_forward_release!). No PR
#     and no merge commit, so `release` carries the very SHA whose CI `accepted`
#     already ran, and the pre-QA gate credits that verdict by SHA.
#   * ahead > 0 and `release` DIVERGED (it carries a commit `accepted` lacks — a
#     hotfix on `release` or `main` not yet merged forward — or containment could
#     not be read): the BATCH PR. Reuse an OPEN accepted→release PR or open one
#     (`--base release --head accepted`), `gh pr merge` it. A gh-merge failure falls
#     back to pr_merged? (an interrupted prior run merged it, its record write died)
#     → treat as promoted; otherwise ABORT (fail-closed — nothing recorded, members
#     stay `reviewed` for a clean re-run). Then carry `accepted` onto the merge
#     commit (carry_release_onto_accepted), so the NEXT promote fast-forwards.
#   * A missing local checkout ABORTS (never record members whose code was not
#     promoted).
# A DRY run PREVIEWS the one-promote-per-repo plan without any git/gh call (so the
# preview is hermetic and prints exactly ONE promote line per repo). `label` names
# the RC in the PR title when known (the --slug option; nil → a generic title).
def promote_accepted_to_release!(repos, label: nil)
  targets = Array(repos).map(&:to_s).reject(&:empty?).uniq
  # THE GUARD LIVES HERE, NOT AT A CALL SITE — and that placement is the whole fix.
  #
  # It was originally wired in front of ONE of this function's two callers. The other
  # one (the plan path, which is what `bin/release prepare` actually takes) promoted
  # without it, and the very first sweep after it shipped proved the point: the
  # guard's step line never appeared. A gate on a path nobody takes is not a gate.
  #
  # This file has already learned this lesson once — validate_members! carries a
  # comment naming all three of its live callers for exactly this reason. Guarding the
  # FUNCTION means both existing callers and every future one inherit it, and there is
  # no call site left to forget.
  refuse_red_accepted!(targets) unless DRY
  # The companion guard, and it runs SECOND on purpose: an asserted RED is a fact about
  # this candidate and outranks a fact about the repo's plumbing, so the operator sees
  # the broken tree first when both are true.
  refuse_blind_accepted!(targets) unless DRY
  # THIRD, and a different kind of fact: not whether `accepted` is green or visible, but
  # whether merging it would file a new CHANGELOG entry under a version that already
  # shipped. It returns the `accepted` head it read, and the merge below is pinned to it.
  checked_heads = DRY ? {} : refuse_misfiled_changelog!(targets)
  targets.each do |repo|
    if DRY
      step("promote #{ACCEPTED_BRANCH} → #{RELEASE_BRANCH} in #{repo}: fast-forward `#{RELEASE_BRANCH}` to the " \
           "`#{ACCEPTED_BRANCH}` head by ref when `#{RELEASE_BRANCH}` is contained in it; otherwise open/reuse ONE " \
           "`gh pr create --base #{RELEASE_BRANCH} --head #{ACCEPTED_BRANCH}` batch PR and merge it")
      next
    end

    path = repo_path(repo)
    abort!("app repo not found at #{path} — clone it as a sibling to promote #{ACCEPTED_BRANCH} → #{RELEASE_BRANCH} " \
           "(nothing recorded; members stay `reviewed`)") unless Dir.exist?(path)

    sh("git", "-C", path, "fetch", "origin", RELEASE_BRANCH, ACCEPTED_BRANCH, "--quiet", capture: true)
    # THE PIN, not the live branch (swept_ref): a merge onto `accepted` after the sweep
    # read is not this release's, so it is neither counted nor promoted here.
    target = swept_ref(repo)
    ahead_out, ahead_ok = sh("git", "-C", path, "rev-list", "--count",
                             "origin/#{RELEASE_BRANCH}..#{target}", capture: true)
    abort!("could not compare origin/#{RELEASE_BRANCH}..#{target} in #{repo} " \
           "(`git rev-list` failed) — fetch, then re-run `bin/release prepare`.") unless ahead_ok
    ahead = ahead_out.strip.to_i
    if ahead.zero?
      pinned = swept_pin(repo).empty? ? "" : " (as swept, #{short(swept_pin(repo))})"
      step("#{repo}: `#{ACCEPTED_BRANCH}`#{pinned} is level with `#{RELEASE_BRANCH}` — nothing to promote " \
           "(skip the batch PR; membership still records)")
      next
    end

    # FAST-FORWARD OR BATCH PR. The head is the pinned SHA, which is also the one the
    # changelog guard checked when it read one (a gem: it reads swept_ref too), so the
    # push lands exactly the tree those guards judged.
    head = checked_heads[repo] || ref_sha(path, target)
    release_sha = ref_sha(path, "origin/#{RELEASE_BRANCH}")
    merge_base = (head.empty? || release_sha.empty?) ? "" : ref_merge_base(path, release_sha, head)
    if Release::PromotePlan.promote(ahead: ahead, release_sha: release_sha, merge_base: merge_base) == :fast_forward
      fast_forward_release!(repo, path, head, ahead)
      next
    end

    step("#{repo}: `#{RELEASE_BRANCH}` is NOT contained in `#{ACCEPTED_BRANCH}` (it carries a commit " \
         "`#{ACCEPTED_BRANCH}` lacks, such as a hotfix on `#{RELEASE_BRANCH}` or `main` not yet merged forward, " \
         "or containment could not be read) — promoting by the batch PR, then carrying `#{ACCEPTED_BRANCH}` " \
         "onto its merge commit so the next promote fast-forwards")
    # THE BATCH PR MERGES A BRANCH, NOT A SHA: GitHub lands the live `accepted` head. So
    # the merge is pinned to that head with --match-head-commit (a push in between makes
    # gh refuse rather than merge unread work), and when `accepted` already moved past the
    # swept SHA the pin ADVANCES to the head it merges, said out loud, so the record and
    # the stale-tree gate describe the tree this merge lands. This is the rare path (a
    # `release` that diverged); the fast-forward above lands the pin exactly.
    merge_head = batch_merge_head(repo, path, head)
    pr_url = accepted_release_pr_url(repo, label: label)
    step("gh pr merge #{pr_url} --merge — promote #{ACCEPTED_BRANCH} → #{RELEASE_BRANCH} in #{repo} " \
         "(#{ahead} commit#{ahead == 1 ? '' : 's'})")
    # capture: true so a FAILURE can quote gh. Unlike the sibling `gh pr create`
    # above — which already captured and merely discarded the text — this call had
    # NOTHING to quote: it streamed to the terminal and kept none of it, so the
    # abort below could only ever guess.
    #
    # TWO CONSEQUENCES, both wanted here. The live stream is replaced by an echo on
    # success, so the run log keeps what it used to show. And gh's stdout is now a
    # pipe rather than a TTY, which puts gh in non-interactive mode — for an
    # automated conductor that is the correct posture: a `gh` that would have
    # stopped to ask now fails with a message we print, instead of hanging a
    # release on a prompt nobody is watching.
    merge_out, ok = merge_batch_pr(pr_url, merge_head)
    # The echo of gh's words is decided AFTER the recovery, never before it. It
    # used to sit above this branch gated on `ok` — still false while the fallback
    # was deciding — so the interrupted-run path printed NOTHING, and that is the
    # path where gh's line ("… is already merged") is the EVIDENCE for continuing.
    # The two arms are exclusive, so the ordering trap cannot come back.
    if !ok && pr_merged?(pr_url)
      say(Release::GhFailure.recovery_message(
            headline: "  ↷ #{pr_url} already merged (interrupted prior run) — continuing to the record step",
            output: merge_out
          ))
      ok = true
    elsif ok && !merge_out.strip.empty?
      say(merge_out.strip)
    end
    unless ok
      abort!(Release::GhFailure.abort_message(
               headline: "gh pr merge failed for the #{ACCEPTED_BRANCH}→#{RELEASE_BRANCH} batch PR " \
                         "in #{repo} (#{pr_url}).",
               output: merge_out,
               fallback: "Resolve it on GitHub (conflicts/checks), then re-run " \
                         "`bin/release prepare`; it resumes."
             ))
    end

    # The merge commit is on `release` alone. Carry `accepted` onto it, so `release`
    # carries nothing `accepted` lacks and the next promote fast-forwards.
    carry_release_onto_accepted(repo, path)
  end
end

# The head the batch PR will merge, pinned. `pinned` is the swept SHA. When the live
# `accepted` head is the pin (the normal case) that is the answer. When `accepted`
# moved after the sweep the batch PR would carry the newcomers too, so the pin
# ADVANCES to the live head and the step says how many commits ride along. "" when
# no head is readable (the merge then runs unpinned, as it did before pins).
def batch_merge_head(repo, path, pinned)
  live = ref_sha(path, "origin/#{ACCEPTED_BRANCH}")
  return pinned.to_s if live.empty? || live == pinned.to_s
  return live if pinned.to_s.empty?

  extra = rung_ahead(path, pinned, live)
  say("  ⚠ #{repo}: `#{ACCEPTED_BRANCH}` moved past the swept #{short(pinned)} to #{short(live)} " \
      "(#{extra.nil? ? 'an unread number of' : extra} commit#{extra == 1 ? '' : 's'}). The batch PR merges the " \
      "branch head, so they ride this release; the pin advances to #{short(live)} so the record and the " \
      "stale-tree gate describe the merged tree.")
  swept_shas[repo] = live unless swept_pin(repo).empty?
  live
end

# A remote-tracking ref's SHA, or "" when it does not resolve. A read, so an
# unreadable answer is "" rather than an abort: every caller treats "" as "cannot
# prove containment" and takes the path that needs no proof.
def ref_sha(path, ref)
  out, ok = sh("git", "-C", path, "rev-parse", "--verify", "--quiet", "#{ref}^{commit}", capture: true)
  ok ? out.to_s.strip : ""
end

# The merge base of two commits, or "" when git cannot answer.
def ref_merge_base(path, left, right)
  out, ok = sh("git", "-C", path, "merge-base", left, right, capture: true)
  ok ? out.to_s.strip : ""
end

# --- THE SWEPT PIN (task release-pins-swept-sha) ------------------------------
# prepare reads each member repo's `accepted` head ONCE, right after it detected
# the work it sweeps, and that SHA is the release's: the promote lands exactly it,
# the guards before the promote judge exactly it, the stale-tree gate asserts
# `release` contains exactly it, and the release record carries it
# (metadata["swept_shas"]). A merge onto `accepted` after that read waits for the
# next release instead of aborting this one with a stale-tree refusal (2026-10-30:
# hub PR #2327 merged a minute after `cycle` started and cost a full re-prepare).
#
# WHY AFTER DETECTION, NOT BEFORE. Detection reads the board's merged stamps, which
# GitHub derives from merges that already happened; the pin is read later, from a
# fresh fetch, so every member detection found is in the pinned tree. A merge
# between the two reads is in the tree with no member, exactly as before this
# change; a member missing from the tree cannot happen.
#
# { repo => sha } for this process. A repo with no pin (a release recorded before
# this change, a dry run, an unreadable head) falls back to the live
# `origin/accepted`, which is the check this code made before pins existed.
def swept_shas = (@swept_shas ||= {})

def swept_pin(repo) = swept_shas[repo.to_s].to_s.strip

# The ref every `accepted` read in prepare goes through: the pinned SHA when this
# release has one for the repo, else the live branch.
def swept_ref(repo)
  pin = swept_pin(repo)
  pin.empty? ? "origin/#{ACCEPTED_BRANCH}" : pin
end

# Read and pin the `accepted` head of every repo this sweep's members name. A dry
# run takes no fetch, so it pins the head the last fetch left and says so: the
# preview names the SHA a live run would start from, as of that fetch.
def pin_swept_shas!(repos)
  targets = Array(repos).map(&:to_s).reject(&:empty?).uniq
  return if targets.empty?

  pinned = targets.filter_map do |repo|
    path = repo_path(repo)
    next unless Dir.exist?(path)

    if DRY
      out, ok = git_capture("-C", path, "rev-parse", "--verify", "--quiet", "origin/#{ACCEPTED_BRANCH}^{commit}")
      sha = ok ? out.to_s.strip : ""
    else
      _, fetched = sh("git", "-C", path, "fetch", "origin", RELEASE_BRANCH, ACCEPTED_BRANCH, "--quiet", capture: true)
      # A failed fetch leaves a ref that can predate a member detection found, and a pin
      # missing swept work would pass the gate. No pin: the live check stands.
      next say("  ⚠ #{repo}: fetch failed, so no pin; the gate measures the live `#{ACCEPTED_BRANCH}`") unless fetched
      sha = ref_sha(path, "origin/#{ACCEPTED_BRANCH}")
    end
    next if sha.empty? # unreadable: the promote and the gate read the live branch and fail closed there

    swept_shas[repo] = sha
    "#{repo}@#{short(sha)}"
  end
  return if pinned.empty?

  step("pin: this release promotes the `#{ACCEPTED_BRANCH}` SHA swept now — #{pinned.join(', ')}" \
       "#{DRY ? ' (as of the last fetch; a dry run takes none)' : ''}. A merge onto `#{ACCEPTED_BRANCH}` " \
       "after this line waits for the next release.")
end

# Adopt the pins the release record carries (an earlier run's) for the repos this
# run did not pin itself. This run's own pins win: they were read later.
def adopt_recorded_pins!(recorded)
  return unless recorded.is_a?(Hash)

  recorded.each do |repo, sha|
    next if sha.to_s.strip.empty? || !swept_pin(repo).empty?

    swept_shas[repo.to_s] = sha.to_s.strip
  end
end

# THE LOCK-ONLY CONSUMERS (Release::LockOnlyConsumers; task
# release-ships-lock-only-consumers). The engine apps no swept member names whose
# `accepted` carries only the release tooling's lock bumps past `release`: the
# cardless re-lock left them there, and no card would ever carry them. Each one
# that qualifies is PINNED at the `accepted` SHA its range was read to (the
# swept pin, so the promote and the stale-tree gate read the tree this read
# judged) and returned, to ride the promote, the QA deploy and the ship.
#
# A live run fetches first; a failed fetch or an unreadable range leaves the repo
# out (it waits for the next sweep, and `bin/release status` names its lag). A
# dry run takes no fetch and reads the refs the last fetch left.
def lock_only_consumer_repos(member_repos, held_repos: [])
  engine_apps = Release::EngineConsumers.all(RELEASE_REPOS, AppCatalog.apps)
  # A repo rides one train: the train a task naming only it would ride.
  train_repos = engine_apps.select { |repo| train_for_repos([repo]) == TRAIN.to_s }
  candidates = Release::LockOnlyConsumers.candidates(engine_apps: engine_apps, member_repos: member_repos,
                                                     train_repos: train_repos, held_repos: held_repos, hub: APP)
  candidates.filter_map do |repo|
    path = repo_path(repo)
    next unless Dir.exist?(path)

    unless DRY
      _, fetched = sh("git", "-C", path, "fetch", "origin", RELEASE_BRANCH, ACCEPTED_BRANCH, "--quiet", capture: true)
      next say("  ⚠ #{repo}: fetch failed — not judged for a lock-only ride this sweep") unless fetched
    end
    # git_capture, not ref_sha: these are reads, and a dry run must still make them.
    sha_out, sha_ok = git_capture("-C", path, "rev-parse", "--verify", "--quiet", "origin/#{ACCEPTED_BRANCH}^{commit}")
    _, release_ok   = git_capture("-C", path, "rev-parse", "--verify", "--quiet", "origin/#{RELEASE_BRANCH}^{commit}")
    sha = sha_ok ? sha_out.to_s.strip : ""
    _, main_ok = git_capture("-C", path, "rev-parse", "--verify", "--quiet", "origin/main^{commit}")
    next if sha.empty? || !release_ok || !main_ok

    # Judged against `main`, what production runs: a repo dropped from an earlier
    # release has its bumps on `release` already, and must still read as lock-only.
    log, ok = git_capture("-C", path, "log", "--format=#{Release::LockOnlyConsumers::LOG_FORMAT}", "--name-only",
                          "origin/main..#{sha}")
    next unless ok

    commits = Release::LockOnlyConsumers.parse_log(log)
    next unless Release::LockOnlyConsumers.lock_only?(commits)

    # A lock bump whose own CI is RED stays behind, with a warning. It rides for
    # nobody's card, so it must not stop the release: refuse_red_accepted! inside
    # the promote would abort the whole sweep over it. Pending or absent rides;
    # the pre-publish and pre-QA gates wait on it like any app.
    unless DRY
      red = red_accepted_repos(repo => ci_verdict(repo, sha))
      if red.any?
        say("  ⚠ #{repo}: `accepted` carries only lock bumps, but its CI is #{red[repo][:state].to_s.upcase} at " \
            "#{short(sha)} — left out of this release; fix the lock on `#{ACCEPTED_BRANCH}` and the next sweep carries it")
        next
      end
    end

    step("  #{Release::LockOnlyConsumers.riding_line(repo, commits)}")
    swept_shas[repo] = sha unless DRY
    repo
  end
end

# --- dropping a lock-only app (review of release-ships-lock-only-consumers) ---
# A lock-only app rides for nobody's card. A failure of its OWN (a red pre-publish
# or pre-QA gate, a QA deploy that aborts or does not boot, a red ship gate or
# re-lock gate, a failed re-pin, a stray, prerelease or unshipped-final lock in its
# tree, a production deploy or smoke that fails) therefore DROPS it from the
# release with a warning, and the member apps carry on. Its production deploy runs
# BEFORE its `main` moves (deploy_app), so a drop there leaves `main` behind and
# the next sweep carries it again (task lock-only-drop-follow-ups). A Heroku push
# whose smoke stays red is rolled back (lock_only_smoke_failed!), and a deploy that
# passed before a failed `main` push is recorded live (lock_only_live; task
# lock-only-deploy-hardening). Without this, rantly's
# Eco dyno, which 503s in the last week of each month, would stop every late-month
# engine release at its smoke, with only a hand edit of the release record out.
#
# The drop is RECORDED on the release (Release::LockOnlyConsumers.drop), so the
# repo plan prepare, ship, finalize and rollback read leaves it out from then on.
# Threads (the concurrent QA and satellite deploys) only note a drop; the step's
# caller writes the notes once, after the join (prune_lock_only!).
LOCK_ONLY_DROP_GUARD = Mutex.new

def lock_only_group?(group) = group.is_a?(Hash) && group["lock_only"] == true

# { repo => reason } this process dropped, and the subset not yet recorded.
def lock_only_drops = (@lock_only_drops ||= {})
def lock_only_unrecorded = (@lock_only_unrecorded ||= {})

# { repo => sha } for each lock-only app whose production deploy PASSED but whose
# `main` push then failed (deploy_app), so production runs the release tree while
# `main` stays behind. The drop records it in metadata["deployed_apps"]: that key
# says what production runs, shipped_shas says where `main` moved (task
# lock-only-deploy-hardening, review note 2). Threads write it; under the guard.
def lock_only_live = (@lock_only_live ||= {})
def lock_only_unrecorded_live = (@lock_only_unrecorded_live ||= {})

def note_lock_only_live!(repo, sha)
  LOCK_ONLY_DROP_GUARD.synchronize do
    lock_only_live[repo.to_s] = sha.to_s
    lock_only_unrecorded_live[repo.to_s] = sha.to_s
  end
end

def drop_lock_only!(group, reason, main_moved: false, production: false)
  repo = group["repo"].to_s
  live_sha = LOCK_ONLY_DROP_GUARD.synchronize do
    lock_only_drops[repo] ||= reason
    lock_only_unrecorded[repo] ||= reason
    lock_only_live[repo]
  end
  # A lock-only app deploys BEFORE its `main` moves (deploy_app), so a failed
  # production deploy leaves `main` where it was and the next sweep carries the app
  # again. `main_moved` is true only when its `main` push landed and something after
  # it failed: say so, since a dropped app is outside `bin/release rollback`'s plan.
  tail = if live_sha
           "Its production deploy PASSED, so production runs #{short(live_sha)}, but its `main` did not move: " \
             "its bumps wait on `#{ACCEPTED_BRANCH}` and the next sweep carries it again (a re-push of the same " \
             "tree or a newer one). The release records it under deployed_apps; `#{RELEASE_SELF_CMD} rollback` " \
             "names it and does not roll it back — `heroku rollback -a <its app>` by hand if it must go back."
         elsif main_moved
           "Its `main` and `#{ACCEPTED_BRANCH}` may already be at the release tree, so no sweep carries it again " \
             "and `status` reads no lag. Nothing rolled it back, and `#{RELEASE_SELF_CMD} rollback` skips a " \
             "dropped app. Read `heroku releases -a <its app>`: a new release whose /up is down → `heroku " \
             "rollback`; no new release → re-push `main` to its prod_deploy remote by hand."
         elsif production
           "Its `main` did not move, so its bumps wait on `#{ACCEPTED_BRANCH}` and the next release carries it " \
             "again; `#{RELEASE_SELF_CMD} status` names the drop and its engine lag. If the deploy reached " \
             "production before it failed (a smoke after the push), `heroku releases -a <its app>` shows it, and " \
             "the next release redeploys over it."
         else
           "Its bumps wait on `#{ACCEPTED_BRANCH}` for the next release; `#{RELEASE_SELF_CMD} status` names its engine lag."
         end
  say("  ⚠ DROPPED #{repo} from this release — #{reason}. It rode with no member (its `#{ACCEPTED_BRANCH}` held " \
      "only lock bumps), so the member apps carry on without it. #{tail}")
end

# Run one lock-only step for `group`. Answers true when it passed; for a lock-only
# group an abort inside becomes a drop (false). Any other group's abort propagates.
def lock_only_attempt(group, label)
  yield
  true
rescue SystemExit => e
  raise unless lock_only_group?(group)

  production = label == "production deploy"
  drop_lock_only!(group, "#{label} failed: #{e.message.to_s.sub(/\A✗ /, '').lines.first.to_s.strip[0, 300]}",
                  main_moved: production && ship_evidence.key?(group["repo"].to_s), production: production)
  false
end

# Record this process's new drops on the release, then take every dropped repo out
# of each list given (the caller's own arrays, changed in place).
def prune_lock_only!(rel_slug, *lists)
  pending, live = LOCK_ONLY_DROP_GUARD.synchronize do
    [lock_only_unrecorded.dup.tap { lock_only_unrecorded.clear },
     lock_only_unrecorded_live.dup.tap { lock_only_unrecorded_live.clear }]
  end
  record_lock_only_drops!(rel_slug, pending, live: live.slice(*pending.keys)) unless pending.empty?
  lists.each { |list| list.reject! { |group| lock_only_drops.key?(group["repo"].to_s) } }
end

# `live` ({ repo => sha }): the dropped apps production runs anyway (lock_only_live),
# written to deployed_apps in the same call, so the record never says "not shipped"
# alone for an app whose deploy landed.
def record_lock_only_drops!(rel_slug, drops, live: {})
  return if DRY

  target = rel_slug.to_s.empty? || rel_slug.to_s == "rel-pending" ? rel_current : "Release.find_by!(slug: #{rel_slug.to_s.inspect})"
  step("record: lock-only drop #{drops.keys.join(', ')} on the release" \
       "#{live.empty? ? '' : " (live in production anyway: #{live.keys.join(', ')})"}")
  deployed = live.empty? ? "" : "Release::Conductor.record_deployed_apps(release: r.reload, deployed: #{live.inspect}); "
  conductor("r = #{target}; r.update!(metadata: Release::LockOnlyConsumers.drop(r.metadata || {}, #{drops.inspect})); " \
            "#{deployed}puts({ lock_only_dropped: #{drops.keys.inspect} }.to_json)")
end

# `bin/release drop-lock-only <repo> [--reason "…"]`: the operator's way to take a
# lock-only app out of the current release by hand. It refuses a repo the release
# does not carry as lock-only (a member's repo is never dropped this way). It moves
# no branch and deploys nothing: the repo's bumps stay on `accepted` and `release`.
def drop_lock_only
  args = ARGV.dup
  at = args.index("--reason")
  args.slice!(at, 2) if at # the reason's text is not the repo
  repo = Release::Cli.positional_slugs(args).first.to_s.strip
  abort!("usage: #{RELEASE_SELF_CMD} drop-lock-only <repo> [--reason \"…\"]") if repo.empty?
  reason = opt_value("--reason").to_s.strip
  reason = "dropped by the operator" if reason.empty?

  # The REPO PLAN decides, not the recorded list (review F6): a recorded repo that
  # a member also names rides as that member's group, and dropping it would record
  # a drop the plan never makes, so the notes would name an app the ship deploys.
  step("record (read-only): the current release's repo plan (its lock-only groups)")
  current = conductor("r = #{rel_current}; puts((r ? { slug: r.slug, lock_only: " \
                      "Release::Conductor.repo_plan(r).select { |g| g[:lock_only] }.map { |g| g[:repo] } } : {}).to_json)",
                      read_only: true)
  abort!("no current release — nothing to drop #{repo} from") if current["slug"].to_s.empty?
  unless Array(current["lock_only"]).include?(repo)
    abort!("#{current['slug']} does not carry #{repo} as a lock-only app (it carries " \
           "#{Array(current['lock_only']).join(', ').then { |l| l.empty? ? 'none' : l }}). Nothing was changed.")
  end
  return unless confirm("Drop #{repo} from #{current['slug']}? (#{reason})")

  drop_lock_only!({ "repo" => repo, "lock_only" => true }, reason)
  prune_lock_only!(current["slug"])
  say("✓ #{repo} is out of #{current['slug']}. Nothing moved: its bumps stay on `#{ACCEPTED_BRANCH}` and `#{RELEASE_BRANCH}`.")
end

# How many commits reached `accepted` after the pin, per pinned repo in `repos`:
# the work that waits for the next release. Display only; a failed read is skipped.
def post_sweep_counts(repos)
  Array(repos).filter_map do |repo|
    pin = swept_pin(repo)
    next if pin.empty?

    n = rung_ahead(repo_path(repo), pin, "origin/#{ACCEPTED_BRANCH}")
    [repo, n] if n.to_i.positive?
  end.to_h
end

# THE FAST-FORWARD PROMOTE: push the `accepted` head to `release` by ref. The same
# push the ship makes to `main` (push_frozen_main): no checkout, no working tree, and
# no force flag of any kind, so git refuses anything but a fast-forward. A `release`
# that moved off the containment checked a moment ago fails closed here and is never
# overwritten. Then READ BACK the effect: the push's exit status is not the landing.
def fast_forward_release!(repo, path, sha, ahead)
  step("fast-forward #{RELEASE_BRANCH} → #{short(sha)} in #{repo} (#{ahead} commit#{ahead == 1 ? '' : 's'}; " \
       "`#{RELEASE_BRANCH}` is contained in `#{ACCEPTED_BRANCH}` — ref push, no batch PR, no merge commit)")
  out, ok = sh("git", "-C", path, "push", "origin", "#{sha}:refs/heads/#{RELEASE_BRANCH}", capture: true)
  say(out.to_s.rstrip) unless out.to_s.strip.empty?
  unless ok
    abort!("could not fast-forward origin/#{RELEASE_BRANCH} to #{short(sha)} in #{repo} — git refused the ref " \
           "update (did #{RELEASE_BRANCH} move?). NOT forcing. Nothing was recorded; members stay `reviewed`. " \
           "Re-run `bin/release prepare`: it re-reads containment and resumes.")
  end

  _, fetched = sh("git", "-C", path, "fetch", "origin", RELEASE_BRANCH, "--quiet", capture: true)
  landed = fetched ? ref_sha(path, "origin/#{RELEASE_BRANCH}") : ""
  unless landed == sha
    abort!("the fast-forward of origin/#{RELEASE_BRANCH} in #{repo} did not read back at #{short(sha)} " \
           "(read #{landed.empty? ? 'nothing' : short(landed)}) — fail closed. Re-run `bin/release prepare`.")
  end

  (@prepare_live ||= []) << "#{repo}: origin/#{RELEASE_BRANCH} fast-forwarded to #{short(sha)}"
end

# Carry `accepted` onto `release` after a commit landed on `release` first: the batch
# PR's merge commit, or the merge-forward of `main`. When `accepted` is contained in
# `release` this is a fast-forward ref push, and afterwards the two branches share one
# commit, so the next promote fast-forwards and the consumer lock bump lands on
# `accepted`. The content it carries is already reviewed (`accepted`) or already
# shipped (`main`), the same content the ship's advance_accepted carries.
#
# NON-FATAL. When `accepted` gained a commit meanwhile (a review merge mid-sweep), it
# is left alone and the next promote takes the batch PR again, which is the path that
# needs no containment. No force flag: git refuses anything but a fast-forward.
def carry_release_onto_accepted(repo, path)
  return if DRY

  sh("git", "-C", path, "fetch", "origin", RELEASE_BRANCH, ACCEPTED_BRANCH, "--quiet", capture: true)
  release_sha  = ref_sha(path, "origin/#{RELEASE_BRANCH}")
  accepted_sha = ref_sha(path, "origin/#{ACCEPTED_BRANCH}")
  merge_base   = (release_sha.empty? || accepted_sha.empty?) ? "" : ref_merge_base(path, accepted_sha, release_sha)

  case Release::PromotePlan.carry_back(release_sha: release_sha, accepted_sha: accepted_sha, merge_base: merge_base)
  when :level
    nil
  when :fast_forward
    _, ok = sh("git", "-C", path, "push", "origin", "#{release_sha}:refs/heads/#{ACCEPTED_BRANCH}", capture: true)
    if ok
      step("  #{repo}: carried origin/#{ACCEPTED_BRANCH} onto origin/#{RELEASE_BRANCH} #{short(release_sha)} " \
           "(fast-forward) — the two share one commit, so the next promote fast-forwards")
      (@prepare_live ||= []) << "#{repo}: origin/#{ACCEPTED_BRANCH} fast-forwarded to #{short(release_sha)}"
    else
      say("  ⚠ #{repo}: could not carry origin/#{ACCEPTED_BRANCH} onto #{short(release_sha)} (did it move?) — " \
          "left as is; the next promote takes the batch PR and tries again.")
    end
  when :diverged
    say("  ⚠ #{repo}: origin/#{ACCEPTED_BRANCH} gained a commit while #{RELEASE_BRANCH} moved — not carried; " \
        "the next promote takes the batch PR and tries again.")
  else
    say("  ⚠ #{repo}: could not read origin/#{RELEASE_BRANCH} and origin/#{ACCEPTED_BRANCH} to carry " \
        "#{ACCEPTED_BRANCH} forward — left as is; the next promote takes the batch PR.")
  end
rescue StandardError => e
  say("  ⚠ #{repo}: carrying origin/#{ACCEPTED_BRANCH} forward failed (#{e.message}) — left as is.")
end

# Find the OPEN accepted→release batch PR for a repo, or open one — idempotent
# across interrupted runs (reuse, never a duplicate). Scoped to the repo via
# `--repo owner/name` so it needs no chdir; aborts fail-closed if the PR can't be
# opened. (Live gh — only reached in a non-DRY promote.)
def accepted_release_pr_url(repo, label: nil)
  nwo = repo_name_with_owner(repo)
  repo_args = nwo.empty? ? [] : ["--repo", nwo]

  existing, ok = open_batch_pr_read(repo_args)
  return existing.strip if ok && !existing.strip.empty?

  title = label.to_s.empty? ? "Promote #{ACCEPTED_BRANCH} → #{RELEASE_BRANCH}" \
                            : "Promote #{ACCEPTED_BRANCH} → #{RELEASE_BRANCH} (#{label})"
  body = "Batch promotion of the accepted-ladder: lands every reviewed change already merged onto " \
         "`#{ACCEPTED_BRANCH}` onto `#{RELEASE_BRANCH}` for QA. Opened by `bin/release prepare`."
  # NOT SAFE TO REPEAT BLIND (a second create is refused or duplicates): on a
  # credential refusal gh_write_once re-mints and re-reads the open batch PR first.
  out, created, = gh_write_once("gh", "pr", "create", *repo_args, "--base", RELEASE_BRANCH,
                                "--head", ACCEPTED_BRANCH, "--title", title, "--body", body,
                                state: -> { batch_pr_create_state(repo_args) })
  # `out` already carries gh's stderr (sh → Open3.capture2e), so the reason this
  # failed is in hand — QUOTE IT rather than replacing it with a guess. See
  # Release::GhFailure for the recovery this cost during rel-20260812-3f1f9b.
  unless created
    abort!(Release::GhFailure.abort_message(
             headline: "could not open the #{ACCEPTED_BRANCH}→#{RELEASE_BRANCH} batch PR in #{repo} " \
                       "(`gh pr create` failed) — nothing was promoted.",
             output: out,
             fallback: "Open it by hand (`gh pr create --base #{RELEASE_BRANCH} " \
                       "--head #{ACCEPTED_BRANCH}`), then re-run `bin/release prepare`; it resumes."
           ))
  end
  out.strip
end

# The OPEN accepted→release PR's URL read: [out, ok], a read on a refreshed token.
def open_batch_pr_read(repo_args)
  gh_sh_refreshing("gh", "pr", "list", *repo_args, "--base", RELEASE_BRANCH, "--head", ACCEPTED_BRANCH,
                   "--state", "open", "--json", "url", "-q", ".[0].url")
end

# gh_write_once's `state` for the batch-PR create: an open PR is done (its URL is the
# create's output), none is absent, an unreadable list is unknown.
def batch_pr_create_state(repo_args)
  out, ok = open_batch_pr_read(repo_args)
  return [:unknown, ""] unless ok

  out.strip.empty? ? [:absent, ""] : [:done, out.strip]
end

# THE CHANGELOG MISFILE GUARD (/tasks/rolled-changelog-merge-misfiles) — a merge
# across a roll, refused BEFORE the promote instead of discovered after it.
#
# The roll (roll_changelog!) lands on `accepted`, in the `Release <version>` commit,
# and reaches `release` through THIS promote — so a completed sweep leaves both rungs
# agreeing about which entries shipped. The guard stays armed for every `accepted` that
# did NOT absorb a roll: a rung a sweep never reached, or a branch that forked before
# one and merged its bucket back in. That promote merges an
# un-rolled bucket into a rolled file, and git either merges a bullet added inside an
# existing `###` subsection CLEANLY under the heading the roll wrote — a version that
# shipped without it — or, for a new subsection at the top, CONFLICTS. Measured on
# studio-engine's real file with the real roll, 2026-09-10. The first is silent and
# permanent: the next roll moves only what sits under `## Unreleased`.
#
# WHY A PREDICTION, AND WHY HERE. The promote is `gh pr merge`: GitHub merges and
# commits on its own server in one step, so there is no uncommitted merge for prepare
# to inspect and no merge driver GitHub would ever run. `git merge-tree --write-tree`
# computes the same merge locally and writes no branch, so this reads the
# CHANGELOG.md the promote WOULD land, and refuses a line either side added to
# `## Unreleased` that the merge files under a version already tagged (see
# Release::Changelog.misfiled_entries). The merge is then pinned to the head read here
# (`--match-head-commit`), so a commit reaching `accepted` in between makes gh refuse
# instead of merging content nobody checked.
#
# EVERY TARGET FIRST, like refuse_red_accepted!: a refusal means NOTHING was promoted
# anywhere. Only registered GEMS are read, because only a gem's CHANGELOG is rolled.
# Returns { repo => the `accepted` SHA it checked }.
def refuse_misfiled_changelog!(targets)
  checked = {}
  failures = []
  targets.each do |repo|
    next unless RELEASE_REPOS.dig("gems", repo)

    path = repo_path(repo)
    next unless Dir.exist?(path) # the promote loop aborts on a missing checkout itself

    head, refusal = changelog_promote_refusal(path, swept_ref(repo))
    checked[repo] = head if head
    failures << "gem #{repo}: #{refusal}" if refusal
  end
  return checked if failures.empty?

  abort!("the CHANGELOG misfile guard REFUSED the promote — NOTHING was promoted, recorded or deployed:\n  - " +
         failures.join("\n  - "))
end

# [the `accepted` SHA read, refusal-or-nil] for one gem checkout. FAILS CLOSED: a
# promote this cannot predict is refused, because a guard that passes when it could
# not look is the silent failure it exists to end.
def changelog_promote_refusal(path, accepted_ref = "origin/#{ACCEPTED_BRANCH}")
  # `--tags` is load-bearing: the tags ARE the published record this judges against.
  _, fetched = sh("git", "-C", path, "fetch", "origin", RELEASE_BRANCH, ACCEPTED_BRANCH, "--tags", "--quiet",
                  capture: true)
  unless fetched
    return [nil, "git fetch failed, so the guard cannot read what the promote would merge (fail closed) — fix " \
                 "the remote, then re-run `bin/release prepare`; NOTHING was promoted"]
  end

  release, release_ok = git_capture("-C", path, "rev-parse", "--verify", "origin/#{RELEASE_BRANCH}^{commit}")
  accepted, accepted_ok = git_capture("-C", path, "rev-parse", "--verify", "#{accepted_ref}^{commit}")
  unless release_ok && accepted_ok
    return [nil, "could not resolve origin/#{RELEASE_BRANCH} and #{accepted_ref} (fail closed) — " \
                 "fetch, then re-run `bin/release prepare`; NOTHING was promoted"]
  end
  release = release.strip
  accepted = accepted.strip

  # Level (the promote loop skips it): there is no merge to predict.
  _, level = git_capture("-C", path, "merge-base", "--is-ancestor", accepted, release)
  return [accepted, nil] if level

  out, clean = git_capture("-C", path, "merge-tree", "--write-tree", "--name-only", release, accepted)
  tree, *rest = out.lines.map(&:chomp)
  unless tree.to_s.match?(/\A\h{40,64}\z/)
    return [nil, "git merge-tree could not predict the promote (#{out.strip.lines.first.to_s.strip}) — it needs " \
                 "git 2.38 or newer; NOTHING was promoted (fail closed)"]
  end

  unless clean
    # Any OTHER conflict is not this guard's business: `gh pr merge` refuses it and
    # quotes GitHub. A CHANGELOG conflict is this defect's other outcome, so it is
    # named here with the remedy that actually clears it.
    conflicted = rest.take_while { |line| !line.strip.empty? }
    return [accepted, nil] unless conflicted.include?(CHANGELOG_FILE)

    return [accepted, "the promote would CONFLICT in #{CHANGELOG_FILE} — the other outcome of a merge across a " \
                      "roll: `accepted` wrote beside a bucket `release` already rolled. " \
                      "#{Release::Changelog::MISFILE_REMEDY}"]
  end

  merged, tracked = git_capture("-C", path, "show", "#{tree}:#{CHANGELOG_FILE}")
  return [accepted, nil] unless tracked # no changelog, nothing to misfile

  base_sha, based = git_capture("-C", path, "merge-base", release, accepted)
  base = based ? changelog_text_at(path, base_sha.strip) : ""
  tags, = git_capture("-C", path, "tag", "--list", "v*")
  published = tags.lines.map { |tag| tag.strip.delete_prefix("v") }.reject(&:empty?)
  sides = [changelog_text_at(path, release), changelog_text_at(path, accepted)]

  [accepted, Release::Changelog.misfile_refusal(merged, base: base, sides: sides, published: published)]
end

# CHANGELOG.md at `rev`, or "" when that commit tracks none.
def changelog_text_at(path, rev)
  text, ok = git_capture("-C", path, "show", "#{rev}:#{CHANGELOG_FILE}")
  ok ? text : ""
end

def merge
  # `--override` is the audited review-gate escape hatch — consume it BEFORE
  # positional_slugs reads the rest (take_flag deletes it from ARGV so it's never
  # mistaken for a slug).
  override = Release::Cli.take_flag(ARGV, "--override")
  slugs = Release::Cli.positional_slugs(ARGV)
  abort!("usage: bin/release merge <task-slug> [<task-slug> ...] [--override]") if slugs.empty?

  say("Sweep #{slugs.join(', ')} onto `#{RELEASE_BRANCH}`#{PROD ? ' (PROD board)' : ' (local)'}#{override ? ' (OVERRIDE)' : ''}#{DRY ? ' — DRY RUN' : ''}")

  # 1. Resolve ALL the tasks' PRs + `merged` git-location AND run the review-gate
  #    screen in ONE read (one heroku-run spin-up for the whole batch; a read —
  #    runs even in dry-run).
  step("record (read-only): resolve #{slugs.size} task PR(s)")
  resolved = conductor(batch_resolve_ruby(slugs, override: override), read_only: true)
  infos = resolved["tasks"] || []

  missing = infos.select { |i| i["missing"] }.map { |i| i["slug"] }
  abort!("task(s) not found on the board: #{missing.join(', ')}") if missing.any?
  infos.each do |i|
    at = i["merged"].to_s.empty? ? "" : " · merged: #{i['merged']}"
    say("  task #{i['slug']} (#{i['stage']}#{at}) · #{sweep_line_repos(i)} · #{i['pr_url']}")
  end

  # 1b. REVIEW-GATE GUARD (the decision lives in Release::Conductor.screen_merge;
  #     this only prints + aborts). Runs BEFORE the accepted→release promote: an
  #     unsweepable task ABORTS the whole run unless --override is given. With --override,
  #     the offending tasks proceed but the skip is recorded as a
  #     `review_bypassed` audit event when sweep! flips them to `reviewed`.
  enforce_review_gate!(resolved["screen"] || {})

  # 2. The SWEEP PLAN (pure: Release::SweepPlan): partition the named tasks into the
  #    members to RECORD (code on accepted/release/main) and HELD anomalies (a task
  #    with no merged stamp — review never landed its feat PR on `accepted`). For
  #    this EXPLICIT command a held task is a HARD abort: the operator named it and
  #    there is no code on `accepted` to promote — silently dropping it would lie.
  #    No train filter: a slug the operator NAMES is curation, exactly as before
  #    trains (Release::Conductor.sweep! takes it onto TRAIN's release the same way).
  #    The hard rule still holds there: Release#add refuses a repo another active
  #    train holds.
  plan = Release::SweepPlan.compute(infos, parked: Release::Ladder.parked(RELEASE_REPOS),
                                    held_repos: resolved["held_repos"] || [])

  # 2-bis. PARKED-REPO REFUSAL — first, because SweepPlan partitions a parked row out
  #     before anything else, so it sits in NO other list: without this abort `merge`
  #     would drop the task the operator named and print a tick. prepare HOLDS such a
  #     task and sweeps on; here the operator asked for it by name, so say no.
  if plan["parked"].any?
    abort!("merge refused #{plan['parked'].size} task(s) naming a parked repo — the conductor sweeps " \
           "three-rung repos only, so NOTHING was promoted or recorded: " \
           "#{plan['parked'].map { |entry| Release::SweepPlan.parked_hold_line(entry) }.join(' ')}")
  end

  # 2-ter. REPO HELD BY ANOTHER TRAIN — refused HERE, before the promote: promoting
  #     would push that repo's `accepted` under the other train's candidate, and
  #     Release#add would then refuse the member anyway.
  if plan["repo_held"].any?
    abort!("merge refused #{plan['repo_held'].size} task(s) naming a repo another train's active release " \
           "holds — NOTHING was promoted or recorded: " \
           "#{plan['repo_held'].map { |entry| Release::SweepPlan.repo_held_line(entry) }.join(' ')}")
  end

  # 2a. MULTI-REPO COVERAGE REFUSAL — prepare's step 3a, on the path prepare itself
  #     routes operators to (`prepare has NO --override — use bin/release merge
  #     --override`). It must come FIRST, before the held check: SweepPlan.compute
  #     removes blocked rows before it splits record/held, so a blocked task is in
  #     NEITHER list — without this abort `merge` would silently drop the exact task
  #     the operator named, promote the repos it could see, and print a tick.
  if plan["blocked"].any?
    named = plan["blocked"].map { |row| "#{row['slug']} (names #{row['repos'].join(', ')}; no PR url for #{row['missing'].join(', ')})" }
    abort!("merge refused #{plan['blocked'].size} multi-repo task(s) with an incomplete PR record: " \
           "#{named.join('; ')}. Promoting now would carry only the repo(s) with a PR and still stamp " \
           "the task assembled/shipped for the rest — the 2026-08-13 half-ship. NOTHING was promoted " \
           "or recorded. Record the missing PR " \
           "(`#{RELEASE_TASK_CMD} update <slug> --pr-url-for <repo>=<url>`), or drop the repo from the task's " \
           "devops.repositories if it carries no work, then re-run `bin/release merge`.")
  end

  if plan["held"].any?
    abort!("task(s) have no code on `#{ACCEPTED_BRANCH}` (merged:\"\") — review must land the feat PR on " \
           "`#{ACCEPTED_BRANCH}` first: #{plan['held'].join(', ')}")
  end
  plan["record"].reject { |row| row["merged"] == ACCEPTED_MERGED }.each do |row|
    step("skip promote for #{row['slug']} — already merged: #{row['merged']} (crash recovery); membership still records")
  end

  # ASSEMBLER CLAIM — `merge` runs the SAME promote (accepted→release) + `sweep!` that
  # `prepare` guards: the assembler-lane mutation. `prepare` even routes operators HERE
  # (`bin/release merge --override`), so an unguarded merge is a THIRD seam that breaks
  # the "no two assemblers on one release" invariant — a concurrent merge/prepare would
  # double-assemble. Guard it with the SAME per-release assembler claim. The real
  # rel_slug isn't known until `sweep!` records, so claim the ACTIVE release slug when
  # one exists (contending with prepare's active-path claim), else the `__forming__`
  # sentinel (contending with prepare's fresh-create sentinel + other merges); hand off
  # to the real slug after sweep! — acquire the real claim BEFORE freeing the sentinel,
  # so ownership is CONTINUOUS across the promote+sweep. A live DIFFERENT holder stands
  # us down (abort!). merge, like finalize, is a discrete op, so the begin/ensure frees
  # the claim on EVERY exit. Inert under --dry-run (conductor_claim no-ops).
  active = resolved["release"]
  assembler_slug = (active && active["slug"]).to_s.strip
  assembler_slug = forming_slug if assembler_slug.empty?
  acquire_conductor_claim!("assembler", assembler_slug)
  begin
    # 3. PROMOTE accepted → release (the accepted-ladder's SECOND rung). SEMANTIC
    #    NARROWING (accepted-ladder): `merge <slug>` no longer merges the named task's
    #    ONE feat PR — review already merged it into `accepted`. It now promotes ALL of
    #    `accepted` onto `release` per repo (a fast-forward when `release` is contained
    #    in `accepted`, the batch PR only when it has diverged) and records the NAMED
    #    slugs' membership. So it lands EVERY reviewed change on `accepted`, not just
    #    the named one — use it to force a specific reviewed task onto the RC ahead of
    #    the sweep. Idempotent + fail-closed (accepted level with release → skip the
    #    PR, still record). Git-FIRST (the irreversible step), then the record write.
    #    Promote EVERY repo each landed task NAMES (`repos`), not just its primary —
    #    the same fan-out prepare does, and the same reason: reading the singular
    #    `repo` here is what promoted the hub alone for a task carrying
    #    [mcritchie-studio, turf-monster] on 2026-08-13. This path is worse than
    #    prepare's, not better: prepare's own abort message ROUTES operators here for
    #    the override, so the singular form meant the documented escape hatch was
    #    also the one that half-shipped. (Rails-FREE file — no `.presence`.)
    promote_repos = infos.select { |i| i["merged"].to_s == ACCEPTED_MERGED }
                         .flat_map { |i| (i["repos"].is_a?(Array) && !i["repos"].empty?) ? i["repos"] : [ i["repo"] ] }
                         .map(&:to_s).reject(&:empty?).uniq
    promote_accepted_to_release!(promote_repos) if promote_repos.any?

    # 4. BATCHED record: ALL named members in ONE `heroku run` (single dyno spin-up,
    #    N membership writes; conductor suppresses the write under --dry-run). Stages
    #    don't move here — prepare's QA-green flips `reviewed` members to `assembled`;
    #    a swept straggler is already there.
    swept = plan["sweep"]
    if swept.any?
      step("record: Release::Conductor.sweep! ×#{swept.size} in ONE run (#{swept.join(', ')})")
      @merge_result = conductor(batch_sweep_ruby(swept, override: override))
    end

    result = @merge_result || {}

    # HAND-OFF — the real rel_slug is known now; take it, then free the sentinel (a
    # no-op for the active/named path, which already holds the real slug). Guarded to a
    # real recorded slug so a --dry-run (no record) never claims a bogus slug.
    if result["slug"].to_s.strip != ""
      acquire_conductor_claim!("assembler", result["slug"])
      release_conductor_claim!(role: "assembler", slug: forming_slug)
    end

    say("")
    say("✓ Swept #{swept.join(', ')} onto `#{RELEASE_BRANCH}`#{DRY ? ' (DRY RUN — nothing executed)' : ''} — stages don't move: `reviewed` members flip `assembled` at QA-green (assembled stragglers keep their stage).")
    say("  release #{result['slug']} (#{result['state']}) — `bin/release prepare` deploys QA and flips members `assembled` on green.") unless DRY || result.empty?
  ensure
    release_conductor_claim!
  end
end

# --- prepare (Avi's self-healing qa-release) ------------------------------

# The one-shot DETECTION read: every `reviewed` task + any `assembled` straggler
# off the current RC — each with its PR url, repo, and `merged` git-location —
# plus the review-gate screen over exactly those slugs and the current release.
# `only_slugs` (from --task) narrows the sweep to the named tasks. A PURE read
# (sweep_candidates + screen_merge write nothing), so it previews under
# --dry-run. Emits ONE JSON line:
#   { "tasks": [{slug, stage, merged, pr_url, repo, repos, pr_urls}], "release": …,
#     "screen": { rows:[…], blocked:[…], … } }
#
# `repos`/`pr_urls` are the task's FULL release identity (Task#release_repos /
# #release_pr_urls); `repo`/`pr_url` remain the primary, for the sweep line and
# crash recovery. The plural pair is what the promote list and
# Release::SweepPlan's coverage refusal read — deriving either from the singular
# is what promoted one repo of a two-repo task and shipped the other blind.
#
# The PARKED tasks ride along too (a task naming a repo the registry parks — see
# Release::Conductor.sweep_candidates), so the pure plan can HOLD them by name
# instead of their simply being absent. `|| []` is load-bearing: this snippet runs
# on the DEPLOYED conductor, and a conductor older than the "parked" key still
# lists those tasks under "reviewed" — where SweepPlan holds them all the same,
# because the CLI judges the ladder from its OWN registry (RELEASE_REPOS).
# DERIVED, NOT STAMPED (devops-v3 piece 4a): `merged` is Task#merged_rung — the
# rung GitHub places the PR's merge commit on, falling back to the stamp — and
# `pr_url`/`pr_urls` fill an unrecorded PR from the task branch. Each read is
# guarded by respond_to? because the snippet runs on the DEPLOYED conductor, which
# may predate the derived readers; there it reads the stamps exactly as before.
#
# THE RE-FREEZE (task release-prepare-night-lessons). A slug --task names that is an
# `assembled` MEMBER of the active release rides along as a `refreeze: true` row. It is
# no sweep candidate (it is already on the release), so before this it fell to 1b's
# "not sweepable" refusal, and the only way to re-record qa_shas after a fix landed on
# `release` was to name some unrelated still-`reviewed` task (rel-20261110-208612). The
# CLI never promotes or re-pins for such a row: the run re-deploys QA from each repo's
# `release` tip and re-records qa_shas, behind the same gates as any prepare re-run.
def sweep_detect_ruby(only_slugs)
  only = only_slugs.empty? ? "nil" : only_slugs.inspect
  "only = #{only}; " \
  "r = #{rel_current}; " \
  "c = Release::Conductor.sweep_candidates#{hub_train? ? '' : "(train: #{TRAIN.inspect})"}; " \
  "tasks = c['reviewed'] + c['stragglers'] + (c['parked'] || []) + (c['other_train'] || []); " \
  "tasks = tasks.select { |t| only.include?(t.slug) } if only; " \
  "refreeze = (only && r) ? Task.where(release_slug: r.slug, stage: 'assembled', slug: only).order(:position).to_a" \
  ".reject { |t| tasks.include?(t) } : []; " \
  "tasks += refreeze; " \
  "rows = tasks.map { |t| { slug: t.slug, stage: t.stage, refreeze: refreeze.include?(t), " \
  "merged: (t.respond_to?(:merged_rung) ? t.merged_rung : t.merged).to_s, " \
  "pr_url: (t.respond_to?(:pr_url_or_derived) ? t.pr_url_or_derived : t.devops_url('pr')).to_s, repo: t.release_repo.to_s, kind: t.release_kind.to_s, " \
  "repos: t.release_repos, pr_urls: (t.respond_to?(:derived_release_pr_urls) ? t.derived_release_pr_urls : t.release_pr_urls), release_slug: t.release_slug.to_s } }; " \
  "screen = Release::Conductor.screen_merge(rows.map { |x| x[:slug] }); " \
  "#{held_repos_ruby}" \
  "puts({ tasks: rows, release: (r ? { slug: r.slug, state: r.state, " \
  "repos: (r.respond_to?(:tasks) ? r.tasks.flat_map(&:release_repos).uniq : []) } : nil), " \
  "screen: screen, held_repos: held }.to_json)"
end

# The one-shot SWEEP write for prepare: open the candidate if none is active
# (honoring an explicit --slug), sweep! every landed slug (membership +
# merged:"release"; stages don't move), validate the members, and return the
# per-repo deploy plan — ONE `heroku run` for the whole batch. TRANSACTIONAL: a
# validate_members! raise rolls the whole sweep back; the gh merges already
# landed, but the next run self-heals (the gh-merge failure falls back to
# pr_merged?). Emits ONE JSON line: { slug, state, swept, repos }.
# The release metadata key the swept pins live under, and the snippet that reads them
# back. INLINE RUBY on purpose: the conductor runs the DEPLOYED hub, so a model method
# added with this change would not exist on the release that ships it. Guarded by
# respond_to? like the other snippets, so a board without the column answers {}.
SWEPT_SHAS_KEY = "swept_shas"
RECORDED_SWEPT_SHAS_RUBY = "(r.respond_to?(:metadata) ? (r.metadata || {})[#{SWEPT_SHAS_KEY.inspect}] : nil) || {}"

# prepare's guard against the 2026-11-27 race (Release::ShipInFlight): the active
# release has a LIVE `deployer` claim, so another session is shipping it, and a sweep
# would add new members to a release that is about to be stamped shipped. Wait for the
# ship to finish, then return the fresh detect read (the next sweep opens a new
# candidate). A ship that stops mid-way lapses its claim, and prepare continues on that
# release as a normal self-healing re-run. Refuse, before any write, at the deadline.
# RELEASE_SHIP_WAIT (seconds, default 2700) bounds the wait; 0 refuses at once.
def wait_for_ship_in_flight!(detect, task_slugs)
  active = detect["release"]
  holder = ->(rel_slug) { ReleaseClaimCli.new(out: StringIO.new, err: StringIO.new).holder(rel_slug, "deployer") }
  return detect if DRY || active.nil?

  why = Release::ShipInFlight.reason(active, holder.call(active["slug"]))
  return detect unless why

  wait = ENV.fetch("RELEASE_SHIP_WAIT", Release::ShipInFlight::DEFAULT_WAIT_SECONDS.to_s).to_i
  say("  ⏳ #{active['slug']} is shipping — #{why}. prepare never sweeps onto a release being shipped; " \
      "waiting up to #{wait / 60} min for it to ship, then opening a fresh candidate.")
  outcome, fresh = Release::ShipInFlight.wait(
    slug: active["slug"], holder: holder, wait_seconds: wait,
    read: -> { conductor(sweep_detect_ruby(task_slugs), read_only: true) },
    clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, sleeper: ->(sec) { sleep(sec) }
  )
  case outcome
  when :cleared
    say("  ✓ #{active['slug']} left the active states — this prepare sweeps onto a fresh candidate.")
  when :stalled
    say("  ⚠ #{active['slug']}'s deployer claim lapsed (its ship stopped) — continuing on it as a self-healing re-run.")
  else
    abort!("#{active['slug']} is still shipping after #{wait / 60} min — nothing was swept, promoted or deployed. " \
           "Re-run `bin/release prepare` once it ships (RELEASE_SHIP_WAIT widens the wait).")
  end
  fresh
end

# The QA START snippet (Release::Conductor.start_qa!): mascot, Avi's crew intent on
# every member, and the Releases card push, the moment the sweep has recorded the
# members. INLINE fallback on purpose: the conductor runs the DEPLOYED hub, and the
# hub that ships this change does not have start_qa! yet, so an older board records
# the crew intent the way step 5b always did.
def start_qa_ruby(rel_slug)
  "r = Release.find_by(slug: #{rel_slug.inspect}); " \
    "out = if Release::Conductor.respond_to?(:start_qa!); Release::Conductor.start_qa!(r, actor: 'avi'); " \
    "elsif r; n = Release::Conductor.record_deploy_intents!(r, to_stage: 'assembled', actor: 'avi'); " \
    "{ slug: r.slug, intents: n.size }; end; " \
    "puts((out || {}).to_json)"
end

def batch_sweep_with_plan_ruby(slugs, release_slug = nil, swept_shas: {}, lock_only: [])
  open_ruby = release_slug ? "Release.open!(slug: #{release_slug.inspect}#{train_kwarg}) if #{rel_current}.nil?; " : ""
  # The lock-only engine apps ride the same transaction: recorded on the release
  # (Release::LockOnlyConsumers.record, a union) BEFORE repo_plan reads it, so the
  # plan this returns, and every later step's, carries them.
  only = Array(lock_only).map(&:to_s).reject(&:empty?).uniq
  lock_only_ruby = if only.empty?
                     ""
                   else
                     "r.update!(metadata: Release::LockOnlyConsumers.record(r.metadata || {}, #{only.inspect})); "
                   end
  # The pins ride the SAME transaction as the membership they describe: the record of
  # who is on the release and of which tree it promotes land together or not at all.
  # Merged per repo, so a later run's pin replaces only the repos it re-pinned.
  pins = swept_shas.to_h.reject { |_repo, sha| sha.to_s.strip.empty? }
  pin_ruby = if pins.empty?
               ""
             else
               "if r.respond_to?(:metadata); m = r.metadata || {}; " \
                 "r.update!(metadata: m.merge(#{SWEPT_SHAS_KEY.inspect} => (m[#{SWEPT_SHAS_KEY.inspect}] || {})" \
                 ".merge(#{pins.inspect}))); end; "
             end
  "result = Release.transaction { #{open_ruby}" \
  "slugs = #{slugs.inspect}; " \
  "slugs.each { |s| Release::Conductor.sweep!(Task.find_by!(slug: s)#{train_kwarg}) }; " \
  "r = #{rel_current_or_open}; " \
  "Release::Conductor.validate_members!(r); " \
  "#{pin_ruby}" \
  "#{lock_only_ruby}" \
  "{ slug: r.slug, state: r.state, swept: slugs, repos: Release::Conductor.repo_plan(r), " \
  "#{SWEPT_SHAS_KEY}: #{RECORDED_SWEPT_SHAS_RUBY} } }; " \
  "puts(result.to_json)"
end

# The pre-QA gate command an app registers in config/release_repos.yml
# (`qa_test_cmd`) — the suite CI runs for the tier prepare owns
# (Release::STEP_TEST_TIERS["prepare"]): satellites register their integration
# subset; the HUB registers its FULL suite. The gate READS CI's verdict for it and
# records the command on the release; nothing runs here. "" = not registered → the
# repo self-gates (its own deploy runs its suite) and the gate skips it.
def qa_gate_cmd(repo) = app_meta_for(repo)["qa_test_cmd"].to_s

# Parse a registry test command (`test_cmd` / `qa_test_cmd`) into the argv `sh`
# execs — Shellwords, not String#split, so quoted/spaced args survive as single
# elements (same policy as the heroku-run payload seam above). Identical to a
# plain split for the flag-style commands the registry carries today, so the
# switch is behavior-preserving. A malformed value (unbalanced quote) aborts
# NAMING the string instead of executing a garbled command.
def test_cmd_argv(cmd)
  Shellwords.split(cmd)
rescue ArgumentError => e
  abort!("unparseable test command #{cmd.inspect} (#{e.message}) — fix it in config/release_repos.yml")
end

# --- primary-checkout lock ---------------------------------------------------
# Serializes the one bin/release writer left in a primary checkout: the artifact
# commit (commit_artifact_to_accepted). It no longer flips HEAD — since
# harden-artifact-commit-onto-accepted it builds its commit from origin/accepted in a
# throwaway index — but it still restores the committed paths in the primary's index
# and working tree, so it keeps the lock and still skips while another holder has it.
#
# The gate suites moved to the gate workspace, and the SHIP moved to its own
# workspace + ref pushes (push_frozen_main / repin_consumers / deploy_app) — so
# neither takes this lock any more, and neither can be blocked by it. The one
# remaining ship-side read of a primary is the GEM artifact build
# (checkout_detached), which is guarded by the ship preflight instead.
#
# ROOT CAUSE it guards against (rel-20260708-496cd8): the pre-QA gate ran its
# full suite in the primary hub checkout on `release` (~6-min critical section)
# while a concurrent `bin/release archive`/`retro` artifact dance flipped that
# same checkout main↔release five times — the suite's lazily-loaded routes/views
# then resolved against PRE-merge code → 7 false failures → a false-negative G3.
#
# flock, not a mkdir lock: the OS releases it when the holder dies, so a killed
# holder can never wedge the next conductor run. Per-repo (keyed by repo name) so
# a hub run never blocks a satellite's artifact commit.
#
# The lock dir is FIXED at <projects_root>/.agents/locks (the dir that already
# anchors cross-checkout state like the worktree registry) — NOT Dir.tmpdir:
# two conductors launched with different TMPDIR values must still contend on
# the SAME file. MCR_PRIMARY_LOCK_DIR overrides it; every test that exercises
# this lock MUST point it at a per-test tmpdir — the real dir belongs to the
# live conductor, and a test flocking it while a G3 gate (which holds it for
# its whole suite run) executes that test would deadlock the gate against
# itself.
# The lock dir RESOLVED — pure: no guard, no IO. Split out from the seam below so a
# test can assert the DEFAULT shape (<projects>/.agents/locks) without asking the code
# to mkdir_p the operator's real store in order to prove where it is. It used to do
# exactly that: the two "defaults to" tests deleted MCR_PRIMARY_LOCK_DIR and called
# the seam, so every suite run created the live <projects>/.agents/locks.
def primary_checkout_lock_dir
  dir = ENV["MCR_PRIMARY_LOCK_DIR"].to_s
  dir.empty? ? File.join(projects_root, ".agents", "locks") : dir
end

# THE CHOKE POINT for the lock store — guard, then create. Committed to creating a
# file from here (both callers flock it with File::CREAT), so the guard comes BEFORE
# mkdir_p, the same seam bin/task's write_feature_marker guards at. Under
# TASK_USAGE_SANDBOX an unpinned MCR_PRIMARY_LOCK_DIR aborts instead of falling back
# onto the LIVE conductor's lock dir — a test that flocks the real file can deadlock a
# running G3 gate against itself (that gate holds the lock for its whole suite run).
# The comment above has always SAID every test must pin it; this makes the pin a
# guarantee rather than a request.
def guarded_lock_dir
  dir = TaskUsageSandbox.enforce!(primary_checkout_lock_dir, store: "agent-locks")
  FileUtils.mkdir_p(dir)
  dir
end

def primary_checkout_lock_path(repo)
  File.join(guarded_lock_dir, "mcr-primary-checkout-#{repo}.lock")
end

# --- the workspace locks (gate + ship) ---------------------------------------
# A workspace is PRIVATE to the conductor, not to a PROCESS: its path
# (<repo>/.worktrees/_gate, <repo>/.worktrees/_ship) and its DB
# (<repo>_gate_test, <repo>_ship_test) are FIXED. So while no agent session or
# hand-run command can touch it, ANOTHER `bin/release` can — and two concurrent
# conductors are a documented occurrence here (two QA-release sessions have
# raced). Unlocked, conductor B's `reset --hard` would move the tree and its
# `db:test:prepare` would PURGE the DB under conductor A's live, lazily-autoloading
# suite: the exact two root causes the gate workspace exists to close, relocated
# one directory over (plus the parallel-full-suite SIGSEGV class).
#
# So each workspace takes its OWN lock, PER ROLE (gate / ship) and per repo, held
# across pin → prepare → use. Per role because the DEPLOY must never queue behind a
# concurrent conductor's G3 suite — or worse, reset the tree under it.
#
# PRECISELY (jasper, PR #517, updated for the tree-verdict read): the ship's own
# TEST GATE (test_gate) takes NO lock at all — it reads GitHub CI's verdict for the
# frozen tree and runs nothing here — so nothing pre-authority queues behind a
# concurrent conductor. What must never queue is everything AFTER ship authority —
# the re-pin, the deploys — and none of it touches the gate-role lock either; the
# `gate` role survives only as workspace vocabulary (paths, DB names, lock files).
#
# Deliberately NOT the primary-checkout lock: the primary must stay FREE (feature
# sessions use it, and monopolising it for the length of a suite was half of what
# made the old gate hostile). Never nested inside the primary lock, so the two
# can't deadlock.
#
# NOTE on MCR_PRIMARY_LOCK_DIR: despite its name it overrides the lock DIRECTORY,
# not the primary lock alone — every bin/release lock lives there, and the tests
# isolate ALL of them by pointing it at a tmpdir. Do not "fix" the naming by giving
# a lock its own dir: a split would silently un-isolate one of them.
def gate_workspace_lock_path(repo, role: "gate")
  File.join(guarded_lock_dir, "mcr-#{Release::GateWorkspace.role!(role)}-workspace-#{repo}.lock")
end

# Run the block holding `repo`'s WORKSPACE lock for `role`. Always waits: a queued
# run is correct (the other conductor is using the same tree), where proceeding
# concurrently is guaranteed corruption.
def with_gate_workspace(repo, role: "gate")
  File.open(gate_workspace_lock_path(repo, role: role), File::RDWR | File::CREAT, 0o644) do |f|
    unless f.flock(File::LOCK_EX | File::LOCK_NB)
      holder = role == "ship" ? "another bin/release is deploying from that checkout" \
                              : "another bin/release is running its gate suite"
      say("  waiting on the #{repo} #{role}-workspace lock (#{holder})…")
      f.flock(File::LOCK_EX)
    end
    yield
  end
end

# The SHIP workspace's lock — the deploy's own checkout. Same flock discipline,
# a DIFFERENT file from the gate's, so a prod deploy never queues behind (or races)
# a concurrent conductor's G3 gate suite.
def with_ship_workspace(repo, &block)
  with_gate_workspace(repo, role: "ship", &block)
end

# Run the block holding `repo`'s primary-checkout lock.
#   wait: true  — queue behind the current holder (flips are seconds; the one
#                 long holder is the gate suite, and callers that MUST proceed
#                 — the gate itself, ship's ff — are correct to wait).
#   wait: false — best-effort: return :busy WITHOUT yielding when another
#                 invocation holds the checkout (the artifact dance skips
#                 rather than stall an archive/retro behind a ~6-min suite).
def with_primary_checkout(repo, wait: true)
  File.open(primary_checkout_lock_path(repo), File::RDWR | File::CREAT, 0o644) do |f|
    unless f.flock(File::LOCK_EX | File::LOCK_NB)
      return :busy unless wait

      say("  waiting on the #{repo} primary-checkout lock (another bin/release invocation is flipping it)…")
      f.flock(File::LOCK_EX)
    end
    yield
  end
end

# --- gate suite ruby pin: run the gate suite under CI's ruby -----------------
# The gates spawn `bin/rails test`; that suite's deploy-tooling meta-tests spawn
# bin/release / bin/dor-check subprocesses (`#!/usr/bin/env ruby`) that resolve
# `ruby` off PATH. On this gate host PATH's ruby is brew's (the app ruby, by
# design), whose gem home DIVERGES from mise's → a `Gem::Platform::JAVA already
# initialized` collision at subprocess boot → FALSE gate failures (CI, on mise
# 3.3.11, is green). So we run every gate subprocess — the suite, plus the bundle
# check/install + suite-ruby probe below — with mise's ruby bin dir leading PATH
# (an env overlay via `env:`, NOT an argv wrap, so command stubs keying on argv[0]
# still match): mise's `env ruby` wins the shebang lookup for the command AND its
# children, so local == CI. Degrades to the shell ruby (empty overlay) + a loud
# note, ONCE, when the pinned ruby isn't installed. See Release::GateRuby.
#
# Memoized so the note prints once per run, not once per repo. The empty-Hash
# overlay ({}) is a valid memo — an mise-less host still short-circuits after one note.
def gate_ruby_bin_dir
  return @gate_ruby_bin_dir if defined?(@gate_ruby_bin_dir)

  @gate_ruby_bin_dir = Release::GateRuby.resolve_ruby_bin_dir
  if @gate_ruby_bin_dir
    say("  gate ruby: mise #{Release::GateRuby::RUBY_PIN} (#{@gate_ruby_bin_dir}) leads PATH — matches CI")
  else
    say("  ⚠ gate ruby: mise #{Release::GateRuby::RUBY_PIN} not installed (#{Release::GateRuby.install_dir}) — " \
        "the gate suite runs under the shell ruby (#{RbConfig.ruby}). On a host whose `ruby` isn't mise this can " \
        "diverge from CI (deploy-tooling meta-tests hit a brew/mise gem-home split). Install it: " \
        "mise install ruby@#{Release::GateRuby::RUBY_PIN}")
  end
  @gate_ruby_bin_dir
end

# The FULL gate overlay for a repo: the mise ruby pin + the agent-session scrub +
# the gate's private TEST_DATABASE_URL (Release::GateEnv). Every gate subprocess —
# the suite, its bundle check/install, the db:test:prepare, and every grandchild
# they spawn — runs under this, so `local == CI` on all three axes. Memoized per
# repo (the ruby note prints once per run, from gate_ruby_bin_dir).
def gate_env(repo, role: "gate")
  @gate_env ||= {}
  @gate_env[[repo, role]] ||= Release::GateEnv.env(
    ruby_bin_dir: gate_ruby_bin_dir.to_s,
    # nil for a SQLite app (rolio): its test DB is a file INSIDE the workspace,
    # already private — and handing it a postgres URL would be a live trap.
    test_database_url: gate_database_url(repo, role: role)
  )
end

# --- suite-toolchain guard: bundle check/install under the SUITE ruby --------
# The gate boots its suite via the repo's binstubs (`#!/usr/bin/env ruby`), so
# the ruby that matters is the one `ruby` resolves to FROM THE REPO DIR — on
# this machine mise's pinned 3.3.11 (mise shims are directory-sensitive). The
# conductor/operator shell's own `bundle` can resolve a DIFFERENT ruby (brew's
# ruby@3.3) with a DIVERGENT gem home, so a shell-side `bundle check` LIES
# about the suite's env. ROOT CAUSE (rel-20260708-32701b): PR #456's
# studio-engine 0.11→0.12 bump was "satisfied" in brew's gem home but missing
# from mise's (the one the suite boots) → Bundler::GemNotFound at suite boot →
# the gate aborted TWICE with eject/revert regression guidance for a pure env
# problem. So the check/install run through the repo's `bin/bundle` binstub —
# the SAME env-resolved ruby that boots the suite — and a still-broken bundle
# aborts NAMING the toolchain divergence (env diagnosis), never the eject path.

# The bundle ARGV that resolves ruby EXACTLY like the suite's own binstubs — so
# the check reads the SAME gem home the suite boots against, for EVERY
# qa-registered app, not only ones carrying a checked-in bin/bundle. Two forms:
#   * ["bin/bundle"]        — the repo's binstub (`#!/usr/bin/env ruby` → the
#     env-resolved ruby, i.e. mise's directory pin); every Rails app checkout
#     ships one.
#   * ["ruby", "-S", "bundle"] — the fallback when a registered repo has NO
#     bin/bundle binstub. Run with chdir: path, the bare `ruby` ALSO resolves
#     through the mise shim's directory pin, so `-S bundle` runs the bundler
#     that ruby's OWN gem home ships. This is the fix carl + shannon flagged on
#     PR #480: the old bare-`bundle` fallback did a shell PATH lookup that
#     re-picked the conductor's ruby — the exact brew-vs-mise divergence the
#     guard exists to close, so no-binstub apps had NO real same-ruby coverage.
def suite_bundle_argv(path)
  File.exist?(File.join(path, "bin", "bundle")) ? ["bin/bundle"] : ["ruby", "-S", "bundle"]
end

# The ruby the suite will boot with — probed under the SAME gate env overlay the
# suite runs through (mise's pinned 3.3.11 when available; see gate_env), so
# the diagnosis below names the ruby the suite ACTUALLY boots, not the conductor
# shell's. Degrades to "unknown" (never aborts) on a failed probe: this string
# only enriches the mismatch diagnosis below.
def suite_ruby(repo, path)
  out, ok = sh("ruby", "-e", "print RbConfig.ruby", chdir: path, capture: true, env: gate_env(repo))
  ok && !out.strip.empty? ? out.strip : "unknown (ruby probe failed)"
end

# Verify the GATE WORKSPACE's bundle under the suite ruby BEFORE burning a
# multi-minute suite run: check → self-heal with install → abort as ENV.
# Runs in the isolated gate workspace, INSIDE the gate-workspace lock (another
# bin/release CAN reach that tree — see with_gate_workspace),
# AFTER it is pinned at the SHA under test, so it reads the exact Gemfile.lock the
# suite will load.
def ensure_suite_bundle!(repo, path, role: "gate")
  # No Gemfile in the release tree → nothing bundler-managed to verify
  # (self-gating, like an app with no qa_test_cmd).
  return unless File.exist?(File.join(path, "Gemfile"))

  # Verify under the gate-ruby env pin so the bundle is checked against the SAME
  # ruby the suite now boots (mise's pin) — otherwise a brew-satisfied /
  # mise-missing gem (the exact rel-20260708-32701b failure) would slip past the
  # check and only blow up mid-suite as a raw GemNotFound. argv is unchanged; the
  # pin rides as the env overlay (gate_env), so bin/bundle's shebang resolves
  # to mise.
  bundle = suite_bundle_argv(path)
  label  = bundle.join(" ")
  _, ok = sh(*bundle, "check", chdir: path, capture: true, env: gate_env(repo, role: role))
  return if ok

  say("  #{repo}: bundle unsatisfied under the suite ruby — #{label} install")
  _, ok = sh(*bundle, "install", chdir: path, env: gate_env(repo, role: role))
  return if ok

  boot_ruby = suite_ruby(repo, path)
  here_ruby = RbConfig.ruby
  divergence =
    if boot_ruby == here_ruby
      ""
    else
      " Toolchain mismatch: the suite boots #{boot_ruby} but this conductor runs #{here_ruby} — " \
      "divergent gem homes (brew-vs-mise), so a shell-side `bundle check` can lie about the suite's env."
    end
  abort!("#{role} workspace #{repo}: the bundle is unsatisfied under the SUITE ruby (#{boot_ruby}) and " \
         "`#{label} install` failed.#{divergence} This is an ENV/toolchain issue, NOT a release " \
         "regression — nothing to eject or revert. Fix the bundle (cd #{path} && #{label} install), " \
         "then re-run.")
end

# --- the isolated gate workspace --------------------------------------------
# Materialize the PRIVATE checkout a gate suite runs in, pinned (detached) at
# `sha`, and return its path. See Release::GateWorkspace for the full why; the
# short version: the gate used to run its multi-minute, LAZILY-AUTOLOADING suite
# on the SHARED primary, so any concurrent `git checkout` (another agent session,
# a hand-run command — the flock only binds other bin/release invocations) tore
# the code snapshot mid-run and the gate false-failed on green code. A worktree
# nobody else knows about cannot be flipped underneath the suite.
#
# The workspace PERSISTS between runs (reset --hard onto the new SHA) so the
# bundle and the test DB stay warm; it is rebuilt from scratch when it's missing
# or its git metadata went stale (e.g. someone removed it by hand).
def gate_workspace!(repo, sha, role: "gate")
  primary = repo_path(repo)
  path    = Release::GateWorkspace.path(primary, role: role)
  sha     = sha.to_s.strip
  abort!("#{role} #{repo}: no SHA to pin the isolated #{role} checkout at") if sha.empty?

  if File.exist?(File.join(path, ".git"))
    # Reuse: hard-reset the worktree onto the SHA under test. `reset --hard` (not
    # `checkout`) so a half-written tree from a killed run can't refuse the move;
    # detached HEAD means we never contend with the primary or an agent worktree
    # for a branch name.
    _, ok = sh("git", "-C", path, "reset", "--hard", sha, capture: true)
    unless ok
      say("  #{repo}: the #{role} workspace is stale — rebuilding it")
      sh("git", "-C", primary, "worktree", "remove", "--force", path, capture: true)
      sh("git", "-C", primary, "worktree", "prune", capture: true)
    end
  end

  unless File.exist?(File.join(path, ".git"))
    FileUtils.mkdir_p(File.dirname(path))
    # ALWAYS prune first: a workspace dir deleted by hand stays REGISTERED in
    # .git/worktrees, and `worktree add` then refuses the path as already in use.
    # Pruning drops those orphan registrations; it never touches a live worktree.
    sh("git", "-C", primary, "worktree", "prune", capture: true)
    _, ok = sh("git", "-C", primary, "worktree", "add", "--detach", path, sha, capture: true)
    unless ok
      abort!("#{role} #{repo}: could not create the isolated #{role} checkout at #{path} " \
             "(`git worktree add --detach #{short(sha)}`). This is an ENV issue, NOT a release " \
             "regression — nothing to eject or revert.")
    end
  end

  # Drop untracked leftovers from the previous SHA — a since-deleted test file
  # would otherwise still be collected by the runner and fail on a missing
  # constant. NO `-x`, so GITIGNORED paths are kept untouched by definition: the
  # warm caches this workspace exists to preserve (tmp/ bootsnap, node_modules,
  # app/assets/builds) and the .env below are all gitignored, so they survive
  # without needing `-e` excludes (which would be pure no-ops here).
  sh("git", "-C", path, "clean", "-fd", capture: true)

  # The suite reads dotenv's `.env`, which is GITIGNORED — so a virgin worktree
  # has none and the suite would boot with a different env than the primary's
  # (and than CI's, which supplies its own). bin/agent-worktree copies it into
  # every worktree it creates for exactly this reason; the gate workspace is no
  # different. MIRRORED (copy, else delete) rather than merely copied: if the
  # primary drops its .env, a stale copy here would otherwise outlive it forever
  # and the gate would keep certifying against an env nothing else has.
  env_source = File.join(primary, ".env")
  env_target = File.join(path, ".env")
  if File.exist?(env_source)
    FileUtils.cp(env_source, env_target)
  elsif File.exist?(env_target)
    FileUtils.rm_f(env_target)
  end

  # …but NEVER a worktree-style `.env.test.local`. dotenv auto-loads it for
  # RAILS_ENV=test and it sets TEST_DATABASE_URL — which the hub's database.yml
  # renders into an explicit `url:`, BEATING the gate's own DATABASE_URL overlay.
  # A stray one here would silently point the gate's suite (and its PURGING
  # db:test:prepare) at some worktree's database. The privacy assertion would
  # catch it and abort, but the gate should not depend on that: remove it.
  FileUtils.rm_f(File.join(path, ".env.test.local"))

  path
end

# Bring the gate workspace to a runnable state: the right gems, a test DB that is
# the GATE'S OWN (never the primary's shared `<app>_test`, which a concurrent suite
# can pollute mid-run — the third false-negative mechanism), and a PREPARED TEST ENV
# (`test:prepare` — the hook that builds gitignored assets). Both rake tasks in ONE
# boot: `db:test:prepare` is exactly what CI runs before its suite
# (.github/workflows/ci.yml), so the gate's setup and CI's stay one command.
#
# WHY `test:prepare` MUST BE THE GATE'S JOB and not Rails' (regression, 2026-07-12):
# Rails runs `test:prepare` itself — the hook `tailwindcss-rails` enhances to build
# the gitignored app/assets/builds/tailwind.css — ONLY when no argument looks like a
# PATH (railties test_command.rb: `run_prepare_task if args.none?(EXACT_TEST_ARGUMENT_PATTERN)`).
# `db:test:prepare` does NOT build it. The satellites register a PATH-ARG gate command
# (`bin/rails test test/integration`), and this workspace is made by `git worktree add
# --detach` — which does NOT copy gitignored files, so it is VIRGIN. Result: the asset
# was never built, every view-rendering test died with `The asset "tailwind.css" is not
# present in the asset pipeline`, and the gate went RED on GREEN code while handing out
# EJECT/REVERT guidance. (Driven on turf-monster: 86 runs, 43 errors, all that one.)
#
# So the GATE prepares the env, for ANY registered command shape — argless or path-arg.
# The alternative (rewrite each satellite's registry command to be argless) leaves the
# gate silently assuming a shape, which is a trap for the next person to register a
# lane — and is precisely how this bug got in. Preparing an argless lane's env too is
# idempotent; one code path beats a shape-aware one. (The ship role reuses this same
# prep — same reasoning, its own workspace.)
def prepare_gate_workspace!(repo, path, role: "gate")
  ensure_suite_bundle!(repo, path, role: role)

  # PROVE the DB is private BEFORE db:test:prepare — that task PURGES and reloads
  # the schema, so running it against a database we merely ASSUME is ours would
  # destroy a concurrent suite's data. Assert first, destroy second.
  assert_private_gate_db!(repo, path, role: role)

  out, ok = sh("bin/rails", "db:test:prepare", "test:prepare", chdir: path, capture: true, env: gate_env(repo, role: role))
  return if ok

  # An env-class abort — NEVER a red suite. A workspace that cannot build its assets
  # would fail every view-rendering test, and routing that into the "a regression is
  # riding origin/release" path is how a good PR (#498) nearly got ejected.
  #
  # But be honest in BOTH directions: `tailwindcss:build` also fails on a broken
  # stylesheet IN the release's own diff (a bad `@apply`, an unknown utility, a
  # malformed `@theme`). So this reports a LIKELIHOOD, not a verdict — and prints the
  # captured output, which is the only thing that actually tells the two apart.
  abort!("#{role} #{repo}: `bin/rails db:test:prepare test:prepare` failed in the isolated #{role} workspace " \
         "(#{path}, #{gate_database_url(repo, role: role) || 'file-backed test DB inside the workspace'}). The #{role} " \
         "never reached the suite, so this is NOT a release regression — nothing to eject or revert.\n" \
         "This is USUALLY an ENV gap (Postgres down; a missing asset toolchain) — BUT `test:prepare` " \
         "builds the app's stylesheet, so a BROKEN STYLESHEET in the release's own diff (a bad `@apply`, " \
         "an unknown utility, a malformed `@theme`) fails here too. Read the output below to tell which: " \
         "an env gap needs a fix on this host, a broken stylesheet needs a fix on `#{RELEASE_BRANCH}`.\n" \
         "#{indent_output(out)}")
end

# The tail of a failed command's captured output, indented so it reads as evidence
# under an abort rather than as more prose. Capped: the abort should show the operator
# the error, not replay an entire rake log at them.
def indent_output(out, lines: 25)
  text = out.to_s.strip
  return "  (no output captured)" if text.empty?

  kept = text.lines.last(lines).map { |l| "  #{l.rstrip}" }.join("\n")
  text.lines.size > lines ? "  … (#{text.lines.size - lines} earlier lines omitted)\n#{kept}" : kept
end

# Boot the app in the gate workspace and read back the database it ACTUALLY
# connects to in the test env — then REFUSE to run unless that DB is private to
# this gate (Release::GateWorkspace.private_db?).
#
# WHY, and why asserting the DB NAME STRING would not do: the "private test DB" is
# delivered by an ENV overlay, and an env var only lands if the app's
# config/database.yml actually reads it. `TEST_DATABASE_URL` is a HAND-ROLLED seam
# — the hub renders `url: <%= ENV["TEST_DATABASE_URL"] %>`; turf-monster does NOT
# (bare `database: turf_monster_test`). So for turf the overlay was silently
# INERT: the gate would have run — and `db:test:prepare` would have PURGED — the
# SHARED primary test DB. `DATABASE_URL` (a Rails builtin) now covers every app,
# but a guarantee that rests on every future app's config being right is a
# CONVENTION, not an invariant. This makes it an invariant: ask the booted app,
# and treat a shared DB as a hard abort — never a silent stomp.
def assert_private_gate_db!(repo, path, role: "gate")
  probe = 'print "GATEDB=#{ActiveRecord::Base.connection_db_config.database}"'
  out, ok = sh("bin/rails", "runner", probe, chdir: path, capture: true, env: gate_env(repo, role: role))
  # capture: true merges stderr (bundler/rubygems warnings), so pluck the token
  # instead of trusting the whole stream.
  resolved = out.to_s[/GATEDB=(.*)$/, 1].to_s.strip

  if !ok || resolved.empty?
    abort!("#{role} #{repo}: could not resolve the test database in the #{role} workspace (#{path}) — " \
           "`bin/rails runner` failed to boot. This is an ENV issue, NOT a release regression — " \
           "nothing to eject or revert.")
  end

  if Release::GateWorkspace.private_db?(resolved: resolved, repo: repo, workspace: path, role: role)
    say("  #{repo}: #{role} test DB #{resolved} (private to this #{role})")
    return
  end

  abort!("#{role} #{repo}: the suite would run against `#{resolved}` — a SHARED test database, NOT this " \
         "#{role}'s own (#{Release::GateWorkspace.test_database_name(repo, role: role)}). REFUSING: the next step " \
         "(`db:test:prepare`) PURGES it, which would destroy a concurrent suite's data, and a shared " \
         "DB re-opens the cross-talk the isolated workspace exists to close. CAUSE: #{repo}'s " \
         "config/database.yml is not honouring the workspace's DATABASE_URL/TEST_DATABASE_URL overlay for " \
         "the test env. This is an ENV/config issue, NOT a release regression — nothing to eject or revert.")
end

# The gate DB URL for this repo, or nil when its test DB is already file-backed
# INSIDE the workspace (SQLite — private by construction, and a postgres URL would
# be a live trap). Memoized: it reads the app's config/database.yml.
def gate_database_url(repo, role: "gate")
  @gate_database_url ||= {}
  key = [repo, role]
  return @gate_database_url[key] if @gate_database_url.key?(key)

  @gate_database_url[key] = Release::GateWorkspace.database_url_for(repo, repo_path(repo), role: role)
end

# --- system-tier browser guard ----------------------------------------------
# The hub's gate command carries the SYSTEM tier (`test:system` — see
# config/release_repos.yml), and system tests drive a real headless Chrome. On a
# host with no Chrome, Selenium fails INSIDE the suite: the runner exits non-zero
# with a driver error, which the gate would otherwise read as a RED SUITE and hand
# the operator eject/revert guidance — ejecting a perfectly good PR for a missing
# browser. That misattribution is the exact class of failure the isolated gate was
# rebuilt to end, so the browser is asserted UP FRONT and, when absent, fails in
# the ENV class with the same wording as the bundle/DB guards.
#
# Only asserted when the registered command actually runs the tier, so the
# integration-subset satellites never need a browser on the gate host.
#
# "owner/repo" for a repo's origin remote (the gh api path), or "" when the remote
# isn't GitHub — which CiStatus reads as no data, never as a red.
def repo_name_with_owner(repo)
  out, ok = sh("git", "-C", repo_path(repo), "remote", "get-url", "origin", capture: true)
  ok ? CiStatus.name_with_owner(out) : ""
end

# GitHub CI's verdict for ONE commit. RELEASE_CI_STATUS injects it (a bare token or
# a raw check-runs payload), so the meta-tests never touch the network — and an
# injected verdict skips the remote lookup entirely. Best-effort by construction:
# an auditor that RAISES must never fail a gate that passed.
def ci_verdict(repo, sha)
  injected = ENV["RELEASE_CI_STATUS"].to_s
  nwo = injected.empty? ? repo_name_with_owner(repo) : ""
  CiStatus.for_sha(nwo, sha, injected)
rescue StandardError => e
  { state: :unverified, reason: e.message.to_s[0, 140] }
end

# The G3 CREDIT probe (task dedupe-hub-release-suite): does this exact SHA already
# carry a COMPLETED green conclusion that the still-pending runs merely duplicate?
# Green-with-source when it does (CiStatus.credit_for_sha), nil for everything
# else. Same injection seam as ci_verdict; only consulted after
# fast_forward_promote? proved origin/#{RELEASE_BRANCH} IS the accepted head CI
# already built. Best-effort BY DESIGN and fail-CLOSED into the NORMAL path: nil —
# including any read/parse fault — sends the caller to poll_ci_verdict, so a probe
# that cannot see never certifies and never blocks.
def ci_credit_verdict(repo, sha)
  injected = ENV["RELEASE_CI_STATUS"].to_s
  nwo = injected.empty? ? repo_name_with_owner(repo) : ""
  CiStatus.credit_for_sha(nwo, sha, injected)
rescue StandardError
  nil
end

# The G3 TREE credit (task dedupe-hub-release-suite, rounds 2 + 3): the LIVE promote
# is a batch-PR `gh pr merge --merge`, which mints a NEW merge-commit SHA — so the
# same-SHA credit never fires on the normal path. But that merge commit usually
# SNAPSHOTS THE IDENTICAL TREE as the accepted head (true whenever `accepted` was not
# behind `release` — e.g. promotion #582: accepted 5b10402d / release cf93bab6 share
# tree 5b1c78e0), and GitHub CI checks out CONTENT, not history: a green earned on the
# accepted head certifies the exact tree the release merge re-runs. tree_identical_promote
# having proved the trees equal, this reads the accepted head's verdict and decides FOR
# THE IDENTICAL TREE:
#
#   green (already, or after the wait) -> CREDIT it; the duplicate release run is skipped
#                                         (the whole point of the dedupe).
#   pending (round 3 — the MEASURED bug on rel-20260720-1fc111) -> the accepted run is
#                                         IN FLIGHT. In a fast pipeline (review merges
#                                         into `accepted`, the sweep runs minutes later)
#                                         accepted CI is essentially NEVER settled at gate
#                                         time, so the completed-green credit systematically
#                                         MISSED precisely when the pipeline was moving —
#                                         and the hub ran the identical suite TWICE. So WAIT
#                                         on that in-flight run instead of falling through:
#                                         same wall-clock, the duplicate release run skipped.
#   red / none (missing or vanished) / unverified / unreadable / a wait that TIMES OUT ->
#                                         FALL THROUGH. No credit; return a DIAGNOSTIC and
#                                         let the caller poll the release SHA's OWN run
#                                         exactly as today. A red/missing accepted verdict
#                                         never credits and never shortcuts the fail-closed
#                                         poll (do not weaken any red/missing path).
#
# Returns {credit:, diagnostic:}: `credit` is a green ci Hash to gate on (skip the poll)
# or nil; `diagnostic` is the one-line reason the credit fired or did not — the gate now
# LOGS it, because this bug was invisible without hand-forensics. The accepted-head poll
# SHARES the caller's `deadline`, so a wait that times out and falls through does NOT then
# spend a SECOND full poll window on the release SHA. Best-effort: a probe that raises
# credits nothing and hands the caller back to the poll.
def tree_identical_ci_outcome(repo, release_sha, promote, deadline:)
  accepted_sha = promote[:accepted_sha]
  tree         = promote[:tree]
  interval     = ci_poll_interval
  waited       = false

  loop do
    ci = ci_verdict(repo, accepted_sha)
    state = ci.is_a?(Hash) ? ci[:state] : nil

    if ci_pass?(ci)
      return { credit: tree_credit_note(ci, release_sha, promote), diagnostic: nil }
    elsif state == :pending
      remaining = deadline - monotonic_s
      if remaining <= 0
        return { credit: nil,
                 diagnostic: "waited on the in-flight #{ACCEPTED_BRANCH} head #{short(accepted_sha)} " \
                             "(identical tree #{short(tree)}) but it did not conclude before the poll budget " \
                             "elapsed — polling #{RELEASE_BRANCH}'s own run" }
      end
      unless waited
        say("  #{repo}: #{ACCEPTED_BRANCH} head #{short(accepted_sha)} CI PENDING on the identical tree " \
            "#{short(tree)} — waiting on it instead of re-running the duplicate (up to ~#{remaining.to_i}s)")
      end
      waited = true
      sleep([interval, remaining].min)
    else
      # red / none (no run or vanished) / unverified / unreadable / no_pr / … — nothing to
      # credit and nothing to wait on. Fall through to the poll on the release SHA, which
      # OWNS the fail-closed verdict (a red aborts, a missing verdict holds then times out).
      return { credit: nil,
               diagnostic: "#{ACCEPTED_BRANCH} head #{short(accepted_sha)} gives no green to credit " \
                           "(#{ci_detail(ci)}) — polling #{RELEASE_BRANCH}'s own run" }
    end
  end
rescue StandardError => e
  { credit: nil, diagnostic: "tree-credit probe errored (#{e.message.to_s[0, 80]}) — polling #{RELEASE_BRANCH}'s own run" }
end

# The credited-green note for a tree-identical promote: names BOTH full SHAs + the shared
# tree so the audit trail shows precisely which accepted-head run vouched for which release
# merge commit. Carries CI's count when GitHub gave one.
def tree_credit_note(ci, release_sha, promote)
  { state: :green, count: ci[:count],
    credited: "tree-identical promote — #{ACCEPTED_BRANCH} head #{promote[:accepted_sha]} concluded green and " \
              "shares tree #{promote[:tree]} with #{RELEASE_BRANCH} #{release_sha}; the release-push run " \
              "re-executes an identical tree" }.compact
end

# Was the accepted→release promote a FAST-FORWARD — origin/#{RELEASE_BRANCH}
# resting on the SAME commit as origin/#{ACCEPTED_BRANCH}? Only then may the
# pre-QA gate credit an existing conclusion: the release tip IS the accepted head
# whose check-runs the PR/accepted seam already produced, so a green there proves
# THIS tree. (The batch-PR promote mints a merge commit — a NEW SHA with fresh
# check-runs — and never satisfies this.) The same read serves G4: the ship gate
# resolves the FROZEN ship SHA through resolve_release_ci_verdict exactly as G3
# resolves the release tip. An unresolvable accepted ref answers false (no credit,
# normal poll) — never an abort.
def fast_forward_promote?(path, release_sha, repo: nil)
  return false if release_sha.to_s.empty?
  # THE PIN COUNTS AS THE ACCEPTED HEAD (task release-pins-swept-sha): the promote
  # fast-forwarded `release` to the swept SHA, and a merge onto `accepted` since then
  # must not demote that tip to "diverged".
  return true if repo && swept_pin(repo) == release_sha.to_s

  out, ok = sh("git", "-C", path, "rev-parse", "origin/#{ACCEPTED_BRANCH}", capture: true)
  ok && out.strip == release_sha.to_s
end

# Did the batch-PR promote mint a merge commit whose TREE is the accepted head's
# tree — a different SHA snapshotting IDENTICAL content? That is the LIVE promote
# shape of the DIVERGED path (`gh pr merge --merge`; a contained `release` is
# fast-forwarded instead and answers fast_forward_promote?). It holds whenever
# `accepted` was not behind `release` at merge time. It BREAKS whenever release
# carries commits accepted lacks: a consumer lock bump that landed on `release`
# alone because the two branches did not share a commit. Then this answers nil,
# the credit refuses, and the gate polls the post-bump SHA — the cross-PR contract
# pinned on #588, asserted by the lock-bump tests in
# test/lib/release_cli_pre_qa_gate_test.rb.
#
# Answers {accepted_sha:, tree:} ONLY when both trees resolve and match and the
# SHAs DIFFER (the same-SHA case is fast_forward_promote?'s, checked first).
# Every git fault — an unresolvable ref, a failed rev-parse — answers nil: no
# credit, normal poll, never an abort.
def tree_identical_promote(path, release_sha, repo: nil)
  return nil if release_sha.to_s.empty?

  accepted, ok = sh("git", "-C", path, "rev-parse", "origin/#{ACCEPTED_BRANCH}", capture: true)
  return nil unless ok

  # The live head first (as before pins), then the swept pin: a batch-PR merge commit
  # snapshots the pin's tree, and `accepted` may have moved since.
  pin = repo ? swept_pin(repo) : ""
  [accepted.strip, pin].reject(&:empty?).uniq.each do |candidate|
    next if candidate == release_sha.to_s

    release_tree, rel_ok = sh("git", "-C", path, "rev-parse", "#{release_sha}^{tree}", capture: true)
    accepted_tree, acc_ok = sh("git", "-C", path, "rev-parse", "#{candidate}^{tree}", capture: true)
    next unless rel_ok && acc_ok

    release_tree = release_tree.strip
    next if release_tree.empty? || release_tree != accepted_tree.strip

    return { accepted_sha: candidate, tree: release_tree }
  end
  nil
end

# The verdict pair, persisted: what CI said about the SHA the gate certified.
# `credited` names the credited source when the G3 gate credited an existing green
# conclusion instead of awaiting a duplicate run (ci_credit_verdict) — absent on
# every polled verdict, so the audit trail distinguishes the two.
def ci_gate_record(ci)
  record = { "state" => ci[:state].to_s }
  checks = (Array(ci[:failing]) + Array(ci[:pending])).map(&:to_s)
  record["checks"] = checks if checks.any?
  record["count"] = ci[:count].to_i if ci[:count]
  record["reason"] = ci[:reason].to_s if ci[:reason]
  record["credited"] = ci[:credited].to_s if ci[:credited]
  record
end

# THE GATE VERDICT, fail-CLOSED. Since DevOps v2 Phase 3 (promote-ci-to-gate-verdict)
# GitHub CI's conclusion for a SHA IS the G3/G4 verdict — no longer an auditor's
# footnote beside a local suite. So this passes on EXACTLY ONE state (:green) and
# fails closed on every other, red AND every no-data/pending state alike
# (none/pending/unverified/unreadable/no_pr/closed/merged) — there is deliberately
# NO second "unknown ⇒ pass" branch. A false green here would deploy an untested SHA
# to QA (G3) or ship it to production (G4), so an absent/unknown/red verdict must
# never read as certified. nil or a non-Hash is green-less ⇒ false.
def ci_pass?(ci)
  ci.is_a?(Hash) && ci[:state] == :green
end

# The poll DECISION for the pre-QA CI gate, factored PURE so it is unit-testable on
# its own — the CI-verdict analogue of Release::ShipSequence.run_watch_verdict. Given
# ONE ci_verdict Hash it says whether the gate can decide now or must keep polling:
#   :pass  — a GREEN conclusion certifies the SHA (the ONLY pass; ci_pass? green).
#   :abort — a TERMINAL non-green that waiting can NEVER turn green, so the gate stops
#            polling and fails closed at once:
#              * :red        — a regression is riding origin/#{RELEASE_BRANCH} (the
#                              eject/revert recovery), and
#              * :unreadable — a token/credential fault; polling a refused token only
#                              burns the whole timeout and never heals it mid-sweep, and
#              * :ci_less    — GitHub will run NO CI for this subject at all (a stale
#                              base it cannot compute a merge commit for), so there is
#                              no run to wait for; the remedy is a rebase, not patience.
#   :wait  — CI has NOT concluded yet: :none (no run registered), :pending (the push
#            run is still building — the raw queued/in_progress/waiting statuses all
#            fold to :pending), :unverified (a transient read miss), or anything else
#            not-yet-green. THIS is the just-merged-SHA case that used to abort the
#            sweep's first run: the caller HOLDS and re-reads until green, a terminal
#            abort, or the timeout — then it fails CLOSED on the last verdict read.
def ci_poll_action(ci)
  return :pass if ci_pass?(ci)

  state = ci.is_a?(Hash) ? ci[:state] : nil
  # :ci_less is DEFENSIVE here, not a fix for an observed release-path stall: the only
  # producer of :ci_less is CiStatus.combine, reached solely from evaluate(pr_url), and
  # this gate is SHA-addressed (for_sha) — so today it can arrive only via an injected
  # RELEASE_CI_STATUS token. Classified anyway, because if a future PR-scoped caller
  # does reach this poll, "GitHub will never run CI for this subject" is terminal for
  # the same reason :unreadable is: polling is the one thing that cannot help.
  return :abort if %i[red unreadable ci_less].include?(state)

  :wait
end

# A one-line CI verdict detail for a gate message: "state" or "state: reason".
def ci_detail(ci)
  state  = ci.is_a?(Hash) ? ci[:state].to_s : ""
  reason = ci.is_a?(Hash) ? ci[:reason].to_s : ""
  reason.empty? ? state : "#{state}: #{reason}"
end

# The gate SOP line for a tree-verdict read — shared by G3 (pre_qa_gate) and G4
# (test_gate), so both gate runs record the same shape: CI's state, the SHA, the
# SOURCE of the verdict (a credited accepted head / tree, or the SHA's own polled
# run), and the registered command CI ran. Nothing named here ran locally.
def tree_verdict_sop(verdict, sha, cmd)
  ci = verdict[:ci]
  "GitHub CI #{ci[:state].to_s.upcase} @ #{short(sha)} — " \
    "#{Release::ShipSequence.verdict_source(ci, credited: verdict[:credited])} (#{cmd} ran in CI, not here)"
end

# Stamp what the G3 pre-QA gate CERTIFIED for a repo — the SHA CI concluded on and
# the registered command CI ran — as the release's AUDIT TRAIL. Nothing gates on
# this record any more: G4 reads CI for the frozen ship SHA's tree itself
# (test_gate → resolve_release_ci_verdict), so the record can neither skip nor arm
# the ship gate. It is what an operator reads afterwards to see what G3 concluded.
#
# It also carries the CI verdict for the same SHA (`ci: {state, checks}`, plus
# `count`/`reason`/`credited` when GitHub or a credit gave them). Since DevOps v2
# Phase 3 that verdict is what `ok` was DERIVED from (ci_pass?), so the pair is the
# whole audit: what CI concluded, and the gate result it produced.
#
# `ok` is a PARAMETER: a GREEN CI records ok:true; a non-green G3 records ok:FALSE
# — a red gate must be recorded as failed, never silently un-stamped — and then
# aborts (fail-closed).
#
# Best-effort like the other record steps: a board hiccup must not fail a GREEN
# gate. G4 never reads this record, so the worst case of a lost stamp is a gap in
# the audit trail, never an unguarded ship.
def record_qa_gate(rel_slug, repo, sha, cmd, ci = nil, ok = true)
  return if rel_slug.to_s.empty? || DRY

  ci_arg = ci ? ", ci: #{ci_gate_record(ci).inspect}" : ""
  conductor(
    "r = Release.find_by(slug: #{rel_slug.to_s.inspect}); " \
    "Release::Conductor.record_qa_gate(release: r, repo: #{repo.to_s.inspect}, " \
    "sha: #{sha.to_s.inspect}, cmd: #{cmd.to_s.inspect}, ok: #{ok ? 'true' : 'false'}#{ci_arg}) if r; " \
    "puts({ qa_gate: #{repo.to_s.inspect} }.to_json)"
  )
rescue SystemExit, StandardError => e
  say("  ⚠ G3 verdict not recorded for #{repo} (#{e.message}) — audit trail only; G4 reads CI for the " \
      "frozen tree itself")
end

# The G3 fail-closed abort text, chosen by the state the gate STOPPED on:
#   * :red        — a regression riding origin/#{RELEASE_BRANCH}: the eject/revert recovery.
#   * :unreadable — a credential/token fault the gate did NOT poll (a refused token never
#                   heals mid-sweep), so it aborts on the first read with the remedy.
#   * else        — a :pending/:none/:unverified verdict that never reached green before
#                   the poll timed out: let CI finish and re-run. None is ever a pass.
def pre_qa_ci_abort(repo, sha, ci, budget = ci_poll_timeout, label: "pre-QA gate")
  case ci[:state]
  when :red
    named = Array(ci[:failing]).join(", ")
    "#{label} FAILED for #{repo}: GitHub CI called #{short(sha)} RED#{named.empty? ? '' : " (#{named})"} — a " \
      "regression is riding origin/#{RELEASE_BRANCH}. Identify the offending task, eject it " \
      "(`#{RELEASE_SELF_CMD} eject <task> --feedback \"…\"`), revert its merge commit on `#{RELEASE_BRANCH}` " \
      "(git revert -m 1 <merge-sha>; push), then re-run `bin/release prepare` — the sweep self-heals and the " \
      "REST of the RC rides on."
  when :unreadable
    # `release_grain: true` — STATED, never defaulted. G3 is RELEASE-grain, so the
    # remedy names `bin/release prepare` rather than a `<task>` this gate cannot fill.
    "#{label} FAILED for #{repo}: GitHub CI is UNREADABLE for #{short(sha)} (#{ci_detail(ci)}). CI is the G3 " \
      "verdict now and FAILS CLOSED — an :unreadable verdict is a credential/token fault, NOT a missing or still-" \
      "running CI, so the gate does NOT poll it (a refused token never heals mid-sweep). " \
      "#{CiStatus.unreadable_remedy(repo_name_with_owner(repo), cause: ci[:cause], release_grain: true)}"
  else
    "#{label} HELD for #{repo}: GitHub CI reached NO green verdict for #{short(sha)} (#{ci_detail(ci)}) before " \
      "the poll timed out. CI is the G3 verdict now and FAILS CLOSED on anything but green — a still-pending or " \
      "absent verdict never certifies a SHA. The gate POLLED origin/#{RELEASE_BRANCH} until ~#{budget}s " \
      "elapsed; let CI conclude (or widen RELEASE_CI_POLL_TIMEOUT), then re-run `bin/release prepare`."
  end
end

# Seconds between CI verdict re-reads, and the outer wall-clock bound on the whole
# poll. The defaults cover a full release-CI run (the same suite PR CI runs) with
# headroom; BOTH are ENV-overridable so an operator can widen the window on a slow
# runner — or a test collapse it to a single read (timeout 0) — without touching code.
def ci_poll_interval = ENV.fetch("RELEASE_CI_POLL_INTERVAL", "15").to_i
def ci_poll_timeout  = ENV.fetch("RELEASE_CI_POLL_TIMEOUT", "1200").to_i
def ci_poll_ceiling  = ENV.fetch("RELEASE_CI_POLL_CEILING", "7200").to_i
# How often a held poll re-asks for a credit (poll_ci_verdict's `credit:` probe).
def ci_credit_interval = ENV.fetch("RELEASE_CI_CREDIT_INTERVAL", "60").to_i

# THE G3 + GEM-GATE POLL BUDGET for `repo` at `sha`, sized from the workflows that
# produce its verdict (CiPollBudget) instead of the flat ci_poll_timeout. Observed
# 2026-10-05/06: studio-engine's verdict carries Consumer CI and the browser lane, which
# outlast 1200 s on a fresh release tip, so every sweep aborted at the gem preflight on
# a still-PENDING verdict and needed a manual re-run once CI went green.
#
# It widens ONLY the wait on a pending verdict: red and unreadable still abort on the
# first read, and a verdict pending at the deadline still fails closed. ci_poll_timeout
# stays the FLOOR (an operator's RELEASE_CI_POLL_TIMEOUT still widens it; a test's 0
# still collapses a repo with no readable workflows to one read) and ci_poll_ceiling the
# hard cap. Workflows are read from the repo's own clone AT THE SHA, so the budget is the
# one for the tree under test; any read fault keeps the floor. G4 (test_gate) does not
# use this: production-deploy runs inside Alex McRitchie's 30-minute window.
def ci_poll_budget_for(repo, sha)
  path = repo_path(repo)
  return ci_poll_timeout unless Dir.exist?(path)

  listing, ok = git_capture("-C", path, "ls-tree", "--name-only", sha.to_s, ".github/workflows/")
  return ci_poll_timeout unless ok

  # Keyed by path, so a job that calls a workflow in the same tree is sized by it.
  texts = listing.lines.map(&:strip).select { |f| f.end_with?(".yml", ".yaml") }.filter_map do |file|
    text, read = git_capture("-C", path, "show", "#{sha}:#{file}")
    [file, text] if read
  end.to_h
  CiPollBudget.remote_calls(texts).each do |uses|
    text = called_workflow_text(uses)
    texts[uses] = text if text
  end
  CiPollBudget.budget_s(texts, floor: ci_poll_timeout, ceiling: ci_poll_ceiling)
rescue StandardError
  ci_poll_timeout
end

# The text of a workflow another repo's job calls (`owner/repo/<path>@<ref>`), read from
# that repo's local clone: `origin/<ref>` for a branch, else the ref itself (a tag or a
# SHA). nil when the repo has no clone here or the ref does not resolve, and the call
# then counts as GitHub's default.
def called_workflow_text(uses)
  target, ref = uses.to_s.split("@", 2)
  _owner, slug, file = target.to_s.split("/", 3)
  clone = repo_path(slug)
  return nil if ref.to_s.empty? || file.to_s.empty? || !Dir.exist?(clone)

  ["origin/#{ref}", ref].each do |rev|
    text, _err, read = bounded_capture3("git", "-C", clone, "show", "#{rev}:#{file}")
    return text if read.success?
  end
  nil
end

def monotonic_s = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# POLL GitHub CI's verdict for `sha` until it CONCLUDES, mirroring
# dispatch_and_watch / run_concluded_success?. Since DevOps v2 Phase 3 Slice 3 made CI
# the G3 verdict, reading it ONCE aborted every sweep's first run: the sweep merges to
# origin/#{RELEASE_BRANCH}, CI STARTS on that fresh SHA, and the gate read it :pending and
# held — forcing a manual "wait for release CI to conclude, then re-run bin/release
# prepare" round-trip (observed @ 015241f and @ f05cdf5). So a :wait verdict now HOLDS
# and re-reads every ci_poll_interval seconds until CI concludes (:green/:red) or
# ci_poll_timeout elapses, instead of failing closed on the first pending read.
#
# STILL FAIL-CLOSED, exactly as the single read was (ci_poll_action owns the split): a
# :red or :unreadable verdict returns AT ONCE — a regression riding the branch, or a
# token fault polling cannot fix — and a timeout returns the LAST still-pending verdict,
# never a fabricated green. The caller runs ci_pass? on the returned Hash, so ONLY a
# genuine :green certifies; every other outcome aborts the gate.
def poll_ci_verdict(repo, sha, budget: ci_poll_timeout, deadline: monotonic_s + budget, credit: nil)
  timeout    = budget
  interval   = ci_poll_interval
  last_state = nil
  refreshes = CiStatus.gh_auth_summary[:refreshes]
  ci = nil
  rerun = nil # the run ids of the one infra re-run, once it is spent
  holding_red = false # said once: a red read while its run is still in progress
  last_credit_probe = nil
  loop do
    ci = ci_verdict(repo, sha)
    refreshes = say_ci_token_refresh(repo, refreshes)
    action = ci_poll_action(ci)
    if action == :abort && ci.is_a?(Hash) && ci[:state] == :red
      if rerun
        # The re-run's FIRST attempt is still on the SHA until GitHub picks the re-run
        # up, so a red read before it settles is the old verdict, not the second one.
        if ci_rerun_settled?(repo, sha, rerun)
          say("  ✗ #{repo}: CI is RED again for #{short(sha)} after the infra re-run — this red is real")
          ci_red_after_rerun!(repo, sha)
          return ci
        end
        action = :wait
      elsif (decision = ci_red_once!(repo, sha)) == :pending
        # One job is red but its workflow run is still going: the failing set is not
        # final and GitHub cannot re-run it, so hold until it completes and decide then.
        unless holding_red
          say("  #{repo}: CI RED for #{short(sha)} while a workflow run on it is still in progress — holding for " \
              "the run to complete before reading the failure")
        end
        holding_red = true
        action = :wait
      elsif (rerun = decision)
        # A fresh window for the re-run: it is a new run of the lanes, not the tail of the old one.
        deadline = [deadline, monotonic_s + budget].max
        action = :wait
      end
    end
    return ci unless action == :wait

    # A held read asks the caller's credit probe first (resolve_release_ci_verdict's
    # credit_on_poll): a green that concluded elsewhere for this content ends the hold.
    # Only a green Hash carrying :credited counts; anything else keeps holding.
    # Throttled to one probe per ci_credit_interval (the first read always asks): each
    # probe costs a few GitHub reads per candidate, and a long hold must not spend the
    # rate limit the other repos' gates share. A red already seen on THIS SHA (held, or
    # spent on the infra re-run) is never credited away: only a pending/absent read asks.
    if credit && !holding_red && !rerun && ci[:state] != :red &&
       (last_credit_probe.nil? || monotonic_s - last_credit_probe >= ci_credit_interval)
      last_credit_probe = monotonic_s
      credited = credit.call
      return credited if ci_pass?(credited) && credited[:credited]
    end

    remaining = deadline - monotonic_s
    if remaining <= 0
      say("  #{repo}: CI still #{ci[:state]} for #{short(sha)} after ~#{timeout}s — poll timed out, failing closed")
      return ci
    end
    if ci[:state] != last_state && !(holding_red && ci[:state] == :red)
      say("  #{repo}: CI #{ci[:state].to_s.upcase} for #{short(sha)} — holding for it to conclude " \
          "(re-reading every #{interval}s, up to ~#{timeout}s; set RELEASE_CI_POLL_TIMEOUT to widen)")
    end
    last_state = ci[:state]
    sleep([interval, remaining].min)
  end
end

# --- A RED CI VERDICT: STOP AND RECORD, OR THE ONE INFRA RE-RUN (bin/lib/ci_rerun.rb) ---
#
# Alex McRitchie's deterministic-CI ruling (2026-11-08): a same-SHA red→green is a
# defect with a cause, never a retry. So a red STOPS the gate, and the gate records
# the failing run ids, jobs and spec locations on the release's gate record as a
# `ci_red` SOP, so the next agent starts from the evidence. The gate no longer
# re-runs a red test lane.
#
# ONE named exception, the infra cause: when every failing job of every failed
# first-attempt commit run shows bundler's gem-resolution error in its own log (the
# RubyGems CDN race behind the release's own gem publish), the gate re-runs those
# runs ONCE, every job (`gh run rerun <id>`, never `--failed`, so the hub's
# `*_executed_set` guards re-read every shard's receipt), records it as a
# `ci_infra_rerun` SOP with the cause and run ids, and reads the re-run to its own
# conclusion. A red after it is real: it is recorded and stops the gate.
#
# RELEASE_CI_RERUN is still read: `off` disarms the infra re-run as well, so that
# red stops too; any other value is the default. An injected RELEASE_CI_STATUS (the
# meta-tests' verdict seam) reaches no GitHub run, so it reads and records nothing.
# Every read fails CLOSED into "stop", so the gate is never softer than before.
# The re-run and the log read ride the reads' refreshed token (gh_sh_refreshing).
def ci_rerun_disarmed?
  ENV["RELEASE_CI_RERUN"].to_s.strip.downcase == "off"
end

def ci_verdict_injected? = !ENV["RELEASE_CI_STATUS"].to_s.empty?

# Read a red once per repo and SHA. Returns the infra re-run's run ids, nil (the red
# stops; it is recorded), or :pending (a commit-triggered run on the SHA is still
# unfinished, so nothing is decided yet and the caller holds).
def ci_red_once!(repo, sha)
  @ci_reruns ||= {}
  key = [repo, sha.to_s]
  return nil if @ci_reruns.key?(key) || ci_verdict_injected? || DRY

  nwo = repo_name_with_owner(repo)
  if nwo.empty?
    @ci_reruns[key] = nil
    return nil
  end

  all_runs = ci_workflow_runs(nwo, sha)
  return :pending if CiRerun.in_progress?(all_runs, sha)

  @ci_reruns[key] = nil
  plan = ci_red_plan(nwo, all_runs, sha)
  if plan[:action] == :rerun && ci_rerun_disarmed?
    plan = plan.merge(action: :stop, reason: "#{plan[:reason]}; the infra re-run is disarmed by RELEASE_CI_RERUN=off")
  end
  return ci_red_stop!(repo, sha, plan) unless plan[:action] == :rerun

  say("  ↻↻ #{repo}: CI RED for #{short(sha)} — INFRA RE-RUN (#{CiRerun::INFRA_CAUSE}): #{plan[:reason]}. " \
      "Re-running every job of run#{plan[:run_ids].size == 1 ? '' : 's'} #{plan[:run_ids].join(', ')} " \
      "(`gh run rerun`, all jobs, so the executed-set guards re-read fresh receipts); a red after it is real.")
  plan[:run_ids].each do |id|
    out, ok = gh_sh_refreshing("gh", "run", "rerun", id.to_s, "-R", nwo)
    next if ok

    say("  ✗ #{repo}: `gh run rerun #{id}` was refused (#{out.to_s.strip.lines.last.to_s.strip}) — " \
        "reading the red as it stands")
    return ci_red_stop!(repo, sha, plan.merge(reason: "the infra re-run of run #{id} was refused"))
  end
  ci_gate_sop("ci_infra_rerun", "↻ INFRA RE-RUN of #{repo}@#{short(sha)} run(s) #{plan[:run_ids].join(', ')} — cause: " \
                             "infra, #{CiRerun::INFRA_CAUSE}: #{plan[:reason]}", true)
  @ci_reruns[key] = plan[:run_ids]
end

# The decision for the SHA's failed runs as GitHub reports them now.
def ci_red_plan(nwo, all_runs, sha)
  runs = CiRerun.failed_runs(all_runs, sha)
  CiRerun.plan(runs: runs, jobs_by_run: runs.to_h { |r| [r["id"], ci_failed_job_names(nwo, r["id"])] },
               log_for: ->(id) { ci_failed_log(nwo, id) })
end

# A red that stops the gate: say it and record it (`ci_red`, result fail). Returns nil.
def ci_red_stop!(repo, sha, plan)
  record = CiRerun.red_record(repo, short(sha), plan[:failures], plan[:reason])
  say("  #{record}")
  ci_gate_sop("ci_red", record, false)
  nil
end

# The infra re-run came back red: read the second attempt's failures and record them.
def ci_red_after_rerun!(repo, sha)
  nwo = repo_name_with_owner(repo)
  plan = nwo.empty? ? { failures: [] } : ci_red_plan(nwo, ci_workflow_runs(nwo, sha), sha)
  ci_red_stop!(repo, sha, plan.merge(reason: "red again after the infra re-run"))
end

# Has every re-run been picked up and concluded? A failed read is "not yet".
def ci_rerun_settled?(repo, sha, run_ids)
  nwo = repo_name_with_owner(repo)
  return false if nwo.empty?

  CiRerun.settled?(ci_workflow_runs(nwo, sha), run_ids)
end

# The SHA's workflow runs (Actions API), [] on any failed read.
def ci_workflow_runs(nwo, sha)
  body, ok = CiStatus.gh_read_status("api", "repos/#{nwo}/actions/runs?head_sha=#{sha}&per_page=100")
  return [] unless ok

  runs = JSON.parse(body)["workflow_runs"]
  runs.is_a?(Array) ? runs : []
rescue StandardError
  []
end

# The names of a run's failed jobs (latest attempt), [] on any failed read.
def ci_failed_job_names(nwo, run_id)
  body, ok = CiStatus.gh_read_status("api", "repos/#{nwo}/actions/runs/#{run_id}/jobs?filter=latest&per_page=100")
  return [] unless ok

  Array(JSON.parse(body)["jobs"]).select { |j| %w[failure timed_out].include?(j["conclusion"].to_s) }
                                 .map { |j| j["name"].to_s }
rescue StandardError
  []
end

# A run's failed-step log, "" on any failed read (so the resolution check says no).
def ci_failed_log(nwo, run_id)
  out, ok = gh_sh_refreshing("gh", "run", "view", run_id.to_s, "--log-failed", "-R", nwo)
  ok ? out.to_s : ""
end

# A wait past one App token's hour re-mints the read token (CiStatus.gh_read_status).
# Say so, with the token's LENGTH only, so a long hold shows why it kept reading.
# Returns the refresh count to compare against on the next read.
def say_ci_token_refresh(repo, seen)
  auth = CiStatus.gh_auth_summary
  if auth[:refreshes] > seen.to_i
    say("  #{repo}: re-minted the GitHub App read token (#{auth[:token_length]} chars) — the wait outlived the last one")
  end
  auth[:refreshes]
end

# Resolve GitHub CI's verdict for a `repo` `sha` — G3's origin/#{RELEASE_BRANCH}
# tip, or G4's FROZEN ship SHA (test_gate) — applying the dedupe credits
# (fast-forward / tree-identical) and otherwise polling: the repo-generic core the
# APP and SELF-GATED-GEM G3 lanes and the G4 ship gate all share, so one tree earns
# one verdict however many gates read it (devops-v3 §5).
# It is repo-generic BY DESIGN, which is exactly why a self-gated gem can reuse
# it: both an app and a gem promote accepted→release via a batch PR, and that
# promote PR is a `pull_request` event that BOTH ci.yml (hub) and engine-ci.yml
# (gem) run — so the accepted head carries a green, and the tree-identical credit
# certifies the identical release tree the same way for either kind (there is no
# `push:[release]` CI run for either; the credit is the whole mechanism).
# Returns {ci:, credited:, diagnostic:, diverged:} — `ci` is the verdict Hash the
# caller runs ci_pass? on; `credited` says a same-SHA / same-tree green vouched for
# it; `diagnostic` is the one-line reason no credit fired (nil when one did); and
# `diverged` is true when the SHA shares neither SHA nor tree with the accepted
# head, so its verdict could only come from its own run. G4 classifies the four
# through Release::ShipSequence.ship_gate_kind; G3 reads ci + credited as before.
def resolve_release_ci_verdict(repo, path, sha, budget: ci_poll_timeout)
  # ONE shared poll budget: the tree credit may spend part of it WAITING on the
  # in-flight accepted run, and a wait that times out then falls through must not
  # spend a SECOND full window polling the release SHA. G3 passes the workflow-sized
  # ci_poll_budget_for; G4 keeps the flat default.
  deadline = monotonic_s + budget
  credit = nil
  diagnostic = nil
  diverged = false
  fast_forward = fast_forward_promote?(path, sha, repo: repo)
  if (credit = ci_credit_verdict(repo, sha))
    # SAME SHA, ANY BRANCH (task release-sub-hour-pipeline): a completed green on this
    # exact commit certifies its content whichever push or PR earned it, so the credit
    # no longer waits on the fast-forward precondition. The note still says which.
    credit[:credited] = "#{credit[:credited]}; " +
                        (fast_forward ? "fast-forward promote — origin/#{RELEASE_BRANCH} is the #{ACCEPTED_BRANCH} head CI already built" : "same SHA, earned on another ref")
  elsif fast_forward
    diagnostic = "origin/#{RELEASE_BRANCH} IS the #{ACCEPTED_BRANCH} head (fast-forward) but it carries no " \
                 "completed green to credit yet — polling its own run, re-checking for a credit on every read"
  elsif (promote = tree_identical_promote(path, sha, repo: repo))
    # SAME-TREE: credit an accepted-head green, or WAIT on it while it is in flight —
    # the round-3 fix (credit-waits-accepted-ci). Whatever the outcome, it LOGS why.
    outcome = tree_identical_ci_outcome(repo, sha, promote, deadline: deadline)
    credit = outcome[:credit]
    diagnostic = outcome[:diagnostic]
  else
    # No credit is even possible: the release tip is neither the accepted head (fast-forward)
    # nor a tree-identical promote of it (a diverged tree — e.g. a consumer lock-bump commit
    # riding #{RELEASE_BRANCH}). Say so, rather than falling through silently — every non-credit
    # now names its condition (a mismatch this gate used to leave to hand-forensics).
    diverged = true
    diagnostic = "#{short(sha)} shares neither SHA nor tree with the #{ACCEPTED_BRANCH} head — no credit " \
                 "possible; polling its own run"
  end
  say("  #{repo}: #{diagnostic}") if diagnostic && !credit
  if credit
    say("  #{repo}: crediting the existing green conclusion for #{short(sha)} — no duplicate run awaited " \
        "(#{credit[:credited]})")
  end

  # THE VERDICT: GitHub CI's conclusion for the SHA under test, POLLED until it
  # concludes (poll_ci_verdict) and fail-CLOSED via ci_pass? — only :green certifies.
  # A red (a regression riding origin/#{RELEASE_BRANCH}) or an :unreadable token fault
  # aborts at once; a still-:pending/:none/:unverified verdict is HELD — a just-merged
  # SHA's CI is still building — until it goes green, red, or the poll times out. This
  # replaces the single read that aborted every sweep's first run on a pending CI. The
  # poll shares the gate's deadline (see above) so the tree-credit wait + this poll
  # never exceed one window together.
  #
  # THE CREDIT IS RE-CHECKED ON EVERY READ (task release-sub-hour-pipeline). Measured on
  # rel-20261110-0123f9: the gate reached mcritchie-studio 2a2430c at 08:18 while the
  # accepted push run was still in flight, so the one credit probe found nothing; the
  # accepted run then concluded green at 08:22, but the poll waited on the duplicate
  # release-push run until 08:29. The poll now asks credit_on_poll each time it would
  # hold, so a green that concludes on the same SHA or on an identical tree ends the wait.
  unless credit
    probe = -> { credit_on_poll(repo, path, sha) }
    ci = poll_ci_verdict(repo, sha, budget: budget, deadline: deadline, credit: probe)
    if ci.is_a?(Hash) && ci[:credited]
      say("  #{repo}: crediting the existing green conclusion for #{short(sha)} — the duplicate run is no " \
          "longer awaited (#{ci[:credited]})")
      return { ci: ci, credited: true, diagnostic: nil, diverged: diverged }
    end
  end
  ci = credit || ci
  { ci: ci, credited: !credit.nil?, diagnostic: (credit ? nil : diagnostic), diverged: diverged }
end

# The credit asked on each held poll read (task release-sub-hour-pipeline): a green
# Hash carrying `:credited`, or nil to keep holding. Two sources, both fail-CLOSED
# into "keep polling":
#
#   1. the SAME SHA: a completed green whose pending runs only duplicate it
#      (CiStatus.credit_for_sha) — the accepted push run that concluded while the
#      release push run of the same commit was still queued;
#   2. an IDENTICAL TREE on another ref: the accepted head, the swept pin, or the PR
#      head a merge commit joined (identical_tree_candidates), whose own verdict
#      reads :green. CI checks out content, so an identical tree is the same test.
#
# A red, pending, missing or unreadable verdict on a candidate credits nothing, and
# any fault answers nil. It never turns the polled SHA's own red into a pass: the
# poll aborts on a red before it ever asks.
def credit_on_poll(repo, path, sha)
  same = ci_credit_verdict(repo, sha)
  if same
    same[:credited] = "#{same[:credited]}; same SHA — concluded while this gate was holding"
    return same
  end

  identical_tree_candidates(path, sha, repo: repo).each do |candidate, tree|
    ci = ci_verdict(repo, candidate)
    next unless ci_pass?(ci)

    return ci.merge(credited: "identical tree #{tree} — #{candidate} concluded green; " \
                              "#{sha} re-runs the same content")
  end
  nil
rescue StandardError
  nil
end

# The commits on other refs that snapshot EXACTLY `sha`'s tree: the accepted head,
# the swept pin, and the second parent of `sha` or of the accepted head (the PR head
# a `--merge` joined). Answers [[candidate_sha, tree], ...] without `sha` itself.
# Every git fault drops that candidate; an empty list means "no credit possible".
def identical_tree_candidates(path, sha, repo: nil)
  return [] if sha.to_s.empty?

  tree, ok = sh("git", "-C", path, "rev-parse", "#{sha}^{tree}", capture: true)
  tree = tree.to_s.strip
  return [] unless ok && !tree.empty?

  accepted, acc_ok = sh("git", "-C", path, "rev-parse", "origin/#{ACCEPTED_BRANCH}", capture: true)
  accepted = acc_ok ? accepted.to_s.strip : ""
  heads = [accepted, (repo ? swept_pin(repo).to_s : "")]
  [sha.to_s, accepted].reject(&:empty?).each do |merge|
    parent, p_ok = sh("git", "-C", path, "rev-parse", "--verify", "--quiet", "#{merge}^2", capture: true)
    # The PR head's green tested refs/pull/N/merge (head + base AT CI TIME): it is this tree
    # only when the base it merged into was already in the head (a reverted base commit can
    # leave the trees equal while the tested merge ref carried it).
    _anc, anc_ok = sh("git", "-C", path, "merge-base", "--is-ancestor", "#{merge}^1", parent.to_s.strip, capture: true) if p_ok
    heads << parent.to_s.strip if p_ok && anc_ok
  end
  heads.reject(&:empty?).uniq.filter_map do |candidate|
    next if candidate == sha.to_s

    cand_tree, c_ok = sh("git", "-C", path, "rev-parse", "#{candidate}^{tree}", capture: true)
    [candidate, tree] if c_ok && cand_tree.to_s.strip == tree
  end
rescue StandardError
  []
end

# ONE app's CI verdict for its origin/#{RELEASE_BRANCH} SHA, as the pre-QA gate and the
# pre-publish gate both read it. nil when the app registers no qa_test_cmd (it
# self-gates) or in a dry run (the plan line is printed instead). Otherwise
# { repo:, sha:, cmd:, verdict:, ci:, budget: }; the caller judges and records.
def release_app_ci_verdict(repo, label:)
  cmd = qa_gate_cmd(repo)
  if cmd.empty?
    say("  #{repo}: no qa_test_cmd registered — self-gates (suite runs at ship / its own deploy); skip")
    return nil
  end
  # Validate the registry command even though the suite is DEMOTED (Phase 3): a
  # malformed value must still abort a preview, and it is recorded on the release
  # below, so it may not be garbage. test_cmd_argv aborts on an unbalanced quote.
  test_cmd_argv(cmd)
  if DRY
    say("  [dry-run] #{label} #{repo}: GitHub CI verdict for origin/#{RELEASE_BRANCH} " \
        "(#{cmd} ran in CI; recorded, not run)")
    return nil
  end

  path = repo_path(repo)
  abort!("app repo not found at #{path} — clone it as a sibling at the projects root") unless Dir.exist?(path)
  sh("git", "-C", path, "fetch", "origin", "--quiet")
  out, ok = sh("git", "-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}", capture: true)
  abort!("could not resolve origin/#{RELEASE_BRANCH} in #{repo} for the #{label} — fetch, then re-run") unless ok
  sha = out.strip

  # DevOps v2 Phase 3+4: the pre-QA suite no longer runs on the conductor's machine.
  # GitHub CI's verdict for this exact origin/#{RELEASE_BRANCH} SHA IS the gate now
  # (poll_ci_verdict -> ci_pass?), so the whole local-cert flakiness class (a lazily-
  # autoloaded suite torn by a concurrent checkout) retired with it.
  #
  # G3 DEDUPE (task dedupe-hub-release-suite): the hub registers the same full
  # suite at the accepted seam (the batch PR's pull_request run on the accepted
  # head) and again on the release push (the promote's merge commit), so the
  # verdict resolution below credits the IDENTICAL TREE already earned instead of
  # re-running it — fail-closed into the poll on any non-credit. Repo-generic; see
  # resolve_release_ci_verdict.
  budget  = ci_poll_budget_for(repo, sha)
  verdict = resolve_release_ci_verdict(repo, path, sha, budget: budget)
  { repo: repo, sha: sha, cmd: cmd, verdict: verdict, ci: verdict[:ci], budget: budget }
end

# THE PRE-PUBLISH GATE (task ci-retry-killers). A RubyGems version can never be
# re-pushed, so a gem published before a red gate is BURNED: 0.129.0 and 0.131.0 went
# that way, 2 of 17 final-flow versions. The gem's OWN tip already earns a clean-env
# verdict before the push (gem_ci_failure: Engine CI plus Consumer CI, which tests the
# consumers against that tip). What was missing is the swept APPS' own verdict: it was
# read only at the pre-QA gate, after the publish. So it is read here first, on each
# app's origin/#{RELEASE_BRANCH} BEFORE the lock bump, and a red aborts with NOTHING
# published.
#
# CHEAP BY CONSTRUCTION. That tree is the promoted `accepted` head, whose green the
# G3 dedupe credits without a fresh run (resolve_release_ci_verdict), so this costs a
# read, not a CI cycle, on a normal sweep. A green records nothing: the pre-QA gate after
# the bump is still G3 and records the post-bump SHA. A red is held as `ci_red`
# (ci_gate_sop) and recorded on a failed g3_candidate attempt when prepare aborts.
# A red THERE now means the lock bump itself or a defect with a cause, and a re-run at the same gem
# tip reuses the live final (publish_gems_for_qa's reuse path), so nothing burns.
def pre_publish_gate(app_groups, gem_plan)
  # Nothing to burn when nothing would be pushed: no gem, or every final already live.
  return if app_groups.empty? || gem_plan.empty? || gem_plan.all? { |gem| gem["already_live"] }

  say("")
  step("pre-publish gate: GitHub CI's verdict for each app's origin/#{RELEASE_BRANCH} SHA " \
       "(before any gem is published)")
  # A lock-only app's red drops it (lock_only_attempt); the caller prunes it.
  app_groups.each do |group|
    lock_only_attempt(group, "pre-publish gate") do
      read = release_app_ci_verdict(group["repo"], label: "pre-publish gate")
      next unless read

      repo, sha, ci, budget = read.values_at(:repo, :sha, :ci, :budget)
      step("pre-publish gate #{repo}: GitHub CI #{ci[:state].to_s.upcase}" \
           "#{read[:verdict][:credited] ? ' (credited)' : ''} @ #{short(sha)}")
      next if ci_pass?(ci)

      abort!("#{pre_qa_ci_abort(repo, sha, ci, budget, label: "pre-publish gate")} NOTHING was published, so no gem " \
             "version is burned.")
    end
  end
end

# The pre-QA gate (G3 candidate). `app_groups` gate on their registered
# qa_test_cmd's CI; `gem_groups` (keyword — old positional callers keep the
# (app_groups, rel_slug) arity) adds the SELF-GATED-GEM pass for a GEM-ONLY
# release, so a gem publishing as its own candidate gets a first-class G3 verdict
# on its own suite's CI. A gem RIDING an app (a consumer bundles it) is unchanged:
# the gem pass runs ONLY when there is no app member, so that release is QA'd
# through its consumer's bumped lock exactly as before.
def pre_qa_gate(app_groups, rel_slug = nil, gem_groups: [])
  say("")
  # The banner names what THIS step does now (DevOps v2 Phase 3): it reads GitHub
  # CI's verdict for each app's origin/#{RELEASE_BRANCH} SHA. The local suite that
  # used to run in an isolated gate workspace is DEMOTED — CI is the verdict — so the
  # registered qa_test_cmd is still RECORDED on the release (the audit trail; G4 reads
  # CI for the frozen tree itself), just not executed.
  step("pre-QA gate: GitHub CI's verdict for each app's origin/#{RELEASE_BRANCH} SHA " \
       "(before any QA deploy)")
  # A lock-only app's red drops it (lock_only_attempt); the caller prunes it.
  app_groups.each do |group|
    lock_only_attempt(group, "pre-QA gate") do
      read = release_app_ci_verdict(group["repo"], label: "pre-QA gate")
      next unless read

      repo, sha, cmd, verdict, ci, budget = read.values_at(:repo, :sha, :cmd, :verdict, :ci, :budget)
      ok = ci_pass?(ci)
      step("pre-QA gate #{repo}: GitHub CI #{ci[:state].to_s.upcase}#{verdict[:credited] ? ' (credited)' : ''} @ #{short(sha)} " \
           "(#{cmd} ran in CI; recorded, not run here)")
      # The G3 gate run's own SOP names the verdict's SOURCE (the credited accepted
      # head / tree, or the SHA's own polled run) — the same line the G4 read records.
      gate_sop("pre_qa_gate", tree_verdict_sop(verdict, sha, cmd), ok)

      # Record the verdict as the release's AUDIT TRAIL (nothing gates on it — G4 reads
      # CI for the frozen tree itself). Recorded for GREEN and non-green alike: a red G3
      # records ok:FALSE (it must not silently skip recording), carrying CI's verdict.
      record_qa_gate(rel_slug, repo, sha, cmd, ci, ok)
      next if ok

      abort!(pre_qa_ci_abort(repo, sha, ci, budget))
    end
  end

  # SELF-GATED GEM pass — a GEM-ONLY release's own G3 verdict. A self-gated gem
  # (registry `release_check`) publishing as its own candidate has no consuming
  # app to gate it, so it gets a first-class G3 verdict here on its OWN suite's
  # CI, resolved by the SAME repo-generic path the apps use
  # (resolve_release_ci_verdict): the gem's accepted→release promote PR is a
  # `pull_request` event engine-ci.yml runs, so the accepted-head green credits
  # the identical release tree — there is no `push:[release]` CI run to poll.
  #
  # SCOPED TO app_groups.empty? — a GEM-ONLY release. A gem RIDING an app is
  # QA'd through its consumer's bumped lock (the app gate above), and this pass
  # must not add a new gate to that path, so the gem-riding-app release behaves
  # exactly as before. Non-self-gated gems never reach here (a non-self-gated
  # gem-only candidate already aborted at validate_gems_for_qa).
  if app_groups.empty?
    gem_groups.each do |group|
      repo = group["repo"]
      next unless self_gated_gem?(repo)

      cmd = gem_meta_for(repo)["release_check"].to_s
      # Validate the registry command the same way the app lane does (a malformed
      # value aborts a preview); the gem's own suite ran it in CI already.
      test_cmd_argv(cmd)
      if DRY
        say("  [dry-run] pre-QA gate #{repo} (self-gated gem): GitHub CI verdict for origin/#{RELEASE_BRANCH} " \
            "(#{cmd} is the gem's own release gate — greened in its CI, recorded here)")
        next
      end

      path = repo_path(repo)
      abort!("gem repo not found at #{path} — clone it as a sibling at the projects root") unless Dir.exist?(path)
      sh("git", "-C", path, "fetch", "origin", "--quiet")
      out, ok = sh("git", "-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}", capture: true)
      abort!("could not resolve origin/#{RELEASE_BRANCH} in #{repo} for the pre-QA gate — fetch, then re-run") unless ok
      sha = out.strip

      budget   = ci_poll_budget_for(repo, sha)
      verdict  = resolve_release_ci_verdict(repo, path, sha, budget: budget)
      ci       = verdict[:ci]
      credited = verdict[:credited]
      ok = ci_pass?(ci)
      step("pre-QA gate #{repo} (self-gated gem): GitHub CI #{ci[:state].to_s.upcase}#{credited ? ' (credited)' : ''} " \
           "@ #{short(sha)} (#{cmd} greened the gem in its own CI)")
      gate_sop("pre_qa_gate", tree_verdict_sop(verdict, sha, cmd), ok)

      record_qa_gate(rel_slug, repo, sha, cmd, ci, ok)
      next if ok

      abort!(pre_qa_ci_abort(repo, sha, ci, budget))
    end
  end
end

# --- prepare's QA deploys, concurrently (task release-pins-swept-sha, part 2) ---
# Prepare used to deploy each app's QA one after another (Turf's qa-server push, its
# boot poll, then the hub's qa-deploy.yml run and its boot poll) and only then run
# the Turf devnet gauntlet, which needs nothing but Turf QA. The deploys share
# nothing, so they now run at once, and the gauntlet starts on Turf's own thread as
# soon as Turf QA has booted and its post-deploy hooks have run.
#
# THE ORDER THAT STAYS. Every deploy and the gauntlet JOIN before prepare decides
# anything: the boot verdict, the remaining post-deploy hooks, the QA-green flip and
# the "Assembled" line all come after the join, so nothing reports Assembled while a
# deploy or the gauntlet is running, and a red anywhere is read before the flip.
#
# FAILURE, PER REPO. A deploy that ABORTS (a missing checkout, an unresolvable tip,
# a red Turf post-deploy hook) is caught on its thread (ParallelDeploy.run_one), the
# others run to their own end, and prepare then aborts naming every aborted repo. A
# deploy that does not BOOT is the QA-not-green verdict it always was (exit 3),
# naming the repo. Every wait is bounded as before: the qa-server push and the
# Actions watch by their command deadlines, the boot poll by its attempts, the
# gauntlet by RELEASE_GAUNTLET_DEADLINE.
#
# OUTPUT. With more than one app, every line a deploy thread prints is prefixed
# [<repo>] and also written to that repo's log under a temp dir; one app, or a dry
# run, prints exactly as before.
QA_GAUNTLET_REPO = "turf-monster"

# One app's QA deploy and boot poll. Answers { "repo", "qa_app", "qa_url", "sha",
# "ok" }; aborts (SystemExit) on what used to abort the loop. `smoke_started` is
# called once the deploy is accepted (it records `qa_smoke started`, once).
def qa_deploy_app!(group, smoke_started:)
  repo    = group["repo"]
  members = group["members"] || []
  path    = repo_path(repo)
  qa_app  = group["qa_app"]

  say("")
  step("repo #{repo} → #{RELEASE_BRANCH} · #{members.size} member(s) · QA #{qa_app}")
  abort!("app repo not found at #{path} — clone it as a sibling at the projects root") unless DRY || Dir.exist?(path)

  # a. fetch the repo's origin. (The merge-forward guard that used to sit here
  #    ran AFTER the pre-QA gate and inside the primary checkout; it now runs
  #    at step 4c, before the gate, in a detached workspace —
  #    merge_forward_release_branches.)
  sh("git", "-C", path, "fetch", "origin", "--quiet")

  # c. deploy origin/release to the repo's own QA app. The github_actions apps
  #    (the hub — DevOps v2 Phase 2) dispatch ONE qa-deploy.yml run at the swept
  #    release tip: qa-deploy.yml is workflow_dispatch, not push:[release], so the
  #    N PR-merge pushes of the sweep never fire N QA deploys — the conductor
  #    fires exactly one. Every other app keeps the local qa-server force-push
  #    (qa-server resolves origin/release in the sibling and pushes its SHA — no
  #    local checkout/branch-cut). The /up boot poll (c2) gates the flip EITHER way.
  if (group["prod_deploy"] || {})["strategy"].to_s == "github_actions"
    tip = ""
    unless DRY
      out, tip_ok = sh("git", "-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}", capture: true)
      tip = out.strip if tip_ok
      abort!("could not resolve origin/#{RELEASE_BRANCH} in #{repo} for the QA deploy dispatch") if tip.empty?
    end
    step("qa deploy: gh workflow run qa-deploy.yml -f sha=#{short(tip)} — GitHub Actions QA deploy of the release tip")
    qa_ok = dispatch_and_watch("qa-deploy.yml", { "sha" => tip }, chdir: path)
  else
    step("qa deploy: #{Release::QaDeployCommand.for(qa_app: qa_app, branch: RELEASE_BRANCH, hub_root: HUB_ROOT)}")
    _, qa_ok = sh(*Release::QaDeployCommand.argv(qa_app: qa_app, branch: RELEASE_BRANCH, hub_root: HUB_ROOT),
                  capture: false)
  end

  # c2. wait for the dyno to actually BOOT before treating the deploy as done.
  #     `bin/qa-server deploy` returns once the push is accepted, but a slow dyno
  #     may still be booting — recording QA + assembling against it is the
  #     /up-smoke race that left the RC stuck `assembling`. Poll <qa_url>/up
  #     until 200 (or timeout); a non-200 marks the app NOT ok so step 8 leaves
  #     the release `assembling` for a clean re-run.
  smoke_started.call if qa_ok
  # Route the /up boot poll through the telemetry wrapper (one scope, many
  # curls → block returns [out, ok]). `.last` keeps qa_ok a BOOLEAN (the raw
  # [out, ok] array is always truthy and would poison the ok flag downstream);
  # `&&=` still short-circuits, so a failed earlier step never runs the poll.
  qa_ok &&= run_test_scope("qa_up_smoke", repo: qa_app) do
    booted = wait_for_boot(qa_url_for(qa_app))
    [booted ? "200" : "", booted]
  end.last

  # d. capture the deployed SHA (origin/release after any merge-forward).
  sha = ""
  unless DRY
    out, ok = sh("git", "-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}", capture: true)
    sha = out.strip if ok
  end
  { "repo" => repo, "qa_app" => qa_app, "qa_url" => qa_url_for(qa_app), "sha" => sha, "ok" => (qa_ok || DRY) }
end

# Deploy every QA app, concurrently when there is more than one, and run Turf's
# devnet gauntlet on Turf's thread once Turf QA has booted. Answers
#   { deployed: [per-app hash, in group order], shas: { repo => sha },
#     gauntlet: the gauntlet outcome when it ran on a thread (else nil),
#     hooks_ran: [repos whose QA post-deploy hooks already ran], qa_smoke_started: }
# and aborts, after every thread has finished, when any deploy aborted.
def run_qa_deploys(qa_groups, rel_slug, repos:, qa_shas:, skip_gauntlet:)
  outcome = { deployed: [], shas: {}, gauntlet: nil, hooks_ran: [], qa_smoke_started: false }
  return outcome if qa_groups.empty?

  smoke_lock = Mutex.new
  smoke_started = lambda do
    first = smoke_lock.synchronize { outcome[:qa_smoke_started] ? false : (outcome[:qa_smoke_started] = true) }
    record_release_event(rel_slug, "qa_smoke", "started") if first
  end
  # The gauntlet rides Turf's thread only on a live run: a dry run previews it after
  # the deploys, where it always printed.
  gauntlet_here = !DRY && Release::DevnetGauntlet.turf_repos(repos.map { |g| g["repo"] }).any?
  frozen = qa_shas.dup # gems and QA-exempt repos, complete before any thread starts
  job = lambda do |group|
    deployed = nil
    # A lock-only app whose QA deploy aborts, or does not boot, is DROPPED: the
    # member apps' QA verdict is theirs alone.
    kept = lock_only_attempt(group, "QA deploy") { deployed = qa_deploy_app!(group, smoke_started: smoke_started) }
    if kept && lock_only_group?(group) && !deployed["ok"]
      drop_lock_only!(group, "QA did not boot (#{deployed['qa_url']})")
      kept = false
    end
    next({ "repo" => group["repo"], "dropped" => true }) unless kept

    extra = {}
    if gauntlet_here && group["repo"] == QA_GAUNTLET_REPO && deployed["ok"]
      # Turf's own post-deploy hooks first: the gauntlet tests the app as prepare
      # leaves it, exactly as it did when it ran after every hook.
      run_post_deploy([group], target: :qa)
      extra["hooks_ran"] = true
      extra["gauntlet"] = prepare_devnet_gauntlet!(rel_slug, repos, skip: skip_gauntlet,
                                                                    shas: frozen.merge(group["repo"] => deployed["sha"]))
    end
    deployed.merge(extra)
  end

  results = if qa_groups.size == 1 || DRY
              qa_groups.map { |group| job.call(group) }
            else
              qa_deploys_in_parallel(qa_groups, rel_slug, &job)
            end

  results.each do |r|
    next if r["dropped"]

    outcome[:deployed] << r.slice("repo", "qa_app", "qa_url", "sha", "ok")
    outcome[:shas][r["repo"]] = r["sha"]
    outcome[:hooks_ran] << r["repo"] if r["hooks_ran"]
    outcome[:gauntlet] = r["gauntlet"] if r.key?("gauntlet")
  end
  outcome
end

# The concurrent batch. Answers one result hash per group, in group order; aborts,
# after the join, naming every repo whose deploy aborted.
def qa_deploys_in_parallel(qa_groups, rel_slug, &job)
  log_dir = Dir.mktmpdir("release-qa-#{rel_slug}-")
  say("")
  step("qa deploy: #{qa_groups.size} apps CONCURRENTLY (#{qa_groups.map { |g| g['repo'] }.join(', ')}) — each line " \
       "is prefixed [<repo>]; per-app logs in #{log_dir}. Turf's devnet gauntlet starts when Turf QA boots.")
  # Memos the threads write into, made before they start so no two threads race to
  # create one (a lost `||=` would drop a line of evidence).
  @prepare_live ||= []
  answers = {}
  answers_lock = Mutex.new
  runs = Release::ParallelDeploy.with_prefixed_output do
    Release::ParallelDeploy.run(qa_groups, concurrency: Release::ParallelDeploy::MAX_CONCURRENCY, log_dir: log_dir) do |group|
      answer = job.call(group)
      answers_lock.synchronize { answers[group["repo"]] = answer }
    end
  end

  say("")
  say("  QA deploys (#{runs.count(&:ok)}/#{runs.size} finished):")
  Release::ParallelDeploy.summary_lines(runs).each { |line| say(line.sub("✓ live  ", "✓ done  ")) }
  aborted = Release::ParallelDeploy.failed(runs)
  if aborted.any?
    abort!("QA deploy ABORTED in #{aborted.map(&:repo).join(', ')}: " +
           aborted.map { |r| "#{r.repo} — #{r.error}" }.join("; ") +
           ". Every other app's deploy ran to its own end (see its log above). Members stay `reviewed` and the " \
           "release stays `assembling`; fix what the line names, then re-run `bin/release prepare` (it resumes).")
  end
  qa_groups.map { |group| answers.fetch(group["repo"]) }
end

# --- THE RELEASE PREFLIGHT (task release-preflight-hardening; Release::Preflight) ----
# Every refusal prepare can derive from reads, made before its first write. `detect`
# is prepare's own detection read (sweep_detect_ruby), so the preflight costs no
# second board call. Aborts with one line per finding; prints a ✓ line when clear.
def release_preflight!(detect)
  rows = detect["tasks"] || []
  return if rows.empty? && detect["release"].nil? # the idempotent no-op: nothing to judge
  plan = Release::SweepPlan.compute(rows, parked: Release::Ladder.parked(RELEASE_REPOS),
                                          train: TRAIN, trains: RELEASE_TRAINS,
                                          riding: detect.dig("release", "slug"),
                                          held_repos: detect["held_repos"] || [])
  repos = Release::Preflight.release_repos(rows, detect.dig("release", "repos"))
  identity = preflight_identity
  step("preflight (read-only): PR coverage of every candidate, #{identity}'s read of #{repos.size} " \
       "repo(s), a free desk slot, the cwd")
  unreadable = repos.empty? ? [] : ShipPrAccess.unreadable(repos, reader: ->(repo) { ship_pr_readable(repo) })
  free = preflight_free_desk_slots
  say("  ⚠ preflight: the free desk-slot count could not be read; not judged") if free.nil?
  refusals = Release::Preflight.refusals(blocked: plan["blocked"], unreadable: unreadable, identity: identity,
                                         free_slots: free, cwd: preflight_cwd, roots: preflight_roots)
  abort!(Release::Preflight.message(refusals)) if refusals.any?

  say("  ✓ preflight clear: #{repos.size} repo(s) readable as #{identity}, every multi-repo candidate has its " \
      "PRs, #{free.nil? ? 'desk slots unread' : "#{free} desk slot(s) free"}, cwd is the hub")
end

def preflight_identity
  identity = GhIdentity.item_for(GhIdentity.resolve.to_s) || ENV["GH_APP_ITEM"].to_s.strip
  identity.to_s.empty? ? "github.mcritchie-agent" : identity
rescue StandardError
  ENV["GH_APP_ITEM"].to_s.strip.empty? ? "github.mcritchie-agent" : ENV["GH_APP_ITEM"].to_s.strip
end

# Free desk slots, from `bin/agent-worktree scale status` (its "free:" line), or nil
# when it cannot be read. RELEASE_FREE_DESK_SLOTS is the test seam: set, it answers
# ("" means unread), and no child runs (armed by test/support/outbound_seams.rb).
def preflight_free_desk_slots
  if ENV.key?("RELEASE_FREE_DESK_SLOTS")
    value = ENV["RELEASE_FREE_DESK_SLOTS"].to_s.strip
    return value.match?(/\A\d+\z/) ? value.to_i : nil
  end

  out, status = bounded_capture2e(hub_bin("agent-worktree"), "scale", "status")
  return nil unless status.success?

  found = out.to_s[/^\s*free:\s+(\d+)/, 1]
  found&.to_i
rescue StandardError
  nil
end

def preflight_cwd
  File.realpath(Dir.pwd)
rescue SystemCallError
  Dir.pwd
end

# A release stands in the hub: the checkout this script runs from, or the hub
# primary at the projects root (the fixed-path install runs from neither, so its
# runs must stand in the primary).
def preflight_roots
  [HUB_ROOT, repo_path(APP)].filter_map do |root|
    File.realpath(root)
  rescue SystemCallError
    nil
  end.uniq
end

# `bin/release refreeze`: re-freeze the active release after a fix lands on `release`.
# It reads the release's `assembled` members and runs prepare with each as a --task:
# prepare's re-freeze path (sweep_detect_ruby's refreeze rows) then promotes nothing,
# re-gates, re-deploys QA and re-records qa_shas from each repo's `release` tip.
# Before this, the operator had to name a member by hand (`prepare --task <slug>`).
def refreeze
  read = conductor("r = #{rel_current}; puts({ release: (r && r.slug), state: (r && r.state), " \
                   "members: (r ? Task.where(release_slug: r.slug, stage: 'assembled').order(:position).pluck(:slug) : []) }.to_json)",
                   read_only: true)
  rel = read["release"].to_s
  abort!("refreeze: no active release — nothing to re-freeze. Nothing was read further or written.") if rel.empty?
  members = Array(read["members"]).map(&:to_s).reject(&:empty?)
  if members.empty?
    abort!("refreeze: #{rel} (#{read['state']}) has no `assembled` member — a re-freeze re-records an assembled " \
           "release. Run `#{RELEASE_SELF_CMD} prepare` for a release still assembling. Nothing was written.")
  end
  say("Re-freeze #{rel}: #{members.size} assembled member(s) — #{members.join(', ')}")
  members.each { |slug| ARGV.push("--task", slug) }
  prepare
end

# `bin/release preflight [--task SLUG ...]`: the same read-only checks prepare makes
# first, as a command of their own (the cycle runs it under the ship's identity).
def preflight
  task_slugs = opt_values("--task")
  say("Release preflight — read-only#{PROD ? ' (PROD board)' : ' (local)'}")
  release_preflight!(conductor(sweep_detect_ruby(task_slugs), read_only: true))
end

def prepare
  task_slugs = opt_values("--task")
  slug = opt_value("--slug")
  # `--expedite` is `deploy-with-task`'s promote-time GUARD (step 3), and it is
  # the one that actually protects production. `status --clean-only` answers "is
  # it safe to START?" 15-25 minutes earlier, before review and CI; by the time
  # the promote runs, `bin/review-autopilot` may have merged another task onto
  # `accepted`. The promote is the irreversible moment — it lands ALL of
  # `accepted` on `release`, whatever `--task` curation says about MEMBERSHIP —
  # so the ladder has to be re-proven clean HERE, seconds before it, in the same
  # command that does the promoting. Opt-in: a bare `prepare` (the normal
  # full-queue sweep, where promoting all of `accepted` is exactly the intent) is
  # completely unaffected.
  expedite = Release::Cli.take_flag(ARGV, "--expedite")
  # `--skip-gauntlet`: prepare runs no devnet gauntlet on a Turf release. It records
  # nothing, so `ship` still refuses until one is recorded (Release::DevnetGauntlet).
  skip_gauntlet = Release::Cli.take_flag(ARGV, "--skip-gauntlet") # GAUNTLET_SKIP_FLAG
  gauntlet_red = false
  if expedite && task_slugs.size != 1
    abort!("--expedite guards a SINGLE expedited task — pass exactly one `--task <slug>` " \
           "(got #{task_slugs.size}). Nothing was merged or deployed.")
  end

  say("Prepare release — Avi qa-release (self-healing)#{hub_train? ? '' : " · #{TRAIN} train"}#{PROD ? ' (PROD board)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  # 0. DETECT + PREFLIGHT, before every write below (task release-preflight-hardening):
  #    the detection read (the reviewed queue + assembled stragglers with their
  #    PR/merged state, the review-gate screen, the current release; `--task` narrows
  #    it) feeds Release::Preflight, which refuses a candidate with a missing PR, a
  #    repo the GitHub identity cannot read, a full desk band or a wrong cwd. The
  #    morning cycle of 2026-11-10 met the first only at 3a, after its claim.
  step("record (read-only): Release::Conductor.sweep_candidates + screen")
  detect = conductor(sweep_detect_ruby(task_slugs), read_only: true)
  # 0a. NEVER SWEEP ONTO A RELEASE BEING SHIPPED (Release::ShipInFlight). Before every
  #     write and before the preflight reads the candidates, so a wait re-reads them.
  detect = wait_for_ship_in_flight!(detect, task_slugs)
  release_preflight!(detect)

  # LOCAL PRESENCE — the twin of the board `assembler` claim taken further down, and it
  # answers a DIFFERENT question. The board claim says "a release is live" to every
  # machine; this says "a sweep is consuming THIS machine" to the peer standing next to
  # it, which is the only fact that decides whether that peer may launch a suite. Cost #3
  # of docs/agents/system/agent-presence.md is what its absence bought: a 45-minute
  # full-suite run SIGTERMed at its 2700s ceiling, 11% complete, killed by a sweep no
  # status command reported. Opened HERE — before the first gh/git/board call — so the
  # claim covers the WHOLE run, not just its suite. Best-effort and non-fatal.
  ReleasePresence.open!(kind: ReleasePresence::SWEEP, root: repo_path(APP),
                        lane: "release:prepare", session_id: conductor_session_id)
  # On the prod default a non-dry prepare fires a REAL accepted→release batch merge +
  # a REAL `bin/qa-server deploy`, so gate it like `ship` does. confirm returns true
  # under --yes (hands-off) and --dry-run (previews nothing-executed).
  return unless confirm("Prepare the current release — sweep reviewed work onto `#{RELEASE_BRANCH}` + deploy QA?")

  # Deploy-lane narration: Avi owns the whole middle — sweep, QA deploy, and
  # the QA-green flip. Open a role activity so the heartbeat attributes this phase to
  # him (matching the board's stage timeline). Best-effort — see the narrate
  # helpers. `avi_span` gates the close in the rescue so an abort BEFORE this
  # point never emits a stray `end`.
  open_role_span("avi", "sweep → deploy RC to QA")
  avi_span = true

  time_step("sweep")
  # 1. DETECT (a read — runs even in --dry-run): the reviewed queue + assembled
  #    stragglers with their PR/merged state, the review-gate screen, and the
  #    current release. `--task` narrows the sweep (operator curation).
  # (The detection read itself ran at step 0, before the preflight.)
  cands  = detect["tasks"] || []
  active = detect["release"]

  # 1b. --task is operator CURATION: every NAMED slug must survive detection. A
  #     typo'd or ineligible slug (not `reviewed`, not an `assembled` straggler)
  #     is filtered out BEFORE the screen ever sees it, so without this check it
  #     would drop silently and the run could still end "✓" — a false success.
  #     Fail loudly BEFORE anything merges or deploys.
  if task_slugs.any?
    missing = task_slugs - cands.map { |c| c["slug"] }
    if missing.any?
      abort!("--task slug(s) not sweepable: #{missing.join(', ')} — not in the reviewed queue, the " \
             "assembled stragglers, or the assembled members of the active release (typo? not yet " \
             "`reviewed`?). Nothing was merged or deployed; fix the slug (or review the task), then re-run " \
             "`bin/release prepare`.")
    end
  end

  # 1c. RE-FREEZE: a named `assembled` member of the active release (see
  #     sweep_detect_ruby). It lands nothing, so it is kept out of the pin, the
  #     promote and the accepted-coverage guard below; the QA deploy and the qa_shas
  #     record that follow read each repo's `release` tip, which is the point.
  refreeze_slugs = cands.select { |c| c["refreeze"] }.map { |c| c["slug"] }
  refreeze_slugs.each do |s|
    say("  re-freeze #{s}: an assembled member of #{active ? active['slug'] : 'the active release'} — " \
        "no promote; QA re-deploys each repo's `#{RELEASE_BRANCH}` tip and qa_shas re-records it")
  end

  # 2. IDEMPOTENT NO-OP: nothing to sweep and nothing in flight → report + stop
  #    (exit 0), never fabricate work. An ACTIVE release with no new candidates
  #    falls through — that's the self-healing re-run (deploy + flip what's
  #    already swept).
  if cands.empty? && active.nil?
    say("")
    say("✓ Nothing to prepare — no reviewed work, no assembled stragglers, no active release (idempotent no-op).")
    close_role_span("qa-release no-op — nothing to prepare")
    return
  end
  cands.each do |c|
    at = c["merged"].to_s.empty? ? "" : " · merged: #{c['merged']}"
    say("  sweep #{c['slug']} (#{c['stage']}#{at}) · #{sweep_line_repos(c)} · #{c['pr_url']}")
  end

  # 2b. Review gate over the sweep list — defense-in-depth. Auto-detected
  #     candidates are sweepable by construction (reviewed/assembled), and a
  #     --task slug that ISN'T a candidate already failed loudly at 1b (the
  #     screen only ever sees surviving slugs, so it can't catch a dropped one).
  #     prepare has NO --override — use `bin/release merge --override` for an
  #     audited bypass, then re-run prepare.
  enforce_review_gate!(detect["screen"] || {}) if cands.any?

  # 2c. ASSEMBLER CLAIM — take the per-RELEASE `assembler` lock (release-conductor-claims)
  #     BEFORE the irreversible promote below, so two concurrent qa-release sessions
  #     can't both sweep/promote and race the candidate N-behind (the parallel-conductor
  #     race). This replaces the old `bin/devops-shift acquire steffon` shift lease: the
  #     lock is on the release record, which turns over each release, so a stale claim
  #     can never strand the whole lane.
  #
  #     For an ACTIVE/named release the slug is known here (its own slug / --slug), so we
  #     claim it directly. For a BRAND-NEW release the slug does NOT exist yet — the
  #     promote CREATES the release — so we claim the reserved `__forming__` SENTINEL
  #     instead. Either way, EXCLUSIVE OWNERSHIP IS HELD BEFORE THE PROMOTE: two
  #     concurrent fresh sessions contend on the sentinel's composite-unique CAS, and the
  #     loser stands down (exit 10) rather than double-promoting. A telemetry hiccup fails
  #     open. The sentinel is handed off to the real claim (and freed) once `rel_slug`
  #     resolves below, so ownership is continuous across the promote.
  stood_down = -> { close_role_span("stood down — another session is assembling this release") }
  assembler_slug = ((active && active["slug"]) || slug).to_s.strip
  assembler_slug = forming_slug if assembler_slug.empty?
  acquire_conductor_claim!("assembler", assembler_slug, span_close: stood_down)

  # 3. SWEEP PLAN (pure: Release::SweepPlan): partition the candidates into the
  #    members to RECORD onto the RC (code on accepted/release/main) and the HELD
  #    anomalies (a `reviewed` member with no merged stamp — review's feat→accepted
  #    merge never landed). Unlike the explicit `merge` command, a held member here
  #    is WARNED + left `reviewed` (it self-heals on re-review) — the self-healing
  #    sweep never aborts on it. A candidate naming a PARKED repo (the registry's
  #    non-three-rung ladders) is held the same way, whole, and named on a `⚠ HELD`
  #    line: it is never promoted, recorded or deployed, and the rest sweeps on.
  #    A candidate riding ANOTHER release train (config/release_trains.yml) is held the
  #    same way, on its own `⚠ HELD` line naming the train that sweeps it.
  plan = Release::SweepPlan.compute(cands, parked: Release::Ladder.parked(RELEASE_REPOS),
                                    train: TRAIN, trains: RELEASE_TRAINS, riding: active && active["slug"],
                                    held_repos: detect["held_repos"] || [])

  # 3a. MULTI-REPO COVERAGE REFUSAL — fail-closed, and the earliest seam that can
  #     see it: nothing has been claimed, promoted, recorded or deployed yet. A
  #     candidate naming several repos with a PR url for only some of them is the
  #     2026-08-13 shape: the promote below derives its repos from the candidates,
  #     so the repo with no PR simply never appears, and every stage after it —
  #     pre-QA gate, QA deploy, ship — inherits the omission and stamps the task
  #     shipped anyway. Refusing here is what turns that silent half-ship into a
  #     stop, at the first prepare, with the repo named.
  if plan["blocked"].any?
    named = plan["blocked"].map { |row| "#{row['slug']} (names #{row['repos'].join(', ')}; no PR url for #{row['missing'].join(', ')})" }
    abort!("sweep refused #{plan['blocked'].size} multi-repo task(s) with an incomplete PR record: " \
           "#{named.join('; ')}. Promoting now would carry only the repo(s) with a PR and still stamp " \
           "the task assembled/shipped for the rest — the 2026-08-13 half-ship. NOTHING was promoted, " \
           "recorded or deployed. Record the missing PR " \
           "(`#{RELEASE_TASK_CMD} update <slug> --pr-url-for <repo>=<url>`), or drop the repo from the task's " \
           "devops.repositories if it carries no work, then re-run `bin/release prepare`.")
  end

  plan["parked"].each { |entry| say("  #{Release::SweepPlan.parked_hold_line(entry)}") }
  plan["repo_held"].each { |entry| say("  #{Release::SweepPlan.repo_held_line(entry)}") }
  plan["other_train"].each { |entry| say("  #{Release::SweepPlan.other_train_hold_line(entry, TRAIN)}") }
  held = plan["held"]
  held.each do |s|
    say("  ⚠ #{s}: `reviewed` but merged:\"\" — review never landed its feat PR on `#{ACCEPTED_BRANCH}`; " \
        "left `reviewed` (re-review to heal)")
  end
  plan["record"].reject { |row| row["merged"] == ACCEPTED_MERGED || refreeze_slugs.include?(row["slug"]) }.each do |row|
    step("skip promote for #{row['slug']} — already merged: #{row['merged']} (crash recovery); membership still records")
  end

  # 3b-pin. THE SWEPT PIN (task release-pins-swept-sha; see swept_ref). Read each
  #     member repo's `accepted` head NOW, after detection and before every guard that
  #     judges `accepted`, so the guards, the promote, the record and the stale-tree
  #     gate all describe one tree. A merge onto `accepted` from here on waits for the
  #     next release instead of failing this one's stale-tree gate.
  pin_swept_shas!(cands.select { |c| plan["sweep"].include?(c["slug"]) && !c["refreeze"] }
                       .flat_map { |c| (c["repos"].is_a?(Array) && !c["repos"].empty?) ? c["repos"] : [ c["repo"] ] })

  # 4. PROMOTE accepted → release (the accepted-ladder's SECOND rung). Review already
  #    merged each feat PR into `accepted` (merged:"accepted"), so the sweep no longer
  #    merges N per-task feat PRs — it lands ALL of `accepted` onto `release`, ONE
  #    promote per repo: a FAST-FORWARD ref push when `release` is contained in
  #    `accepted` (the normal case: `release` then carries the SHA whose CI `accepted`
  #    already ran), the batch PR only when `release` has diverged. Git-FIRST (the
  #    irreversible step); the record write follows. Idempotent + fail-closed:
  #    accepted level with release → skip the promote but still record + deploy; a
  #    promote conflict / missing checkout ABORTS (members stay `reviewed` for a clean
  #    re-run).
  # 4a. EXPEDITE GUARD (opt-in, `deploy-with-task` step 3). The promote below
  #     lands the WHOLE `accepted` branch on `release` — `--task` curates which
  #     tasks are RECORDED as members, never which COMMITS ride along — so an
  #     expedite is only safe if `accepted` still carries nothing but the
  #     expedited task. Re-derive the same verdict `status --clean-only` printed
  #     at step 1, now, immediately before the irreversible git op: that is the
  #     only placement that survives the review window, during which
  #     `bin/review-autopilot` can merge another task onto `accepted`. Fail-closed
  #     and BEFORE the promote, so a refusal leaves members `reviewed` and the
  #     branches untouched.
  if expedite
    step("guard: re-prove the `accepted → release → main` ladder carries only #{task_slugs.first}")
    guard = ladder_clean_verdict(expedited: task_slugs.first, lock_only_clean: true)
    say("")
    say(guard["message"])
    unless guard["clean"] || DRY
      abort!("--expedite refused: the ladder no longer carries only `#{task_slugs.first}` — " \
             "promoting now would ship the work listed above. NOTHING was promoted, recorded, or " \
             "deployed. Ship the whole release instead: run the `Mason Heartbeat` `full-cycle` launcher.")
    end
  end

  # 4a-train. AN APP TRAIN PROMOTES ONLY ITS OWN WORK (release-trains-design.md §2).
  #     The promote below lands ALL of a repo's `accepted`; on an app train that must
  #     not carry a hub-train task's commit (an app-plus-engine task, whose app half
  #     would ship before the hub publishes its gem). Fail-closed, before the promote.
  refuse_foreign_accepted_work! unless hub_train?

  # Promote EVERY repo each landed candidate names (`repos`), not just its primary.
  # This one line is where turf-monster was lost on 2026-08-13: it read `c["repo"]`,
  # the singular Task#release_repo, so a task carrying [mcritchie-studio,
  # turf-monster] promoted the hub alone — and nothing downstream could tell the
  # difference between "turf wasn't in this release" and "turf was silently dropped".
  # NOTE: this file is Rails-FREE (it runs standalone, and only require_relative's
  # the pure Release::* modules) — no ActiveSupport, so no `.presence`.
  #
  # Drawn from the rows the PLAN sweeps, never from every candidate. That excludes
  # nothing a stamp did not already exclude (a held row carries no "accepted" stamp,
  # a blocked one aborted above) — except a row naming a PARKED repo, which can
  # carry merged:"accepted" and would otherwise promote the parked repo's `accepted`
  # onto `release` while the plan held its task.
  swept_cands   = cands.select { |c| plan["sweep"].include?(c["slug"]) && !c["refreeze"] }
  promote_repos = swept_cands.select { |c| c["merged"].to_s == ACCEPTED_MERGED }
                             .flat_map { |c| (c["repos"].is_a?(Array) && !c["repos"].empty?) ? c["repos"] : [ c["repo"] ] }
                             .map(&:to_s).reject(&:empty?).uniq

  # 4a-bis. ACCEPTED-COVERAGE HARD STOP — the git read gets a vote on the promote
  #     list, immediately before the irreversible op.
  #
  #     `bin/release status` ALREADY knew about 2026-08-13. It printed, in plain
  #     words: "the two `accepted` signals DISAGREE: git says `accepted` carries
  #     commits (turf-monster (+2)) … Trust the git read and reconcile the board."
  #     NO GATE CONSULTED IT — so three prepares ran straight past a repo whose work
  #     sat on `accepted`, and the fourth still did not QA it.
  #
  #     The same measurement (Release::CleanCheck.ahead_repos, via
  #     ladder_clean_verdict — one call, both rungs, no new mechanism) is consulted
  #     HERE and compared against what this run is about to promote. A repo whose
  #     `accepted` is ahead of `release` and is NOT in the promote list is a repo
  #     this sweep leaves behind while stamping its tasks assembled and shipped.
  #
  #     PER-REPO rather than the coarse existential sentence `status` prints,
  #     deliberately: the coarse form compares "any repo ahead" against "any task
  #     stamped merged:accepted", so it goes quiet the moment ANY other task on the
  #     board carries that stamp — which is most of the time, and was true during
  #     the incident's later runs. This form names the repo, and fires every time.
  #
  #     Scoped to runs that actually promote: a self-healing re-run with nothing to
  #     sweep carries nothing onto `release`, so it has no promote list to be wrong
  #     about (and `bin/release status` remains the read for that state).
  #
  #     AND SCOPED TO THIS RUN'S OWN MEMBERS — the git read is ecosystem-wide and
  #     the promote list is not, so comparing them raw asks a global question of a
  #     local answer. `ladder_ahead_states` spans every registered repo, while
  #     `--task` deliberately NARROWS the sweep: Avi's documented per-app hold-back
  #     (qa-release.md, "sweep only the included apps") is exactly a --task run, and
  #     `included_in_release` is only a board marker the release path never reads,
  #     so --task is the ONLY mechanism that shapes a hold-back. A held-back repo is
  #     ahead BY CONSTRUCTION — that is what holding it back means — so the raw
  #     comparison refused every hold-back sweep, with no --override and an abort
  #     message whose two suggested causes did not apply and whose prescribed fixes
  #     would have undone the hold-back.
  #
  #     So the guard judges only the repos THIS RUN'S MEMBERS NAME (`member_repos`,
  #     over plan["sweep"] — the rows about to be recorded). That keeps the whole
  #     bite: 2026-08-13's candidate NAMED turf-monster, so turf is in scope and a
  #     promote list without it still aborts. What it drops is the part that was
  #     never this guard's business — a repo no member of this release mentions.
  #     A HELD row (merged:"") names nothing here on purpose: it is not being
  #     recorded, so it has no claim on the promote list. `bin/release status`
  #     remains the ecosystem-wide read.
  member_repos = swept_cands.flat_map { |c| (c["repos"].is_a?(Array) && !c["repos"].empty?) ? c["repos"] : [ c["repo"] ] }
                            .map(&:to_s).reject(&:empty?).uniq
  if promote_repos.any? && !DRY
    step("guard: every repo this release's members name whose `accepted` is ahead must ride this promote")
    coverage = ladder_clean_verdict
    ahead = (coverage["accepted_ahead_repos"] || []).map { |r| r["repo"].to_s }.reject(&:empty?)
    uncovered = (ahead & member_repos) - promote_repos
    if uncovered.any?
      abort!("prepare refused — git says `accepted` carries commits for #{uncovered.join(', ')}, a repo this " \
             "release's members NAME, but this sweep would promote only #{promote_repos.join(', ')}. That " \
             "work would stay on `accepted` while the tasks carrying it are stamped assembled and shipped " \
             "— the 2026-08-13 half-ship, where turf-monster sat +2 and production ran the unpatched code. " \
             "NOTHING was promoted, recorded or deployed. A member names #{uncovered.join(', ')} but is not " \
             "landing it: either its `merged` stamp says its code is already past `accepted` when that " \
             "repo's is not (a PARTIAL earlier promote — land it with `#{RELEASE_SELF_CMD} merge <slug>`, which " \
             "now fans out over every repo a task names), or the task should not name " \
             "#{uncovered.join(', ')} at all (drop it from devops.repositories). `bin/release status` " \
             "prints both signals side by side. NOTE: a repo NO member names is out of scope here by " \
             "design — that is what keeps a `--task` hold-back sweep legal.")
    end
  end

  # 4a-ter. THE LOCK-ONLY ENGINE APPS (Release::LockOnlyConsumers). The ship's
  #     cardless re-lock leaves the final engine lock on an engine app's `accepted`
  #     "for the next release that carries the app", and no card ever carried it:
  #     commercial-welding ran 0.135.2 and alex-build 0.137.0 in production while
  #     their `accepted` held four bumps (2026-11-09). An engine app no member names
  #     whose `accepted` carries ONLY those lock bumps now rides this release with no
  #     member: promoted here, then QA'd (where it has a QA app) and deployed through
  #     its own registry entry. Recorded on the release below, so the repo plan of
  #     every later step carries it. Only a full sweep: `--task` curates the sweep
  #     and `--expedite` proves the ladder carries one task, so neither adds a repo.
  #     A DRY RUN NAMES THEM AND CARRIES NONE: it takes no fetch, so its read is as
  #     of the last fetch, and the preview's promote and plan stay those the members
  #     alone make (the same tree every dry-run meta-test pins).
  lock_only = []
  if plan["sweep"].any? && task_slugs.empty? && !expedite
    found = lock_only_consumer_repos(member_repos, held_repos: detect["held_repos"] || [])
    if DRY
      step("[dry-run] a live sweep re-reads these after its fetch and carries each that still qualifies: " \
           "#{found.join(', ')}") if found.any?
    else
      lock_only = found
      promote_repos = (promote_repos + lock_only).uniq
    end
  end

  promote_accepted_to_release!(promote_repos, label: slug) if promote_repos.any?

  # 5. Record membership for every member whose code is on accepted/release/main
  #    (plan["sweep"]) + the repo plan, in ONE `heroku run`. A `held` member is NOT
  #    in plan["sweep"], so it is never recorded onto the RC. Suppressed under
  #    --dry-run (the promotion previewed above; nothing recorded).
  # A re-freeze row is already a member: no sweep! write, so a run that names only
  # re-freeze rows takes the read-only repo_plan path below.
  landed = plan["sweep"] - refreeze_slugs
  left_reviewed = held + plan["parked"].map { |entry| entry["slug"] } + plan["repo_held"].map { |entry| entry["slug"] } +
                  plan["other_train"].map { |entry| entry["slug"] }
  result = {}
  if landed.any? && !DRY
    step("record: Release::Conductor.sweep! ×#{landed.size} + repo plan in ONE run (#{landed.join(', ')})")
    result = conductor(batch_sweep_with_plan_ruby(landed, slug, swept_shas: swept_shas, lock_only: lock_only))
  end

  # 4b. No sweep write happened (dry-run, or a pure re-run with nothing new) →
  #     read the current release's plan read-only so the deploy half still runs.
  if (result["repos"] || []).empty?
    step("record (read-only): Release::Conductor.repo_plan(Release.current)")
    result = conductor(
      "r = #{rel_current}; " \
      "puts((r ? { slug: r.slug, state: r.state, branch: r.branch, repos: Release::Conductor.repo_plan(r), " \
      "#{SWEPT_SHAS_KEY}: #{RECORDED_SWEPT_SHAS_RUBY} } : {}).to_json)",
      read_only: true
    )
  end
  # The pins an earlier run of this release recorded, for every repo this run did not
  # pin itself (a self-healing re-run sweeps nothing, so it pins nothing).
  adopt_recorded_pins!(result[SWEPT_SHAS_KEY])

  rel_slug = result["slug"] || slug || "rel-pending"

  # ASSEMBLER CLAIM HAND-OFF — the INSTANT a REAL release exists (result["slug"]
  # present, not the "rel-pending" fallback), take the real (rel_slug, assembler) claim
  # and free the forming sentinel — BEFORE the repos.empty? check, the "release …"
  # print, and ALL rel_slug work. This closes the fresh-create window carl flagged: as
  # soon as rel_slug names a real release, a session keying on rel_slug DIRECTLY is
  # excluded (the differently-keyed __forming__ sentinel didn't exclude it). Ordering is
  # load-bearing: acquire the real claim FIRST, then release the sentinel, so ownership
  # is CONTINUOUS across the hand-off. For the active/named path the real claim was
  # already taken at 2c (idempotent no-op) and no sentinel was held (the release-by-slug
  # is a no-op). Guarded to a real created slug so the "rel-pending" fallback (a dry
  # sweep with nothing recorded) never claims a bogus slug.
  if result["slug"].to_s.strip != ""
    acquire_conductor_claim!("assembler", rel_slug,
                             span_close: -> { close_role_span("stood down — another session is assembling this release") })
    release_conductor_claim!(role: "assembler", slug: forming_slug)
  end

  repos = result["repos"] || []
  if repos.empty?
    # Nothing to deploy → free any claim held (the forming sentinel from 2c, or the
    # real claim just taken above) before the early return so it never leaks.
    release_conductor_claim!
    if DRY && cands.any?
      say("")
      say("✓ Dry run: #{landed.size} task(s) would sweep onto a fresh candidate — the repo plan (and the QA deploy preview) " \
          "becomes available once the sweep records; re-run without --dry-run.")
      close_role_span("qa-release dry-run — sweep previewed")
      return
    end
    say("")
    say("✓ Nothing to deploy — the release has no members yet" \
        "#{left_reviewed.any? ? " (#{left_reviewed.join(', ')} held — see the ⚠ line for each)" : ''}.")
    close_role_span("qa-release no-op — no members to deploy")
    return
  end

  app_groups = repos.select { |g| g["kind"] == "app" }
  gem_groups = repos.select { |g| g["kind"] == "gem" }
  say("  release #{rel_slug} (#{result['state']}) · #{repos.size} repo(s): #{app_groups.size} app, #{gem_groups.size} gem")

  # 3a'. QA START (Release::Conductor.start_qa!) — the moment the members are on the
  #      record, before the stale-tree gate, the gem publish and the pre-QA gate, which
  #      can wait an hour on CI. Avi joins every member's crew and the Releases card's
  #      Next half shows the candidate at once. A board WRITE: under --dry-run the
  #      conductor prints the plan and writes nothing. BEST-EFFORT, like the crew
  #      ticker it replaces: a failed write warns and the prepare continues.
  step("record: QA start — Avi on the crew, the Next release card updated")
  record_deploy_intent("QA start", start_qa_ruby(rel_slug))

  # 3b. STALE-TREE GATE — the deploy half's entry condition, and the one check
  #     that makes this command's own `✓ Assembled` a true sentence. The promote
  #     at step 4 is driven by BOARD STAMPS, so a commit that reached `accepted`
  #     with no task behind it is invisible to it and the promote is skipped;
  #     everything below then succeeds on the OLD tree and prints ✓ over it
  #     (measured live 2026-08-11 — see verify_release_carries_accepted!).
  #     So ASSERT THE EFFECT here, from git, over exactly the repos about to be
  #     deployed: `release` must already carry `accepted`. Placed FIRST in the
  #     deploy half on purpose — above the merge-forward, above the IRREVERSIBLE
  #     gem publish, above the gate and every QA deploy — so a refusal costs
  #     nothing and leaves member stages untouched for a clean re-run. A normal
  #     sweep just promoted, so it measures level and rides straight through.
  verify_release_carries_accepted!(repos, rel_slug, result["state"])

  record_release_event(rel_slug, "assemble_release", "started")

  # 4c. MERGE-FORWARD — `release` must contain `main` BEFORE the gate reads it,
  #     and BEFORE the irreversible gem publish (4d). The gate half: this used
  #     to live inside the QA-deploy loop (step 6), which put it AFTER the gate —
  #     when it did land it moved origin/release PAST the SHA the gate had just
  #     certified, so QA deployed a tree G3 never verified and ship's frozen SHA
  #     was one the gate never saw. Running it here means the gate, QA, and prod
  #     all read the same post-merge tree. The publish half: GEM repos keep the
  #     same release branch + ship workspace, so they ride the guard too — and
  #     they must ride it FIRST, because a gem published from a PRE-merge
  #     release tree would lack a main hotfix FOREVER (a RubyGems version can
  #     never be re-pushed, and ship's publish is an idempotent verify that
  #     skips an already-live version) — and a merge conflict in ANY repo now
  #     aborts with ZERO gems published.
  merge_forward_release_branches(app_groups, gem_groups: gem_groups)

  # 4d. GEM PUBLISH + CONSUMER LOCK BUMP — AFTER the merge-forward (4c), so every
  #     gem is built from the post-merge release tree, AFTER the pre-publish gate
  #     (every swept app's CI green on its promoted tree, and the gem's own tip green),
  #     and BEFORE the pre-QA gate on the post-bump SHA and any QA deploy
  #     (docs/agents/system/gem-release-flow.md).
  #
  #     THE DEFAULT (Release::GemFlow :final) publishes the FINAL x.y.z here, tagged
  #     v<x.y.z>, and the consumer bump locks it, so the ship deploys the SHAs QA
  #     gated and re-locks nothing. A red QA that moves the gem burns x.y.z; the
  #     next prepare allocates the next patch and records the burn. The pre-publish
  #     gate moved every red it can see AHEAD of the push, so a burn now needs a red
  #     that only the post-bump tree or QA itself shows.
  #
  #     PHASE 0 ALLOCATES each swept gem's final version from its members and
  #     commits it (with its Gemfile.lock and its rolled CHANGELOG.md) onto
  #     origin/accepted, then promotes that onto origin/release. PHASE 1 VALIDATES
  #     every swept gem (fail-closed fetch, version parses, clean-env CI verdict,
  #     stranded-work guard, a swept consumer declares it, a READABLE RubyGems
  #     listing) and aborts on ANY failure with nothing published. Then, still with
  #     nothing published, the stray-lock refusal and the burn record. PHASE 2
  #     publishes each final (or reuses one live from this tree, its served
  #     contents compared with the tree) and commits each consumer's Gemfile +
  #     Gemfile.lock bump onto its `accepted`, then fast-forwards its `release` to
  #     that commit. The lock commits land BEFORE pre_qa_gate resolves
  #     origin/release, so the CI verdict and QA both read the post-bump SHA.
  #
  #     RELEASE_GEM_FLOW=candidate (a rollback lever for one release) publishes a
  #     RELEASE CANDIDATE x.y.z.rcN here instead; the ship then publishes the final
  #     from the frozen gem SHA, re-locks each consumer to it and reads CI for that
  #     commit before any deploy.
  allocate_gem_versions!(gem_groups, label: slug)
  gem_plan = validate_gems_for_qa(gem_groups, app_groups)
  # BIND the publish map: { gem => the version consumers lock for QA } (a candidate,
  # or the final when it was already live). The member-provenance line below reads
  # it rather than the primary checkout, which sits on `main` and is a release
  # behind by construction. See Release::GemVersion.reported_version.
  #
  # THE STRAY-LOCK REFUSAL RUNS FIRST, so a refusal publishes nothing: a final is
  # irreversible, and a refusal after it left a burned version for a lock the
  # operator could have fixed for free. Then the burn record (a version this
  # release supersedes before it ships), then the publish.
  refuse_stray_locks_before_publish!(app_groups, gem_plan)
  # Its drops leave the lists BEFORE the gate (review note 4), or the gate would
  # wait on, or read red for, an app this release no longer carries.
  prune_lock_only!(rel_slug, app_groups, repos)
  # THE GATE BEFORE THE PUSH (task ci-retry-killers): every swept app's own CI must be
  # green on its promoted tree before any version goes to RubyGems, so a red aborts
  # with nothing published and nothing burned. See pre_publish_gate.
  pre_publish_gate(app_groups, gem_plan)
  prune_lock_only!(rel_slug, app_groups, repos)
  record_burned_finals!(gem_plan)
  published_gems = publish_gems_for_qa(gem_plan)
  # The stamp a ship with this flow checks its candidates against. Before the
  # consumer bump: a lock on a candidate never exists without it.
  if published_gems.any?
    step("record: gem candidate stamp (flow #{GEM_CANDIDATE_FLOW}) #{published_gems.map { |g, v| "#{g} #{v}" }.join(', ')}")
    conductor("r = #{rel_current}; r.update!(metadata: (r.metadata || {}).merge('gem_candidates' => " \
              "#{gem_candidate_stamp(published_gems).inspect})); puts({gem_candidates: true}.to_json)")
  end
  bump_consumer_locks_for_qa(app_groups, published_gems)
  # Again after the bump, over every lock: it asserts the bump left nothing behind
  # (a lock it could not rewrite, a transitive one) before the pre-QA gate.
  refuse_stray_candidates!(app_groups, published_gems)
  prune_lock_only!(rel_slug, app_groups, repos)

  #     4e. THE DRIFT POST-CONDITION: no swept consumer may be left resolving a gem
  #     older than the version this sweep locked. Producers (a gem repo that consumes
  #     another gem) are bumped by the SHIP, to the final: a candidate never enters a
  #     gem repo's own lock.
  assert_no_lock_drift!(app_groups, published_gems, producers: false)

  time_step("ci_gate", release: rel_slug)
  # 5. PRE-QA GATE — the prepare-owned test tier on origin/release, BEFORE any
  #    QA deploy. A regression aborts with eject guidance while every member is
  #    still `reviewed`; the rest of the RC rides on the re-run.
  #
  #    G3 CANDIDATE opens HERE (replacing the old review_tests started/completed
  #    bracket — prepare co-opting that stage bracket is what made the Tested
  #    column start AFTER Assembled on /deployments). The gate window spans the
  #    pre-QA suite, the QA deploys + boot smokes, and the post-deploy hooks;
  #    every test SOP inside it rides the close via the run_test_scope collector.
  #    Closed success beside qa_green!, failed at the boot-failure branch, and
  #    failed by the SystemExit wrapper below when anything in the window aborts.
  record_gate_open(rel_slug, "g3_candidate", actor: "avi")
  g3_gate = :open
  pre_qa_gate(app_groups, rel_slug, gem_groups: gem_groups)
  prune_lock_only!(rel_slug, app_groups, repos)

  # 5b. (The Avi assembled QA intent moved up to the QA start, step 3a'. It is
  #     idempotent, so a self-healing re-run that swept nothing still records it there.)

  time_step("qa_deploy")
  # 6. Per-app: deploy origin/release to that app's QA. The branch is populated
  #    by PR merges, so there's NO branch-cut/member-merge here — and no
  #    merge-forward either: that moved to step 4c, above the gate, so this loop
  #    deploys exactly the tree the gate certified. Gems are NOT deployed — they
  #    ride the release as a record; their candidate was published at 4d above and
  #    the ship publishes the final.
  deployed = [] # [{repo, qa_app, qa_url, sha, ok}]
  qa_shas = {}  # { repo => sha } deployed to QA
  qa_groups = [] # the apps with a QA environment, deployed concurrently below
  record_release_event(rel_slug, "deploy_qa", "started") if app_groups.any?
  # 6a. THE CHEAP, LOCAL HALF FIRST, on this thread: gems and QA-exempt apps only
  #     freeze a SHA, so qa_shas is complete (turf-vault's included, which the
  #     gauntlet's record binds) before any deploy thread starts.
  repos.each do |group|
    repo    = group["repo"]
    members = group["members"] || []

    if group["kind"] == "gem"
      members.each do |m|
        member_version = Release::GemVersion.reported_version(published_gems, repo, gem_version_local(repo))
        step("gem member #{m['slug']} (#{repo} #{member_version}) — rides the release; #{Release::GemFlow.final? ? "its FINAL was published BEFORE this QA deploy (step 4d) and QA runs it through the consuming app's lock; `bin/release ship` deploys those SHAs with no re-lock" : "its candidate was published BEFORE this QA deploy (step 4d) and QA runs it through the consuming app's lock; `bin/release ship` publishes the final"}")
      end
      # Freeze the gem's origin/release HEAD into qa_shas, exactly like apps do at
      # the bottom of this loop. Without an entry the gem gets NO frozen SHA, so
      # at ship time frozen_sha_for falls back to resolving origin/release HEAD —
      # which can DRIFT if a PR merges into the gem's release branch after prepare.
      # Recording it here ships the exact commit QA froze. (Gems aren't QA-
      # deployed, but their release branch is still the source ship publishes from;
      # the frozen_sha_for fallback stays as defense for un-prepared repos.)
      qa_shas[repo] = release_tip_sha(repo)
      next
    end

    # Eligibility: a repo can be a registered app (passes validate_members!) yet
    # have NO QA env (tax-studio). Warn + skip its QA deploy rather
    # than firing a `bin/qa-server deploy` that has no target — it still ships at
    # `ship` via its prod_deploy adapter; it just can't be QA-reviewed here.
    unless qa_registered?(group["qa_app"])
      say("")
      say("  ⚠ #{repo}: no QA environment registered (qa_environments.yml) — skipping QA deploy")
      # FREEZE IT ANYWAY. A QA-exempt repo (rantly, moms-app) still ships, and the
      # ship freezes every repo at its qa_sha. With none recorded, frozen_sha_for
      # falls back to origin/#{RELEASE_BRANCH} LIVE — and on a RESUMED ship that head is
      # the ship's own final-gem re-lock, while every QA'd repo freezes at its
      # candidate lock, so the gem candidate preflight refuses with "some consumers
      # lock X and others a candidate of it" (rel-20261025-3f919b and
      # rel-20261026-61874c, both fixed by hand). Its origin/#{RELEASE_BRANCH} here
      # already carries this sweep's candidate lock bump (step 4d).
      qa_shas[repo] = release_tip_sha(repo)
      next
    end

    # QA ONLY WHAT THE RELEASE CARRIES (task release-sub-hour-pipeline). A memberless app
    # whose origin/#{RELEASE_BRANCH} tree is exactly the tree production's origin/main runs
    # brings nothing new to QA: deploying it spends a QA boot to re-prove live code.
    # Freeze its SHA (it still ships, as a no-op) and skip the deploy. A Turf repo keeps
    # its deploy: the devnet gauntlet is bound to this release's Turf SHAs, and the
    # ship reads that binding.
    unless release_carries_change?(group)
      say("")
      say("  #{repo}: origin/#{RELEASE_BRANCH} is the tree production already runs (origin/main) — nothing to QA; " \
          "skipping its QA deploy")
      qa_shas[repo] = release_tip_sha(repo)
      next
    end

    qa_groups << group
  end

  # 6b. THE QA DEPLOYS, CONCURRENTLY (task release-pins-swept-sha, part 2). Each app's
  #     deploy + /up boot poll runs on its own thread (Release::ParallelDeploy, every
  #     line prefixed [<repo>]), and Turf's devnet gauntlet starts the moment Turf QA
  #     has booted (after Turf's own post-deploy hooks) instead of after every app.
  #     Everything joins before the verdict below: nothing reports Assembled while a
  #     deploy or the gauntlet is still running. See run_qa_deploys.
  qa_run = run_qa_deploys(qa_groups, rel_slug, repos: repos, qa_shas: qa_shas, skip_gauntlet: skip_gauntlet)
  prune_lock_only!(rel_slug, app_groups, repos, qa_groups)
  deployed = qa_run[:deployed]
  qa_shas.merge!(qa_run[:shas])
  qa_smoke_started = qa_run[:qa_smoke_started]

  # 7. Record the QA URL + per-repo deployed SHAs on the release (the board's
  #    current-release header links straight to QA; the SHAs give provenance).
  #    WRITES → suppressed in dry-run; recorded BEFORE the QA-green flip (step 8)
  #    but AFTER wait_for_boot, so the board links a booted QA dyno. This records
  #    the URL ONLY — the stage-advancing `deploy_qa:completed` stamp ("Live on
  #    QA" green) is deferred to qa_green! (step 8b) so it lands atomic with the
  #    member flip, never a step early.
  primary = deployed.find { |d| d["repo"] == APP } || deployed.first
  if primary && !primary["qa_url"].empty?
    step("record: qa_url #{primary['qa_url']}")
    conductor("Release::Conductor.record_qa_url(release: #{rel_current}, qa_url: #{primary['qa_url'].inspect}); puts({qa_url: #{primary['qa_url'].inspect}}.to_json)")
  end
  unless qa_shas.empty?
    step("record: qa_shas #{qa_shas.map { |r, s| "#{r}@#{s.to_s[0, 7]}" }.join(', ')}")
    conductor("Release::Conductor.record_qa_shas(release: #{rel_current}, shas: #{qa_shas.inspect}); puts({qa_shas: true}.to_json)")
  end

  time_step("record")
  # 8. QA-GREEN FLIP — the flip lands only AFTER every QA app booted
  #    (wait_for_boot returned 200) AND every post-deploy hook ran green:
  #    Release::Conductor.qa_green! flips the swept members `reviewed →
  #    assembled` (merged stays "release") and the RC assembling→assembled. A QA
  #    failure flips NOTHING — members stay `reviewed` (+ merged "release"), the
  #    RC stays `assembling`, and the next self-healing run picks them back up
  #    (skipping the already-done merges). WRITE → suppressed in dry-run.
  boot_failures = deployed.reject { |d| d["ok"] }
  qa_green = boot_failures.empty?
  # Close the qa_smoke release event opened above (it recorded `started` but never
  # a terminal status — the started-without-completed gap). `qa_smoke` IS a
  # whitelisted ReleaseEvent::STEP, so this closes the existing pair, not a new
  # step. Fired ONCE (matching the single `started`), guarded on qa_smoke_started.
  # `failed` lands here on a boot failure; `completed` is DEFERRED into the else
  # branch — it must land only after QA is ACTUALLY green through the BLOCKING
  # post-deploy hook, never a premature green (same reason 8b defers
  # deploy_qa:completed to the flip — "never a step early"). Best-effort.
  if boot_failures.any?
    record_release_event(rel_slug, "qa_smoke", "failed",
                         message: "#{boot_failures.size} app(s) never returned /up 200") if qa_smoke_started
    # G3 verdict: the candidate FAILED this attempt (a QA app never booted).
    # Attempt-aware — the re-run opens attempt n+1, so repeated QA failures
    # become visible signal instead of collapsing into one silent window.
    record_gate_close(rel_slug, "g3_candidate", false,
                      metadata: { "reason" => "#{boot_failures.size} app(s) never returned /up 200" })
    g3_gate = :closed
    say("")
    say("  ⚠ #{boot_failures.size} app(s) never returned /up 200 — QA is NOT green: leaving the release `assembling`,")
    say("    swept members stay `reviewed` (merged: release). Re-run `bin/release prepare` once they boot")
    say("    (the sweep skips the already-merged PRs): #{boot_failures.map { |d| d['repo'] }.join(', ')}")
    # THE EXIT STATUS IS THE VERDICT (guard catalog row 7.5). prepare returns
    # :qa_not_green from this path and the dispatcher exits
    # Release::Cli::PREPARE_QA_NOT_GREEN_EXIT, so a wrapper reading the exit code
    # reads the same verdict as this block.
    say("    prepare exits #{Release::Cli::PREPARE_QA_NOT_GREEN_EXIT}: QA is not green.")
  else
    # 8a. Post-deploy hooks on the booted QA app(s): run each member's declared
    #     post_deploy_cmd against its QA app, record the [post-deploy] outcome, and
    #     ABORT prepare on a non-zero exit (so the RC stays `assembling`, members
    #     stay `reviewed`, re-run resumes). dry-run prints the plan; nothing executes.
    # A repo whose hooks already ran on its deploy thread (Turf, ahead of its
    # gauntlet) is not run twice.
    run_post_deploy(repos.reject { |g| qa_run[:hooks_ran].include?(g["repo"]) }, target: :qa)

    # QA is ACTUALLY green now — every app booted (/up 200) AND the blocking
    # post-deploy hook passed (run_post_deploy abort!s on failure, so REACHING
    # this line means it's green). Only NOW close qa_smoke `completed`; a
    # post-deploy abort must never leave a premature `completed` behind.
    record_release_event(rel_slug, "qa_smoke", "completed",
                         message: "all QA apps booted (/up 200) + post-deploy hooks green") if qa_smoke_started

    # 8b. QA is green — flip the swept members + the RC, and stamp Live-on-QA
    #     (deploy_qa:completed) in the SAME conductor call so the /deployments
    #     tracker reaches "Live on QA" atomic with the flip (never a step early).
    #     The reviewed→assembled usage (captured locally; the flip runs on prod,
    #     transcript-less) rides each member's assembled TaskEvent.
    unless DRY
      flip_slugs = cands.select { |c| c["stage"] == "reviewed" }.map { |c| c["slug"] }
      usage = move_usage_map(flip_slugs)
      live_qa_url = primary && !primary["qa_url"].to_s.empty? ? primary["qa_url"] : nil
      step("record: Release::Conductor.qa_green!(Release.current) — QA green, flip swept members `assembled` + stamp Live-on-QA")
      conductor(
        "r = #{rel_current}; " \
        "Release::Conductor.qa_green!(r, usage_by_slug: #{usage.inspect}, qa_url: #{live_qa_url.inspect}) if r; " \
        "puts({ state: r&.reload&.state }.to_json)"
      )
    end

    # G3 verdict: the candidate PASSED — every app booted (/up 200), the
    # blocking post-deploy hooks ran green, and the QA-green flip landed.
    # Close the attempt with the collected SOPs (pre_qa_gate / qa_up_smoke /
    # qa_post_deploy). Best-effort, like every gate write.
    record_gate_close(rel_slug, "g3_candidate", true)
    g3_gate = :closed

    # 8c. THE DEVNET GAUNTLET — a Turf release's QA-green is not the end of this act
    #     (qa-release.md, "The devnet gauntlet"). Runs the contest-rehearsal
    #     unattended and records devnet_gauntlet on the release, which `ship` reads;
    #     a red step records the fail and aborts here, naming the step.
    #     It usually ran ALREADY, on Turf's deploy thread as soon as Turf QA booted
    #     (run_qa_deploys); this runs it here only when no Turf app deployed on this
    #     run (a turf-vault-only release, a dry run), where it has nothing to overlap.
    gauntlet = qa_run[:gauntlet] || prepare_devnet_gauntlet!(rel_slug, repos, skip: skip_gauntlet, shas: qa_shas)
    gauntlet_red = %i[red unrecorded].include?(gauntlet)
  end

  # 9. Per-repo summary of what was swept + QA'd.
  say("")
  # A red gauntlet leaves the release assembled on QA (the board's word, qa-release.md
  # exit 4) but never prints the ✓: the line says it cannot ship.
  dry_note = DRY ? " (DRY RUN — nothing executed)" : ""
  if qa_green && gauntlet_red
    say("✗ Assembled #{rel_slug} on QA, but NOT shippable: the devnet gauntlet is red#{dry_note}.")
  else
    say("✓ #{qa_green ? 'Assembled' : 'Prepared (NOT assembled — QA not green)'} #{rel_slug}#{dry_note}.")
  end
  gem_groups.each do |g|
    g["members"].each { |m| say("  gem #{g['repo']} (#{m['slug']}) — rides the release; published before QA (ship re-verifies idempotently).") }
  end
  deployed.each do |d|
    loc = d["qa_url"].empty? ? d["qa_app"] : d["qa_url"]
    at  = d["sha"].to_s.empty? ? "" : " @ #{d['sha'][0, 7]}"
    if d["ok"]
      say("  app #{d['repo']} → #{RELEASE_BRANCH} → QA #{loc}#{at}")
    else
      # The remedy is rendered by the SAME producer as the command this lane runs
      # (Release::QaDeployCommand). It was hand-written here and drifted: it shipped
      # WITHOUT `--yes`, so an operator who copied it hit bin/qa-server's
      # external-write confirmation and got no deploy — measured twice on 2026-09-22.
      say("  app #{d['repo']} → #{RELEASE_BRANCH} — QA deploy FAILED, retry " \
          "`#{Release::QaDeployCommand.for(qa_app: d['qa_app'], branch: RELEASE_BRANCH, hub_root: HUB_ROOT)}`")
    end
  end
  say("  #{left_reviewed.join(', ')} left `reviewed` — see the ⚠ line for each (no code on `#{ACCEPTED_BRANCH}`: re-review to heal, or `bin/task block` them).") if left_reviewed.any?
  # The Steffon handoff exists only on QA-green — a NOT-green prepare hands off to
  # NOBODY (the step-8 warning already said: re-run prepare once QA boots).
  if qa_green && gauntlet_red
    # Assembled on QA, but the devnet gauntlet is not green on the record: no handoff.
    say("")
    say("  The devnet gauntlet is not green on the record (see the ✗ above): NO handoff to Steffon; " \
        "prepare exits #{Release::Cli::PREPARE_GAUNTLET_RED_EXIT}.")
  elsif qa_green
    say("")
    say("  Review the QA app(s) above, then hand off to Steffon: `bin/release ship`.")
  end
  # Drop the assembler claim (clean completion, whether or not QA went green) so the
  # next conductor can pick this release up immediately; a crash self-heals via the
  # lease TTL. Best-effort — see release_conductor_claim!.
  release_conductor_claim!
  close_role_span(if !qa_green then "prepared #{rel_slug} — QA not green, members stay reviewed"
                  elsif gauntlet_red then "assembled #{rel_slug} → QA — devnet gauntlet red"
                  else "assembled #{rel_slug} → QA"
                  end)
  return :qa_not_green unless qa_green

  gauntlet_red ? :gauntlet_red : :assembled
rescue SystemExit
  # G3 close-fail wrapper: an abort INSIDE the gate window (a red pre_qa_gate,
  # a QA-deploy/checkout abort, a post-deploy hook failure) IS the gate failing —
  # close the attempt `failed` with whatever SOPs were collected. record_gate_close
  # is itself best-effort (it can never raise), and the `raise` below ALWAYS
  # re-raises: the gate write must never mask the abort.
  record_gate_close(rel_slug, "g3_candidate", false, metadata: { "aborted" => true }) if g3_gate == :open
  # A red read by the gem CI gate or the pre-publish gate, before G3 opened.
  record_held_ci_sops!(rel_slug) unless g3_gate == :open
  # Drop the assembler claim on an aborted prepare too (best-effort): a re-run is
  # same-instance and simply re-acquires (renews), so freeing it now — rather than
  # waiting out the TTL — lets a different conductor take over sooner if this session
  # is truly done. A stand-down abort never acquired, so this is a no-op there.
  release_conductor_claim!
  # An abort mid-prepare closes the Steffon activity with the abort outcome
  # (best-effort) before re-raising, so the heartbeat activity resolves instead of
  # hanging open.
  close_role_span("prepare aborted before QA-green") if avi_span
  # WHAT IS ALREADY IRREVERSIBLE — the prepare-side twin of the ship's
  # "Already live this run" (@ship_live). By the time a mid-sweep abort fires, the
  # batch accepted→release PRs may be merged, earlier repos may have merged their
  # merge-forward onto origin/release, gem CANDIDATES may be published to RubyGems
  # (prereleases; no final version is pushed here), and consumer lock bumps may be
  # committed onto origin/release. Without this the abort message
  # is the operator's last word, and a message that says "nothing was committed"
  # invites a "just reset release" cleanup that would drop the batch merge and
  # strand a published gem. Ship prints this and prepare did not; now both do.
  if @prepare_live&.any?
    warn("")
    warn("✗ Prepare ABORTED partway — these are ALREADY DONE and are NOT undone by the abort:")
    @prepare_live.each { |line| warn("    ✓ #{line}") }
    warn("  Re-run `bin/release prepare` to resume: a published candidate is reused, merges are idempotent,")
    warn("  and an already-correct lock commits nothing. Do NOT reset `release` to undo them.")
  end
  raise
ensure
  # A raw StandardError (not a SystemExit) raised after the assembler claim was
  # acquired would escape BOTH the success path and the rescue-SystemExit arm above with
  # the agent-anchored renewer still holding the claim. The ensure frees it on EVERY
  # exit — idempotent with the releases above (a no-op once nothing is held), matching
  # finalize's begin/ensure posture. Crash/SIGKILL still relies on the TTL.
  release_conductor_claim!
  # The LOCAL presence claim closes exactly where the BOARD claim does. THIS IS AN
  # OPTIMIZATION, NOT THE CORRECTNESS STORY: a SIGKILLed conductor runs no ensure and
  # leaves its claim file behind ON PURPOSE, and the reader grades it a corpse against the
  # process table on the very next read — no timeout to elapse, no renewal to miss, so the
  # wedge window is ZERO rather than one TTL. Clearing here just keeps the report tidy.
  ReleasePresence.close!
end

# --- eject (block-on-regression) ---------------------------------------------
# Pull ONE offending task off the release candidate — the pre-QA gate (or QA
# itself) caught a regression it owns. The record side
# (Release::Conductor.eject!) detaches it (release_slug + merged cleared) and
# blocks it for rework with the feedback as a qa_feedback note; the REST of the
# RC rides on untouched. The git side stays with the operator (printed guidance):
# revert the member's merge commit on `release` — never a force-push — then
# re-run `bin/release prepare`.
def eject
  feedback = opt_value("--feedback")
  slug = Release::Cli.positional_slugs(ARGV).first
  abort!("usage: bin/release eject <task-slug> [--feedback \"…\"]") unless slug

  say("Eject #{slug} from the release train#{PROD ? ' (PROD board)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  # Resolve the ACTIVE release with a MINIMAL, STABLE read (just slug/state) so we can
  # claim its assembler lane BEFORE the membership mutation. A read — runs even under
  # --dry-run.
  step("record (read-only): resolve the active release for the assembler claim")
  active = conductor(
    "r = #{rel_current}; puts((r ? { slug: r.slug, state: r.state } : {}).to_json)",
    read_only: true
  )

  # ASSEMBLER CLAIM — eject! MUTATES release-candidate membership (release_slug + `merged`
  # cleared: a member is detached off the RC), the SAME assembler-lane write `prepare`/`merge`
  # guard. A concurrent eject DURING a `prepare` sweep would race that membership write, so
  # take the SAME per-release `assembler` claim first: the active release's real slug when one
  # exists (contending with prepare/merge's active-path claim), else the `__forming__`
  # sentinel (a fresh-create prepare's guard). A live DIFFERENT holder stands us down
  # (acquire_conductor_claim! aborts). eject is a discrete op (like merge/finalize), so the
  # begin/ensure frees the claim on EVERY exit. Inert under --dry-run (conductor_claim no-ops).
  assembler_slug = (active && active["slug"]).to_s.strip
  assembler_slug = forming_slug if assembler_slug.empty?
  acquire_conductor_claim!("assembler", assembler_slug)
  begin
    # Free-text feedback is safe to embed via .inspect: the whole snippet rides
    # `heroku run` as a url-safe Base64 blob (conductor_payload), so quotes/parens
    # survive the remote re-quoting intact.
    feedback_ruby = feedback.to_s.empty? ? "nil" : feedback.inspect
    step("record: Release::Conductor.eject!(#{slug}) — detach + block for rework")
    result = conductor(
      "t = Task.find_by!(slug: #{slug.inspect}); " \
      "Release::Conductor.eject!(t, feedback: #{feedback_ruby}); " \
      "puts({ slug: t.slug, stage: t.reload.stage, merged: t.merged }.to_json)"
    )
    say("  #{slug} → blocked (rework)#{feedback ? ' — feedback noted' : ''}") unless DRY || result.empty?

    say("")
    say("Now unwind its code from the branch (the record is detached; git is yours):")
    say("  1. find its merge commit:  git log origin/#{RELEASE_BRANCH} --oneline --merges | head")
    say("  2. revert it (never force-push): git revert -m 1 <merge-sha> && git push origin #{RELEASE_BRANCH}")
    say("  3. re-run `bin/release prepare` — the sweep self-heals and the REST of the RC rides on.")
  ensure
    release_conductor_claim!
  end
end

# --- ship (multi-repo, producer-first) -------------------------------------
# "Run Deployment": promote the assembled RC to production across EVERY member
# repo in a producer-first, hub-before-satellites loop —
#   gems (publish to RubyGems) → auto-re-pin consumers → hub app → satellites.
# It ships the QA-FROZEN SHA per repo (the commit QA deployed, from
# release.metadata["qa_shas"]) — NOT origin/release HEAD — so a PR merged after
# `prepare` can never ride out un-QA'd. ONE confirm authorizes the whole train
# (turf included; its own bin/deploy keeps smoke + rollback), so there is no
# per-satellite re-prompt. Partial-ship: abort on the first failure; ship!/notes
# run LAST so a partial leaves the record `assembled` (recoverable) and a re-run
# is idempotent (published gems skip, ff no-ops, re-pins are idempotent).
#
# bin/release does only git/gh/gem/bundle I/O here; the string/version/ordering
# DECISIONS live in the unit-tested Release::ShipSequence (+ GemfileRepin).

# --- the clean-LADDER GUARD (`deploy-with-task` runs this FIRST) ------------
# `bin/release status` reports whether the whole `accepted → release → main`
# ladder is clean — i.e. whether the only thing an expedite would carry to prod
# is ONE named task, or whether OTHER work is already parked on a rung beneath
# it. Avi's `deploy-with-task` act runs `bin/release status --clean-only --task
# <slug>`; `--clean-only` turns the report into a GATE — it exits nonzero
# (aborting the expedite) on a dirty ladder, after printing the refusal + the
# `full-cycle` offer. `--task` names the expedited task so the guard does not
# refuse on the operator's OWN work when the act is re-run after review already
# merged it onto `accepted`.
#
# BOTH rungs, because the expedite walks both: the sweep promotes ALL of
# `accepted` onto `release`, and the ship fast-forwards `release → main`.
# Reading only the release rung is what let a reviewed-but-unswept task ride to
# production with the guard fully green. The pure verdict + message live in
# Release::CleanCheck; this owns only the live reads.
# `bin/release status`: the ladder verdict, then three display-only reads that
# never fail it: program drift, the upgrade reserve, and burned gem versions.
def status
  clean_only = Release::Cli.take_flag(ARGV, "--clean-only")
  expedited  = opt_value("--task").to_s.strip

  say("Release status#{PROD ? ' (PROD board)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  verdict = ladder_clean_verdict(expedited: expedited, report_release: true, lock_only_clean: true)
  say("")
  say(verdict["message"])
  lock_only_status_report(verdict)
  program_drift_report
  burned_gems_report
  engine_lag_report

  # --clean-only is the GATE: a dirty ladder aborts the expedite (non-zero exit)
  # so `deploy-with-task` refuses instead of dragging the pending work to prod.
  # A --dry-run previews the verdict without aborting (nothing is executed).
  if clean_only && !verdict["clean"] && !DRY
    abort!("the `accepted → release → main` ladder is not clean — `deploy-with-task` refused " \
           "(ship the whole release with the `full-cycle` launcher)")
  end
end

# LOCK-ONLY APPS — the rungs the ladder counted clean because they carry only the
# release tooling's lock bumps, and every lock-only drop on the current and the
# last shipped release (review of release-ships-lock-only-consumers). Display only.
def lock_only_status_report(verdict)
  rungs = Array(verdict["lock_only_rungs"])
  drops = Release::LockOnlyConsumers.drop_status_lines(verdict["lock_only_dropped"])
  return if rungs.empty? && drops.empty?

  say("")
  say("Lock-only apps (lock bumps only; a full `#{RELEASE_SELF_CMD} prepare` carries them with no card):")
  rungs.each do |row|
    say("  #{row['repo']}: `#{row['rung']}` carries #{row['ahead']} lock bump commit(s) only — not counted against the ladder")
  end
  drops.each { |line| say("  #{line}") }
end

# PROGRAM DRIFT — the release lane ships apps, never on-chain programs, so status also
# says whether each cluster runs the program version its source branch carries, and
# names the upgrade card that owns a gap (bin/lib/program_drift.rb). Display only: it
# never fails status or the --clean-only gate, because a program upgrade rides its own
# cards and SOP (program-upgrade), not this release. It stays fast: the RPC reads are
# time-boxed, the clusters read in parallel, and a complete read is cached ten
# minutes. Anything it could not read prints as "cannot confirm", never as current.
def program_drift_report(readings: nil, lookup: nil)
  readings ||= ProgramDrift.readings(cache: ProgramDrift.default_cache_path)
  ProgramDrift.attach_cards(readings, lookup || ProgramDrift.board_lookup)
  say("")
  say("Programs (on-chain; upgrades ride the program-upgrade SOP, not this release):")
  ProgramDrift.lines(readings).each { |line| say("  #{line}") }
  program_reserve_report
rescue StandardError => e
  say("")
  say("  PROGRAM DRIFT: cannot confirm any program's deployed version — the check failed (#{e.class}: #{e.message})")
end

# The upgrade reserve under the same heading: UPGRADE RESERVE SHORT when the account
# that floats each upgrade (turf-vault mainnet: the Squad vault) holds less than the
# next upgrade's float, LOW below the SOP's minimum. Display only, like the drift
# lines, and its own rescue: a reserve read that fails never hides the drift lines.
def program_reserve_report(reserves: nil)
  reserves ||= ProgramDrift.reserve_readings(cache: ProgramDrift.default_reserve_cache_path)
  ProgramDrift.reserve_lines(reserves).each { |line| say("  #{line}") }
rescue StandardError => e
  say("  UPGRADE RESERVE: cannot confirm — the check failed (#{e.class}: #{e.message})")
end

# BURNED GEM VERSIONS — the finals a prepare published that no release shipped,
# recorded as `burned-v<x.y.z>` tags (record_burned_finals!). Display only, like
# the drift lines: it never fails status or the --clean-only gate. READ-ONLY: it
# asks origin with `git ls-remote` (no fetch, so no local ref moves) and falls
# back to the clone's own tags, labelled as such, when origin does not answer.
def burned_gems_report(reads: nil)
  reads ||= RELEASE_REPOS.fetch("gems", {}).keys.to_h { |gem_name| [gem_name, burned_gem_read(gem_name)] }
  say("")
  say("Burned gem versions (published at a prepare, never shipped):")
  Release::GemFlow.burned_status_lines(reads).each { |line| say("  #{line}") }
rescue StandardError => e
  say("  BURNED GEM VERSIONS: cannot confirm — the check failed (#{e.class}: #{e.message})")
end

# ENGINE LAG — every live engine app whose PRODUCTION (`origin/main`) locks
# studio-engine a minor or more behind the last shipped engine (studio-engine's
# `origin/main` version). commercial-welding sat on 0.135.2 and alex-build on
# 0.137.0 while the release shipped 0.141.1, and no status line said so
# (task release-ships-lock-only-consumers). Display only, like the drift lines: it
# never fails status or the --clean-only gate. It reads the refs the ladder read
# above just fetched, and fetches nothing itself. `reads` is the test seam:
# { reference:, live: { repo => version }, accepted: { repo => version } }.
ENGINE_GEM = "studio-engine"

def engine_lag_report(reads: nil)
  reads ||= engine_lag_reads
  say("")
  say("Engine lag (production behind the last shipped #{ENGINE_GEM} by a minor or more):")
  Release::LockOnlyConsumers.status_lines(gem_name: ENGINE_GEM, reference: reads[:reference],
                                          live_locks: reads[:live], accepted_locks: reads[:accepted])
                            .each { |line| say("  #{line}") }
rescue StandardError => e
  say("  ENGINE LAG: cannot confirm — the check failed (#{e.class}: #{e.message})")
end

def engine_lag_reads
  apps = Release::EngineConsumers.all(RELEASE_REPOS, AppCatalog.apps)
  locked = lambda do |repo, ref|
    path = repo_path(repo)
    next nil unless Dir.exist?(path)

    lock, ok = git_capture("-C", path, "show", "#{ref}:Gemfile.lock")
    ok ? Release::ShipSequence.locked_version(lock, ENGINE_GEM) : nil
  end
  {
    reference: gem_version_from_ref(ENGINE_GEM, "origin/main"),
    live: apps.to_h { |repo| [repo, locked.call(repo, "origin/main")] },
    accepted: apps.to_h { |repo| [repo, locked.call(repo, "origin/#{ACCEPTED_BRANCH}")] }
  }
end

# One gem's burned set for status: origin first, then the local tags.
def burned_gem_read(gem_name)
  path = repo_path(gem_name)
  return { source: :unreadable } unless Dir.exist?(path)

  out, ok = git_capture("-C", path, "ls-remote", "--tags", "origin", "refs/tags/#{Release::GemFlow::BURNED_TAG_PREFIX}*")
  return { source: :origin, versions: Release::GemFlow.burned_versions_from_ls_remote(out) } if ok

  out, ok = git_capture("-C", path, "tag", "--list", "#{Release::GemFlow::BURNED_TAG_PREFIX}*")
  ok ? { source: :local, versions: Release::GemFlow.burned_versions(out) } : { source: :unreadable }
end

# Gather BOTH clean-ladder signals on BOTH rungs and return the CleanCheck
# verdict. Split out of `status` because it is consulted at TWO moments, and the
# second one is the one that actually protects production:
#   * `status --clean-only` at the START of `deploy-with-task` (is it safe to
#     begin?), and
#   * `prepare --expedite` immediately BEFORE the promote (is it STILL safe?).
# The gap between them is 15-25 minutes of review and CI, and `bin/review-autopilot`
# can land another task on `accepted` inside it. A guard consulted only at the
# start would be answering a question about a world that has since changed, so
# the same verdict has to be re-derivable in one call at the mutating seam.
#
# `expedited` is the slug the act is expediting (from `--task`), excluded from
# the accepted rung's board signal — see Release::CleanCheck for what that
# exclusion does and does not prove.
# PURE. The repos whose `accepted` verdict is an ASSERTED failure, out of the probe
# Ci::BranchGate returns.
#
# ONLY :red and :conflicted count. :pending and :none are deliberately NOT failures
# here — a sweep routinely races a run it can wait for, or credit downstream at the
# pre-QA gate, and refusing on "no verdict yet" would wedge the release lane for a
# fact nobody asserted. That is the same rule the review gate-zero uses for base
# drift: refuse on an asserted problem, never on an absent reassurance.
#
# An unrecognised state is treated as NOT-red on purpose. This guard's job is to stop
# a KNOWN-broken tree; inventing a refusal from a state it cannot classify would make
# every future CiStatus state a release outage until somebody taught this line about
# it. The pre-QA gate downstream still fails closed on anything it cannot credit.
def red_accepted_repos(verdicts)
  (verdicts || {}).select { |_repo, v| %w[red conflicted].include?(v.to_h[:state].to_s) }
end

# The refusal itself: one board read over the repos about to be promoted, then abort
# if any carries an asserted failure. The I/O lives here and the DECISION lives in
# red_accepted_repos above, so the rule stays pure and unit-testable while this half
# stays a thin shell around a conductor call.
#
# Called from inside promote_accepted_to_release!, never from a call site — see the
# comment there for why that placement is the point.
def refuse_red_accepted!(repos)
  return if repos.empty?

  step("guard: `accepted` must not be RED in any repo this promote carries")
  # ci_verdict, NOT a board read. Every other CI gate in this file asks GitHub about a
  # SHA directly (the pre-QA gate, the credit probe), and it matters here for a reason
  # the tests caught: a conductor call is a PROD BOARD CONNECTION, and the merge flow
  # asserts it resolves in exactly ONE read. Adding a second round-trip to every
  # promote spends the board's connection budget — the same budget a heavy fan-out
  # once exhausted — to learn something GitHub will answer for free. It also inherits
  # the RELEASE_CI_STATUS injection seam, so the meta-tests never touch the network.
  verdicts = repos.to_h do |repo|
    # The swept SHA's verdict (swept_ref): that is the commit the promote lands.
    sha, ok = sh("git", "-C", repo_path(repo), "rev-parse", swept_ref(repo), capture: true)
    [repo, ok ? ci_verdict(repo, sha.to_s.strip) : { state: :unverified }]
  end
  red = red_accepted_repos(verdicts)
  if red.any?
    named = red.map { |repo, v| "#{repo} (#{v[:state]})" }.join(", ")
    abort!("promote refused — `accepted` CI is RED in #{named}. That branch is the candidate this sweep " \
           "would promote onto `release`, so promoting now ships a tree GitHub has already told us is " \
           "broken, and the failure would resurface at the pre-QA gate after the promote — where fixing " \
           "it means unwinding a release instead of a branch. NOTHING was promoted, recorded or deployed. " \
           "Fix forward on `accepted` (or revert the offending merge), let CI go green, then re-run " \
           "`bin/release prepare` — it resumes. A repo whose verdict is PENDING or absent does not block " \
           "here: only an asserted failure does.")
  end
  say("  ✓ `accepted` carries no RED verdict in #{repos.join(', ')}")
end

# Every workflow file a repo ships ON THE BRANCH BEING PROMOTED, as
# { path => yaml_text }. nil (not {}) when the tree could not be read at all, so the
# caller can tell "no workflows" from "no answer" — collapsing those is the same shape
# of bug as the silence this guard exists to remove.
#
# Read from `origin/accepted`, never the working tree. GitHub evaluates the workflow
# file AS IT EXISTS ON THE PUSHED REF, so that ref IS the question; the sibling's
# working tree is whatever branch that checkout happens to sit on, and an agent editing
# ci.yml on a feature branch three repos away must not decide a promote.
def accepted_workflow_sources(repo)
  path = repo_path(repo)
  return nil unless Dir.exist?(path)
  # No `.git` means this is not a checkout we can resolve a ref in — an UNREAD repo,
  # not a finding. File.exist? rather than Dir.exist? on purpose: a git worktree's
  # `.git` is a FILE, and treating a worktree as unreadable would be its own blindness.
  #
  # This does NOT soften the guard where it matters. A real checkout that has DELETED
  # its suite workflow still answers the ls-tree with an empty listing, and an empty
  # listing IS blind — the repo is named. Only "we cannot read the tree at all" is
  # tolerated here.
  return nil unless File.exist?(File.join(path, ".git"))

  # The swept SHA (swept_ref) when prepare pinned one: the tree the promote lands.
  ref = swept_ref(repo)
  listing, ok = sh("git", "-C", path, "ls-tree", "--name-only",
                   ref, ".github/workflows/", capture: true)
  return nil unless ok

  listing.to_s.lines.map(&:strip).reject(&:empty?)
         .select { |file| file.end_with?(".yml", ".yaml") }
         .to_h do |file|
           content, cok = sh("git", "-C", path, "show", "#{ref}:#{file}", capture: true)
           [file, cok ? content.to_s : ""]
         end
end

# THE SECOND HALF OF THE GUARD ABOVE — "was that verdict even POSSIBLE?"
#
# refuse_red_accepted! refuses on an ASSERTED failure and, correctly, on nothing else.
# But a repo whose suite workflow never builds `accepted` produces no runs at all, so
# its verdict is absent, absent does not refuse, and the guard's success line named it
# as though it had been checked. Measured 2026-08-18: three of the four swept repos
# were in exactly that state, and the guard had passed over all three in the release
# that shipped the day before. A guard that covers a quarter of the fleet while
# reporting on all of it is worse than no guard — it manufactures the confidence.
#
# THIS ONE REFUSES, and the asymmetry with the wedge-guards above is deliberate. Those
# tolerate `pending`/`none` because a MISSING verdict is usually a race — wait a minute
# and it resolves. This is not a race: a trigger list either names the branch or it does
# not, the answer is identical on every re-run, and the fix is one line in one file. So
# refusing here can never wedge the lane on timing, and passing here would ship a
# release whose candidate rung nothing ever built.
#
# UNREADABLE ≠ BLIND. A repo whose tree could not be read is REPORTED and does not
# refuse, mirroring `:unverified` above: a failed read is not a finding, and turning an
# I/O hiccup into a release outage is its own false alarm.
def refuse_blind_accepted!(repos)
  # A repo flagged `accepted_trigger_lint: true` holds this rule in its own CI, so it
  # is not read here. The refusal runs for every unflagged repo.
  linted, repos = repos.partition { |repo| Release::AcceptedCertification.trigger_linted?(repo, RELEASE_REPOS) }
  say("  · `accepted` trigger held by the repo's own CI lint in #{linted.join(', ')}") if linted.any?
  return if repos.empty?

  step("guard: every repo this promote carries must be ABLE to certify `accepted`")
  sources    = {}
  unreadable = []
  repos.each do |repo|
    files = accepted_workflow_sources(repo)
    files.nil? ? unreadable << repo : sources[repo] = files
  end

  say("  … could not read .github/workflows on origin/#{ACCEPTED_BRANCH} in " \
      "#{unreadable.join(', ')} — reported, not refused (an unread repo is not a finding)") if unreadable.any?

  blind = Release::AcceptedCertification.blind(sources, RELEASE_REPOS)
  if blind.any?
    named = blind.map do |repo|
      "#{repo} (suite workflow #{Release::AcceptedCertification.workflow_for(repo, RELEASE_REPOS).inspect})"
    end.join(", ")
    abort!("promote refused — #{named} cannot certify `accepted`. That repo's declared suite workflow has " \
           "no push trigger for `accepted` on origin/#{ACCEPTED_BRANCH}, so GitHub never builds the rung " \
           "this sweep is about to promote: the RED guard above passed over it without ever having been " \
           "capable of failing, and every task in it would ride to `release` uncertified. NOTHING was " \
           "promoted, recorded or deployed. Fix it by adding `accepted` to that workflow's " \
           "`on.push.branches` (mcritchie-studio's .github/workflows/ci.yml is the reference, and its " \
           "comment explains why there is deliberately NO concurrency block), merge that onto `accepted`, " \
           "then re-run `bin/release prepare` — it resumes.")
  end
  say("  ✓ `accepted` is built by the declared suite workflow in #{sources.keys.join(', ')}")
end

# lock_only_clean: true (status and the expedite pre-check) counts a rung whose
# commits are ALL release-tooling lock bumps (Release::LockOnlyConsumers) as clean,
# and names it apart: a full `prepare` carries such an app with no card, so it is
# not other work an expedite would drag along (review of
# release-ships-lock-only-consumers). The prepare's own coverage guard reads every
# commit, as before.
def ladder_clean_verdict(expedited: nil, report_release: false, lock_only_clean: false)
  # 1. Board signal, BOTH rungs, in ONE conductor call (read-only, runs even in
  #    --dry-run; a read mutates nothing, and one call keeps the prod board's
  #    connection budget intact):
  #      pending  — code already ON `release`, not shipped: `assembled` (QA-green,
  #                 waiting on Avi) plus `reviewed` with merged:"release" (swept,
  #                 QA in flight). The ff to `main` would carry these.
  #      accepted — `reviewed` with merged:"accepted": code on `accepted`, not yet
  #                 swept. The PROMOTE would carry these onto `release`, and the
  #                 ff from there to `main`. This is the rung the guard used to be
  #                 blind to.
  #    Deliberately UNSCOPED by repo: `prepare` run bare sweeps every `reviewed`
  #    task and derives its promote repos from them, so other-REPO parked work
  #    rides out too — a per-repo git read alone would never see it.
  #    `lane` rides the same call: the release lane in the Next Release card's own
  #    sentences (Release::LaneLease): who is assembling, who is shipping, what the
  #    production grant covers. A board that predates the module answers nil and
  #    the report prints no lane. The lane is display only: a failure inside its
  #    read answers one "lane: unavailable" line, so it never fails this call,
  #    which `prepare` also makes.
  step("read (read-only): tasks riding `release` + tasks parked on `accepted` + Release.current")
  board = conductor(
    "pending = Task.where(stage: 'assembled').or(Task.where(stage: 'reviewed', merged: 'release'))" \
    ".order(:position).map { |t| { slug: t.slug, title: t.title } }; " \
    "accepted = Task.where(stage: 'reviewed', merged: 'accepted')" \
    ".order(:position).map { |t| { slug: t.slug, title: t.title } }; " \
    "r = #{rel_current}; " \
    "lane = begin; defined?(Release::LaneLease) ? Release::LaneLease.status_lines(r) : nil; " \
    "rescue StandardError => e; ['lane: unavailable (' + e.class.name + ')']; end; " \
    "#{report_release ? lock_only_drops_ruby : 'drops = []; '}" \
    "puts({ pending: pending, accepted: accepted, lane: lane, lock_only_dropped: drops, " \
    "release: (r ? { slug: r.slug, state: r.state } : nil) }.to_json)",
    read_only: true
  )
  pending  = board["pending"] || []
  accepted = board["accepted"] || []
  if report_release
    rel = board["release"]
    say("  current release: #{rel ? "#{rel['slug']} (#{rel['state']})" : 'none active'}") if rel || !DRY
    Array(board["lane"]).each { |line| say("    #{line}") }
  end

  # 2. Git signal, BOTH rungs, from ONE fetch per repo. Skipped under --dry-run
  #    (fetches touch the network); the board signal alone drives the previewed
  #    verdict then.
  git = ladder_ahead_states(lock_only_clean: lock_only_clean)

  Release::CleanCheck.evaluate(
    pending_tasks: pending,
    repo_states: git["release"],
    accepted_tasks: accepted,
    accepted_states: git["accepted"],
    unreadable_repos: git["unreadable"],
    # The scope the git read was asked to cover. Without it the verdict can only
    # see absences something recorded, and a skipped repo records none.
    expected_repos: git["expected"],
    expedited: expedited
  ).merge("lock_only_rungs" => git["lock_only"] || [], "lock_only_dropped" => board["lock_only_dropped"] || [])
end

# The board read of the lock-only drops on the current and the last shipped
# release, for `status` (Release::LockOnlyConsumers.drop_status_lines). A board
# that predates the module, or a failed read, answers none: display only.
def lock_only_drops_ruby
  "drops = begin; defined?(Release::LockOnlyConsumers) ? [r, #{rel_last_shipped}].compact.uniq.map { |x| " \
    "{ slug: x.slug, dropped: Release::LockOnlyConsumers.dropped(x.metadata || {}) } }" \
    ".reject { |x| x[:dropped].empty? } : []; rescue StandardError; []; end; "
end

# The git signal for the clean check, BOTH rungs, from ONE fetch per repo:
#   "release"  — commits origin/release is ahead of origin/main (0 ⇒ release == main)
#   "accepted" — commits origin/accepted is ahead of origin/release (0 ⇒ accepted == release)
#   "unreadable" — [{ "repo" =>, "rung" => }] for a count that could NOT be read
# ONE fetch is load-bearing, not just cheaper: both rungs are then measured
# against the SAME remote snapshot, so a disagreement between the board and git
# signals is real rather than an artifact of two fetches straddling a push.
#
# Every repo is reported at ahead == 0 too, because an EMPTY list is how the
# caller learns the read did not run at all (--dry-run) — filtering to the
# positive counts happens in Release::CleanCheck. A failed rev-list is recorded
# as unreadable rather than skipped: a read that failed is not a read that came
# back clean, and silently dropping the repo is the same shape of bug as never
# reading the rung. `release_repo_slugs` is already three-rung-only, so every
# repo it yields is declared to HAVE both branches.
#
# TWO CALLERS, one implementation — deliberately. The clean-ladder guard reads
# the WHOLE ecosystem ("is it safe to expedite?"); prepare's stale-tree gate
# reads ONE candidate's deploy plan ("does the tree I am about to deploy carry
# `accepted`?"). Same rungs, same fail-closed rule, so they share this reader
# instead of each growing their own rev-list — a second implementation of the
# same comparison is how the two would drift.
#   repos:            which repos to measure (default: every three-rung repo).
#   require_checkout: what a MISSING sibling checkout means. The ecosystem guard
#     SKIPS one (false) — a repo nobody cloned is not evidence of pending work.
#     The deploy-plan gate cannot afford that (true): a repo it is about to
#     DEPLOY whose rung it could not measure is unverified, and unverified is
#     stale, so it lands in `unreadable` and refuses.
#
# AND IT REPORTS ITS OWN SCOPE back as "expected". A SKIPPED repo (the `false`
# case above) leaves NO trace: no state row on either rung and no `unreadable`
# row, so a reader comparing those two lists cannot tell a repo that came back
# level from a repo nobody opened. Release::CleanCheck graded that silence
# `:complete` and went on to state that the operator's code "may ALREADY BE IN
# PRODUCTION" over a ladder holding an unread repo. Handing back the list this
# loop actually iterated is what lets the verdict measure what it covered
# against what it was asked to cover — and it is derived HERE, from the same
# `repos`, so the scope and the reading cannot drift apart.
# This is the I/O seam the tests stub, the way they stub `conductor`.
def ladder_ahead_states(repos: release_repo_slugs, require_checkout: false, lock_only_clean: false)
  # --dry-run takes no fetch, so nothing was expected OR read: an empty scope is
  # what keeps CleanCheck grading it `:unmeasured` rather than partial.
  return { "release" => [], "accepted" => [], "unreadable" => [], "expected" => [], "lock_only" => [] } if DRY

  release_states = []
  accepted_states = []
  unreadable = []
  lock_only = []

  repos.each do |repo|
    path = repo_path(repo)
    unless Dir.exist?(path)
      next unless require_checkout

      unreadable << { "repo" => repo, "rung" => "#{ACCEPTED_BRANCH} (no checkout at #{path})" }
      next
    end

    sh("git", "-C", path, "fetch", "origin", "--quiet")
    rel = rung_ahead(path, "origin/main", "origin/#{RELEASE_BRANCH}")
    # Inside prepare the `accepted` side is the swept pin (swept_ref): commits merged
    # after the sweep are the next release's, not work this one left behind. Every
    # other caller (status, the expedite pre-check) has no pin and reads the branch.
    acc = rung_ahead(path, "origin/#{RELEASE_BRANCH}", swept_ref(repo))
    if lock_only_clean
      rel = lock_only_rung(path, repo, RELEASE_BRANCH, "origin/main", "origin/#{RELEASE_BRANCH}", rel, lock_only)
      acc = lock_only_rung(path, repo, ACCEPTED_BRANCH, "origin/#{RELEASE_BRANCH}", swept_ref(repo), acc, lock_only)
    end
    rel.nil? ? unreadable << { "repo" => repo, "rung" => RELEASE_BRANCH }
             : release_states << { "repo" => repo, "ahead" => rel }
    acc.nil? ? unreadable << { "repo" => repo, "rung" => ACCEPTED_BRANCH }
             : accepted_states << { "repo" => repo, "ahead" => acc }
  end

  { "release" => release_states, "accepted" => accepted_states, "unreadable" => unreadable,
    "expected" => Array(repos).map(&:to_s), "lock_only" => lock_only }
end

# One rung's count, with a range of release-tooling lock bumps ONLY read as 0 and
# noted in `found` ({ "repo", "rung", "ahead" }). A nil (unread) or 0 count, or a
# range whose log cannot be read, is returned as it came.
def lock_only_rung(path, repo, rung, base, head, ahead, found)
  return ahead if ahead.nil? || ahead.zero?

  log, ok = git_capture("-C", path, "log", "--format=#{Release::LockOnlyConsumers::LOG_FORMAT}", "--name-only",
                        "#{base}..#{head}")
  return ahead unless ok && Release::LockOnlyConsumers.lock_only?(Release::LockOnlyConsumers.parse_log(log))

  found << { "repo" => repo, "rung" => rung, "ahead" => ahead }
  0
end

# Commits `head` is ahead of `base` in a checkout, or nil when the count could
# not be read (a missing ref, a failed rev-list). nil is the FAILURE signal the
# caller records as unreadable — never a 0.
def rung_ahead(path, base, head)
  out, ok = sh("git", "-C", path, "rev-list", "--count", "#{base}..#{head}", capture: true)
  ok ? out.strip.to_i : nil
end

# The COMMITS behind a positive `rung_ahead` — newest first — for the stale-tree
# refusal. `rung_ahead` answers "how many", which is enough to REFUSE but not
# enough to ACT on: a refusal that says "1 commit behind" makes the operator go
# look it up, and the tool already knows. Only ever called on the failure path
# (a repo the gate is about to refuse), so the happy path pays nothing.
# A failed read degrades to [] — the refusal still stands and simply prints the
# `git log` to run by hand; it must never turn a refusal into a crash.
def rung_stranded_commits(path, base, head, limit: 20)
  out, ok = sh("git", "-C", path, "log", "--format=%h %s", "-n", limit.to_s,
               "#{base}..#{head}", capture: true)
  return [] unless ok

  out.to_s.lines.filter_map do |line|
    sha, subject = line.strip.split(" ", 2)
    next if sha.to_s.empty?

    { "sha" => sha, "subject" => subject.to_s }
  end
end

# prepare's STALE-TREE GATE (step 3b) — the check that makes prepare's own `✓
# Assembled` a true sentence. Runs AFTER the promote and BEFORE the merge-forward,
# the irreversible gem publish, the pre-QA gate, and any QA deploy.
#
# THE DEFECT IT CLOSES: `promote_repos` is derived from BOARD STAMPS (candidates
# stamped merged:"accepted"), so a commit that reached `accepted` with no task
# behind it — a conductor zap, a hand-merge, a review whose stamp never landed —
# is invisible to the promote, which is then SKIPPED for that repo. Every step
# after it still succeeds on the OLD tree and prepare prints `✓ Assembled`.
# Measured live on 2026-08-11: `accepted` ed4d16a, `release` b032e58, one commit
# stranded, QA serving the previous tree, both printed sentences true of a tree
# that did not contain the fix.
#
# WHY IT SITS AFTER THE PROMOTE, NOT BEFORE. Before, it could only re-derive the
# promote's own decision — the proxy. After, it measures what actually LANDED, so
# one check covers every cause at once: a repo the promote never considered, a
# `gh pr merge` that reported success without landing, a stamp nobody wrote, an
# assembled candidate no promote was attempted for. It is also why a normal sweep
# is unaffected: the promote runs first, `accepted` goes level, the gate passes.
# THAT is the resumability half — a genuinely up-to-date candidate (the common
# re-run after an interrupted sweep) measures 0 ahead and rides straight through.
#
# It REFUSES rather than promoting; Release::StaleTreeCheck carries the argument
# and the operator-facing recovery. Fail-closed at a seam where a refusal costs
# nothing: nothing has been published, gated, or deployed, member stages have not
# moved, and a re-run after the hand-landed batch PR resumes cleanly.
# The stage + merged stamp for every task a stranded commit NAMES. Slug recovery
# is pure (Release::MergeSubject reads the branch out of the merge subject), so
# this spends a board read only when at least one commit actually resolves — and
# it is called only from the stale-tree gate, which is already refusing.
#
# A failed read returns {} rather than raising: attribution is a DIAGNOSTIC
# nicety and must never turn a clear refusal into a crash. With {} the abort
# prints exactly what it printed before.
# DERIVED, NOT STAMPED (devops-v3 piece 4a): `merged` is Task#merged_rung — the
# rung GitHub places the PR's merge commit on, falling back to the stamp — and
# `pr_url`/`pr_urls` fill an unrecorded PR from the task branch. Each read is
# guarded by respond_to? because the snippet runs on the DEPLOYED conductor, which
# may predate the derived readers; there it reads the stamps exactly as before.
def stranded_task_index(stranded)
  slugs = Release::MergeSubject.slugs_from_commits(stranded)
  return {} if slugs.empty?

  rows = conductor(
    "slugs = #{slugs.inspect}; " \
    "rows = Task.where(slug: slugs).map { |t| [t.slug, { 'stage' => t.stage, " \
    "'merged' => (t.respond_to?(:merged_rung) ? t.merged_rung : t.merged).to_s }] }.to_h; " \
    "puts({ tasks: rows }.to_json)",
    read_only: true
  )
  rows["tasks"] || {}
# `conductor` fails by calling abort!, which raises SystemExit — NOT a
# StandardError. Rescuing only StandardError here would let a transient prod-board
# blip (the essential-PG too-many-connections shape, 2026-07) replace this gate's
# precise refusal and its recovery commands with "record op failed" and exit 1 —
# the diagnostic eating the diagnosis it exists to produce. record_deploy_intent
# and record_gate_open/close rescue the same pair for the same reason.
rescue SystemExit, StandardError => e
  say("  (attribution unavailable: #{e.message}; the refusal below is unchanged)")
  {}
end

# The app-train prepare's accepted guard (step 4a-train). Reads, for each repo TRAIN
# owns, the commits `accepted` is ahead of `release` by; names the tasks their merge
# subjects carry (one board read); and REFUSES when any of those tasks rides another
# train (Release::Trains.foreign_accepted_work). A repo it cannot read refuses too:
# an app train ships unattended, so an unread `accepted` is not a clean one. A dry
# run takes no fetch, so it says what it would check and moves on.
def refuse_foreign_accepted_work!
  repos = Release::Trains.repos_for(TRAIN, RELEASE_TRAINS) & release_repo_slugs
  return if repos.empty?

  if DRY
    step("guard: would check `#{ACCEPTED_BRANCH}` in #{repos.join(', ')} carries only #{TRAIN}-train work — " \
         "a dry run takes no fetch, so the guard runs live only")
    return
  end

  step("guard: `#{ACCEPTED_BRANCH}` in #{repos.join(', ')} carries only #{TRAIN}-train work (the promote moves all of it)")
  stranded   = {}
  unreadable = []
  repos.each do |repo|
    path = repo_path(repo)
    next unreadable << "#{repo} (no checkout at #{path})" unless Dir.exist?(path)

    _out, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet", capture: true)
    out, ok = sh("git", "-C", path, "log", "--merges", "--format=%h %s",
                 "origin/#{RELEASE_BRANCH}..#{swept_ref(repo)}", capture: true)
    next unreadable << "#{repo} (git read failed)" unless fetched && ok

    stranded[repo] = out.to_s.lines.filter_map do |line|
      sha, subject = line.strip.split(" ", 2)
      { "sha" => sha, "subject" => subject.to_s } unless sha.to_s.empty?
    end
  end
  if unreadable.any?
    abort!("prepare --train #{TRAIN} refused — could not read `#{ACCEPTED_BRANCH}` in #{unreadable.join(', ')}, so " \
           "this train cannot prove it promotes only its own work. NOTHING was promoted, recorded or deployed.")
  end

  slugs = Release::MergeSubject.slugs_from_commits(stranded)
  return say("  ✓ `#{ACCEPTED_BRANCH}` carries no task merge from another train") if slugs.empty?

  board = conductor("slugs = #{slugs.inspect}; " \
                    "puts({ tasks: Task.where(slug: slugs).map { |t| [t.slug, t.release_repos] }.to_h }.to_json)",
                    read_only: true)
  foreign = Release::Trains.foreign_accepted_work(stranded, board["tasks"] || {}, TRAIN, RELEASE_TRAINS)
  if foreign.empty?
    say("  ✓ `#{ACCEPTED_BRANCH}` carries only #{TRAIN}-train task merges (#{slugs.join(', ')})")
    return
  end

  named = foreign.map { |f| "#{f['slug']} (#{f['train']} train, #{f['repo']} #{f['sha']})" }.uniq.join(", ")
  abort!("prepare --train #{TRAIN} refused — `#{ACCEPTED_BRANCH}` carries work from another train: #{named}. The " \
         "promote moves ALL of `#{ACCEPTED_BRANCH}`, so that task's commits would ship on this train, ahead of " \
         "the hub release that publishes its other half. NOTHING was promoted, recorded or deployed. Ship it on " \
         "its own train first (`bin/release prepare` for the hub), then re-run this train.")
end

def verify_release_carries_accepted!(repo_groups, rel_slug, rel_state)
  plan_repos = Array(repo_groups).map { |g| g["repo"].to_s }.reject(&:empty?).uniq
  # A PARKED repo in the deploy plan is REFUSED, not skipped. The sweep holds any
  # task naming one before it is attached (Release::SweepPlan here,
  # Release::Conductor.sweep_candidates + validate_members! on the record side), so
  # reaching this line means a member came in by a door those do not guard. This is
  # the deploy half's entry condition — nothing published, gated or deployed yet —
  # so it is the last cheap place to stop a parked repo being deployed.
  parked = Release::Ladder.parked(RELEASE_REPOS).slice(*plan_repos)
  if parked.any?
    named = parked.map { |repo, ladder| "#{repo} (ladder: #{ladder})" }.join(", ")
    if DRY
      step("verify: would REFUSE — the deploy plan names parked repo(s) #{named}; the conductor sweeps three-rung repos only")
    else
      abort!("parked repo in the deploy plan: #{named} — release #{rel_slug} would deploy a repo the conductor " \
             "does not sweep. Nothing was published, gated, or deployed. Detach the member naming it " \
             "(re-ladder the repo in config/release_repos.yml, or drop it from the task's " \
             "devops.repositories), then re-run `bin/release prepare`.")
    end
  end
  # Only a THREE-RUNG repo has an `accepted` rung it can fall behind, so the git
  # read below is scoped to those.
  scope = plan_repos & release_repo_slugs
  if scope.empty?
    step("verify: no three-rung repo in the deploy plan — no `#{ACCEPTED_BRANCH}` rung to fall behind")
    return
  end
  # WHAT "CARRIES `accepted`" MEANS NOW (task release-pins-swept-sha): `release` must
  # contain the swept pin — the `accepted` SHA this release's sweep read and recorded
  # (swept_ref) — not the live branch head. Work merged after the sweep is the next
  # release's and does not make this tree stale. A repo with NO pin (a release
  # recorded before pins, a repo no member of this run named and no earlier run
  # pinned) keeps the full live check: that is the 2026-08-11 orphan case, and the
  # gate keeps its bite there.
  pins = scope.to_h { |repo| [repo, swept_pin(repo)] }.reject { |_repo, sha| sha.empty? }
  pin_note = pins.empty? ? "" : " (the swept SHA#{pins.size == 1 ? '' : 's'}: " \
                                "#{pins.map { |repo, sha| "#{repo}@#{short(sha)}" }.join(', ')})"
  if DRY
    step("verify: would check `#{RELEASE_BRANCH}` carries `#{ACCEPTED_BRANCH}`#{pin_note} in #{scope.join(', ')} — " \
         "a dry run takes no fetch, so the gate runs live only")
    return
  end

  step("verify: `#{RELEASE_BRANCH}` carries `#{ACCEPTED_BRANCH}`#{pin_note} in #{scope.join(', ')} (post-promote) — " \
       "the candidate must deploy the tree its record describes")
  git   = ladder_ahead_states(repos: scope, require_checkout: true)
  stale = Release::CleanCheck.ahead_repos(git["accepted"])

  # Enrich ONLY the repos already known stale: the commit list and the remote
  # name are for the refusal text, so the happy path never pays for them.
  stranded = stale.to_h do |s|
    [s["repo"], rung_stranded_commits(repo_path(s["repo"]),
                                      "origin/#{RELEASE_BRANCH}", swept_ref(s["repo"]))]
  end
  nwo = stale.to_h { |s| [s["repo"], repo_name_with_owner(s["repo"])] }

  # ATTRIBUTION, fetched LAZILY. The slugs come out of the merge subjects with no
  # I/O at all; only if some resolve do we spend one board read, and only on a
  # path that is already aborting. The happy path pays nothing, exactly like the
  # commit-list enrichment above.
  task_index = stranded_task_index(stranded)

  verdict = Release::StaleTreeCheck.evaluate(
    accepted_states: git["accepted"],
    unreadable_repos: git["unreadable"],
    stranded_commits: stranded,
    repo_nwo: nwo,
    release_slug: rel_slug,
    release_state: rel_state,
    task_index: task_index,
    pinned_shas: pins
  )
  if verdict["fresh"]
    say(verdict["message"])
    # The newcomers, named so nobody reads them as stranded: they wait.
    post_sweep_counts(pins.keys).each do |repo, n|
      say("  ↷ #{repo}: #{n} commit#{n == 1 ? '' : 's'} reached `#{ACCEPTED_BRANCH}` after the sweep " \
          "pinned #{short(pins[repo])} — not on this release; the next release sweeps #{n == 1 ? 'it' : 'them'}.")
    end
    return
  end

  say("")
  say(verdict["message"])
  behind = (verdict["stale_repos"].map { |s| s["repo"] } +
            verdict["unreadable_repos"].map { |u| u["repo"] }).uniq.join(", ")
  swept_clause = pins.empty? ? "" : "work this release SWEPT is missing from it, so "
  abort!("stale tree: `#{RELEASE_BRANCH}` does not carry `#{ACCEPTED_BRANCH}`#{pin_note} in #{behind} — " \
         "#{swept_clause}prepare REFUSED " \
         "rather than deploying and reporting `✓ Assembled` over a tree missing that work. Nothing was " \
         "published, gated, or deployed. Land the stranded work as shown above, then re-run `bin/release prepare`.")
end

SHORT = 7
def short(sha) = sha.to_s.empty? ? "(frozen)" : sha.to_s[0, SHORT]

# A git read that runs EVEN in dry-run (a read mutates nothing) — mirrors how
# `conductor(read_only:)` lets a dry-run preview real state. Returns [out, ok?].
def git_capture(*args)
  out, status = bounded_capture2e("git", *args)
  [out, status.success?]
end

def gem_meta_for(repo) = RELEASE_REPOS.dig("gems", repo) || {}
def app_meta_for(repo) = RELEASE_REPOS.dig("apps", repo) || {}

# A gem is SELF-GATED when the registry gives it its own pre-publish gate
# (a non-empty `release_check`): its own suite IS the release-candidate verdict,
# so it can be its OWN release candidate with no consuming app to QA it through.
# Mirrors Release::Repos.self_gated_gem? on the RECORD side — bin/release reads
# the registry through RELEASE_REPOS (no Rails), so it can't call the model. Keep
# the two in step.
def self_gated_gem?(repo) = !gem_meta_for(repo)["release_check"].to_s.strip.empty?

# A gem's declared version AT a git ref — `git show <ref>:<version_file>`, parsed
# the same way as the local read. This is the read that fixes the publish-skip:
# ship BUILDS + PUBLISHES the gem from the QA-frozen commit, so the version that
# decides "already live? skip : publish" MUST come from THERE — not the pre-ff
# local checkout, which still sits on stale `main` and reports the PREVIOUS version
# (the 0.10.0/0.11.0 skip that shipped a release without ever publishing the bumped
# gem). A pure read (git_capture) so it runs even in --dry-run, letting the dry-run
# plan + label show the version that will actually publish. Returns "" when the ref
# or version_file is blank, the repo isn't checked out, or git can't read the blob.
def gem_version_from_ref(repo, ref)
  version_file = gem_meta_for(repo)["version_file"].to_s
  return "" if version_file.empty? || ref.to_s.empty?

  out, ok = git_capture("-C", repo_path(repo), "show", "#{ref}:#{version_file}")
  return "" unless ok

  out[/version\s*=\s*["']([\w.\-]+)["']/i, 1].to_s
end

# A gem's publish version, resolved from the version that will ACTUALLY build at
# ship — read at the QA-frozen SHA (`frozen_ref`), NOT the pre-ff local checkout.
# Reading the frozen ref is the fix for the publish-skip bug; member_plan's recorded
# version and the local checkout stay as fallbacks for when there's no ref to read
# (a release prepared before SHA recording, or an un-frozen preview).
def gem_version_for(repo, group, frozen_ref = nil)
  from_ref = gem_version_from_ref(repo, frozen_ref)
  return from_ref unless from_ref.empty?

  member = (group["members"] || []).find { |m| !m["version"].to_s.empty? }
  return member["version"].to_s if member

  gem_version_local(repo)
end

# Record, on the release, every ship SHA that came from the live fallback rather
# than from qa_shas. Returns the { repo => sha } it recorded. Best-effort: a failed
# write warns (this ship is unaffected; only a resume would re-resolve live).
def backfill_qa_shas!(rel_slug, qa_shas, ship_sha)
  missing = ship_sha.select do |repo, sha|
    Release::ShipSequence.frozen_sha(qa_shas, repo).nil? && !sha.to_s.empty?
  end
  return {} if missing.empty? || DRY

  step("record: qa_shas backfill #{missing.map { |r, s| "#{r}@#{short(s)}" }.join(', ')} " \
       "(never frozen by prepare; resolved from origin/#{RELEASE_BRANCH} before anything moved)")
  conductor("Release::Conductor.record_qa_shas(release: Release.find_by!(slug: #{rel_slug.inspect}), " \
            "shas: #{missing.inspect}); puts({qa_shas: true}.to_json)")
  missing
rescue SystemExit, StandardError => e
  say("  ⚠ qa_shas backfill not recorded (#{e.message}); this ship is unaffected, but a resumed ship " \
      "would re-resolve #{missing.keys.join(', ')} from origin/#{RELEASE_BRANCH} — record them by hand: " \
      "Release::Conductor.record_qa_shas(release:, shas: #{missing.inspect})")
  {}
end

# origin/#{RELEASE_BRANCH}'s head in `repo` after a fetch: the SHA prepare freezes
# into qa_shas for a repo it does not QA-deploy (a gem, a QA-exempt app). "" under
# DRY, for a repo with no clone, or when the ref does not resolve; record_qa_shas
# drops a blank, so the ship's live fallback still answers for it.
def release_tip_sha(repo)
  path = repo_path(repo)
  return "" if DRY || !Dir.exist?(path)

  sh("git", "-C", path, "fetch", "origin", "--quiet")
  out, ok = sh("git", "-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}", capture: true)
  ok ? out.strip : ""
end

# Does this app group bring anything production does not already run? A group with
# a member task always does (its task is the change). A memberless group (it rides
# because its `accepted` moved) carries nothing ONLY when origin/#{RELEASE_BRANCH} and
# origin/main both resolve and snapshot the SAME tree, and the repo is not one the
# devnet gauntlet binds. Every git fault, a dry run, a missing checkout and a Turf
# repo answer true: when in doubt, QA it.
def release_carries_change?(group)
  repo = group["repo"].to_s
  return true if DRY || Array(group["members"]).any? || Release::DevnetGauntlet.turf_repos([repo]).any?

  path = repo_path(repo)
  return true unless Dir.exist?(path)

  release_tree, rel_ok = sh("git", "-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}^{tree}", capture: true)
  main_tree, main_ok = sh("git", "-C", path, "rev-parse", "origin/main^{tree}", capture: true)
  return true unless rel_ok && main_ok

  release_tree = release_tree.to_s.strip
  release_tree.empty? || release_tree != main_tree.to_s.strip
rescue StandardError
  true
end

# The QA-frozen SHA to ship for a repo — the value `prepare` recorded under
# release.metadata["qa_shas"] (apps AND gems both freeze it now). The PURE
# present?/which-SHA decision lives in Release::ShipSequence.frozen_sha so this
# stays thin; only the live-git fallback (resolve origin/release HEAD when a repo
# was never frozen — e.g. a release prepared before SHA recording) is I/O and
# stays here. Resolved live only (DRY returns "").
def frozen_sha_for(repo, qa_shas)
  frozen = Release::ShipSequence.frozen_sha(qa_shas, repo)
  return frozen if frozen
  return "" if DRY

  out, ok = git_capture("-C", repo_path(repo), "rev-parse", "origin/#{RELEASE_BRANCH}")
  ok ? out.strip : ""
end

# The RubyGems versions listing for the idempotency check: the parsed
# /api/v1/versions/<gem>.json — an array of { "number" => ... } entries, all LIVE
# (RubyGems excludes yanked versions from the listing entirely; there is no
# `yanked` field). 404 (never published) → []. A live-only read.
#
# FAIL CLOSED (Release::GemFlow.listing). Any other answer is UNREADABLE, never
# empty: an empty read sent prepare to publish a version RubyGems already held,
# RubyGems refused the push, and the abort then advised "it was yanked, advance
# the version file", burning a number for a network blip. Every caller (phase 0
# allocation, the prepare plan, the ship's publish, its what's-live line) stops.
def rubygems_versions(gem_name)
  url = "https://rubygems.org/api/v1/versions/#{gem_name}.json"
  out, status = Open3.capture2e("/usr/bin/curl", "-s", "--max-time", GEM_CURL_MAX_TIME.to_s,
                                "-w", "\n%{http_code}", url)
  body, _, code = out.to_s.rpartition("\n")
  code = "" unless status.success?
  Release::GemFlow.listing(code, body)
rescue Release::GemFlow::ListingUnreadable => e
  abort!("#{Release::GemFlow::LISTING_UNREADABLE} for #{gem_name} (#{e.message}) — not treated as empty, because " \
         "an empty listing would send this run to publish a version RubyGems may already hold. NOTHING was " \
         "published by this read. Re-run once `curl -sf #{url}` answers with the versions list.")
end

# --- THE PUBLISH → INSTALL WINDOW ---------------------------------------------
#
# `gem push` returns before RubyGems can SERVE the version. prepare publishes the
# gem, immediately commits the consumer lock bump, and that commit triggers CI —
# whose `Set up Ruby` step runs `bundle install` against a lock pinning a version
# the index does not carry yet. Bundler exits 7, a lane reds, and the pre-QA gate
# aborts the release.
#
# THAT COSTS MORE THAN A RE-RUN. The publish is already irreversible by then, so an
# abort here strands a permanently published version. Measured on 2026-08-15: the
# race reddened scan_ruby on one attempt and lint on the next — the same bundler
# exit 7 both times, never a code regression — and 0.48.0 was left stranded.
#
# ASKED OF THE COMPACT INDEX, not the versions API, because that is the surface
# BUNDLER actually reads. The two do not agree during the window: the same minute
# the JSON API still listed 0.48.0 as newest, the .gem file for 0.49.0 already
# answered 200. Waiting on the wrong surface would be a wait that proves nothing.
GEM_INDEX_URL = "https://index.rubygems.org/info/%s"
# The compact index's `/versions` file, bundler's FIRST read: it lists every gem's
# versions and the checksum of each `/info` file. It is ~25 MB, so the probe reads
# its tail by Range first (bundler itself reads it incrementally the same way); a
# version published minutes ago is in the last few hundred KB. A tail miss falls
# back to the whole file, rationed (below).
GEM_VERSIONS_URL = "https://index.rubygems.org/versions"
GEM_VERSIONS_TAIL_BYTES = 200_000
# A tail miss falls back to the WHOLE file (GemServedWait.versions_served?: a version
# from before the monthly rebuild lives in the base line, not the tail). It is ~25 MB,
# so it gets its own ceiling, and is read at most once per GEM_VERSIONS_FULL_EVERY_S
# per version: a just-pushed version reaches the tail anyway, and a hit is memoized.
# RELEASE_GEM_VERSIONS_FULL_MAX_TIME raises the ceiling on a slow link, where 25 MB
# in 120s fails every poll and the wait ends GEM_NOT_SERVED on "/versions full read (failed)".
GEM_VERSIONS_FULL_MAX_TIME = Integer(ENV.fetch("RELEASE_GEM_VERSIONS_FULL_MAX_TIME", "120"))
GEM_VERSIONS_FULL_EVERY_S = 60
GEM_POLL_INTERVAL = Integer(ENV.fetch("RELEASE_GEM_POLL_INTERVAL", "5"))
GEM_POLL_TIMEOUT  = Integer(ENV.fetch("RELEASE_GEM_POLL_TIMEOUT", "300"))
# How long every surface must KEEP answering before a consumer lock may be pushed
# (GemServedWait: one fresh read from this edge is not proof a runner's edge has it).
GEM_SETTLE_S = Integer(ENV.fetch("RELEASE_GEM_SETTLE_S", GemServedWait::DEFAULT_SETTLE_S.to_s))
# How many separate bundler-shaped /info reads one poll makes; every one must list the
# version (GemServedWait::DEFAULT_INFO_READS, the runner script's AWAIT_READS).
GEM_INFO_READS = [Integer(ENV.fetch("RELEASE_GEM_INFO_READS", GemServedWait::DEFAULT_INFO_READS.to_s)), 1].max
# One curl's ceiling. Without it a stalled read never returns and the deadline never fires.
GEM_CURL_MAX_TIME = Integer(ENV.fetch("RELEASE_GEM_CURL_MAX_TIME", "20"))

# The .gem ARTIFACT the CDN serves, beside the compact index line. Both are needed
# before a consumer can install: bundler RESOLVES through the index and then
# DOWNLOADS this file. They are separate CDN objects, purged separately, so one
# answering is not proof the other does.
GEM_FILE_URL = "https://rubygems.org/gems/%s-%s.gem"

# Is `version` of `gem_name` SERVED by the RubyGems CDN, on every surface bundler
# reads in order: listed on the compact index's `/info/<gem>`, listed on its
# `/versions` file (the tail by Range, the whole file on a tail miss), AND its .gem
# artifact downloadable? One read of each; the settle window in
# await_published_gems! decides whether the answer has held.
def gem_version_indexed?(gem_name, version)
  gem_version_miss(gem_name, version).nil?
end

# The same probe, answering WHICH surface missed: nil when served, else a
# GemServedWait::SURFACE_* name, so GEM_NOT_SERVED says what was stale.
#
# RELEASE_GEM_INDEXED is the test seam, mirroring RELEASE_CI_STATUS: "yes" served,
# "no" a miss on /info, "no:<surface>" a miss on that surface, so the meta-tests
# never touch the network.
def gem_version_miss(gem_name, version)
  injected = ENV["RELEASE_GEM_INDEXED"].to_s
  unless injected.empty?
    return nil if injected == "yes"

    surface = injected.delete_prefix("no").delete_prefix(":")
    return surface.empty? ? GemServedWait::SURFACE_INFO : surface
  end

  # --max-time on every read: a hung connection is a failed read the deadline can count.
  GemServedWait.first_miss([
    # /info as bundler reads it: GEM_INFO_READS separate connections with its gzip
    # header, every one listing the version (GemServedWait.info_read_argv).
    [GemServedWait::SURFACE_INFO, -> { GemServedWait.all_reads_list?(gem_info_reads(gem_name), version) }],
    # `/versions`: bundler reads it before any `/info`, so a stale copy there hides
    # the version even when `/info` is fresh. Its own miss names tail vs full read.
    [:versions, -> { (@gem_versions_miss = gem_versions_miss(gem_name, version)).nil? }],
    [GemServedWait::SURFACE_GEM, lambda {
      _, served = Open3.capture2e("/usr/bin/curl", "-sfIL", "--max-time", GEM_CURL_MAX_TIME.to_s, "-o", "/dev/null",
                                  format(GEM_FILE_URL, gem_name, version))
      served.success?
    }]
  ]).then { |miss| miss == :versions ? @gem_versions_miss : miss }
end

# One poll's /info reads: GEM_INFO_READS bodies, each from its own curl process (its own
# connection), HTTP/1.1 with bundler's Accept-Encoding, decompressed for the match; nil
# for a read that failed. --max-time bounds each read, as on the other probe curls.
def gem_info_reads(gem_name)
  url = format(GEM_INDEX_URL, gem_name)
  Array.new(GEM_INFO_READS) do
    out, status = Open3.capture2e("/usr/bin/curl", "-sf", "--http1.1", "--compressed", "--max-time",
                                  GEM_CURL_MAX_TIME.to_s, "-H", GemServedWait::INFO_READ_HEADER, url)
    status.success? ? out : nil
  end
end

# `/versions` for one probe: nil when served, else the GemServedWait surface that missed.
def gem_versions_miss(gem_name, version)
  tail, read = Open3.capture2e("/usr/bin/curl", "-sf", "--max-time", GEM_CURL_MAX_TIME.to_s,
                               "-r", "-#{GEM_VERSIONS_TAIL_BYTES}", GEM_VERSIONS_URL)
  tail = "" unless read.success?
  GemServedWait.versions_miss(gem_name, version, tail, full: -> { gem_versions_full_body(gem_name, version) })
end

# The WHOLE /versions file, for a tail miss. A hit is memoized as a one-line body, so
# an already-live version costs one 25 MB read. A miss or a failed read is memoized
# too, and inside GEM_VERSIONS_FULL_EVERY_S the probe answers from that memo instead
# of reading again: "" (read, not listed) or :failed (curl error or the
# GEM_VERSIONS_FULL_MAX_TIME cap), so the refusal still names the full read.
def gem_versions_full_body(gem_name, version)
  key = [gem_name, version.to_s]
  @gem_versions_full ||= {}
  memo = @gem_versions_full[key]
  return memo[:body] if memo && (memo[:body].is_a?(String) && !memo[:body].empty?)
  return memo[:body] if memo && monotonic_s - memo[:at] < GEM_VERSIONS_FULL_EVERY_S

  out, status = Open3.capture2e("/usr/bin/curl", "-sf", "--max-time", GEM_VERSIONS_FULL_MAX_TIME.to_s,
                                GEM_VERSIONS_URL)
  body =
    if !status.success? then :failed
    elsif GemServedWait.versions_lists?(out, gem_name, version) then "#{gem_name} #{version} full\n"
    else ""
    end
  @gem_versions_full[key] = { at: monotonic_s, body: body }
  body
end

# PURE. Does a compact-index body list `version`? Lines read
# "<version> <deps>|<checksums>"; the version is field one, matched WHOLE, so 0.4
# never satisfies a wait for 0.47.2.
def gem_index_lists?(body, version)
  GemServedWait.info_lists?(body, version)
end

# PURE. Whether to keep waiting, given elapsed time and a timeout.
def gem_wait_expired?(elapsed, timeout = GEM_POLL_TIMEOUT)
  elapsed >= timeout
end

# --- THE LOCAL INSTALL ---------------------------------------------------------
#
# A published gem must also be INSTALLED on this machine before the sweep moves on.
# Nothing else here installs it: `gem push` uploads, `bundle lock` resolves without
# installing, and the next gem's `bin/release-check --build` boots ITS bundle
# against a lock that already pins the version just published.
#
# THE INCIDENT, rel-20261007-f8453b (2026-10-07). solana-studio 0.12.3 was already
# live (an idempotent re-run skipped its publish), studio-engine's lock pinned it,
# and studio-engine's release-check died at boot: `Could not find solana-studio-0.12.3
# in locally installed gems (Bundler::GemNotFound)`. The operator installed it by hand
# and re-ran. So the install runs for an ALREADY-LIVE gem too, not only a fresh push.
#
# INTO EVERY RUBY THE SWEEP SPAWNS. publish_gem's release-check and `gem build` run
# under the shell's ruby; the gate suites and ship workspaces run under mise's pinned
# ruby (gate_env). On this machine those are brew and mise, two gem homes, and a gem
# in one is invisible to the other (the rel-20260708-32701b split). So it installs
# with each distinct overlay. `--conservative` makes an installed version a no-op.
def gem_install_overlays
  overlays = [{}]
  pinned = Release::GateRuby.env(ruby_bin_dir: gate_ruby_bin_dir.to_s)
  overlays << pinned unless pinned.empty?
  overlays
end

# Install `version` of `gem_name` into every ruby the sweep spawns. True iff every
# install exited zero.
#
# RELEASE_GEM_INSTALLED is the test seam ("yes"/"no"), armed "yes" by
# test/support/outbound_seams.rb so no test ever runs a real `gem install`.
def install_published_gem(gem_name, version)
  injected = ENV["RELEASE_GEM_INSTALLED"].to_s
  return injected == "yes" unless injected.empty?

  gem_install_overlays.all? do |overlay|
    out, ok = sh("gem", "install", gem_name, "-v", version.to_s, "--conservative", "--no-document",
                 capture: true, env: overlay)
    # Kept and printed: a failed install's own words are the diagnosis.
    unless ok
      say("  gem install #{gem_name} -v #{version} failed#{overlay.empty? ? '' : ' (mise ruby)'}:")
      say(out.to_s.rstrip.empty? ? "    (no output)" : out.to_s.rstrip.gsub(/^/, "    "))
    end
    ok
  end
end

# Block until every just-published gem is SERVED by the CDN and INSTALLED here, or
# ABORT before anything downstream reads it. Refusing here is strictly better than
# letting CI or the next gem's release-check discover it: nothing has been bumped
# yet, so a re-run resumes cleanly instead of stranding a version.
#
# One bounded budget per gem (RELEASE_GEM_POLL_TIMEOUT) covers both halves, in that
# order: the install fetches from the same CDN, so it cannot succeed before the
# index does. Called once per gem straight after its publish (so a later gem's
# release-check finds it) and again by bump_consumer_locks_for_qa; the memo keeps
# the second call to a lookup.
# `resume` is positional on purpose: callers pass a braceless `gem => version` hash,
# which Ruby would read as keywords beside a keyword parameter.
def await_published_gems!(published_gems, resume = "bin/release prepare")
  return if published_gems.nil? || published_gems.empty?

  @gems_ready ||= {}
  pending = published_gems.reject { |gem_name, version| @gems_ready[[gem_name, version.to_s]] }
  return if pending.empty?

  step("await: each published gem must be SERVED by the RubyGems CDN (compact index /info read as bundler " \
       "reads it, on #{GEM_INFO_READS} connections; /versions tail with a rationed full read on a miss; and the " \
       ".gem; held #{GEM_SETTLE_S}s) and INSTALLED here before anything reads it")
  pending.each do |gem_name, version|
    # Wall time, so the curl calls and the installs count against the budget too.
    started = monotonic_s
    wait = GemServedWait.await(probe: -> { gem_version_miss(gem_name, version) || true },
                               timeout: GEM_POLL_TIMEOUT, interval: GEM_POLL_INTERVAL, settle: GEM_SETTLE_S,
                               clock: -> { monotonic_s }, sleeper: ->(s) { sleep(s) })
    unless wait.served?
      miss = wait.miss || GemServedWait::SURFACE_INFO
      remedy = GemServedWait.remedy(miss, gem_name: gem_name, version: version,
                                          urls: { info: GEM_INDEX_URL, versions: GEM_VERSIONS_URL, file: GEM_FILE_URL })
      abort!("#{GemServedWait::NOT_SERVED}: published #{gem_name} #{version} but the RubyGems CDN has not " \
             "served it steadily: the last poll missed on #{miss} (surfaces: /info, /versions tail with a rationed " \
             "full read, .gem; held #{GEM_SETTLE_S}s) after #{GEM_POLL_TIMEOUT}s " \
             "(#{wait.polls} poll(s)). NOTHING was bumped, pushed, recorded or deployed — the consumer locks are " \
             "untouched, so re-run `#{resume}` once #{remedy}; the publish skips as already-live. Bumping now would push a lock CI cannot install " \
             "(bundler exits 7 in `Set up Ruby`: \"can no longer be found in that source\"), redding a lane and " \
             "aborting the release AFTER the publish became irreversible.")
    end
    say("  ✓ #{gem_name} #{version} is on the index — the CDN has served it for #{GEM_SETTLE_S}s (#{wait.polls} poll(s))")

    until install_published_gem(gem_name, version)
      if gem_wait_expired?(monotonic_s - started)
        abort!("published #{gem_name} #{version} and the CDN serves it, but `gem install #{gem_name} -v #{version}` " \
               "still fails on this machine after #{GEM_POLL_TIMEOUT}s. NOTHING was bumped, recorded or deployed. " \
               "Install it by hand (`gem install #{gem_name} -v #{version}`, under the shell ruby AND " \
               "`mise x ruby@#{Release::GateRuby::RUBY_PIN} -- gem install #{gem_name} -v #{version}`), then " \
               "re-run `#{resume}`; the publish skips as already-live. Moving on would boot the next " \
               "gem's release-check against a lock this machine cannot load (Bundler::GemNotFound).")
      end

      sleep(GEM_POLL_INTERVAL)
    end
    say("  ✓ #{gem_name} #{version} is installed locally — safe to bump consumer locks")
    @gems_ready[[gem_name, version.to_s]] = true
  end
end

# Detached checkout of a repo at a SHA so the gem artifact builds from the
# QA-frozen commit. Aborts on a failed checkout (never build from the wrong tree).
def checkout_detached(repo, sha)
  path = repo_path(repo)
  abort!("gem repo not found at #{path} — clone it as a sibling at the projects root") unless Dir.exist?(path)
  sh("git", "-C", path, "fetch", "origin", "--quiet")
  _, ok = sh("git", "-C", path, "checkout", sha, capture: true)
  abort!("could not checkout #{short(sha)} in #{repo} to build the gem — fetch it or re-run prepare") unless ok
end

# Advance a repo's `main` to the QA-FROZEN SHA — the release → main collapse that
# `main` deploys from. A pure REF PUSH:
#
#   git -C <repo> push origin <frozen>:refs/heads/main
#
# WHAT THIS REPLACED, and why (2026-07-12). It used to be `ff_main_local` +
# `push_origin_main`: check out `main` in the SHARED PRIMARY, `pull`, `merge
# --ff-only <frozen>`, then push the local branch. That made the deploy depend on
# the primary's WORKING TREE — so ship's preflight had to refuse a dirty primary,
# and a concurrent feature session's staged work ABORTED a production ship after
# the gems had published. But advancing a remote branch never needed a working
# tree at all: a ref push reads the shared OBJECT STORE and nothing else. It does
# not move HEAD, does not touch the index, and runs happily while a feature agent
# has half a feature staged one directory over.
#
# It keeps every safety property of the old ff:
#   * FAILS CLOSED on divergence — git rejects a non-fast-forward ref update
#     without --force (verified), exactly as `merge --ff-only` did. We NEVER pass
#     --force here; a rejected push must abort the ship, not rewrite prod's history.
#   * SHIPS THE FROZEN SHA — the pushed ref is the SHA itself, not "whatever the
#     local main happened to be after an ff", so there is no window in which a
#     stale/raced local branch could be pushed instead.
#   * IDEMPOTENT — a re-run of a completed ship pushes an already-current ref
#     ("Everything up-to-date"), the same no-op the ff was.
# The local `main` in the primary is deliberately left alone; `restore_primaries`
# fast-forwards it afterwards, best-effort, and nothing in the ship reads it.
# WHY A REJECTED PUSH IS NOT AUTOMATICALLY A DIVERGENCE.
#
# Measured 2026-08-29, twice, on a real production ship. `git push` failed on
# CREDENTIALS — `remote: Invalid username or token` — and push_frozen_main
# answered with the only failure it knew about:
#
#   could not fast-forward ... origin/main has diverged from the frozen SHA
#   (someone pushed to main). Reconcile main, re-run `bin/release prepare` ...
#
# Nothing had diverged. `main` was strictly BEHIND `release` and a dry-run
# fast-forward succeeded. The prescribed remedy — reconcile a branch that needed
# no reconciling, then re-freeze the whole release — was pure waste, and it was
# waste delivered with total confidence at the most expensive moment there is.
# git had already said the true cause three lines above; the code threw those
# lines away and asserted a cause instead of reading one.
#
# So: classify, and never claim more than the output supports. A cause we cannot
# recognise is reported AS unrecognised, with git's own words attached — an
# honest "I don't know, here is what it said" beats a confident wrong answer,
# which is the whole lesson of this function.
#
# ORDER MATTERS. `error: failed to push some refs to ...` appears in BOTH
# failures, so it can never be the discriminator; auth is checked before
# divergence because it is the one that was being misread.
#
# Network signs are checked before both: a credential helper that cannot reach
# its host leaves git saying `could not read Username`, an auth sign.
PUSH_NETWORK_SIGNS = [
  /could not resolve host/i,
  /getaddrinfo/i,
  /no such host/i,
  /name or service not known/i,
  /temporary failure in name resolution/i,
  /network is unreachable/i,
  /failed to connect to/i,
  /connection (?:refused|reset)/i,
  /timed out|\btimeout\b/i
].freeze

PUSH_AUTH_SIGNS = [
  /invalid username or token/i,
  /authentication failed/i,
  /could not read (?:username|password)/i,
  /terminal prompts disabled/i,
  /permission denied \(publickey\)/i,
  /remote: permission to .* denied/i,
  /support for password authentication was removed/i,
  /remote: repository not found/i,
  /\b(?:401|403) (?:unauthorized|forbidden)\b/i
].freeze

# The genuine non-fast-forward. `[rejected]` alone is not enough — a rejection
# carries its REASON in parentheses, and that reason is the fact we need.
PUSH_DIVERGED_SIGNS = [
  /non-fast-forward/i,
  /\[rejected\][^\n]*\((?:fetch first|stale info)\)/i,
  /updates were rejected because/i,
  /tip of your current branch is behind/i
].freeze

# A branch rule refused the push: a repository ruleset (GH013) or classic branch
# protection (GH006). The token was accepted and the ref is not behind. Checked
# before auth, because GitHub words some rule refusals as a denied permission.
PUSH_RULESET_SIGNS = [
  /\bGH013\b/,
  /\bGH006\b/,
  /repository rule violations/i,
  /protected branch (?:update failed|hook declined)/i
].freeze

# => [:network, :ruleset, :auth, :diverged, :unknown]
def classify_push_failure(output)
  text = output.to_s
  return :network if PUSH_NETWORK_SIGNS.any? { |re| text.match?(re) }
  return :ruleset if PUSH_RULESET_SIGNS.any? { |re| text.match?(re) }
  return :auth if PUSH_AUTH_SIGNS.any? { |re| text.match?(re) }
  return :diverged if PUSH_DIVERGED_SIGNS.any? { |re| text.match?(re) }

  :unknown
end

# The operator-facing sentence for each cause. Kept beside the classifier so a
# new cause cannot be classified without also being explained.
def push_failure_message(repo, sha, cause)
  case cause
  when :network
    "could not push #{repo} origin/main to #{short(sha)} — the output above names a NETWORK failure (DNS or " \
      "a timeout), not a credential refusal and not a divergence. No token needs refreshing and main needs " \
      "no reconciling. Restore the network, then re-run `bin/release ship` — it resumes; do NOT re-run `prepare`."
  when :mint
    "could not mint the DEPLOYER token for the #{repo} push to #{short(sha)}, in two tries — the push was NOT " \
      "attempted, so main has not moved. The mint's own error is above: act on what it names. If it says " \
      "the vault could not be read on credentials, `source ~/.zprofile.admin` restores the admin token. " \
      "Then re-run `bin/release ship` — it resumes; do NOT re-run `prepare`."
  when :auth
    "could not push #{repo} origin/main to #{short(sha)} — git was REFUSED ON CREDENTIALS, not on the ref. " \
      "main has NOT diverged and nothing needs reconciling; the push never got far enough to find out. " \
      "This is the SHIP lane, which pushes as the DEPLOYER identity, so it needs " \
      "OP_ADMIN_SERVICE_ACCOUNT_TOKEN to read github.mcritchie-admin from the studio-agents-admin vault. " \
      "On a provisioned machine that is SELF-SERVICE — the token is already on disk, just not in " \
      "this shell:\n" \
      "    source ~/.zprofile.admin\n" \
      "    export GH_APP_ITEM=github.mcritchie-admin\n" \
      "Export GH_APP_ITEM BEFORE the push; the credential helper reads it at MINT TIME, so setting it " \
      "afterwards yields the AGENT token — a wrong-identity success, which is harder to notice than a " \
      "refusal. Those two lines are the whole fix: the deployer is never cached (bin/gh-token\'s " \
      "CACHEABLE_IDENTITIES), so the next push mints fresh through the helper on its own — there is no " \
      "token to refresh by hand, and nothing further to run. Only if this machine has no " \
      "~/.zprofile.admin at all does it need installing once with `bin/setup-1pass-token --admin`. " \
      "Then re-run `bin/release ship` — it resumes; do NOT re-run `prepare`, the freeze is still good."
  when :ruleset
    "could not push #{repo} origin/main to #{short(sha)} — GitHub REFUSED it under a BRANCH RULE (a repository " \
      "ruleset or branch protection on main), named in the output above. The token was accepted and main has " \
      "NOT diverged, so neither refreshing the deployer token nor reconciling main will help. NOT forcing. " \
      "Read the rule GitHub names: either the DEPLOYER app is missing from the rule's bypass list, or the " \
      "rule requires something this push lacks (a status check, a signature, a pull request). Changing a " \
      "rule is Alex McRitchie's decision. Then re-run `bin/release ship` — it resumes; do NOT re-run `prepare`."
  when :diverged
    "could not fast-forward #{repo} origin/main to #{short(sha)} — git REFUSED the ref update as a " \
      "NON-FAST-FORWARD, which means origin/main has diverged from the frozen SHA (someone pushed to " \
      "main). NOT forcing. Reconcile main, re-freeze with `bin/release refreeze`, then re-run " \
      "`bin/release ship`."
  else
    "could not push #{repo} origin/main to #{short(sha)} — git refused, and the reason is NOT one this " \
      "script recognises. Read git's output above before acting: it is neither a credential refusal nor a " \
      "non-fast-forward, so BOTH standard remedies (refresh the deployer token / reconcile main) may be " \
      "the wrong errand. NOT forcing."
  end
end

PUSH_MINT_RETRY_SECONDS = 5

# A fresh deployer token for one push: one mint, one retry, then an abort that
# carries the mint's own error. The mint names the deployer; the push below
# authenticates through the git credential helper, which reads GH_APP_ITEM.
def mint_push_token(repo, sha)
  token = GhAuthRetry.mint(identity: "deployer")
  return token if token

  say("  ↻ deployer token mint failed before the #{repo} push; retrying once in #{PUSH_MINT_RETRY_SECONDS}s")
  sleep(PUSH_MINT_RETRY_SECONDS)
  token = GhAuthRetry.mint(identity: "deployer")
  return token if token

  err = GhAuthRetry.last_error
  say("  deployer mint said: #{err.empty? ? '(nothing)' : err}")
  abort!(push_failure_message(repo, sha, classify_push_failure(err) == :network ? :network : :mint))
end

def push_frozen_main(repo, sha)
  sha = sha.to_s.strip
  step("push #{repo} origin main → frozen #{short(sha)} (ref push — no checkout, no working tree)")
  return if DRY

  abort!("no frozen SHA to push for #{repo} — re-run `bin/release prepare`") if sha.empty?

  path = repo_path(repo)
  abort!("repo not found at #{path} — clone it as a sibling at the projects root") unless Dir.exist?(path)

  # CAPTURED, because the diagnosis below is READ from git rather than assumed.
  # It is echoed either way, so the operator still sees exactly what an uncaptured
  # push would have shown them.
  # The minted token rides the push as GH_TOKEN. Only the `gh auth git-credential`
  # fallback helper reads it; gh-app-git-credential mints its own from GH_APP_ITEM.
  token = mint_push_token(repo, sha)
  out, ok = sh("git", "-C", path, "push", "origin", "#{sha}:refs/heads/main", capture: true,
               env: gh_token_env(token))
  say(out.to_s.rstrip) unless out.to_s.strip.empty?
  abort!(push_failure_message(repo, sha, classify_push_failure(out))) unless ok

  # THE PER-REPO SHIP EVIDENCE, recorded at the only chokepoint that can't lie
  # about it: this repo's `main` now points at this SHA, because git just accepted
  # the ref update. Collected here and written onto the release beside
  # Conductor.ship! (step 6), where Release#ship! reads it to decide which members
  # may be stamped `shipped`. Before it existed a run that ff'd three repos and
  # skipped a fourth left the same record as one that shipped everything.
  ship_evidence[repo] = sha

  # main is advanced — now re-baseline this repo's origin/accepted onto it
  # (guarded, idempotent, NON-FATAL). See advance_accepted.
  advance_accepted(repo, path, sha)
end

# { repo => sha } for every repo whose `main` this process has advanced (or, in
# finalize, proven already live). Written to release.metadata["shipped_shas"] in
# the same conductor call that ships the members.
def ship_evidence
  @ship_evidence ||= {}
end

# { slug => note } for every app-repo member whose OWN commit is not an ancestor of
# what ship_evidence says that repo's `main` now is (Release::MemberContainment).
# Written onto the release (record_ship_holds) in the same conductor call as the
# shipped_shas, and Release#ship! leaves each one at its stage with a note naming
# the commit. 2026-10-28: a concurrent ship pushed moms-app main to eb7655f, which
# lacked moms-app-mail-from-team's merge d80098f, and stamped the member shipped.
#
# Gem groups are not asked: a gem publishes by version, and its consumers' code is
# checked in their own app groups. A DRY run reads nothing and holds nothing.
def ship_containment_holds(app_groups)
  return {} if DRY

  holds = Release::MemberContainment.holds(
    groups: app_groups, main_shas: ship_evidence,
    code_shas: ->(repo, member) { member_code_shas(repo, member) },
    # An unreadable PR (the deployer App cannot read voicebox/alex-build PRs,
    # rel-20261029-00560a) falls back to git: the PR's refs/pull/<n>/head read with
    # the credential that just pushed main. A refuted head still holds.
    fallback_shas: lambda { |repo, member|
      Release::MemberContainment.git_fallback_shas(path: repo_path(repo), member: member, repo: repo,
                                                   deadline: read_deadline)
    },
    contains: lambda { |repo, sha, main_sha|
      Release::MemberContainment.git_verdict(path: repo_path(repo), sha: sha, main_sha: main_sha, deadline: read_deadline)
    }
  )
  holds.each_value { |note| say("  ⚠ containment hold: #{note}") }
  say("  ✓ containment: every member's commit is in the main it shipped to") if holds.empty?
  holds
rescue StandardError => e
  # Production is already deployed: a bug in the check must not abort the record
  # step, and it must not wave members through either. Every app member is held
  # as unproven, naming the error; `bin/release finalize` re-asks.
  say("  ⚠ containment check FAILED (#{e.class}: #{e.message.to_s[0, 160]}) — holding every app member unstamped")
  ship_checked_slugs(app_groups).to_h do |slug|
    [slug, "#{slug}: the ship's containment check failed (#{e.class}: #{e.message.to_s[0, 120]}), so nothing " \
           "proves its code is in the main this release shipped. Left unstamped; re-run `bin/release finalize`."]
  end
end

# Every member slug the ship's plan snapshot covered, gem groups included: the
# members the containment check gave a verdict (a gem member's verdict is its
# exemption). Recorded as metadata["ship_checked"]; Release#ship! holds any live
# member outside it, because it joined after this snapshot (Release#add reopens an
# assembled release mid-ship — the 2026-10-28 incident's path).
def ship_checked_slugs(groups)
  Array(groups).flat_map { |g| Array(g["members"]).map { |m| m["slug"].to_s } }.reject(&:empty?).uniq
end

# The member's merge commit and PR head in `repo`, read from GitHub: the recorded
# PR for that repo, else the merged PR whose head is the member's branch. Raises on
# an unreadable gh call so MemberContainment records an honest "could not prove".
# Bounded by the read deadline, and retried once with a fresh token on an auth
# failure: a long ship outlives its ~1h token, and an expired one must not hold
# every member as unknown.
def member_code_shas(repo, member)
  url = member.dig("pr_urls", repo).to_s
  argv =
    if url.empty?
      branch = member["branch"].to_s.empty? ? "feat/#{member['slug']}" : member["branch"].to_s
      nwo = repo_name_with_owner(repo)
      ["gh", "pr", "list", *(nwo.empty? ? [] : ["--repo", nwo]), "--head", branch,
       "--state", "merged", "--json", "mergeCommit,headRefOid", "--limit", "1"]
    else
      ["gh", "pr", "view", url, "--json", "mergeCommit,headRefOid"]
    end
  # An expired token is re-minted once (gh_read_refreshing), never read as unknown.
  out, status = gh_read_refreshing(argv)
  raise "#{argv[0, 3].join(' ')} #{url.empty? ? repo : url}: #{out.to_s.strip[0, 120]}" unless status.success?

  json = JSON.parse(out)
  Release::MemberContainment.shas_from_pr(url.empty? ? Array(json).first : json)
end

# After push_frozen_main advances a repo's `main`, re-baseline that repo's
# persistent `accepted` integration branch onto the same frozen SHA. This retires
# the manual post-ship chore the conductor has run by hand after every ship —
# `git push origin origin/main:refs/heads/accepted` — because `accepted` (feature
# branches are cut from and PR into it) is left STALE behind `main` after a ship
# and nothing else re-baselines it. DevOps v2 Phase 3, Slice 1: a step toward
# Phase 3 fully automating accepted-maintenance; a later slice restructures the
# ladder and retires the manual chore entirely.
#
# Three properties, each load-bearing:
#
#   * GUARDED — advance ONLY a repo that HAS an origin/accepted, queried LIVE
#     against the remote with `ls-remote` (not the primary's remote-tracking ref,
#     which can be stale or missing here and would false-negative the guard into
#     never advancing). A repo without an accepted branch (rolio/turf, pre-Phase-5)
#     is a clean NO-OP. The yes/no is the pure ShipSequence.advance_accepted?.
#
#   * FAIL-CLOSED — no --force. `accepted` trails `main`, so the advance is
#     normally a fast-forward; a non-ff means `accepted` has DIVERGED (someone
#     pushed to it), and forcing would silently discard that. git refuses the
#     non-ff and we leave it for a human.
#
#   * NON-FATAL — `main` is already advanced and the deploy is landing, so a failed
#     accepted push (a divergence, a transient git error) must NEVER abort a live
#     ship. Warn with the manual command and CONTINUE — the same best-effort
#     contract as the merged:main stamp (record_merged_main).
def advance_accepted(repo, path, sha)
  _, exists = sh("git", "-C", path, "ls-remote", "--exit-code", "--heads", "origin", "accepted", capture: true)
  return unless Release::ShipSequence.advance_accepted?(sha: sha, accepted_exists: exists)

  step("advance #{repo} origin/accepted → #{short(sha)} (ref push — accepted trails main)")
  _, ok = sh("git", "-C", path, "push", "origin", "#{sha}:refs/heads/accepted")
  return if ok

  report_refused_advance(repo, path, sha)
rescue SystemExit, StandardError => e
  say("  ⚠ #{repo}: origin/accepted advance failed (#{e.message}); deploy continues (maintenance only)")
end

# Explain a REFUSED (non-fast-forward) accepted advance — correctly.
#
# REGRESSION (rel-20260720-1fc111): this used to call every refusal "DIVERGED" and
# suggest `git push origin <sha>:refs/heads/accepted`. On that ship accepted was
# merely AHEAD — a concurrent review pass had merged two PRs into it mid-ship — and
# the suggested command would have DESTROYED both. accepted was missing nothing.
#
# So classify BEFORE advising, on CONTENT and not just topology. The sweep merges
# accepted INTO release, so the frozen main is a MERGE COMMIT whose tree equals the
# accepted head it came from, and that merge commit never appears in accepted's
# history — `merge-base --is-ancestor` is FALSE even when nothing is missing. The
# second signal (main's tree already present in accepted's history) is what catches
# that case. Verdict: Release::ShipSequence.accepted_relation.
#
# BEST-EFFORT like its caller: a signal we cannot READ reports :unknown rather
# than a confident verdict, and NO branch ever suggests a bare ref push.
def report_refused_advance(repo, path, sha)
  # FETCH FIRST — the whole classification below reads `origin/#{ACCEPTED_BRANCH}`,
  # and it is STALE here. The advance push we just made was REFUSED (non-fast-
  # forward), and a rejected push does not update the remote-tracking ref; nor did
  # anything earlier on the app-repo ship path fetch `accepted` (the only fetch is
  # gem-only, in checkout_detached). In production the concurrent review merge that
  # caused the refusal landed on the remote from ANOTHER clone, so this clone has
  # never seen it. Classifying against the stale ref is the very mistake the guard
  # in advance_accepted's header warns about ("not the primary's remote-tracking
  # ref, which can be stale... and would false-negative") — read a ref we could not
  # trust, then print a confident verdict, which is this PR's own bug one layer
  # down. It printed "AHEAD by 0 commits" against a truth of 13. Non-fatal like the
  # rest of this path: a failed fetch just leaves the ref as stale as before.
  sh("git", "-C", path, "fetch", "origin", ACCEPTED_BRANCH, "--quiet", capture: true)

  relation = Release::ShipSequence.accepted_relation(
    main_is_ancestor: ancestor_signal(path, sha),
    main_tree_absorbed: tree_absorbed_signal(path, sha)
  )

  if relation == :ahead
    count, ok = sh("git", "-C", path, "rev-list", "--count", "#{sha}..origin/#{ACCEPTED_BRANCH}", capture: true)
    count = ok ? count.strip : "?"
    say("  ✓ #{repo}: origin/accepted NOT advanced to #{short(sha)} — accepted is AHEAD of main by " \
        "#{count} commit#{'s' unless count == '1'} (work merged while the ship ran) and already contains " \
        "everything that shipped. Nothing to do.")
    return
  end

  if relation == :unknown
    say("  ⚠ #{repo}: origin/accepted NOT advanced to #{short(sha)} — git refused the ref update, and the " \
        "accepted/main relation could NOT be read, so this is reported as UNDETERMINED rather than guessed. " \
        "The ship is NOT forcing. Deploy continues.")
    say("    CHECK FIRST, and READ THE DIFF THIS WAY: " \
        "git -C #{path} fetch origin && git -C #{path} diff origin/accepted origin/main")
    say("    Any ADDITION or MODIFICATION means accepted is missing shipped content — reconcile below. " \
        "DELETIONS ONLY usually means accepted merely gained files after the freeze — but a shipped file " \
        "DELETION looks identical in this diff, so when in doubt, reconcile: the merge is non-destructive either way.")
    say_reconcile_recipe(repo, path)
    return
  end

  say("  ⚠ #{repo}: origin/accepted NOT advanced to #{short(sha)} — main's content was NOT found in accepted's " \
      "recent history, so accepted appears to be missing shipped content; the ship is NOT forcing. " \
      "Deploy continues.")
  say_reconcile_recipe(repo, path)
end

# The one reconcile recipe, shared by the :diverged and :unknown branches.
#
# ROUND-2 fixed WHERE the merge is based (the round-1 `checkout accepted` landed on
# the primary's stale LOCAL branch, so the push was refused non-fast-forward).
# ROUND-3 fixes WHERE the merge HAPPENS, because basing it correctly was not enough:
#
#   * It was an `&&` chain, and `git merge` exits non-zero on CONFLICT. The chain
#     HALTED at the merge, so neither the push nor the trailing `checkout main` ran
#     and the operator was left on a branch they had never seen, mid-conflict.
#   * That is not an exotic path. :diverged follows a consumer lock bump that
#     landed on `release` alone (bump_consumer_locks_for_qa's diverged path), which
#     writes Gemfile.lock — the file most likely to have been touched on accepted
#     too. THE DIVERGED PATH AND THE CONFLICT PATH ARE THE SAME PATH.
#   * Worst of all on a gem repo: a conflicted merge leaves MODIFIED TRACKED FILES in
#     the primary, and a gem repo in that state ABORTS the next ship. Advice printed
#     to unblock one release could wedge the following one.
#
# So the merge no longer happens in the primary at all. It happens in a THROWAWAY
# WORKTREE, which is also the house rule (worktrees are desks; primaries are loading
# docks). Walked on a throwaway clone with a genuinely conflicting Gemfile.lock: the
# merge still stops — every recipe must — but the primary stays on `main` and CLEAN,
# origin/accepted is untouched, the conflict is contained in the scratch checkout,
# and BOTH exits (finish it, or bail out) are printed rather than left to invention.
# A conflict is now a labeled decision point instead of a stranding.
#
# Printed as discrete labeled steps, never one `&&` chain: a chain implies all-or-
# nothing, and this procedure genuinely has a branch in the middle.
def reconcile_scratch_path(repo) = "/tmp/reconcile-#{ACCEPTED_BRANCH}-#{repo}"

def say_reconcile_recipe(repo, path)
  scratch = reconcile_scratch_path(repo)
  say("    RECONCILE with a MERGE (keeps accepted's own commits) in a SCRATCH WORKTREE, " \
      "so a conflict can never dirty your primary or wedge the next ship:")
  say("      git -C #{path} fetch origin")
  say("      git -C #{path} worktree add --detach #{scratch} origin/#{ACCEPTED_BRANCH}   " \
      "# if this says 'already exists', an old recovery was abandoned — see BAIL OUT below to clear it")
  say("      git -C #{scratch} merge origin/main   # can stop here on a conflict; see IF THE MERGE CONFLICTS below")
  say("      git -C #{scratch} push origin HEAD:#{ACCEPTED_BRANCH}")
  say("      git -C #{path} worktree remove #{scratch}")
  say("    IF THE MERGE CONFLICTS (expect Gemfile.lock on a gem-carrying release) the " \
      "merge step STOPS and prints the conflicted files. Your primary is untouched. Either:")
  say("      FINISH IT — resolve the files in #{scratch}, then: " \
      "git -C #{scratch} add -A && git -C #{scratch} commit --no-edit " \
      "&& git -C #{scratch} push origin HEAD:#{ACCEPTED_BRANCH} " \
      "&& git -C #{path} worktree remove #{scratch}")
  say("      BAIL OUT — discard everything, leaving no residue: " \
      "git -C #{path} worktree remove --force #{scratch}")
end

# Is `main` reachable from accepted? TRI-STATE (:affirmed/:refuted/:unknown).
#
# `merge-base --is-ancestor` exits 1 for "no" and non-zero for a FAULT too, and our
# `sh` reports only success/failure — so a bad ref would masquerade as a confident
# "not an ancestor". Resolve both refs first: only when both READ can a non-zero
# exit honestly mean :refuted.
def ancestor_signal(path, sha)
  return :unknown unless rev_parse_ok?(path, sha) && rev_parse_ok?(path, "origin/#{ACCEPTED_BRANCH}")

  _, ok = sh("git", "-C", path, "merge-base", "--is-ancestor", sha, "origin/#{ACCEPTED_BRANCH}", capture: true)
  ok ? :affirmed : :refuted
end

def rev_parse_ok?(path, ref)
  out, ok = sh("git", "-C", path, "rev-parse", "--verify", "--quiet", "#{ref}^{commit}", capture: true)
  ok && !out.strip.empty?
end

# Is the frozen SHA's TREE already present somewhere in accepted's history?
# TRI-STATE (:affirmed/:refuted/:unknown).
#
# The content test behind the AHEAD verdict. A sweep-merge main carries the very
# tree of the accepted head it came from, so that tree shows up on an accepted
# ancestor even though the merge commit itself does not. Bounded to the recent
# history (the absorbed commit is always a few merges back on a live ladder) so
# this stays one cheap read on a large repo.
#
# A git read that FAILS answers :unknown, never :refuted — "I could not look" is
# not "it is not there".
#
# TWO DELIBERATE IMPRECISIONS, both named here because each is a mild instance of
# the very bug shape this file exists to fix, and a silent tradeoff is how that
# shape survives a review:
#
#   1. THE SCAN BOUND. A tree absorbed further back than ACCEPTED_TREE_SCAN answers
#      :refuted — absence of evidence reported as refutation. Kept because the
#      alternative (:unknown past the bound) would report UNDETERMINED on every
#      deep history, drowning the signal; and because :refuted degrades toward the
#      :diverged branch, whose advice is a non-destructive merge.
#   2. EQUALITY, NOT CONTAINMENT. The real invariant is "accepted CONTAINS main's
#      content"; this tests "some accepted commit has main's EXACT tree". Equality
#      implies containment, so an :affirmed is always sound — the imprecision is
#      one-directional and can only UNDER-claim :ahead, never over-claim it.
#
# Both therefore fail toward warning too much rather than too little, which is the
# safe direction when the wrong call costs merged work. If :diverged verdicts ever
# start arriving where :ahead is plainly right, this is the first thing to revisit.
#
# A release whose consumer lock bump landed on `release` alone (the diverged path of
# bump_consumer_locks_for_qa) legitimately :refutes this: the frozen tree is genuinely
# not accepted's. That is a true refutation, not a fault.
def tree_absorbed_signal(path, sha)
  tree, ok = sh("git", "-C", path, "rev-parse", "#{sha}^{tree}", capture: true)
  return :unknown unless ok

  tree = tree.strip
  return :unknown if tree.empty?

  trees, listed = sh("git", "-C", path, "log", "--max-count=#{ACCEPTED_TREE_SCAN}", "--format=%T",
                     "origin/#{ACCEPTED_BRANCH}", capture: true)
  return :unknown unless listed

  trees.split("\n").any? { |candidate| candidate.strip == tree } ? :affirmed : :refuted
end

# Put a GEM repo's primary checkout back on `main` after the artifact build left it
# DETACHED at the frozen SHA (checkout_detached). Gems are the one place the ship
# still builds from the primary — `gem build` packages what is on disk — so it is
# the one place that has to tidy up after itself.
#
# BEST-EFFORT (warn, never abort): by the time this runs the gem is PUBLISHED and
# origin/main is pushed. A checkout that can't be restored is a cosmetic
# inconvenience in the operator's sibling; aborting the train over it would strand
# a half-shipped release for no safety gain.
def restore_gem_primary(repo)
  return if DRY

  path = repo_path(repo)
  _, co = sh("git", "-C", path, "checkout", "main", capture: true)
  unless co
    say("  ⚠ #{repo}: left on a detached HEAD (couldn't check out main) — `git -C #{path} checkout main` when free")
    return
  end
  _, ff = sh("git", "-C", path, "merge", "--ff-only", "origin/main", capture: true)
  say("  ⚠ #{repo}: main not fast-forwarded to origin/main — `git -C #{path} pull` when free") unless ff
end

# The SHIP WORKSPACE: the private, detached checkout a release WRITES in, pinned at
# the SHA the caller hands it. Same primitive as the gate's (Release::GateWorkspace), a
# different role — so it is a different directory (.worktrees/_ship), a different
# test DB (<app>_ship_test) and a different lock, and a prod deploy can never queue
# behind, or reset the tree under, a concurrent conductor's G3 gate suite.
#
# NOT the deploy's alone — BOTH conductors work here, and reading it as "the tree the
# deploy works in" is what let a `cleanup --reclaim` reclaim both repos' `_ship` desks
# mid-prepare on 2026-08-14 (bin/agent-worktree's guard asked only about the `deployer`
# claim). The tree-needing steps, by conductor:
#   * PREPARE (assembler): merge_forward_release_branches, and bump_consumer_locks_for_qa
#     — `bundle lock --update <gem> --conservative` writes each consumer's Gemfile.lock;
#   * SHIP (deployer): the auto-re-pin commit (repin_consumers — `bundle lock` again),
#     and a `repo_script` app's deploy (deploy_app — turf's bin/deploy runs its own
#     suite, reads config/*.idl.json, and pushes from the checkout it runs in).
# Everything else either conductor does to git is a ref push (push_frozen_main), which
# needs no tree at all.
def ship_workspace!(repo, sha)
  gate_workspace!(repo, sha, role: "ship")
end

# Bring a ship workspace to a runnable state for a repo whose own deploy script
# runs a SUITE there (the repo_script satellites — turf's bin/deploy runs `bin/rails
# test` before it pushes). Same preparation as a gate's: the bundle under the suite
# ruby, and a test DB PROVEN private to this workspace before `db:test:prepare`
# purges it. Without it, turf's pre-prod suite would run against the SHARED
# `turf_monster_test` — the cross-talk that false-fails green code, here at the
# worst possible moment (mid-ship, after the gems published).
#
# These are the CONDUCTOR'S OWN commands (bundle check, the DB probe,
# db:test:prepare), so they correctly run under the full gate overlay — RAILS_ENV
# =test and all. The DEPLOY SCRIPT does not (see ship_deploy_env).
def prepare_ship_workspace!(repo, path)
  prepare_gate_workspace!(repo, path, role: "ship")
end

# The env for a repo's OWN deploy script — deliberately NOT the gate overlay.
#
# It hands over exactly ONE var: DATABASE_URL, pointing at the workspace's private
# test DB, so the suite the script runs pre-prod (turf's `bin/rails test`) can't be
# poisoned by — or poison — a concurrent suite on the shared `turf_monster_test`.
# VERIFIED before shipping this: turf's FULL suite (1404 runs) is green in a fresh
# detached workspace under exactly this invocation, with no built assets and no
# node_modules.
#
# It must NOT be gate_env(), even though that would be the obvious reuse.
# Release::GateEnv sets RAILS_ENV=test (right for a gate, which runs nothing but
# test commands) — and this is a PRODUCTION DEPLOY SCRIPT. Handing it RAILS_ENV
# =test changes a contract it never agreed to: turf's bin/deploy happens to run
# only `bin/rails test`, but the next repo_script app (tax-studio) could
# precompile assets or run a rails task in its deploy, and doing that under
# RAILS_ENV=test would build the WRONG artifact and ship it. The ruby pin is out
# for the same reason: the script's toolchain is the script's business. The change
# this task makes to a satellite deploy is its CWD — a clean, pinned tree instead
# of a shared primary — and nothing else.
#
# KNOWN CONSTRAINT, for whoever registers the NEXT repo_script app: DATABASE_URL is
# a Rails BUILTIN and is not test-scoped — Rails merges it into the resolved config
# of WHATEVER env is current. It lands on the test DB here only because the one
# rails command turf's bin/deploy runs is `bin/rails test`. A deploy script that
# also ran a DEVELOPMENT-env rails command would silently connect it to
# <app>_ship_test. Harmless today (it is a scratch test DB, and nothing in a deploy
# script has business reading a local dev DB), but a repo_script deploy must not
# assume its dev database. Registry contract: config/release_repos.yml.
#
# {} for an app whose test DB is file-backed inside the workspace (SQLite) — it is
# private already, and `sh` drops an empty overlay.
def ship_deploy_env(repo)
  url = gate_database_url(repo, role: "ship")
  url.to_s.empty? ? {} : { "DATABASE_URL" => url }
end

# Stamp `merged: "main"` on a repo's member tasks right after that repo's
# `release → main` fast-forward lands on origin — the git-location signal
# (matrix: assembled+main = ff'd, prod-deploy in flight) an interrupted Avi run
# reads to skip re-ff'ing. BEST-EFFORT (warn + continue): the ffs are git no-ops
# on a re-run and Task#ship! re-stamps "main" at the record step, so a board blip
# here must never abort a mid-train prod deploy. A board WRITE → suppressed in
# --dry-run (conductor prints the plan).
def record_merged_main(slugs)
  slugs = Array(slugs).compact
  return if DRY || slugs.empty?

  step("record: merged:main for #{slugs.join(', ')} (release → main ff landed)")
  conductor(
    "Release::Conductor.record_merged!(slugs: #{slugs.inspect}, merged: 'main'); " \
    "puts({ merged_main: #{slugs.inspect} }.to_json)"
  )
rescue SystemExit, StandardError => e
  say("  ⚠ merged:main not recorded for #{slugs.join(', ')} (#{e.message}); deploy continues — ship! re-stamps it")
end

# The conductor's pre-prod gate — G4's tree-verdict READ. For each app carrying a
# registry `test_cmd` (the suite CI runs for it; a repo_script app whose own deploy
# runs its suite leaves it unset and SELF-GATES), read GitHub CI's SETTLED verdict
# for the frozen ship SHA's TREE before the irreversible deploy, and abort on
# anything but green. Nothing runs on this machine: the local suite was deleted at
# G4 (DevOps v2 Phase 4), and with it the self-skip against G3's record
# (Release::ShipSequence.ship_gate_skip?) that existed only to spare that suite.
# One tree earns one verdict (devops-v3 §5): the frozen SHA is resolved through
# resolve_release_ci_verdict EXACTLY as G3 resolves the release tip — its own run,
# polled to a conclusion, or a same-SHA / same-tree green credited from the
# accepted head — and the SOP records the verdict's SOURCE.
#
# The state table (Release::ShipSequence.ship_gate_kind, unit-tested):
#   green / credited → PASS, the SOP names the source
#   red → ABORT (a broken frozen commit) · unreadable → ABORT at once (a token
#   fault; never polled) · diverged (no credit possible AND no green from its own
#   run within the poll) → ABORT naming the divergence · held (pending / none /
#   unverified past the bound) → ABORT, let CI conclude and re-run.
#
# It reads whatever `origin/#{ACCEPTED_BRANCH}` the last fetch left and does NOT
# fetch: the ship path touches no ref before ship authority. A stale accepted ref
# can only decline a credit (the SHA's own run is the fallback) or credit an OLDER
# accepted head whose tree is identical — and a green for identical content IS a
# verdict for this tree, which is the whole rule.

# The G4 fail-closed abort text, chosen by what the gate READ (ship_gate_kind):
#   :red        — a broken frozen commit: fix on `#{RELEASE_BRANCH}`, re-run.
#   :unreadable — a token fault the gate did NOT poll (a refused token never heals
#                 mid-ship): the credential remedy.
#   :diverged   — no earlier green could vouch for this tree AND its own run gave
#                 no green in the poll window: names both halves.
#   :held       — pending/none/unverified past the poll bound (a just-pushed re-pin
#                 may still be building): let CI conclude, re-run — or take the
#                 first-class --skip-test-gate override. Never a pass.
def ship_test_gate_ci_abort(repo, frozen_sha, verdict, kind, budget: ci_poll_timeout)
  ci   = verdict[:ci]
  read = ci_detail(ci)
  override = "To ship past a verdict you believe is a false negative, use " \
             "`#{RELEASE_SELF_CMD} ship --skip-test-gate --reason \"…\"` (records a RED gate)."
  case kind
  when :red
    named = Array(ci[:failing]).join(", ")
    "test gate FAILED for #{repo}: GitHub CI called frozen #{short(frozen_sha)} " \
      "RED#{named.empty? ? '' : " (#{named})"} — aborting BEFORE the irreversible prod deploy. A red frozen SHA " \
      "must not ship: read the failing check, fix on `#{RELEASE_BRANCH}` + re-run `bin/release ship`."
  when :unreadable
    "test gate FAILED for #{repo}: GitHub CI is UNREADABLE for frozen #{short(frozen_sha)} (#{read}). The ship " \
      "gate is CI's verdict and FAILS CLOSED — an :unreadable verdict is a credential/token fault, NOT a missing " \
      "or still-running CI, so the gate did NOT poll it (a refused token never heals mid-ship). " \
      "#{CiStatus.unreadable_remedy(repo_name_with_owner(repo), cause: ci[:cause], release_grain: true)} #{override}"
  when :diverged
    "test gate HELD for #{repo}: frozen #{short(frozen_sha)} shares neither SHA nor tree with the " \
      "#{ACCEPTED_BRANCH} head (#{verdict[:diagnostic]}), so no earlier green could vouch for its tree — and its " \
      "OWN run has NO green verdict for frozen #{short(frozen_sha)} (#{read}) after polling ~#{budget}s. " \
      "The ship gate FAILS CLOSED on anything but green. Let CI conclude on the frozen SHA (or widen " \
      "RELEASE_CI_POLL_TIMEOUT), then re-run `#{RELEASE_SELF_CMD} ship`. #{override}"
  else
    "test gate HELD for #{repo}: GitHub CI has NO green verdict for frozen #{short(frozen_sha)} (#{read}) after " \
      "polling ~#{budget}s#{verdict[:diagnostic] ? " (#{verdict[:diagnostic]})" : ''}. The ship gate is " \
      "CI's verdict and FAILS CLOSED on anything but green — a just-pushed re-pin may still be PENDING. Let CI " \
      "conclude on the frozen SHA (or widen RELEASE_CI_POLL_TIMEOUT), then re-run `#{RELEASE_SELF_CMD} ship`. #{override}"
  end
end

# opt_value consumes the flag, and test_gate runs once per gated repo.
def skip_test_gate_reason
  @skip_test_gate_reason ||= opt_value("--reason").to_s.strip
end

def test_gate(repo, frozen_sha:, relock: nil)
  cmd = app_meta_for(repo)["test_cmd"].to_s
  if cmd.empty?
    step("test gate: #{repo} self-gates (no conductor test_cmd; its deploy runs tests) — skip")
    return
  end

  # THE OPERATOR ESCAPE HATCH — explicit, confirmed, and LOUD.
  #
  # The old way to ship past a gate you believed was a false negative was to blank
  # the registry's test_cmd/qa_test_cmd. That is now closed (it SILENTLY DISARMED
  # this gate — a blank test_cmd reads as "self-gates" and skips the read; the
  # registry is the gate's switch, so guard it), and closing it without a replacement would
  # WEDGE the operator: a G4 false negative with no clean override, and a config
  # edit is not one (it is un-reviewed drift in the registry the gate reads). So the
  # override is
  # first-class: it demands a reason, it asks before it skips, and it records a RED
  # gate SOP — a skipped gate is now visible in the release record forever, where
  # the old trick left one that read "already green".
  if SKIP_TEST_GATE
    reason = skip_test_gate_reason
    abort!("--skip-test-gate requires --reason \"…\" (it is recorded on the release as a red gate)") if reason.empty?
    unless confirm("⚠ SKIP the #{repo} ship test gate (`#{cmd}`) on frozen #{short(frozen_sha)}? " \
                   "CI's verdict for it will NOT be read before the irreversible prod deploy. Reason: #{reason}")
      abort!("ship aborted — test gate not skipped")
    end
    step("⚠ test gate: SKIPPED BY OPERATOR for #{repo} (--skip-test-gate) — #{reason}")
    gate_sop("ship_test_gate",
             "⚠ SKIPPED BY OPERATOR (--skip-test-gate): #{reason} — CI's verdict for `#{cmd}` was NOT read " \
             "on #{short(frozen_sha)}",
             false)
    return
  end

  # Validate the registry command even though nothing runs it here: a malformed
  # value must still abort a preview, and the SOP names it. test_cmd_argv aborts on
  # an unbalanced quote.
  test_cmd_argv(cmd)
  step("test gate: #{repo} — GitHub CI verdict for frozen #{short(frozen_sha)} " \
       "(#{cmd} ran in CI; read here, not run; before prod)")
  return if DRY

  # THE VERDICT, fail-CLOSED before the irreversible prod deploy — the same
  # resolution G3 ran on the release tip (credit, else poll), now on the frozen
  # ship SHA. Exactly two kinds pass (green, credited); everything else aborts,
  # naming what was read. The SOP carries the verdict's source.
  # A re-lock commit was pushed seconds ago, so its CI is still building: hold it
  # for the workflow-sized budget (turf's suite outlasts the flat 1200 s window).
  # The frozen SHA is normally credited from the accepted head and keeps the flat one.
  budget = relock ? ci_poll_budget_for(repo, frozen_sha) : ci_poll_timeout
  verdict = resolve_release_ci_verdict(repo, repo_path(repo), frozen_sha, budget: budget)
  kind = Release::ShipSequence.ship_gate_kind(verdict[:ci], credited: verdict[:credited],
                                                            diverged: verdict[:diverged])
  ok = Release::ShipSequence.ship_gate_pass?(kind)
  gate_sop("ship_test_gate", tree_verdict_sop(verdict, frozen_sha, cmd), ok)
  abort!(ship_test_gate_ci_abort(repo, frozen_sha, verdict, kind, budget: budget) + (relock ? relock_gate_recovery(repo, relock) : "")) unless ok

  ci_green_shas[repo] = frozen_sha
end

# { repo => sha } for every app whose GitHub CI this ship read GREEN (or credited)
# at exactly that SHA. The ONLY source of a repo_script deploy's `ci_verified_arg`:
# a skipped gate, a red or held read, or a different SHA never lands here.
def ci_green_shas
  @ci_green_shas ||= {}
end

# The extra argv a repo_script deploy gets when its suite already ran green in CI
# for the SHA it deploys: [`<ci_verified_arg>=<sha>`], else [] (the script runs its
# own suite). Declared per repo (prod_deploy.ci_verified_arg), never inferred.
def ci_verified_args(repo, adapter, frozen)
  flag = adapter["ci_verified_arg"].to_s.strip
  return [] if flag.empty? || frozen.to_s.empty?
  return [] unless ci_green_shas[repo].to_s == frozen.to_s

  ["#{flag}=#{frozen}"]
end

# `bundle lock --update <gem>` with a bounded retry/backoff for RubyGems
# propagation lag (a just-pushed version isn't always instantly resolvable).
# `conservative:` adds bundler's --conservative so a SINGLE-gem bump can't float
# the rest of the dependency graph — the prepare-side consumer bump passes it
# (the lock lands on `release` and ships; only the published gem may move).
# `bundle lock --update <gem>`, with ONE propagation ladder covering BOTH ways it
# can fail to land.
#
# `expect:` is the version the caller just published and requires to be resolved.
# Pass it and a run that EXITS ZERO WITH THE OLD VERSION STILL RESOLVED is treated
# as retryable, exactly like a non-zero exit.
#
# WHY (rel-20260809-3b8f3d, 2026-08-09): this ladder already existed, but it only
# ever retried on a non-zero exit — and the propagation bug's entire signature is
# exit 0 with the old version resolved, because the RubyGems index had not caught
# up in the seconds since our own `gem push`. So the ladder was structurally blind
# to the one condition it was written for, and the caller's read-back would abort
# on FIRST observation with zero waiting, moments after an IRREVERSIBLE push. That
# turns an ordinary, self-curing delay into a manual stop on a sweep whose whole
# posture is self-healing. One ladder, both conditions, abort only when it is
# exhausted.
def bundle_lock(path, gem, attempts: 3, conservative: false, expect: nil)
  args = ["bundle", "lock", "--update", gem]
  args << "--conservative" if conservative
  lockfile = File.join(path, "Gemfile.lock")
  # The propagation backoff's base, in seconds. Overridable ONLY so the tests can
  # drive the real ladder (including its exhaustion abort) without sleeping 15s;
  # nothing in the pipeline sets it, so every real run gets 5s → 10s.
  delay = Integer(ENV.fetch("RELEASE_BUNDLE_LOCK_BACKOFF", "5"))
  reason = nil

  attempts.times do |i|
    step("#{args.join(' ')} (cd #{path}) [#{i + 1}/#{attempts}]")
    _, ok = sh(*args, chdir: path)

    if !ok
      reason = "bundle exited non-zero"
    elsif expect.nil?
      return
    else
      # File.read can raise if bundler never wrote a lock; treat a missing lock as
      # "not landed" so it rides the ladder instead of escaping as a backtrace.
      text     = File.exist?(lockfile) ? File.read(lockfile) : ""
      resolved = Release::ShipSequence.locked_version(text, gem)
      return if Release::ShipSequence.lock_bump_landed?(text, gem, expect)

      reason = "bundle succeeded but the lock resolves #{resolved || 'nothing'}, wanted #{expect}"
    end

    break if i == attempts - 1

    say("  #{reason} — RubyGems may not have propagated #{gem} #{expect} yet; retrying in #{delay}s")
    sleep(delay)
    delay *= 2
  end

  # WAIT ON THE SURFACE BUNDLER READS — not the one this script's idempotency
  # check reads. What just failed is `bundle lock`, a BUNDLER resolution, and
  # bundler resolves through the COMPACT INDEX at index.rubygems.org/info/<gem>.
  # The versions JSON API (rubygems_versions, which answers only "already
  # published, so skip the push?") and the HTML gem page are separate services
  # with their own CDN caching: a version visible on either is not proof bundler
  # can resolve it. Send the operator to either and the false green sends them
  # back into the publish branch, where `gem push` is refused as already-live and
  # the advice becomes "bump the version" — burning a number for nothing.
  abort!("#{args.join(' ')} did not land in #{path} after #{attempts} tries (#{reason}). " \
         "This is normally RubyGems index propagation. Wait until " \
         "`curl -sS https://index.rubygems.org/info/#{gem} | tail -5` shows " \
         "#{expect || 'the published version'} — that compact index is what bundler " \
         "resolves through — then re-run; it resumes.")
end

# Plain `bundle lock` after the resolving requirement came off the Gemfile: it
# rewrites the lock's DEPENDENCIES to the committed line and must leave every
# candidate resolved. A lock that moved means the committed line does not admit the
# candidate, and a frozen install of that tree would fail.
def settle_lock!(workspace, repo, expects)
  step("bundle lock (cd #{workspace}) — settle the lock on the committed Gemfile")
  _, ok = sh("bundle", "lock", chdir: workspace)
  lockfile = File.join(workspace, "Gemfile.lock")
  text = File.exist?(lockfile) ? File.read(lockfile) : ""
  moved = expects.reject { |gem_name, version| Release::ShipSequence.lock_bump_landed?(text, gem_name, version) }
  return if ok && moved.empty?

  abort!("#{repo}: the lock did not hold #{expects.map { |g, v| "#{g} #{v}" }.join(', ')} on the committed Gemfile " \
         "(#{ok ? "it resolves #{moved.keys.map { |g| "#{g} #{Release::ShipSequence.locked_version(text, g) || 'nothing'}" }.join(', ')}" : '`bundle lock` exited non-zero'}). " \
         "Nothing was committed or pushed in #{repo}. The Gemfile line must admit the candidate: report this as a " \
         "bin/release defect with the line it wrote.")
end

# THE GEM CANDIDATE FLOW, as a literal other checkouts read AS TEXT.
#
# A prepare that publishes a candidate needs a ship that finalizes it: one that
# publishes the final and re-locks consumers off the candidate. A ship from tooling
# without the flow publishes the final and deploys the frozen lock, candidate and
# all. Two things on this machine can run a ship: the fixed-path install and the hub
# primary. So before prepare publishes a candidate it reads both for this line
# (release_entry_points, gem_flow_failures), and it stamps the release so a ship
# with the flow can tell what prepared it (gem_candidate_stamp). No stamp can stop
# tooling that does not read it; the entry-point read is what keeps such a ship
# from following a candidate, and the ship's own prerelease refusal
# (refuse_prerelease_deploy!) is the backstop for every ship that has the flow.
GEM_CANDIDATE_FLOW = "1"
GEM_CANDIDATE_FLOW_LINE = /^GEM_CANDIDATE_FLOW = "(\d+)"$/

# Every place on this machine a `bin/release ship` can be started from, as
# { label => [-> { the release.rb text, or nil when unreadable }, how to bring it up to date] }.
def release_entry_points
  root    = projects_root
  primary = repo_path(APP)
  fixed   = File.join(root, ".agents", "bin", "release.rb")
  read    = ->(path) { File.exist?(path) ? File.read(path) : nil }
  {
    "the fixed-path install (#{fixed})" =>
      [-> { read.call(fixed) },
       "run `#{File.join(primary, 'bin', 'install-agent-docs')}` from a hub primary on `main` (the ship runs it; it is non-fatal there)"],
    "the hub primary's working tree (#{File.join(primary, 'bin', 'release.rb')})" =>
      [-> { read.call(File.join(primary, "bin", "release.rb")) },
       "`git -C #{primary} checkout main && git -C #{primary} pull --ff-only` (the ship's restore-primary skips a dirty primary)"],
    "the hub primary's origin/main" =>
      [lambda {
         sh("git", "-C", primary, "fetch", "origin", "main", "--quiet", capture: true)
         text, ok = git_capture("-C", primary, "show", "origin/main:bin/release.rb")
         ok ? text : nil
       },
       "ship the release that carries the candidate flow to production first; until then prepare cannot publish a candidate"]
  }
end

# One sentence per entry point that could run a ship WITHOUT this candidate flow.
# An unreadable entry point counts: a ship nobody could read is not a ship proven safe.
def gem_flow_failures
  release_entry_points.filter_map do |label, (reader, remedy)|
    text = begin
      reader.call
    rescue StandardError
      nil
    end
    found = text.to_s[GEM_CANDIDATE_FLOW_LINE, 1]
    next if found == GEM_CANDIDATE_FLOW

    state = text.nil? ? "could not be read" : (found ? "carries candidate flow #{found}, not #{GEM_CANDIDATE_FLOW}" : "does not carry the candidate flow")
    "#{label} #{state}: a ship started there would publish the final and deploy consumers still locked to " \
      "the candidate. Fix: #{remedy}"
  end
end

# What prepare records on the release beside its candidates.
def gem_candidate_stamp(published_gems)
  { "flow" => GEM_CANDIDATE_FLOW, "gems" => published_gems.reject { |_, v| v.to_s.empty? } }
end

# The ship's read of that stamp against the candidates it found in the locks QA
# ran. A candidate the release record does not name was locked by something other
# than this flow's prepare, and is not shipped on that evidence.
def gem_stamp_problems(stamp, qa_candidates)
  stamp = stamp.is_a?(Hash) ? stamp : {}
  qa_candidates.filter_map do |gem_name, candidate|
    next if candidate.to_s.empty?

    recorded = stamp.dig("gems", gem_name).to_s
    if stamp["flow"].to_s != GEM_CANDIDATE_FLOW
      "#{gem_name}: consumers lock #{candidate}, but the release record carries " \
        "#{stamp['flow'] ? "candidate flow #{stamp['flow']}" : 'no candidate stamp'} (this ship runs flow #{GEM_CANDIDATE_FLOW})"
    elsif recorded != candidate
      "#{gem_name}: consumers lock #{candidate}, but the release record names #{recorded.empty? ? 'no candidate' : recorded}"
    end
  end
end

# --- prepare-side gem candidate publish (producer-first, BEFORE the pre-QA gate + QA) ----
#
# QA must test what production builds, and a RubyGems version can never be
# re-pushed. Both hold when prepare publishes a RELEASE CANDIDATE of each swept gem
# (x.y.z.rcN, a prerelease) and the ship publishes the final x.y.z from the same
# tree: the pre-QA gate and QA bundle the candidate through each consumer's
# committed lock, and a QA bounce strands a prerelease, never a version.
#
# The candidate differs from the final in one string, the version literal. The ship
# proves that before its push (ship_gem compares the two built gems file by file)
# and proves the push after it (the served .gem's checksum is the built one's).
#
# Everything here is idempotent for the self-healing re-run: a candidate tagged at
# the current release tip is reused, a moved tip gets the next number, an
# already-bumped lock commits nothing.

# PHASE 0 — ALLOCATE THE VERSION. The release owns the version, so THIS is where
# it gets written; every phase below only reads it.
#
# WHY IT RUNS FIRST, above phase 1's stranded-work guard: that guard exists
# BECAUSE nothing allocated. Until this landed, the conductor hand-edited
# `lib/studio/version.rb`, hand-ran `bundle lock`, and hand-committed both onto
# the gem's `accepted` before re-running prepare — the recipe qa-release.md's
# STRANDED GEM WORK row spells out, run in full for rel-20260811-573804. The
# guard was the net for the times he forgot.
#
# THE GUARD STAYS ARMED. This does not replace it and must not: allocation is
# skippable (--dry-run), refusable (below), and — like anything new — capable of
# being wrong. Phase 1 still independently re-reads the version at
# origin/release and still aborts when it has not advanced past the last tag. On
# the happy path the guard now finds nothing, which is the point; the moment
# allocation does not happen, it fires exactly as before.
#
# REFUSING IS THE FEATURE. A RubyGems number can NEVER be re-pushed, so every
# ambiguity here aborts the sweep with ZERO gems published rather than guessing:
# an unreadable `gem_bump` override, an unparseable last version, a version_file
# that declares its version twice, a `bundle lock` that did not land the number
# we just wrote. A refusal costs a re-run; a wrong allocation costs the number
# forever. The decision itself is pure and unit-tested (Release::GemVersion
# .allocation) — the shell here only supplies the git + RubyGems reads.
def allocate_gem_versions!(gem_groups, label: nil)
  return if gem_groups.empty?

  say("")
  step("gem version allocation (the RELEASE owns the version, not any PR): derive each swept gem's next version " \
       "from its members, commit it WITH its Gemfile.lock and its rolled CHANGELOG.md onto " \
       "origin/#{ACCEPTED_BRANCH}, then promote that onto origin/#{RELEASE_BRANCH} — before the publish")

  if DRY
    gem_groups.each do |group|
      step("  gem #{group['repo']}: last published (last v* tag ∪ RubyGems) + the members' bump → rewrite " \
           "#{gem_meta_for(group['repo'])['version_file']} → compile #{CHANGELOG_FRAGMENT_DIR}/ fragments into " \
           "'## Unreleased' (when the gem carries #{CHANGELOG_COMPILER}) → roll CHANGELOG.md's '## Unreleased' into the " \
           "allocated version → `bundle lock` → ONE commit of all three onto " \
           "origin/#{ACCEPTED_BRANCH} → promote onto origin/#{RELEASE_BRANCH} (a fast-forward when contained) " \
           "(skips when already advanced, unless the members now earn more or entries arrived after the roll; " \
           "REFUSES rather than guess)")
    end
    return
  end

  # TWO PHASES, for the same reason phase 1 below has two: DECIDE for every swept
  # gem before WRITING to any of them. Deciding is a pure read; writing pushes a
  # commit onto origin/accepted. Interleaving them would let gem A's version land
  # while gem B's decision is still unknown — the "mutate before validate"
  # objection that got allocation descoped when the module first shipped
  # (finding-d0621629719b). Splitting the loop answers it: a refusal anywhere
  # aborts with NOTHING written anywhere.
  #
  # And the residual risk is bounded by design. What phase 0 writes is a git
  # commit, which is REVERSIBLE; the irreversible act — `gem push` — still
  # happens only after phase 1 has validated every gem. A write-phase failure on
  # a later gem therefore leaves an earlier gem's version commit on `accepted`,
  # and that is self-healing rather than stranded: the next run reads `accepted`,
  # reads it as "already advanced", skips it, and publishes it once the sweep
  # completes. Leaving it on `accepted` is also what keeps it visible: a version
  # commit moved onto `release` ALONE is the mixed state phase 0a skips silently
  # over (see the tag-baseline note in gem_allocation_plan).
  failures = []
  plan = gem_groups.filter_map { |group| gem_allocation_plan(group, failures) }
  abort_allocation!(failures)

  plan.each { |entry| commit_gem_version!(entry["repo"], entry["tip"], entry["decision"], failures) }
  abort_allocation!(failures)

  # AND THE SAME ONE-WAY PROMOTE CARRIES IT UP. The commit is written on `accepted`,
  # so `release` — which phase 1 preflights and phase 2 publishes from — receives it
  # the only way anything reaches that branch: the `accepted → release` promote (a
  # fast-forward when `release` is contained, the batch PR otherwise), with every
  # guard that rides it (a RED `accepted`, a blind one, and the misfile guard).
  # Nothing is ever carried DOWN from `release`; that direction was weighed and rejected.
  promoted = plan.map { |entry| entry["repo"] }.uniq
  promote_accepted_to_release!(promoted, label: label) if promoted.any?
end

def abort_allocation!(failures)
  return if failures.empty?

  abort!("gem version allocation FAILED — NOTHING was published or deployed (a RubyGems version can never be " \
         "re-pushed, so allocation refuses rather than guesses):\n  - " + failures.join("\n  - "))
end

# PHASE 0a — DECIDE, WRITE NOTHING. One gem's git + RubyGems reads and the pure
# decision they feed. Returns the write plan for an `allocate`, nil for a `skip`
# or a `refuse`. Appends to `failures` instead of aborting so every swept gem is
# judged before the run stops.
def gem_allocation_plan(group, failures)
  repo = group["repo"]
  path = repo_path(repo)
  unless Dir.exist?(path)
    failures << "gem repo not found at #{path} — clone it as a sibling at the projects root"
    return
  end

  # FAIL-CLOSED FETCH, and `--tags` is load-bearing here in a way it is not for a
  # plain read: the last v* tag is half the baseline this version is derived from,
  # so a stale tag list would allocate a number that is already published.
  _, fetched = sh("git", "-C", path, "fetch", "origin", "--tags", "--quiet")
  unless fetched
    failures << "git fetch failed in gem #{repo} — a stale origin/#{RELEASE_BRANCH} or tag list must never drive " \
                "an irreversible version allocation (fail closed); fix the remote, then re-run `bin/release prepare`"
    return
  end

  # THE RUNG THIS READS AND WRITES IS `accepted` (/tasks/carry-release-commit-onto-accepted,
  # operator decision 2026-09-13). The version, its lockfile and the rolled CHANGELOG.md
  # are committed onto `accepted` and reach `release` through the ordinary batch promote,
  # so the ladder stays one-way and both branches inherit the roll from the SAME commit.
  # Writing onto `release` instead left `accepted` un-rolled, and the next promote then
  # merged an un-rolled bucket into a rolled file — a CHANGELOG conflict, or a silent
  # misfile that refuse_misfiled_changelog! now refuses (/tasks/rolled-changelog-merge-misfiles).
  out, ok = git_capture("-C", path, "rev-parse", "origin/#{ACCEPTED_BRANCH}")
  unless ok
    failures << "could not resolve origin/#{ACCEPTED_BRANCH} in #{repo} for the version allocation — fetch, then re-run"
    return
  end
  tip = out.strip
  # THE PIN HOLDS FOR A GEM TOO (task release-preflight-hardening). A gem merge that
  # reached `accepted` after the sweep is not this release's: the version commit is
  # BUILT ON THE PIN, and commit_gem_version! lands it on `accepted` by merging it into
  # the moved head (land_version_commit!), so the promote carries the pin plus the
  # version and nothing else. Before this the pin advanced to the head and the newer
  # merge rode along ("accepted moved past the swept 84b48b0 to b7db2fa", 2026-11-10).
  pin = swept_pin(repo)
  if !pin.empty? && pin != tip
    say("  gem #{repo}: `#{ACCEPTED_BRANCH}` moved past the swept #{short(pin)} to #{short(tip)} — the version " \
        "commit is built on the pin; the newer commits stay on `#{ACCEPTED_BRANCH}` for the next release")
    tip = pin
  end

  # THE TAG BASELINE STAYS ON `release`, and that is not an oversight: publish tags sit
  # on release-side commits (the publish tags the release tip), which `accepted` does not
  # contain, so `git describe` from `accepted` would walk past the newest tag and read a
  # stale floor — the one input that must never be stale, because it decides the number.
  #
  # ⚠ THE MIXED STATE THIS SPLIT ADMITS, AND NOTHING REFUSES IT YET. `current` comes from
  # `accepted` (above) while the tag floor comes from `release` (here). On a `release` that
  # carries a `Release <version>` commit `accepted` does NOT contain — a hand-set version
  # pushed to `release` alone, or a legacy pre-2026-09-13 allocation — the tag lands ahead
  # of `accepted`, `tag..accepted` is empty, and the run prints "no commits past the last
  # published tag — nothing to publish" and SKIPS. The skip is silent and reads exactly
  # like a gem with no work in it. The split is deliberate; the silence is a known gap
  # (/tasks/carry-release-commit-onto-accepted). Until something refuses it, the remedy is
  # the SOP's: never leave a version commit on `release` alone — qa-release.md step 4d.
  release_tip, release_ok = git_capture("-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}")
  unless release_ok
    failures << "could not resolve origin/#{RELEASE_BRANCH} in #{repo} for the version allocation's tag " \
                "baseline — fetch, then re-run"
    return
  end
  tag_out, tag_ok = git_capture("-C", path, "describe", "--tags", "--abbrev=0", "--match", "v*", release_tip.strip)
  tag = tag_ok ? tag_out.strip : nil

  # The same range the stranded-work guard reads, capped: allocation only needs to
  # know whether ANY work sits past the last tag, not to list it. With no tag yet
  # the range is the whole history, and the decision falls through to its
  # first-publish skip.
  ahead_out, ahead_ok = git_capture("-C", path, "log", "--oneline", "--max-count=20", tag ? "#{tag}..#{tip}" : tip)
  unless ahead_ok
    failures << "could not read #{repo} #{tag ? "#{tag}..origin/#{ACCEPTED_BRANCH}" : ACCEPTED_BRANCH} for the " \
                "version allocation — fetch, then re-run `bin/release prepare`"
    return
  end

  live = rubygems_versions(repo)
  current = gem_version_from_ref(repo, tip)
  # Read once, here: the re-run after an abort needs to know whether CHANGELOG.md
  # already rolled `current` and has gained entries since (Release::GemVersion
  # #reallocation), and the guard below judges the same text.
  changelog = changelog_at(repo, tip)
  # A fragment merged after the roll is a late entry too: judge the compiled bucket.
  # A compile failure keeps the bare text; changelog_refusal below names it.
  changelog = compiled_changelog_at(repo, tip, changelog).first || changelog if changelog

  decision = Release::GemVersion.allocation(
    current: current,
    tag_version: tag&.delete_prefix("v"),
    live_versions: live,
    ahead_commits: ahead_out.lines.map(&:chomp).reject { |l| l.strip.empty? },
    members: gem_version_members(group),
    pending_entries: changelog ? Release::Changelog.refold?(changelog, version: current) : false
  )

  if decision.refuse?
    failures << "gem #{repo}: REFUSING to allocate a version — #{decision.reason}. Fix what that names, then " \
                "re-run `bin/release prepare`; it resumes"
    return nil
  end

  unless decision.allocate?
    say("  gem #{repo}: #{decision.reason} — nothing allocated")
    return nil
  end

  # THE CHANGELOG GUARD, read HERE — in the decide phase, where nothing has been
  # written and nothing published — and gated on `allocate?` because that is
  # exactly where the roll below happens. A gem the sweep is not versioning is a
  # gem this has no business holding up.
  if (refusal = changelog_refusal(repo, tip, published_version(tag, live), replaces: decision.replaces))
    failures << "gem #{repo}: #{refusal}"
    return nil
  end

  { "repo" => repo, "tip" => tip, "decision" => decision }
end

# The version this gem last actually RELEASED — the higher of the last v* tag and
# the highest version live on RubyGems, the same pair Release::GemVersion derives
# its floor from. nil when neither record has one (a first publish).
def published_version(tag, live_versions)
  Release::GemVersion.highest_version([tag&.delete_prefix("v"), *Release::GemVersion.live_numbers(live_versions)])
end

# CHANGELOG.md at the allocation tip (origin/accepted), or nil when the repo tracks none.
#
# A gem with NO changelog is not refused. The registry declares no `changelog`
# key, so its absence breaks no stated contract, and holding an irreversible
# pipeline on an optional file it never promised is over-reach. All three
# ecosystem repos ship one; this path is the theoretical case, and it says so out
# loud rather than passing in silence.
def changelog_at(repo, tip)
  text, ok = git_capture("-C", repo_path(repo), "show", "#{tip}:CHANGELOG.md")
  ok ? text : nil
end

# nil when the gem is safe to roll; the refusal sentence otherwise.
#
# A RE-allocation (`replaces`) is judged on the file it will actually roll: the
# unpublished section folded back into the bucket. Judged as it stands, that
# section is a heading AHEAD of the last published version, and the guard would
# refuse the very re-run that exists to fix it.
def changelog_refusal(repo, tip, published, replaces: nil)
  text = changelog_at(repo, tip)
  unless text
    say("  gem #{repo}: no CHANGELOG.md at origin/#{ACCEPTED_BRANCH} — nothing to roll")
    return nil
  end

  # Judge the file the roll will actually move: the bucket WITH the fragments the
  # version commit compiles into it (compile_changelog_fragments!), not the bare file.
  text, refusal = compiled_changelog_at(repo, tip, text)
  return refusal if refusal

  text = Release::Changelog.unroll(text, version: replaces) || text if replaces
  Release::Changelog.refusal(text, published_version: published)
end

# The member descriptors Release::GemVersion derives the bump from. The repo plan
# carries `task_kind` (feature/bug/chore) beside its own `kind` (gem/app); this
# renames it to the key the module reads, so the two kinds can never be confused
# at the point a version is computed from one of them.
def gem_version_members(group)
  (group["members"] || []).map do |m|
    { "slug" => m["slug"], "kind" => m["task_kind"], "risk_tags" => m["risk_tags"], "gem_bump" => m["gem_bump"] }
  end
end

# PHASE 0b — THE WRITE. version_file + Gemfile.lock + the rolled CHANGELOG.md in
# ONE commit, pushed onto origin/accepted by ref, fast-forward-checked, and carried
# to origin/release by the ordinary batch promote. The
# changelog joined this commit on 2026-09-09 (/tasks/release-prepare-skips-changelog);
# before that prepare published and tagged without ever touching the file, so
# every release since studio-engine 0.39.0 left its entries filed under
# '## Unreleased' — thirty-five minor versions of shipped history by 0.74.4, and
# four in solana-studio. Built in the gem's ship workspace
# pinned at the accepted tip — the same never-touch-the-primary mechanics as the
# consumer lock bump below, which matters more than usual for a gem, because the
# artifact `gem build` packages is read from that primary checkout.
def commit_gem_version!(repo, tip, decision, failures)
  version      = decision.version
  version_file = gem_meta_for(repo)["version_file"].to_s

  with_ship_workspace(repo) do
    workspace  = ship_workspace!(repo, tip)
    ws_version = File.join(workspace, version_file)
    unless File.exist?(ws_version)
      failures << "gem #{repo}: #{version_file} is missing at origin/#{ACCEPTED_BRANCH} — check its `version_file` " \
                  "in config/release_repos.yml"
      next
    end

    rewritten = Release::GemVersion.rewrite_version(File.read(ws_version), version)
    if rewritten.nil?
      failures << "gem #{repo}: #{version_file} does not declare EXACTLY ONE version literal — refusing to " \
                  "rewrite it blind; set it to #{version} by hand and commit it onto #{ACCEPTED_BRANCH}, then re-run"
      next
    end
    File.write(ws_version, rewritten)

    compiled = compile_changelog_fragments!(repo, workspace, failures)
    next if compiled == :failed

    rolled = roll_changelog!(repo, workspace, version, failures, replaces: decision.replaces)
    next if rolled == :failed

    next unless relock_gem_workspace!(repo, workspace, version, failures)

    staged = [version_file, lock_tracked?(workspace) ? "Gemfile.lock" : nil, rolled ? CHANGELOG_FILE : nil].compact
    sh("git", "-C", workspace, "add", "--", *staged)
    # -A: the compile DELETED the fragments it folded in, and a plain add of a
    # removed path stages nothing.
    sh("git", "-C", workspace, "add", "-A", "--", CHANGELOG_FRAGMENT_DIR) if compiled == true
    # NOTHING TO COMMIT IS SAID, NOT SKIPPED IN SILENCE. When origin/accepted already
    # carries the version file, its lock and its changelog at this version (a hand
    # bump the refusal above asks for, or a re-roll that moved nothing), `git commit`
    # exits 1 and its "nothing to commit" went nowhere, so the log could not tell a
    # no-op from a failure. The tree already IS the version commit: say so, push
    # nothing, and carry on.
    _, staged_clean = git_capture("-C", workspace, "diff", "--cached", "--quiet")
    if staged_clean
      step("  gem #{repo}: #{version} — nothing to commit: origin/#{ACCEPTED_BRANCH} already carries " \
           "#{staged.join(', ')} at #{version}, so no version commit was made and nothing was pushed")
      next
    end
    message = "Release #{version}"
    message += " (re-allocated over unpublished #{decision.replaces})" if decision.replaces
    commit_out, committed = sh("git", "-C", workspace, "commit", "-m", message, capture: true)
    unless committed
      failures << "gem #{repo}: could not commit #{version} in the ship workspace " \
                  "(git: #{commit_out.to_s.strip.lines.last(3).join(' ').strip})"
      next
    end

    version_sha, read = git_capture("-C", workspace, "rev-parse", "HEAD")
    version_sha = read ? version_sha.strip : ""
    next unless land_version_commit!(repo, workspace, version, version_sha, failures)

    # The version commit is now what this release promotes for the gem: advance the
    # pin to it, or the promote below would land the pre-version tree (swept_ref).
    # The version commit itself, never a merge land_version_commit! made: that merge
    # also carries the commits that wait for the next release.
    swept_shas[repo] = version_sha unless swept_pin(repo).empty? || version_sha.empty?

    step("  gem #{repo}: allocated #{version} — #{decision.reason}; committed with its lockfile onto " \
         "origin/#{ACCEPTED_BRANCH}")
  end
end

# Land the version commit (HEAD of the ship workspace, built on the swept pin) on
# origin/accepted. Fast-forward-checked (no --force): when `accepted` is still the
# pin, the plain push lands it. When a merge reached `accepted` after the sweep, the
# push is refused, and the version commit is MERGED into the live head instead, so
# `accepted` keeps both and `release` (which the promote moves to the version commit)
# still carries nothing `accepted` lacks. A merge that conflicts, or a push refused
# again, fails closed with nothing published. Answers true when the commit landed.
def land_version_commit!(repo, workspace, version, version_sha, failures)
  _, pushed = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{ACCEPTED_BRANCH}", capture: true)
  return true if pushed

  if swept_pin(repo).empty? || version_sha.empty?
    failures << "gem #{repo}: could not push #{version} to origin/#{ACCEPTED_BRANCH} (did #{ACCEPTED_BRANCH} move?)"
    return false
  end

  _, fetched = sh("git", "-C", workspace, "fetch", "origin", ACCEPTED_BRANCH, "--quiet", capture: true)
  head = fetched ? ref_sha(workspace, "origin/#{ACCEPTED_BRANCH}") : ""
  if head.empty?
    failures << "gem #{repo}: could not push #{version} to origin/#{ACCEPTED_BRANCH}, and could not read its head to merge onto"
    return false
  end

  sh("git", "-C", workspace, "checkout", "--quiet", "--detach", head, capture: true)
  merge_out, merged = sh("git", "-C", workspace, "merge", "--no-ff", "--no-edit", "-m",
                         "Merge Release #{version} onto #{ACCEPTED_BRANCH}", version_sha, capture: true)
  unless merged
    sh("git", "-C", workspace, "merge", "--abort", capture: true)
    failures << "gem #{repo}: #{ACCEPTED_BRANCH} moved past the swept pin and Release #{version} does not merge onto " \
                "#{short(head)} cleanly (git: #{merge_out.to_s.strip.lines.last(2).join(' ').strip}); nothing was " \
                "published — re-run `bin/release prepare`, which pins the new head"
    return false
  end

  _, pushed = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{ACCEPTED_BRANCH}", capture: true)
  unless pushed
    failures << "gem #{repo}: could not push the merge of #{version} to origin/#{ACCEPTED_BRANCH} (did it move again?)"
    return false
  end

  step("  gem #{repo}: #{ACCEPTED_BRANCH} moved past the swept pin, so #{version} (#{short(version_sha)}) was merged " \
       "onto it; the promote carries #{short(version_sha)} alone")
  true
end

CHANGELOG_FILE = "CHANGELOG.md"

# CHANGELOG FRAGMENTS (/tasks/changelog-fragments). An engine PR adds
# `changelog.d/<slug>.<kind>.md` instead of editing `## Unreleased`, because GitHub's
# merge check ignores the file's `merge=union` driver and 39 of 40 engine PRs collided
# on it. The GEM owns the format and the compiler (`bin/changelog-compile`, which folds
# every fragment into `## Unreleased` by kind and deletes it); the release only calls
# it, in the version commit, BEFORE the roll, so the fragments land under the
# allocated version and leave the tree in the same commit.
#
# A NO-OP for a tree without both the folder and the compiler: an older engine SHA,
# solana-studio, turf-vault. Such a tree rolls exactly as it did before.
CHANGELOG_FRAGMENT_DIR = "changelog.d"
CHANGELOG_COMPILER = "bin/changelog-compile"

def changelog_fragments?(dir)
  File.directory?(File.join(dir, CHANGELOG_FRAGMENT_DIR)) &&
    File.file?(File.join(dir, CHANGELOG_COMPILER)) &&
    File.file?(File.join(dir, CHANGELOG_FILE))
end

# Runs the gem's own compiler over `dir`. [:none | :compiled | :failed, output].
def run_changelog_compiler(dir)
  return [:none, ""] unless changelog_fragments?(dir)

  out, status = bounded_capture2e(RbConfig.ruby, File.join(dir, CHANGELOG_COMPILER), "--root", dir,
                                  deadline: command_deadline, chdir: dir)
  [status.success? ? :compiled : :failed, out.to_s]
end

# THE DECIDE-PHASE READ. CHANGELOG.md as the version commit will roll it: the gem's
# CHANGELOG.md, changelog.d/ and bin/ at `tip`, extracted to a scratch directory, and
# compiled there by the gem's own compiler. [text, nil] on success (the input text
# when the tree carries no fragments), [nil, refusal] when the fragments do not
# compile, so a bad fragment aborts the sweep with nothing written.
def compiled_changelog_at(repo, tip, text)
  path = repo_path(repo)
  listed, ok = git_capture("-C", path, "ls-tree", "--name-only", tip, "--", CHANGELOG_FRAGMENT_DIR, CHANGELOG_COMPILER)
  names = ok ? listed.lines.map(&:strip) : []
  return [text, nil] unless names.include?(CHANGELOG_FRAGMENT_DIR) && names.include?(CHANGELOG_COMPILER)

  Dir.mktmpdir("changelog-compile") do |dir|
    tar = File.join(dir, "tree.tar")
    _, archived = git_capture("-C", path, "archive", "--format=tar", "-o", tar, tip, "--",
                              CHANGELOG_FILE, CHANGELOG_FRAGMENT_DIR, "bin")
    tree = File.join(dir, "tree")
    FileUtils.mkdir_p(tree)
    unpacked = archived && bounded_capture2e("tar", "-xf", tar, "-C", tree).last.success?
    return [nil, "could not extract #{CHANGELOG_FRAGMENT_DIR}/ at origin/#{ACCEPTED_BRANCH} to compile it"] unless unpacked

    state, out = run_changelog_compiler(tree)
    return [text, nil] if state == :none
    if state == :failed
      return [nil, "its #{CHANGELOG_FRAGMENT_DIR}/ fragments do not compile (#{CHANGELOG_COMPILER}): " \
                   "#{out.strip.lines.last(4).join(' ').squeeze(' ')} — fix the fragment on #{ACCEPTED_BRANCH}, " \
                   "then re-run `bin/release prepare`"]
    end

    [File.read(File.join(tree, CHANGELOG_FILE), encoding: "UTF-8"), nil]
  end
end

# THE WRITE-PHASE COMPILE, in the ship workspace. true when fragments were compiled
# (stage changelog.d/), false when there were none, :failed when the compiler refused
# — unreachable after compiled_changelog_at passed in the decide phase, so it fails
# LOUDLY rather than rolling a changelog that left fragments behind.
def compile_changelog_fragments!(repo, workspace, failures)
  state, out = run_changelog_compiler(workspace)
  case state
  when :none then false
  when :compiled
    step("  gem #{repo}: #{out.strip.lines.last.to_s.strip}")
    # The compiler reports "no fragments" as success: nothing to stage.
    _, clean = git_capture("-C", workspace, "diff", "--quiet", "--", CHANGELOG_FRAGMENT_DIR, CHANGELOG_FILE)
    !clean
  else
    failures << "gem #{repo}: #{CHANGELOG_COMPILER} failed in the ship workspace even though the decide phase " \
                "compiled the same fragments (#{out.strip.lines.last(3).join(' ').squeeze(' ')}). Nothing was committed"
    :failed
  end
end
SECRET_PREWARM_DEADLINE = 120

# THE ROLL — the step that was missing, and the whole point of this change.
#
# `## Unreleased` becomes `## <version> — <date>` with the bucket left in place,
# empty, ready for the next cycle. It rides the SAME commit as version_file and
# Gemfile.lock, which is deliberate on two counts: the changelog can never end up
# on a different SHA from the version it names, and the write lands in phase 0b —
# a reversible git commit onto origin/accepted — BEFORE the irreversible `gem
# push` in phase 2. The published artifact and its v* tag therefore both carry a
# changelog that already names the release.
#
# It writes no prose. Every bullet it moves was authored by a builder and merged
# through review; the only new text is the heading, which is the version this
# release just allocated and the date it published. `Release::Changelog` holds
# the parsing, the dialect and the transform, where tests can hold them.
#
# Returns true when CHANGELOG.md was rewritten (stage it), false when there is
# nothing to roll, and :failed when the file is there but the roll could not be
# made — which should be unreachable, because gem_allocation_plan already refused
# every unrollable shape in the decide phase. If the two ever disagree, that is a
# defect in this pair and it fails LOUDLY here rather than publishing a gem whose
# changelog quietly stayed behind.
def roll_changelog!(repo, workspace, version, failures, replaces: nil)
  path = File.join(workspace, CHANGELOG_FILE)
  return false unless File.exist?(path)

  text = File.read(path)
  # A re-allocation first folds the unpublished section it supersedes back into
  # the bucket (Release::Changelog.unroll), so the roll below files every entry
  # of this release under ONE heading, the version it will actually ship as.
  if replaces && (unrolled = Release::Changelog.unroll(text, version: replaces))
    step("  gem #{repo}: folded the unpublished '#{replaces}' section back into '## Unreleased' to roll it again")
    text = unrolled
  end
  date   = Time.now.strftime("%Y-%m-%d")
  rolled = Release::Changelog.roll(text, version: version, date: date)
  if rolled.nil?
    failures << "gem #{repo}: CHANGELOG.md could not be rolled into #{version} even though the changelog guard " \
                "passed — the guard and the roll disagree about this file, which is a defect in bin/release, not " \
                "in the repo. Nothing was committed"
    return :failed
  end

  File.write(path, rolled)
  heading = Release::Changelog.heading_for(version, date, Release::Changelog.dialect(text))
  entries = Release::Changelog.unreleased_entries(text).size
  step("  gem #{repo}: rolled '## Unreleased' into '#{heading}' " \
       "(#{entries.zero? ? 'no entries — the heading records the release' : "#{entries} line(s)"})")
  true
end

# TRAP, and the reason the lock is not optional: studio-engine bundles ITSELF as
# a path gem, so its OWN Gemfile.lock names its OWN version (`PATH / remote: . /
# studio-engine (0.38.0)`), and CI installs FROZEN (`bundler-cache: true`). A
# version commit whose lockfile stayed behind therefore dies in `bundle install`
# before a single test runs — and it is INVISIBLE locally, because a local
# `bundle install` quietly regenerates the lock and hides the omission.
#
# So the lock is regenerated and READ BACK in the same breath. Plain `bundle
# lock` (not `--update <gem>`): bundler re-reads a path gemspec on every resolve,
# so this rewrites the PATH spec and nothing else — MEASURED on studio-engine
# 0.38.0 → 0.39.0, a one-line diff.
#
# ASSERT, DO NOT INFER — the lesson `bundle_lock` above was rewritten for. Note
# WHICH read: `locked_version` scans GEM sections ONLY and answers nil for a gem
# in its own lock, so asserting through it would have looked like a guard and
# checked nothing. `path_locked_version` reads the PATH spec; both are tried so
# this also covers a gem that does not self-bundle.
#
# Returns true when the lock is settled (including "this repo tracks no lock" —
# solana-studio does not), false when it failed and the reason is recorded.
def relock_gem_workspace!(repo, workspace, version, failures)
  return true unless lock_tracked?(workspace)

  _, locked = sh("bundle", "lock", chdir: workspace)
  unless locked
    failures << "gem #{repo}: `bundle lock` failed after writing #{version} — the version commit must carry its " \
                "Gemfile.lock (CI installs frozen), so nothing was committed"
    return false
  end

  text     = File.read(File.join(workspace, "Gemfile.lock"))
  resolved = Release::ShipSequence.path_locked_version(text, repo) ||
             Release::ShipSequence.locked_version(text, repo)
  return true if resolved == version

  failures << "gem #{repo}: `bundle lock` left Gemfile.lock resolving #{resolved.inspect}, wanted #{version} — " \
              "refusing to commit a version its own lockfile contradicts (CI installs frozen and would fail " \
              "before running a test)"
  false
end

def lock_tracked?(workspace)
  _, ok = sh("git", "-C", workspace, "ls-files", "--error-unmatch", "--", "Gemfile.lock", capture: true)
  ok
end

# PHASE 1 — VALIDATE EVERY GEM, PUBLISH NOTHING. A RubyGems push can never be
# re-pushed, so every check THIS PHASE OWNS runs for EVERY swept gem BEFORE the
# first push: repo cloned, buildable primary (the artifact builds from disk),
# FAIL-CLOSED fetch (a stale origin/release must never drive an irreversible
# decision), version_file parses, stranded-work guard (ORDERING — the version
# must be strictly newer than the last published tag; equal, backward, and
# unparseable all block), and a consuming app IN THIS SWEEP whose
# origin/release Gemfile declares the gem — without one the published gem would
# assemble QA-green with QA never bundling it (the gem-only bypass). ANY
# failure aborts with every finding named and ZERO gems published. Returns the
# validated publish plan phase 2 executes.
#
# WHAT PHASE 1 DOES **NOT** COVER (be precise — an overclaim here is exactly the
# kind of green badge on wrong behavior this PR exists to remove):
#   * The gem's own `release_check`/`gem build` runs inside publish_gem, in
#     PHASE 2 (see :1019-1028). So a gem whose BUILD is red is caught only when
#     its turn to publish arrives — with an earlier gem already pushed. Phase 1
#     shrinks the multi-gem blast radius to build failures alone; it does not
#     eliminate it. Closing that fully means building every gem artifact up
#     front (a real cost for the rare multi-gem sweep) — deliberately deferred,
#     and NOT claimed here.
#   * `already_live` is read from RubyGems in phase 1 and consumed in phase 2 —
#     a TOCTOU on a network read. Worst case is a redundant push that RubyGems
#     rejects and publish_gem aborts on, loudly. Fail-closed, so it is a wasted
#     run, never a wrong publish.
def validate_gems_for_qa(gem_groups, app_groups)
  return [] if gem_groups.empty?

  say("")
  if Release::GemFlow.final?
    step("gem final publish (producer-first, BEFORE the pre-QA gate + any QA deploy): preflight EVERY swept " \
         "gem, then publish its FINAL version from origin/#{RELEASE_BRANCH}, then bump consumer locks to it — " \
         "the ship deploys the gated SHAs and re-locks nothing (docs/agents/system/gem-release-flow.md)")
  else
    step("gem candidate publish (producer-first, BEFORE the pre-QA gate + any QA deploy): " \
         "preflight EVERY swept gem, then publish a release candidate from origin/#{RELEASE_BRANCH}, then bump " \
         "consumer locks to it — the final version is published by `bin/release ship`")
  end

  if DRY && Release::GemFlow.final?
    gem_groups.each do |group|
      step("  gem #{group['repo']}: preflight (fail-closed fetch → version parses → stranded-work guard " \
           "(commits past the last tag with an unbumped version_file ABORT) → a swept consumer declares " \
           "the gem) — ALL swept gems validate BEFORE the first push → then publish <version> of the " \
           "origin/#{RELEASE_BRANCH} tree to RubyGems (reuse it when already live) → tag v<version>")
    end
    return gem_groups.map { |g| { "repo" => g["repo"], "version" => "", "dry" => true } }
  end

  if DRY
    gem_groups.each do |group|
      step("  gem #{group['repo']}: preflight (fail-closed fetch → version parses → stranded-work guard " \
           "(commits past the last tag with an unbumped version_file ABORT) → a swept consumer declares " \
           "the gem) — ALL swept gems validate BEFORE the first push → then publish candidate " \
           "<version>.rc<n> of the origin/#{RELEASE_BRANCH} tree to RubyGems (reuse the one tagged at this " \
           "tip) → tag rc-<version>.rc<n>")
    end
    return gem_groups.map { |g| { "repo" => g["repo"], "version" => "", "dry" => true } }
  end

  failures = []
  # GEM-ONLY candidate. A self-gated gem (its registry `release_check` is its own
  # release-candidate verdict) MAY be its own release: it gates at G3 on its OWN
  # suite's CI (pre_qa_gate's gem pass), and the RubyGems publish is its prod
  # deploy — no consuming app is required. So skip this abort when EVERY swept gem
  # is self-gated. A NON-self-gated gem-only sweep (e.g. solana-studio, no
  # release_check) still aborts exactly as before: with no consumer it would
  # publish and assemble QA-green with nothing ever exercising the gem.
  if app_groups.empty? && !gem_groups.all? { |g| self_gated_gem?(g["repo"]) }
    non_self_gated = gem_groups.reject { |g| self_gated_gem?(g["repo"]) }.map { |g| g["repo"] }
    failures << "the sweep carries #{gem_groups.map { |g| g['repo'] }.join(', ')} but NO app member, and " \
                "#{non_self_gated.join(', ')} #{non_self_gated.size == 1 ? 'is' : 'are'} not self-gated " \
                "(no `release_check` in config/release_repos.yml) — a non-self-gated gem-only candidate would " \
                "publish with no consumer lock bump, no pre-QA gate, and no QA deploy, then assemble QA-green " \
                "untested; enroll the consuming app in the sweep (or eject the gem member). A self-gated gem " \
                "may release alone."
  end
  consumers = validated_consumer_gemfiles(app_groups, failures)

  plan = []
  gem_groups.each do |group|
    repo = group["repo"]
    path = repo_path(repo)
    unless Dir.exist?(path)
      failures << "gem repo not found at #{path} — clone it as a sibling at the projects root"
      next
    end

    # The artifact is BUILT from the gem's primary checkout (`gem build` packages
    # what is ON DISK) — ship_preflight's one surviving primary hazard.
    dirt = Release::ShipSequence.gem_build_offenders([repo_git_state(repo, path)])
    if dirt.any?
      failures << Release::ShipSequence.gem_build_message(dirt, root: projects_root)
      next
    end

    _, fetched = sh("git", "-C", path, "fetch", "origin", "--tags", "--quiet")
    unless fetched
      failures << "git fetch failed in gem #{repo} — a stale origin/#{RELEASE_BRANCH} must never drive an " \
                  "irreversible publish (fail closed); fix the remote, then re-run `bin/release prepare`"
      next
    end

    out, ok = git_capture("-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}")
    unless ok
      failures << "could not resolve origin/#{RELEASE_BRANCH} in #{repo} for the gem publish — " \
                  "fetch, then re-run `bin/release prepare`"
      next
    end
    tip = out.strip

    version = gem_version_from_ref(repo, tip)
    if version.empty?
      failures << "could not resolve a version for gem #{repo} at origin/#{RELEASE_BRANCH} — " \
                  "check #{repo}/#{gem_meta_for(repo)['version_file']}"
      next
    end

    # The clean-env verdict, collected like every other gem precondition so a bad
    # one aborts with ZERO gems published rather than after the first push.
    if (ci_failure = gem_ci_failure(repo, tip, version))
      failures << ci_failure
    end

    if (stranded = stranded_gem_failure(repo, path, tip, version))
      failures << stranded
      next
    end

    # Per-gem no-consumer guard. A self-gated gem does NOT need a consuming app to
    # be QA'd — its own suite is its verdict (pre_qa_gate's gem pass) — so skip
    # this check for it. A non-self-gated gem still requires a swept consumer that
    # bundles it, or the published gem would assemble QA-green with QA never
    # exercising it.
    if app_groups.any? && !self_gated_gem?(repo) &&
       consumers.none? { |_, text| Release::ShipSequence.consumer_bump_action(text, repo, version) != :absent }
      failures << "gem #{repo} #{version} has no consuming app in this sweep (checked: " \
                  "#{consumers.keys.join(', ')}) — the published gem would assemble QA-green with QA never " \
                  "bundling it; enroll the consuming app (or eject the gem member)"
      next
    end

    # Which version consumers lock for QA: the final when it is already live, else
    # a candidate of it (reused when one is live and tagged at this tip).
    if Release::GemFlow.final?
      # THE FINAL FLOW (docs/agents/system/gem-release-flow.md): consumers lock the
      # final itself, published here unless it is already live from this tree.
      action = Release::GemFlow.prepare_action(final: version, live: rubygems_versions(repo))
      plan << { "repo" => repo, "tip" => tip, "version" => version, "already_live" => action.final_live?,
                "candidate" => nil, "candidate_live" => false, "publish_final" => action.publish? }
      next
    end

    candidate = gem_candidate_plan(repo, path, tip, version)
    plan << { "repo" => repo, "tip" => tip, "version" => version, "already_live" => candidate.final_live?,
              "candidate" => candidate.final_live? ? nil : candidate.version, "candidate_live" => candidate.reuse? }
  end

  # A candidate needs a ship that finalizes it. Asked last, and only when this sweep
  # would publish or lock one, so every other finding is named in the same abort.
  failures.concat(gem_flow_failures) if plan.any? { |entry| !entry["candidate"].to_s.empty? }

  if failures.any?
    abort!("gem publish preflight FAILED — NOTHING was published (every swept gem validates before the " \
           "first irreversible push):\n  - " + failures.join("\n  - "))
  end
  plan
end

# The candidate decision for one gem at its release tip (Release::GemCandidate.plan):
# the RubyGems listing, the `rc-` tags at the tip, and every `rc-` tag in the repo.
# The caller has already fetched with --tags.
def gem_candidate_plan(repo, path, tip, final)
  at_tip, = git_capture("-C", path, "tag", "--points-at", tip, "--list", "#{Release::GemCandidate::TAG_PREFIX}*")
  all, = git_capture("-C", path, "tag", "--list", "#{Release::GemCandidate::TAG_PREFIX}*")
  Release::GemCandidate.plan(final: final, live: rubygems_versions(repo),
                             tip_tags: at_tip.to_s.lines.map(&:strip), all_tags: all.to_s.lines.map(&:strip))
end

# Phase 1's consumer read: each swept app's Gemfile AT origin/release, behind a
# FAIL-CLOSED fetch (the same stale-ref discipline as the gems). An app with no
# Gemfile at the tip simply cannot consume — that alone is not a failure; the
# per-gem coverage check above decides.
def validated_consumer_gemfiles(app_groups, failures)
  app_groups.each_with_object({}) do |group, gemfiles|
    repo = group["repo"]
    path = repo_path(repo)
    unless Dir.exist?(path)
      failures << "app repo not found at #{path} — clone it as a sibling at the projects root"
      next
    end
    _, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet")
    unless fetched
      failures << "git fetch failed in #{repo} — refusing to preflight gem consumers against a " \
                  "possibly-stale origin/#{RELEASE_BRANCH} (fail closed)"
      next
    end
    text, ok = git_capture("-C", path, "show", "origin/#{RELEASE_BRANCH}:Gemfile")
    gemfiles[repo] = ok ? text : ""
  end
end

# PHASE 2 — the publish loop, run ONLY after phase 1 validated every swept gem. No
# new decisions here: the plan carries the tip, the final version and the candidate
# phase 1 resolved.
# THE CLEAN-ENV VERDICT FOR A GEM'S TIP — the check in front of the one
# irreversible step in this whole pipeline.
#
# WHAT IT CLOSES. publish_gem authorised itself from a LOCAL `bin/release-check
# --build` — whatever bundle, whatever Ruby, whatever half-installed state the
# conductor's laptop happens to carry — and then pushed to RubyGems, which can
# NEVER be un-pushed. Every other shippable tip here earns a clean-env verdict
# before it moves; the gem's did not, and the gem is the one artifact with no
# rollback. The verdict already EXISTED and was simply never read.
#
# IT RUNS IN PHASE 1 (validate_gems_for_qa), NOT beside the push. That placement
# is the fix for a defect review found in the first version: with the check in the
# publish loop, a studio-engine + solana-studio sweep pushed studio-engine to
# RubyGems and THEN aborted on the second gem — a partial publish of the
# unrecoverable artifact, which is precisely what this task exists to prevent.
# validate_gems_for_qa holds exactly one invariant and says so in its own abort
# text: EVERY swept gem validates before the FIRST irreversible push.
#
# A DECLARED CI-LESS GEM IS SKIPPED, not waited on — a gem GemCiWorkflows maps to
# an explicit nil. No registered gem is in that state today: solana-studio was the
# live example until 2026-08-20, when it shipped a "Gem CI" lane with its Rails
# engine and the map was repointed. The branch stays for the next such gem, and it
# earns its keep — before this exemption the
# gate folded its absent verdict to :none, polled the FULL 1200s window, then told
# the operator to go and watch a run that does not and never will exist. A gate
# that can never pass is not a gate, it is an outage.
#
# AN UNMAPPED GEM IS NOT EXEMPT. Absence of a declaration is not a declaration of
# absence: a gem nobody added to the map is BLIND, and blind must fail closed, or
# the next gem to arrive inherits a silent bypass.
def gem_ci_failure(repo, sha, version)
  return nil if DRY

  if GemCiWorkflows.declared_ci_less?(repo)
    say("  gem CI gate: #{repo} declares no suite workflow (GemCiWorkflows) — skipping the clean-env " \
        "verdict for #{short(sha)}; its own release-check is the only gate it has")
    return nil
  end

  say("  gem CI gate: GitHub's verdict for #{repo}@#{short(sha)} — the tip this publish would push")
  # Held for the WORKFLOW-SIZED budget, not the flat window: the verdict carries Consumer
  # CI, which outlasts 1200 s on a fresh tip (see ci_poll_budget_for). Still fail-closed.
  ci = poll_ci_verdict(repo, sha, budget: ci_poll_budget_for(repo, sha))
  return nil if ci_pass?(ci)

  gem_ci_abort(repo, sha, version, ci)
end

# The refusal text, factored out so it is unit-testable and so the operator is
# told what to DO rather than only what failed. A publish that stops here has
# pushed NOTHING — the whole point of gating in phase 1.
def gem_ci_abort(repo, sha, version, ci)
  "#{repo} #{version}: GitHub CI is #{ci_detail(ci)} for #{short(sha)}, the exact tip this " \
    "publish would push. NOTHING WAS PUBLISHED — the version is still free and this run can be " \
    "re-run once CI is green. A gem push cannot be undone, so this gate will not credit a local " \
    "release-check alone: that run proves the tree is good ON THIS MACHINE, and the class of " \
    "failure it cannot see is exactly the one that reaches every consumer. Watch the run; on a red, " \
    "find the cause and fix it forward (never a hand re-run), then re-run this sweep."
end

# Returns { repo => the version consumers LOCK for QA }: a candidate x.y.z.rcN, or
# the final when it was already live. No final version is ever pushed here; that is
# `bin/release ship`'s act, after QA is green.
def publish_gems_for_qa(gem_plan)
  return {} if gem_plan.empty?

  published = {}
  gem_plan.each do |gem|
    repo = gem["repo"]
    if gem["dry"] && Release::GemFlow.final?
      step("  gem #{repo}: release-check --build → gem build + gem push <version> (the FINAL) → tag v<version> → " \
           "confirm the served checksum (when already live: compare the served gem with this tree, then ensure " \
           "the tag) — the ship re-locks nothing")
      published[repo] = ""
      next
    elsif gem["dry"]
      step("  gem #{repo}: gem build + gem push (candidate) <version>.rc<n> — a prerelease; the final " \
           "<version> is pushed by `bin/release ship`")
      published[repo] = ""
      next
    end

    final  = gem["version"]
    locked = gem["candidate"].to_s.empty? ? final : gem["candidate"]
    if gem["publish_final"]
      step("  gem #{repo} #{final}: publish the FINAL from origin/#{RELEASE_BRANCH} (#{short(gem['tip'])}) — " \
           "consumers lock it before the pre-QA gate, and the ship deploys those gated SHAs with no re-lock")
      publish_gem_final_for_qa(repo, gem["tip"], final)
      (@prepare_live ||= []) << "gem #{repo} #{final} (the FINAL) PUBLISHED to RubyGems and tagged v#{final}. " \
                                "If this release does not ship it, #{final} is burned: leave it (never yank), and " \
                                "the next prepare allocates the next patch once the gem's tree changes"
    elsif gem["already_live"]
      say("  gem #{repo} #{final} is already live on RubyGems — consumers lock the final; no candidate")
      # The re-run's half of the publish: proof that what RubyGems serves is this
      # tree, then the tag a stopped run never pushed.
      if Release::GemFlow.final?
        verify_reused_final!(repo, gem["tip"], final)
        ensure_release_tag!(repo, final, gem["tip"])
      end
    elsif gem["candidate_live"]
      say("  gem #{repo} candidate #{locked} is already live and tagged at #{short(gem['tip'])} — " \
          "skip publish (idempotent re-run)")
    else
      step("  gem #{repo} #{final}: publish candidate #{locked} from origin/#{RELEASE_BRANCH} " \
           "(#{short(gem['tip'])}) — QA tests consumers against a published artifact of this tree")
      publish_gem_candidate(repo, gem["tip"], final, locked)
      # A candidate is a prerelease and costs nothing to abandon, but it is live:
      # a later abort says so (see prepare's rescue arm).
      (@prepare_live ||= []) << "gem #{repo} candidate #{locked} PUBLISHED to RubyGems (a prerelease; " \
                                "the final #{final} is NOT published)"
    end
    # SERVED and INSTALLED before the NEXT gem publishes. The plan is producer-first,
    # so a later gem's release-check boots a lock pinning this one; and an
    # already-live gem waits too, because a re-run is exactly when this machine is
    # likeliest to lack it (see await_published_gems!).
    await_published_gems!(repo => locked) unless DRY
    published[repo] = locked
  end
  published
end

# The STRANDED-WORK guard for one gem repo (the pure decision + message live in
# Release::ShipSequence): origin/release ahead of the last published v* tag with
# an UNBUMPED version_file is the silent-skip hazard that stranded engine
# commits behind a green pipeline. Returns the loud failure message (naming the
# commits) for phase 1 to collect, or nil. A repo with no v* tag yet has
# nothing published to strand behind → no guard.
def stranded_gem_failure(repo, path, tip, version)
  tag_out, tag_ok = git_capture("-C", path, "describe", "--tags", "--abbrev=0", "--match", "v*", tip)
  return nil unless tag_ok # no published tag — first publish; nothing to strand behind

  tag = tag_out.strip
  ahead_out, ahead_ok = git_capture("-C", path, "log", "--oneline", "#{tag}..#{tip}")
  unless ahead_ok
    return "could not read #{repo} #{tag}..origin/#{RELEASE_BRANCH} for the stranded-work guard — " \
           "fetch, then re-run `bin/release prepare`"
  end

  commits = ahead_out.lines.map(&:chomp).reject { |l| l.strip.empty? }
  return nil unless Release::ShipSequence.stranded_gem_work?(
    ahead_commits: commits, version: version, tag_version: tag.delete_prefix("v")
  )

  Release::ShipSequence.stranded_gem_message(
    repo, ahead_commits: commits, version: version,
    version_file: gem_meta_for(repo)["version_file"],
    tag_version: tag.delete_prefix("v")
  )
end

# Install any migrations the just-published engines ship into this consumer's
# workspace, and leave db/schema.rb consistent with them.
#
# The DECISIONS — which task, what a probe's answer means, which database, whether
# a schema dump is committable — live in Release::EngineMigrationInstall, where a
# test can hold them. This is the half that runs commands. See that file for why
# the split exists (a fail-open probe skipped this step silently on every live
# sweep, which is the review finding that produced this shape).
def install_engine_migrations!(workspace, repo, gem_names)
  return if DRY

  # THE BUNDLE FIRST, and this is the line the first cut was missing. `bundle
  # lock` resolves without INSTALLING, and nothing else in the sweep installs the
  # version publish_gem pushed seconds ago — so `bin/rails` in this workspace
  # raises Bundler::GemNotFound and every probe below reads as "not an engine".
  ensure_suite_bundle!(repo, workspace, role: "ship")

  installable = gem_names.select { |gem_name| workspace_engine_task(workspace, repo, gem_name) }
  return if installable.empty?

  before, = git_capture("-C", workspace, "status", "--porcelain", "--untracked-files=all", "--", "db/migrate")

  installable.each do |gem_name|
    task = Release::EngineMigrationInstall.install_task(gem_name)
    _, ok = sh("bin/rails", task, chdir: workspace, capture: true, env: gate_env(repo, role: "ship"))
    abort!("#{repo}: `bin/rails #{task}` failed in the ship workspace — the consumer cannot receive " \
           "#{gem_name}'s migrations, and shipping without them reddens its suite after the gem is published") unless ok
  end

  after, = git_capture("-C", workspace, "status", "--porcelain", "--untracked-files=all", "--", "db/migrate")
  if after.to_s == before.to_s
    say("  #{repo}: no new #{installable.join(', ')} migrations to install")
    return
  end

  copied = after.to_s.lines.map(&:strip).reject { |line| before.to_s.include?(line) }
  step("  #{repo}: installed #{copied.length} engine migration(s) — #{copied.join(', ')}")

  dump_consumer_schema!(workspace, repo, copied)
end

# Does this workspace's app define the engine installer for `gem_name`?
#
# ASKED, and the answer DISCRIMINATED. A non-zero `bin/rails -T` means the app did
# not boot — a broken bundle, a missing master.key — and in a fail-closed function
# "I could not tell" must never read as "nothing to do". An absent task exits 0
# with no match, which is the only silent skip there is.
def workspace_engine_task(workspace, repo, gem_name)
  task = Release::EngineMigrationInstall.install_task(gem_name)
  return false if task.nil?

  out, ok = sh("bin/rails", "-T", task, chdir: workspace, capture: true, env: gate_env(repo, role: "ship"))
  case Release::EngineMigrationInstall.probe_verdict(ok: ok, output: out, task: task)
  when :present then true
  when :absent  then false
  else
    abort!("#{repo}: could not boot the app in the ship workspace to ask whether #{gem_name} ships " \
           "migrations (`bin/rails -T` exited non-zero). Refusing to skip the install on an answer " \
           "nobody got — a consumer missing an engine migration reddens after the gem is published.\n#{out}")
  end
end

# Run the workspace's migrations against a throwaway database so the dumper
# rewrites db/schema.rb, then drop it. It runs in STAGES
# (Release::EngineMigrationInstall.dump_stages): the consumer's own migrations
# first, then each engine migration in `engine_files` alone, so a refusal names the
# engine migration that changed each line, or says the committed schema was stale. The URL comes from the same helper the gate
# uses, so a SQLite app (rolio) is handed nil and stays on its own workspace file
# rather than a postgres:// URL it cannot use.
def dump_consumer_schema!(workspace, repo, engine_files = [])
  base = gate_database_url(repo, role: "ship")
  url = Release::EngineMigrationInstall.throwaway_database_url(base_url: base, repo: repo, pid: Process.pid)

  # FAIL CLOSED on the one combination that would be dangerous: a Postgres app
  # whose throwaway URL could not be derived. gate_env already carries the GATE's
  # own TEST database in DATABASE_URL/TEST_DATABASE_URL, so proceeding here would
  # run db:create + db:schema:load against a database a concurrent conductor may
  # be mid-suite on. A SQLite app has no base URL at all and is meant to fall
  # through to its own workspace file.
  # Plain Ruby, not `present?`: bin/release is a SCRIPT that requires a handful of
  # models directly, with no ActiveSupport core_ext loaded — an ActiveSupport-ism
  # here dies at runtime, on the sweep, right after an irreversible publish.
  abort!("#{repo}: could not derive a throwaway database from #{base.inspect} — refusing to refresh " \
         "db/schema.rb against the gate's own database") if !base.to_s.strip.empty? && url.nil?

  # RAILS_ENV=development, and DATABASE_URL replaced rather than inherited: the
  # dumper writes db/schema.rb from the dev environment, and the database it
  # touches must be the throwaway one this function named.
  env = gate_env(repo, role: "ship").merge("RAILS_ENV" => "development")
  env = url ? env.merge("DATABASE_URL" => url, "TEST_DATABASE_URL" => url) : env.merge("DATABASE_URL" => nil, "TEST_DATABASE_URL" => nil)

  begin
    schema_path = File.join(workspace, "db/schema.rb")
    previous, = git_capture("-C", workspace, "show", "HEAD:db/schema.rb")
    migration_files = Dir.glob(File.join(workspace, "db/migrate/*.rb"))
    stages = Release::EngineMigrationInstall.dump_stages(migration_files: migration_files, engine_files: engine_files)
    stages = stages.map do |stage|
      stage_env = stage[:version] ? env.merge("VERSION" => stage[:version]) : env
      _, migrated = sh("bin/rails", *stage[:tasks], chdir: workspace, env: stage_env, capture: true)
      abort!("#{repo}: could not migrate a throwaway database to refresh db/schema.rb " \
             "(#{stage[:engine_migration] || "this repo's own migrations"}) — the migration would otherwise land " \
             "unrun and every suite would fail on a pending migration") unless migrated

      current = File.exist?(schema_path) ? File.read(schema_path) : ""
      diffed = stage.merge(diff: schema_text_diff(repo, previous, current), old_schema: previous, new_schema: current)
      previous = current
      diffed
    end

    # A check constraint Postgres re-printed after the load is tolerated only on
    # Postgres's own word, asked of this same throwaway database. SQLite (no URL)
    # gets no callable, so a re-printed line there still refuses. The one rewrite
    # decided without Postgres is a pure widening of a `col = ANY (ARRAY[...])`
    # allow-list (Release::EngineMigrationInstall.widened_any_array?), by parse.
    equivalent = url && ->(table:, old_expr:, new_expr:) { check_constraints_equivalent?(url, table, old_expr, new_expr) }
    refusal = Release::EngineMigrationInstall.schema_refusal(repo, stages, equivalent: equivalent)
    abort!(refusal) if refusal
  ensure
    # Only a database WE named gets dropped. With no URL the app is on its own
    # workspace file, which dies with the workspace.
    sh("bin/rails", "db:drop", chdir: workspace, env: env, capture: true) if url
  end
end

# The unified diff between two db/schema.rb texts, from `git diff --no-index`.
# FAIL CLOSED: git answers 0 (same) or 1 (different); anything else (git missing,
# a bad path) aborts, because an empty diff would read as "nothing removed".
def schema_text_diff(repo, old_text, new_text)
  return "" if old_text == new_text

  Dir.mktmpdir("release-schema-diff") do |dir|
    old_path = File.join(dir, "old_schema.rb")
    new_path = File.join(dir, "new_schema.rb")
    File.write(old_path, old_text)
    File.write(new_path, new_text)
    out, status = bounded_capture2e("git", "diff", "--no-index", "--no-color", "--", old_path, new_path)
    abort!("#{repo}: could not diff db/schema.rb stages (git diff exited #{status.exitstatus}):\n#{out}") \
      unless status.exitstatus == 1
    out
  end
end

# Ask Postgres, on the throwaway database `url` names, whether two spellings of a
# check constraint on `table` settle on the same deparsed text
# (Release::EngineMigrationInstall.check_equivalence_statements). psql, not the pg
# gem: this script loads no bundle. Any failure (psql missing, an expression that
# does not parse, a table not found) reads as NOT equivalent.
def check_constraints_equivalent?(url, table, old_expr, new_expr)
  script = Release::EngineMigrationInstall.check_equivalence_script(table: table, old_expr: old_expr, new_expr: new_expr)
  Dir.mktmpdir("release-schema-eq") do |dir|
    path = File.join(dir, "equivalence.sql")
    File.write(path, script)
    out, ok = sh("psql", url, "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1", "-f", path, capture: true)
    verdict = Release::EngineMigrationInstall.equivalence_verdict(ok: ok, output: out)
    say("  check constraint on #{table}: Postgres reads both spellings #{verdict ? 'the same' : 'differently'}")
    verdict
  end
rescue ArgumentError
  false
end

# Bump each consumer's Gemfile.lock (and, only when the new version ESCAPES the
# existing constraint, its Gemfile pin) to the just-published gem versions —
# COMMITTED onto the consumer's origin/accepted and fast-forwarded onto its
# origin/release, BEFORE the pre-QA gate and the QA deploy. That one commit is what
# makes the whole move sound: the pre-QA CI verdict targets the post-bump SHA, QA
# bundles the new lock, and prod ships the exact tree QA tested (ship's repin then
# finds nothing to do).
#
# ACCEPTED FIRST, so `release` never carries a commit `accepted` lacks: the promote
# just left the two branches on one commit, the bump is built on it, pushed to
# `accepted`, and `release` fast-forwards to the same SHA. The ship then leaves
# `accepted`, `release` and `main` on that commit, and the next promote is a
# fast-forward again. Only when the two branches do NOT share a commit (a diverged
# `release`, or `accepted` moved mid-sweep) does the bump land on `release` alone,
# and the next promote's batch PR carries it back (Release::PromotePlan.bump_rung).
#
# Built in the repo's ship workspace pinned at origin/release's tip (the same
# never-touch-the-primary mechanics as ship's repin_consumers), pushed by ref
# fast-forward-checked. Idempotent: a lock already at the published versions
# commits nothing; a consumer whose Gemfile never declares the gems is skipped.
# Name the consumer's CI jobs that will bundle this lock with no runner-side
# propagation wait (Release::RunnerGemWait). The conductor's hold cannot see a
# runner's CDN edge; only that wait can. Said, not refused: the lock is right, and a
# red it causes is the gate's named infra re-run, now with its cause on the page.
def warn_unguarded_runner_bundles(repo, workspace)
  files = Dir.glob(File.join(workspace, ".github", "workflows", "*.{yml,yaml}")).sort
  workflows = files.to_h { |path| [path, File.read(path)] }
  line = Release::RunnerGemWait.warning(repo, Release::RunnerGemWait.unguarded_jobs(workflows))
  say("  #{line}") if line
rescue SystemCallError => e
  say("  ⚠ #{repo}: could not read its CI workflows (#{e.message}); runner-wait coverage unknown")
end

def bump_consumer_locks_for_qa(app_groups, published_gems)
  return if published_gems.empty?

  # HERE, not at the call site. This commit is the thing that triggers CI, so the
  # wait belongs to the function that makes it — every caller inherits it and there
  # is no call site left to forget. (bin/release.rb learned that exact lesson one
  # task earlier: a guard wired in front of ONE of two callers never ran.)
  #
  # `unless DRY` IS LOAD-BEARING, not politeness. A dry run PREVIEWS the plan without
  # any git/gh call so the preview stays hermetic — and this wait reaches the network.
  # Without the guard a `--dry-run` polls the live RubyGems index for up to
  # RELEASE_GEM_POLL_TIMEOUT seconds per gem: the meta-tests that drive `--dry-run`
  # hung for an HOUR on exactly that before this line was added.
  await_published_gems!(published_gems) unless DRY

  gem_names = published_gems.keys
  step("bump consumer locks for #{gem_names.join(', ')} on origin/#{ACCEPTED_BRANCH}, then fast-forward " \
       "origin/#{RELEASE_BRANCH} to it — the pre-QA gate and QA build this committed lock" \
       "#{Release::GemFlow.final? ? ', and the same SHA deploys' : '; the ship re-locks a candidate to its final'}")
  app_groups.each do |group|
    repo = group["repo"]

    if DRY
      step("  #{repo}: bundle lock --update <gem> --conservative in the ship workspace @ origin/#{RELEASE_BRANCH}, " \
           "resolving the candidate through a requirement that is on the Gemfile only for the resolve " \
           "(the committed pin changes only if the new version escapes it) → install any new engine migrations " \
           "(<gem>:install:migrations + db:migrate on a throwaway database, so db/schema.rb lands with them) → " \
           "commit + push origin #{ACCEPTED_BRANCH}, then fast-forward origin #{RELEASE_BRANCH} to it " \
           "(onto #{RELEASE_BRANCH} alone only when the two branches do not share a commit; " \
           "idempotent; no-op when already current)")
      next
    end

    path = repo_path(repo)
    abort!("app repo not found at #{path} — clone it as a sibling at the projects root") unless Dir.exist?(path)
    _, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet")
    abort!("git fetch failed in #{repo} — refusing to bump the consumer lock against a possibly-stale " \
           "origin/#{RELEASE_BRANCH} (fail closed); fix the remote, then re-run `bin/release prepare`") unless fetched
    out, ok = git_capture("-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}")
    abort!("could not resolve origin/#{RELEASE_BRANCH} in #{repo} for the consumer lock bump") unless ok
    tip = out.strip
    accepted_out, accepted_ok = git_capture("-C", path, "rev-parse", "origin/#{ACCEPTED_BRANCH}")
    rung = Release::PromotePlan.bump_rung(release_sha: tip, accepted_sha: accepted_ok ? accepted_out.strip : "")

    with_ship_workspace(repo) do
      workspace = ship_workspace!(repo, tip)
      ws_gemfile = File.join(workspace, "Gemfile")
      next unless File.exist?(ws_gemfile)

      text    = File.read(ws_gemfile)
      touched = gem_names.select do |gem_name|
        Release::ShipSequence.consumer_bump_action(text, gem_name, published_gems[gem_name]) != :absent
      end
      if touched.empty?
        say("  #{repo}: Gemfile does not declare #{gem_names.join(', ')} — no lock bump")
        next
      end
      warn_unguarded_runner_bundles(repo, workspace)

      # `expected` is what gets COMMITTED; `resolving` adds each candidate's exact
      # requirement for the resolve only, because Bundler takes a prerelease only
      # when one is named and then keeps it in the lock (Release::ShipSequence
      # .locked_gemfile). An in-range candidate therefore changes no Gemfile line.
      expected = text.dup
      touched.each { |gem_name| expected = Release::ShipSequence.locked_gemfile(expected, gem_name, published_gems[gem_name]) }
      resolving = expected.dup
      touched.each { |gem_name| resolving = Release::ShipSequence.resolving_gemfile(resolving, gem_name, published_gems[gem_name]) }
      File.write(ws_gemfile, resolving) if resolving != text
      # ASSERT THE LOCK, DO NOT INFER IT FROM THE DIFF — and RIDE THE LADDER while
      # doing it. `bundle lock --update` exits 0 whether or not it could SEE the
      # version we just published, so its exit status proves nothing about which
      # version landed. `expect:` makes bundle_lock re-read the lock and retry the
      # whole command on a stale resolution, aborting only once its propagation
      # backoff is exhausted (see bundle_lock).
      #
      # THE BUG (rel-20260809-3b8f3d, 2026-08-09): the unchanged-tree check below
      # used to run FIRST and report "lock already at <gem> <version>" — a version
      # it had never read. RubyGems had not propagated in the seconds since our own
      # `gem push`, the resolver kept the OLD version, the tree therefore did not
      # change, and the sweep announced 0.31.0 over a 0.30.0 lock. turf-monster
      # then rode QA on the old engine while the release record asserted the new
      # one, and — because its tree was unchanged — the pre-QA gate CREDITED its
      # identical-tree green, so no CI run contradicted it either. Nothing
      # downstream could catch it: a stale lock and a genuine no-op are identical
      # in the diff and trivially different in the lockfile.
      touched.each do |gem_name|
        bundle_lock(workspace, gem_name, conservative: true, expect: published_gems[gem_name])
      end
      # Back to the committed Gemfile, and a plain `bundle lock` so the lock's
      # DEPENDENCIES match it. The candidate must still be resolved afterwards.
      if resolving != expected
        File.write(ws_gemfile, expected)
        settle_lock!(workspace, repo, touched.to_h { |gem_name| [gem_name, published_gems[gem_name]] })
      end

      # THE MIGRATIONS RIDE WITH THE LOCK. A consumer whose engine gained a
      # migration must receive it in the SAME commit that bumps its lock —
      # otherwise the pre-QA gate, which runs after the publish, reddens on a
      # migration nobody can now un-publish. See install_engine_migrations!.
      install_engine_migrations!(workspace, repo, touched)

      status, = git_capture("-C", workspace, "status", "--porcelain", "--",
                            "Gemfile", "Gemfile.lock", "db/migrate", "db/schema.rb")
      if status.to_s.strip.empty?
        # Now this claim is EARNED: the lock was read back above and genuinely
        # resolves the published version, so an unchanged tree really is a no-op.
        say("  #{repo}: lock verified at #{touched.map { |g| "#{g} #{published_gems[g]}" }.join(', ')} — nothing to commit (idempotent re-run)")
        next
      end

      bumps = touched.map { |g| "#{g} #{published_gems[g]}" }
      sh("git", "-C", workspace, "add", "Gemfile", "Gemfile.lock")
      # `--` and the existence check: a consumer with no db/ at all (a gem-only
      # repo in the app group) must not abort the sweep on a pathspec.
      %w[db/migrate db/schema.rb].each do |path_spec|
        sh("git", "-C", workspace, "add", "--", path_spec) if File.exist?(File.join(workspace, path_spec))
      end
      _, committed = sh("git", "-C", workspace, "commit", "-m", "bump #{bumps.join(', ')} for QA", capture: true)
      abort!("could not commit the consumer lock bump in #{repo}'s ship workspace") unless committed

      # `accepted` FIRST, by ref, fast-forward-checked (no --force). An `accepted`
      # that moved under us (a review merge mid-sweep) refuses the push; the bump
      # then lands on `release` alone, the diverged path, and says so.
      if rung == :accepted
        _, on_accepted = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{ACCEPTED_BRANCH}", capture: true)
        unless on_accepted
          rung = :release
          say("  ⚠ #{repo}: origin/#{ACCEPTED_BRANCH} moved — the lock bump lands on origin/#{RELEASE_BRANCH} alone; " \
              "the next promote's batch PR carries it back")
        end
      end

      # Then `release`, the same commit BY REF, fast-forward-checked (no --force) — a
      # release branch that moved under us fails closed here, before the gate reads
      # a SHA this bump isn't part of.
      _, pushed = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{RELEASE_BRANCH}", capture: true)
      abort!("could not push the consumer lock bump to origin/#{RELEASE_BRANCH} in #{repo} (did #{RELEASE_BRANCH} move?)") unless pushed

      landed = rung == :accepted ? "origin/#{ACCEPTED_BRANCH}, and fast-forwarded origin/#{RELEASE_BRANCH} to it" : "origin/#{RELEASE_BRANCH}"
      step("  #{repo}: committed #{bumps.join(', ')} onto #{landed} — " \
           "the pre-QA gate + QA deploy now read the post-bump SHA")
      # PUSHED to a shared branch. A later repo's abort must not imply this was
      # rolled back — it wasn't (see prepare's rescue arm).
      (@prepare_live ||= []) << "#{repo}: lock bump #{bumps.join(', ')} committed + pushed to #{landed}"
    end
  end
end

# Bump each PRODUCER's own Gemfile.lock for the gems IT consumes — committed onto
# its `accepted`, not its `release`.
#
# ── WHY THIS IS A SEPARATE STEP AND NOT MORE ENTRIES IN `app_groups` ──────────
#
# studio-engine is registered as a `gem` (a producer) and is ALSO a consumer: its
# Gemfile declares `solana-studio`. The obvious fix — let the engine ride
# `bump_consumer_locks_for_qa` by adding it to the apps half of the registry — was
# considered and REFUSED. Four reasons, any one of which is disqualifying:
#
#   1. `app_groups` IS A FAIL-CLOSED QUORUM, NOT JUST A LOOP LIST.
#      validate_gems_for_qa aborts when `app_groups.empty?` and a swept gem is not
#      self-gated ("would publish with no consumer lock bump, no pre-QA gate, and
#      no QA deploy, then assemble QA-green untested"), and its per-gem check asks
#      that a SWEPT CONSUMER declares the gem. Put the engine in that list and a
#      producer starts satisfying both. solana-studio could then publish with only
#      studio-engine "consuming" it and no deployable app ever exercising it —
#      disarming a guard built to stop exactly that silent, irreversible publish.
#
#   2. `app_groups` DRIVES DEPLOYS. Its members flow into merge_forward_release_
#      branches, the pre-QA gate, the QA deploy loop, deploy_app and repin_
#      consumers. studio-engine has no dyno, no URL and no prod_deploy adapter; it
#      would need a `qa_evidence: exempt` and a null deploy target to sit there —
#      i.e. the registry would have to be made false to hold it.
#
#   3. THE MOMENT IS DIFFERENT, and this is the decisive one. The consumer bump
#      is a DEPLOY fact: it lands on `accepted` and `release` fast-forwards to it
#      in the same sweep, because the pre-QA gate, QA and prod all read that tree
#      now. The engine's problem is a DEVELOPMENT fact: its PRs are based on
#      `accepted`, and studio-engine's consumer-ci lane (`bin/gem-drift-check`)
#      reads the lock in the PR's tree. Its bump must NOT move the engine's
#      `release`, which the publish above was built from; it rides the next
#      release. Same operation, different moment: that cannot be one loop.
#
#   4. MEMBERSHIP SCOPE IS DIFFERENT. solana-studio is self-gated, so it MAY
#      release alone with no app member at all (validate_gems_for_qa says so in
#      as many words). In that candidate studio-engine is not a member of anything,
#      so no member-derived list can ever reach it. This step keys off the REGISTRY
#      — every registered gem — precisely because the engine's dependency on
#      solana-studio exists whether or not the engine rides this release. That is
#      the case that actually broke on 2026-09-09.
#
# WHAT IT SKIPS, and why each is a skip rather than a failure. A gem never bumps
# ITSELF: both producers declare their own gem with `gemspec`, never `gem "<self>"`,
# so consumer_bump_action reports :absent and self-reference cannot arise — the
# explicit reject below states the intent rather than leaning on that. A producer
# that does not declare the published gem is skipped. A producer with no sibling
# checkout is WARNED ABOUT AND SKIPPED rather than aborted: the gems are already
# pushed by the time this runs, and stranding a candidate over a repo that is
# merely not cloned would trade an irreversible cost for a missing convenience.
# assert_no_lock_drift! cannot see that repo either (it has no lock to read), so
# the warning is the only signal — which is why it is a warning and not a whisper.
def bump_producer_locks_for_accepted(published_gems)
  return if published_gems.empty?

  gem_names = published_gems.keys
  producers = RELEASE_REPOS.fetch("gems", {}).keys
  return if producers.empty?

  # No lock push before RubyGems serves the version (task release-preflight-hardening).
  # settle_producer_locks turns a wait that runs out into a warning.
  await_published_gems!(published_gems, "bin/release ship") unless DRY

  step("bump PRODUCER locks for #{gem_names.join(', ')} on origin/#{ACCEPTED_BRANCH} — a gem repo is a " \
       "consumer too, and its PRs are based on `#{ACCEPTED_BRANCH}`, not `#{RELEASE_BRANCH}`")

  producers.each do |repo|
    # A producer never re-pins the gem it publishes.
    wanted = gem_names.reject { |gem_name| gem_name == repo }
    if wanted.empty?
      say("  #{repo}: publishes #{gem_names.join(', ')} and consumes none of it — no lock bump")
      next
    end

    if DRY
      step("  #{repo}: bundle lock --update #{wanted.join(' ')} --conservative in the ship workspace @ " \
           "origin/#{ACCEPTED_BRANCH} → commit + push origin #{ACCEPTED_BRANCH} (idempotent; no-op when current)")
      next
    end

    path = repo_path(repo)
    unless Dir.exist?(path)
      say("  ⚠ #{repo}: no checkout at #{path} — CANNOT bump its lock for #{wanted.join(', ')}. Its open PRs " \
          "will redden on `#{gem_names.join(', ')}` drift until someone runs `bundle update #{wanted.join(' ')}` " \
          "there on `#{ACCEPTED_BRANCH}`. Clone it as a sibling at the projects root so the next sweep can.")
      next
    end

    _, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet")
    unless fetched
      say("  ⚠ #{repo}: git fetch failed — skipping the producer lock bump rather than bumping against a " \
          "possibly-stale origin/#{ACCEPTED_BRANCH}; fix the remote, then run `bundle update #{wanted.join(' ')}` " \
          "there on `#{ACCEPTED_BRANCH}`.")
      next
    end

    out, ok = git_capture("-C", path, "rev-parse", "origin/#{ACCEPTED_BRANCH}")
    unless ok
      say("  ⚠ #{repo}: could not resolve origin/#{ACCEPTED_BRANCH} — skipping its producer lock bump.")
      next
    end
    tip = out.strip

    with_ship_workspace(repo) do
      workspace = ship_workspace!(repo, tip)
      ws_gemfile = File.join(workspace, "Gemfile")
      next unless File.exist?(ws_gemfile)

      text = File.read(ws_gemfile)
      touched = wanted.select do |gem_name|
        Release::ShipSequence.consumer_bump_action(text, gem_name, published_gems[gem_name]) != :absent
      end
      if touched.empty?
        say("  #{repo}: Gemfile does not declare #{wanted.join(', ')} — no lock bump")
        next
      end

      expected = text.dup
      touched.each { |gem_name| expected = Release::ShipSequence.bumped_gemfile(expected, gem_name, published_gems[gem_name]) }
      File.write(ws_gemfile, expected) if expected != text

      # ASSERT THE LOCK, DO NOT INFER IT FROM THE DIFF — the same discipline (and
      # the same `expect:`) the consumer bump above learned from rel-20260809-3b8f3d:
      # `bundle lock --update` exits 0 whether or not it could SEE the version we
      # just published, so its status proves nothing about which version landed.
      touched.each do |gem_name|
        bundle_lock(workspace, gem_name, conservative: true, expect: published_gems[gem_name])
      end

      # NO install_engine_migrations! here, and that is deliberate rather than an
      # omission: a producer has no db/ and runs no migrations — it is a gem repo,
      # not a deployed app. The consumer bump installs them because a consumer's
      # engine migrations must ride the same commit as its lock.
      status, = git_capture("-C", workspace, "status", "--porcelain", "--", "Gemfile", "Gemfile.lock")
      if status.to_s.strip.empty?
        say("  #{repo}: lock verified at #{touched.map { |g| "#{g} #{published_gems[g]}" }.join(', ')} — " \
            "nothing to commit (idempotent re-run)")
        next
      end

      bumps = touched.map { |g| "#{g} #{published_gems[g]}" }
      sh("git", "-C", workspace, "add", "Gemfile", "Gemfile.lock")
      _, committed = sh("git", "-C", workspace, "commit", "-m", "bump #{bumps.join(', ')}", capture: true)
      abort!("could not commit the producer lock bump in #{repo}'s ship workspace") unless committed

      # Fast-forward-checked, no --force: an `accepted` that moved under us fails
      # closed here rather than clobbering a merge that landed mid-sweep.
      _, pushed = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{ACCEPTED_BRANCH}", capture: true)
      unless pushed
        say("  ⚠ #{repo}: could not push the producer lock bump to origin/#{ACCEPTED_BRANCH} (did it move?). " \
            "Run `bundle update #{touched.join(' ')}` there by hand.")
        next
      end

      step("  #{repo}: committed #{bumps.join(', ')} onto origin/#{ACCEPTED_BRANCH}")
      (@ship_live ||= []) << "#{repo}: producer lock bump #{bumps.join(', ')} committed + pushed to origin/#{ACCEPTED_BRANCH}"
    end
  end
end

# A CANDIDATE NOBODY IS FINALIZING. A consumer lock on a prerelease of a registered
# gem is sound only while this release carries that gem at that version: the ship
# then re-locks it to the final. Ejecting the gem member, or a candidate left on
# `accepted` by a candidate that never shipped, leaves the lock on a prerelease, and
# Bundler keeps such a lock for as long as it satisfies the Gemfile pin. `wanted` is
# { gem => the version this run locks or finalizes }; `ref_for` names the tree read.
# Returns the findings as sentences; an unreadable lock is not a consumer.
# `defer` (repo, gem) → true skips a lock the caller's next step rewrites.
def stray_candidate_findings(app_groups, wanted, defer: nil, &ref_for)
  registered = RELEASE_REPOS.fetch("gems", {}).keys
  app_groups.flat_map do |group|
    repo = group["repo"]
    path = repo_path(repo)
    next [] unless Dir.exist?(path)

    ref = ref_for.call(repo).to_s
    lock, ok = git_capture("-C", path, "show", "#{ref}:Gemfile.lock")
    next [] unless ok

    gemfile, = git_capture("-C", path, "show", "#{ref}:Gemfile")
    registered.filter_map do |gem_name|
      resolved = Release::ShipSequence.locked_version(lock, gem_name).to_s
      pinned   = Release::GemfileRepin.prerelease_requirement(gemfile.to_s, gem_name).to_s
      held     = [resolved, pinned].find { |v| Release::ShipSequence.prerelease_version?(v) }
      next if held.nil?
      next if defer&.call(repo, gem_name)

      want = wanted[gem_name].to_s
      next if !want.empty? && [held, Release::GemCandidate.final_of(held)].include?(want)

      "#{repo} locks #{gem_name} #{held} at #{short(ref)}, and this release " \
        "#{want.empty? ? "does not carry #{gem_name}" : "carries #{gem_name} #{want}"}"
    end
  end
end

# A whole-plan lock refusal (stray candidate, unshipped final, prerelease) for a
# LOCK-ONLY app drops it instead of aborting the release (review F4 of
# release-ships-lock-only-consumers): it rides for nobody's card. Asks `read` (a
# block over a list of groups, answering finding sentences) about each lock-only
# group alone, drops each one with a finding, and answers the member groups for the
# caller's own refusal. The caller prunes the drops (prune_lock_only!).
def drop_lock_only_findings(app_groups, label)
  only, members = Array(app_groups).partition { |group| lock_only_group?(group) }
  only.each do |group|
    found = Array(yield([group]))
    drop_lock_only!(group, "#{label}: #{found.join('; ')[0, 300]}") if found.any?
  end
  members
end

STRAY_CANDIDATE_REMEDY =
  "A prerelease must never reach production. Either put the gem's task back on this release, so the ship " \
  "publishes the final and re-locks to it, or land a task on the consumer's `accepted` that restores its " \
  "Gemfile line and runs `bundle lock --update <gem> --conservative` back to the last released version; " \
  "then re-run `bin/release prepare`."

def refuse_stray_candidates!(app_groups, published_gems)
  return if DRY

  app_groups = drop_lock_only_findings(app_groups, "lock check after the bump") do |groups|
    unshipped_final_findings(groups, published_gems) { |_repo| "origin/#{RELEASE_BRANCH}" } +
      stray_candidate_findings(groups, published_gems) { |_repo| "origin/#{RELEASE_BRANCH}" }
  end
  findings = stray_candidate_findings(app_groups, published_gems) { |_repo| "origin/#{RELEASE_BRANCH}" }
  finals = unshipped_final_findings(app_groups, published_gems) { |_repo| "origin/#{RELEASE_BRANCH}" }
  unless finals.empty?
    abort!("a consumer is locked to a published gem version no release has shipped — #{finals.join('; ')}. " \
           "#{Release::GemFlow::UNSHIPPED_FINAL_REMEDY}")
  end
  return if findings.empty?

  abort!("a consumer is locked to a release candidate this sweep is not testing — " \
         "#{findings.join('; ')}. #{STRAY_CANDIDATE_REMEDY}")
end

# { gem => the version consumers lock for QA } from the phase 1 plan, before
# anything is published: the final, or the candidate under the candidate flow.
def planned_locks(gem_plan)
  gem_plan.reject { |gem| gem["dry"] }.to_h do |gem|
    [gem["repo"], gem["candidate"].to_s.empty? ? gem["version"] : gem["candidate"]]
  end
end

# THE STRAY-LOCK REFUSAL, BEFORE ANY PUBLISH. The same two reads as
# refuse_stray_candidates! (a prerelease nobody is testing, a final nobody is
# shipping or a burned one) over origin/release as it stands now, with one
# allowance: a lock on a gem this release carries, in a consumer whose Gemfile
# declares it, is skipped, because the consumer lock bump rewrites it to the
# planned version. Everything else refuses here, with nothing published.
def refuse_stray_locks_before_publish!(app_groups, gem_plan)
  return if DRY || gem_plan.empty?

  wanted = planned_locks(gem_plan)
  ref = "origin/#{RELEASE_BRANCH}"
  gemfiles = {}
  defer = lambda do |repo, gem_name|
    next false unless wanted.key?(gem_name)

    text = gemfiles[repo] ||= git_capture("-C", repo_path(repo), "show", "#{ref}:Gemfile").then { |out, ok| ok ? out.to_s : "" }
    Release::ShipSequence.consumer_bump_action(text, gem_name, wanted[gem_name]) != :absent
  end

  app_groups = drop_lock_only_findings(app_groups, "lock check before the publish") do |groups|
    unshipped_final_findings(groups, wanted, defer: defer) { |_repo| ref } +
      stray_candidate_findings(groups, wanted, defer: defer) { |_repo| ref }
  end
  finals = unshipped_final_findings(app_groups, wanted, defer: defer) { |_repo| ref }
  unless finals.empty?
    abort!("a consumer is locked to a published gem version no release has shipped — #{finals.join('; ')}. " \
           "NOTHING was published. #{Release::GemFlow::UNSHIPPED_FINAL_REMEDY}")
  end
  findings = stray_candidate_findings(app_groups, wanted, defer: defer) { |_repo| ref }
  return if findings.empty?

  abort!("a consumer is locked to a release candidate this sweep is not testing — " \
         "#{findings.join('; ')}. NOTHING was published. #{STRAY_CANDIDATE_REMEDY}")
end

# THE BURN RECORD, before any publish (Release::GemFlow.newly_burned). A final on
# a gem's v* tags above the version on its main and below the one this release
# carries can never ship: record it as a `burned-v<x.y.z>` tag on the commit its
# v tag names, so every later prepare and every pre-deploy check refuses a lock
# naming it, even once a newer version ships and it sits below main. Fails closed:
# a burn that cannot be recorded is the gap this record closes, and nothing has
# been published yet.
def record_burned_finals!(gem_plan)
  return if DRY || !Release::GemFlow.final?

  gem_plan.each do |gem|
    next if gem["dry"]

    repo = gem["repo"]
    path = repo_path(repo)
    sh("git", "-C", path, "fetch", "origin", "main", "--quiet", capture: true)
    shipped = gem_version_from_ref(repo, "origin/main")
    tags, = git_capture("-C", path, "tag", "--list", "v*")
    already = burned_gem_versions(repo)
    # A record is a tag ON ORIGIN: a re-run after a failed push pushes the local one.
    burns = Release::GemFlow.newly_burned(published: tags.to_s.lines, shipped: shipped, carried: gem["version"])
    burns.each do |version|
      tag = Release::GemFlow.burned_tag(version)
      _, on_origin = sh("git", "-C", path, "ls-remote", "--exit-code", "--tags", "origin", "refs/tags/#{tag}", capture: true)
      next if on_origin

      unless already.include?(version)
        step("record: #{repo} #{version} is BURNED (published, never shipped, superseded by #{gem['version']}) → tag #{tag}")
        sh("git", "-C", path, "tag", "-a", tag, "-m", "Burned #{repo} #{version}: superseded by #{gem['version']} " \
           "before it shipped. No consumer may lock it.", "v#{version}^{}", capture: true)
      end
      _, pushed = sh("git", "-C", path, "push", "origin", "refs/tags/#{tag}", capture: true)
      abort!("could not push #{tag} to #{repo}'s origin — the burn of #{version} would go unrecorded, and a lock " \
             "naming it would pass once a newer version ships. NOTHING was published. Push it " \
             "(git -C #{path} push origin refs/tags/#{tag}), then re-run `bin/release prepare`.") unless pushed
    end
  end
end

# The ship's producer lock bump and drift read, neither of which may stop a ship
# that has already deployed.
def settle_producer_locks(published_gems)
  return if published_gems.empty?

  bump_producer_locks_for_accepted(published_gems)
  assert_no_lock_drift!([], published_gems)
rescue SystemExit, StandardError => e
  say("  ⚠ producer locks not settled (#{e.message.to_s[0, 300]}). The ship continues; run `bundle update " \
      "#{published_gems.keys.join(' ')}` on the named gem repo's `#{ACCEPTED_BRANCH}`.")
end

# RE-LOCK EVERY ENGINE APP THIS RELEASE DID NOT CARRY, to the FINAL, on its
# `accepted`. The swept apps were locked to the candidate at prepare and re-locked
# to the final above (repin_consumers); an engine app with no card in the release
# was in neither loop, so before this step it drifted one release further behind
# on every publish (moms-app 14 behind and rantly 34 on 2026-10-24).
#
# THE TWO-STEP STAYS WHERE IT WAS. A cardless app never sees a candidate: nothing
# QA's it in this release and nothing would finalize a candidate on its branch
# (refuse_stray_candidates! would refuse the next sweep that carried it). It gets
# the final only, after production is deployed, exactly like a producer's lock
# (settle_producer_locks). It does not deploy now: the commit waits on `accepted`,
# and the next full prepare carries the app with no member when `accepted` holds
# only lock bumps (lock_only_consumer_repos; Release::LockOnlyConsumers). That
# prepare locks it to that release's candidate like any swept app, so it is QA'd
# where it has a QA app, re-locked at the ship and deployed. Before task
# release-ships-lock-only-consumers nothing carried it: commercial-welding and
# alex-build ran four engine releases behind in production.
#
# EACH THROUGH ITS OWN CI: the push to `accepted` triggers the app's CI on the lock
# commit, as any merge there does. The ship does not wait on those runs; production
# is already deployed and none of these apps deploys now.
#
# IN PARALLEL: each app has its own ship workspace, lock file and throwaway
# database, and every command runs as a child process with its own chdir, so the
# apps do not share state. A failure in one is reported and the others carry on.
#
# Best-effort, like settle_producer_locks: nothing here may stop a ship that has
# deployed. The set is Release::EngineConsumers.cardless.
def relock_cardless_consumers(app_groups, published_gems)
  return if published_gems.empty?

  swept = app_groups.map { |group| group["repo"] }
  repos = Release::EngineConsumers.cardless(RELEASE_REPOS, AppCatalog.apps, swept)
  if repos.empty?
    say("  cardless engine apps: none — every live engine app rode this release")
    return
  end

  step("re-lock the engine apps this release did not carry (#{repos.join(', ')}) to " \
       "#{published_gems.map { |g, v| "#{g} #{v}" }.join(', ')} on origin/#{ACCEPTED_BRANCH}, in parallel — " \
       "the final only, never a candidate; each push runs that app's CI")

  if DRY
    repos.each do |repo|
      step("  #{repo}: bundle lock --update <gem> --conservative in the ship workspace @ origin/#{ACCEPTED_BRANCH} " \
           "→ install any new engine migrations → commit + push origin #{ACCEPTED_BRANCH} " \
           "(idempotent; no-op when current)")
    end
    return
  end

  # THE INDEX WAIT, HERE AS IN EVERY LOCK PUSH (task release-preflight-hardening): no
  # lock bump is pushed before RubyGems serves the version (a memo hit when the ship
  # already waited). Post-deploy, so a wait that runs out skips the re-lock with a
  # warning instead of stopping a ship that has deployed.
  begin
    await_published_gems!(published_gems, "bin/release ship")
  rescue SystemExit => e
    say("  ⚠ cardless re-lock skipped — RubyGems does not serve #{published_gems.map { |g, v| "#{g} #{v}" }.join(', ')} " \
        "yet (#{e.message.to_s.lines.first.to_s.strip[0, 200]}). The ship continues; re-lock those apps once it does.")
    return
  end

  results = repos.map do |repo|
    Thread.new do
      relock_cardless_consumer(repo, published_gems)
    rescue SystemExit, StandardError => e
      [:failed, "#{repo}: #{e.message.to_s[0, 300]}"]
    end
  end.map(&:value)

  results.each do |outcome, line|
    case outcome
    when :pushed then (@ship_live ||= []) << line
    when :failed
      say("  ⚠ cardless re-lock not settled — #{line}. The ship continues; run `bundle lock --update " \
          "#{published_gems.keys.join(' ')} --conservative` on that app's `#{ACCEPTED_BRANCH}`.")
    end
  end
end

# One cardless app's re-lock. Returns [outcome, line]: :pushed, :current, :skipped
# or :failed. Never aborts the ship: an abort! inside raises SystemExit, which the
# caller's thread turns into :failed.
def relock_cardless_consumer(repo, published_gems)
  path = repo_path(repo)
  unless Dir.exist?(path)
    return [:failed, "no checkout at #{path} — clone it as a sibling at the projects root"]
  end

  _, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet", capture: true)
  return [:failed, "git fetch failed — not bumping against a possibly-stale origin/#{ACCEPTED_BRANCH}"] unless fetched

  out, ok = git_capture("-C", path, "rev-parse", "origin/#{ACCEPTED_BRANCH}")
  return [:failed, "could not resolve origin/#{ACCEPTED_BRANCH}"] unless ok
  tip = out.strip

  with_ship_workspace(repo) do
    workspace = ship_workspace!(repo, tip)
    ws_gemfile = File.join(workspace, "Gemfile")
    return [:skipped, "#{repo}: no Gemfile"] unless File.exist?(ws_gemfile)

    text = File.read(ws_gemfile)
    touched = published_gems.keys.select do |gem_name|
      Release::ShipSequence.consumer_bump_action(text, gem_name, published_gems[gem_name]) != :absent
    end
    if touched.empty?
      say("  #{repo}: Gemfile does not declare #{published_gems.keys.join(', ')} — no lock bump")
      return [:skipped, "#{repo}: declares none of #{published_gems.keys.join(', ')}"]
    end

    expected = text.dup
    touched.each { |gem_name| expected = Release::ShipSequence.locked_gemfile(expected, gem_name, published_gems[gem_name]) }
    File.write(ws_gemfile, expected) if expected != text

    # Asserted, not inferred: the same read-back every other lock bump does.
    touched.each do |gem_name|
      bundle_lock(workspace, gem_name, conservative: true, expect: published_gems[gem_name])
    end
    # A consumer's engine migrations ride the commit that bumps its lock.
    install_engine_migrations!(workspace, repo, touched)

    status, = git_capture("-C", workspace, "status", "--porcelain", "--",
                          "Gemfile", "Gemfile.lock", "db/migrate", "db/schema.rb")
    bumps = touched.map { |g| "#{g} #{published_gems[g]}" }
    if status.to_s.strip.empty?
      say("  #{repo}: lock verified at #{bumps.join(', ')} — nothing to commit")
      return [:current, "#{repo}: already at #{bumps.join(', ')}"]
    end

    sh("git", "-C", workspace, "add", "Gemfile", "Gemfile.lock")
    %w[db/migrate db/schema.rb].each do |path_spec|
      sh("git", "-C", workspace, "add", "--", path_spec) if File.exist?(File.join(workspace, path_spec))
    end
    _, committed = sh("git", "-C", workspace, "commit", "-m", "bump #{bumps.join(', ')}", capture: true)
    return [:failed, "#{repo}: could not commit the lock bump in its ship workspace"] unless committed

    # Fast-forward-checked, no --force: an `accepted` that moved mid-ship refuses.
    _, pushed = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{ACCEPTED_BRANCH}", capture: true)
    return [:failed, "#{repo}: could not push the lock bump to origin/#{ACCEPTED_BRANCH} (did it move?)"] unless pushed

    step("  #{repo}: committed #{bumps.join(', ')} onto origin/#{ACCEPTED_BRANCH} — its CI runs on the push")
    [:pushed, "#{repo}: cardless lock bump #{bumps.join(', ')} committed + pushed to origin/#{ACCEPTED_BRANCH}"]
  end
end

# The last read before the deploy loop, on the exact SHAs it is about to deploy.
# By here every candidate has been re-locked to its final, so a prerelease in a
# lock means a step above did not do what it reported, or the tree came from
# tooling this ship knows nothing about. Either way it does not go to production.
def refuse_prerelease_deploy!(app_groups, ship_sha)
  return if DRY

  app_groups = drop_lock_only_findings(app_groups, "prerelease check before the deploy") do |groups|
    stray_candidate_findings(groups, {}) { |repo| ship_sha[repo] }
  end
  findings = stray_candidate_findings(app_groups, {}) { |repo| ship_sha[repo] }
  return if findings.empty?

  abort!("REFUSING TO DEPLOY a prerelease gem — #{findings.map { |f| f.sub(/, and this release.*\z/, '') }.join('; ')}. " \
         "No app has been deployed and no app's main has moved. Any final this ship published stays published. " \
         "The tree that deploys must lock a released version: re-run `#{RELEASE_SELF_CMD} prepare` (it locks the " \
         "live final and QA runs again), then `#{RELEASE_SELF_CMD} ship`.")
end

# The unshipped-final read (Release::GemFlow.unshipped_final_findings) over the
# trees `ref_for` names: each swept consumer's lock against each registered gem's
# version on its origin/main, the last one shipped, and against the gem's
# recorded burned versions (its `burned-v*` tags). `defer` (repo, gem) → true
# skips a lock the caller's next step rewrites.
def unshipped_final_findings(app_groups, wanted, defer: nil, &ref_for)
  registered = RELEASE_REPOS.fetch("gems", {}).keys
  locks = app_groups.to_h do |group|
    repo = group["repo"]
    lock, ok = Dir.exist?(repo_path(repo)) ? git_capture("-C", repo_path(repo), "show", "#{ref_for.call(repo)}:Gemfile.lock") : ["", false]
    gems = ok ? registered.to_h { |g| [g, Release::ShipSequence.locked_version(lock, g)] } : {}
    [repo, gems.reject { |g, _| defer&.call(repo, g) }]
  end
  # Any gem some consumer locks needs its burned set read; only a gem locked at a
  # version this release does not carry needs its main read. A stale origin/main
  # reads an older shipped version and would refuse a sound lock, and a stale tag
  # list misses a burn, so fetch both first; an unfetchable repo reads as it is.
  locked_gems = locks.values.flat_map(&:to_a).reject { |_, locked| locked.to_s.empty? }
  suspects = locked_gems.filter_map do |gem_name, locked|
    gem_name unless locked.to_s == wanted.to_h[gem_name].to_s
  end.uniq
  shipped = {}
  burned = {}
  locked_gems.map(&:first).uniq.each do |gem_name|
    path = repo_path(gem_name)
    next unless Dir.exist?(path)

    sh("git", "-C", path, "fetch", "origin", "main", "--tags", "--quiet", capture: true)
    burned[gem_name] = burned_gem_versions(gem_name)
    shipped[gem_name] = gem_version_from_ref(gem_name, "origin/main") if suspects.include?(gem_name)
  end
  Release::GemFlow.unshipped_final_findings(locks: locks, shipped: shipped, wanted: wanted, burned: burned)
end

# The versions recorded as burned for one gem: its local `burned-v*` tags (the
# caller fetches tags first).
def burned_gem_versions(gem_name)
  out, ok = git_capture("-C", repo_path(gem_name), "tag", "--list", "#{Release::GemFlow::BURNED_TAG_PREFIX}*")
  ok ? Release::GemFlow.burned_versions(out) : []
end

# The last read before any deploy, beside the prerelease refusal: no tree locks a
# published final this release does not ship.
def refuse_unshipped_final_deploy!(app_groups, ship_sha, published_gems)
  return if DRY

  app_groups = drop_lock_only_findings(app_groups, "unshipped-final check before the deploy") do |groups|
    unshipped_final_findings(groups, published_gems) { |repo| ship_sha[repo] }
  end
  findings = unshipped_final_findings(app_groups, published_gems) { |repo| ship_sha[repo] }
  return if findings.empty?

  abort!("REFUSING TO DEPLOY an unshipped gem version — #{findings.join('; ')}. No app has been deployed and no " \
         "app's main has moved. #{Release::GemFlow::UNSHIPPED_FINAL_REMEDY}")
end

# THE POST-CONDITION: after the sweep has bumped every lock it owns, does any repo
# still resolve a gem this sweep published OLDER than the version published?
#
# ASSERTS THE RELATION, NEVER A LITERAL. The floor is `published_gems` — a fact
# this run produced — so the next publish re-anchors the check with nobody editing
# anything. A hardcoded `>= 0.9.1` would be a number that goes stale at the next
# push, which is the defect class this guard exists to end rather than join.
# Being AHEAD is never a finding: a producer may legitimately resolve an unreleased
# build of the gem it develops against. The reasoning lives in Release::LockDrift.
#
# ABORTS, and prepare RESUMES. By the time this runs the sweep has already done
# everything it can to repair the drift, so drift that survives means the repair
# itself failed — the loudest possible moment to say so. The gems are already
# pushed; the message says so, because the wrong reaction here is to retry the
# publish. This matches the discipline of every other post-publish abort in this
# file (the consumer bump aborts on a failed commit or push in the same window).
#
# WHAT IT CANNOT SEE: a repo with no sibling checkout has no lock to read, so it is
# absent from the map rather than counted as aligned. bump_producer_locks_for_
# accepted warns loudly in that case, which is the only signal there is.
def assert_no_lock_drift!(app_groups, published_gems, producers: true)
  return if DRY || published_gems.empty?

  resolutions = {}
  seen = {}

  readers = app_groups.map { |g| [ g["repo"], RELEASE_BRANCH ] }
  readers += RELEASE_REPOS.fetch("gems", {}).keys.map { |repo| [ repo, ACCEPTED_BRANCH ] } if producers

  readers.each do |(repo, branch)|
    next if seen[repo]

    seen[repo] = true
    path = repo_path(repo)
    next unless Dir.exist?(path)

    # `origin/<branch>` is CURRENT here without a fetch: both bumps push from a
    # `git worktree add` workspace of this very checkout, so the push updates the
    # remote-tracking ref both sides share. Reading the branch rather than the
    # workspace is what makes this measure what LANDED, not what we hoped to land.
    body, ok = git_capture("-C", path, "show", "origin/#{branch}:Gemfile.lock")
    next unless ok

    resolutions[repo] = published_gems.keys.to_h do |gem_name|
      [ gem_name, Release::ShipSequence.locked_version(body, gem_name) ]
    end
  end

  findings = Release::LockDrift.trailing(resolutions, published_gems)
  if findings.empty?
    step("lock drift: none — every repo with a checkout resolves #{published_gems.map { |g, v| "#{g} #{v}" }.join(', ')} or newer")
    return
  end

  abort!(Release::LockDrift.message(findings))
end

# MERGE-FORWARD: every app's `release` must CONTAIN `main` before the gate reads
# it. `main` moves outside the cycle — an emergency hotfix pushed straight to it —
# and a `release` that lags cannot ship.
#
# WHAT ACTUALLY GOES WRONG (stated precisely, because this paragraph is the
# operator's mental model): a lagging `release` does NOT revert the hotfix.
# push_frozen_main pushes `<sha>:refs/heads/main` WITHOUT --force, so git refuses
# the non-fast-forward and the SHIP IS BLOCKED. The cost is the whole cycle
# upstream of that refusal: a candidate gated, QA'd, and assembled without a fix
# that is already live in production, and a ship that dead-ends at the last gate.
# (Only a forced push could revert it, and nothing here forces.)
#
# THE INCIDENT THIS REWRITES (rel-20260809-3b8f3d, 2026-08-09). The old guard sat
# inside the QA-deploy loop and did its merge in the SHARED PRIMARY CHECKOUT:
#
#     sh("git", "-C", path, "checkout", RELEASE_BRANCH)     # result DISCARDED
#     _, fwd = sh("git", "-C", path, "merge", "origin/main", capture: true)
#
# Three defects compounded:
#   1. THE PRIMARY. The hub primary had an uncommitted ledger file (a markdown ledger
#      bin/agent-worktree remove appended to then), so git refused the checkout outright.
#   2. THE UNCHECKED CHECKOUT. Only the MERGE's result was tested. With the
#      checkout failed the primary was still on `main`, so `git merge origin/main`
#      ran against main and succeeded as "Already up to date" — a green no-op on
#      the WRONG BRANCH — and the push then sent the stale LOCAL release branch,
#      which origin rejected as non-fast-forward. The step was non-fatal, so the
#      sweep carried on and assembled a candidate whose release branch was MISSING
#      a hotfix already live in production.
#   3. THE PLACEMENT (fixed at the call site, step 4c). Running after the pre-QA
#      gate meant a merge that DID land moved origin/release past the certified SHA.
#
# So: merge in a DETACHED WORKSPACE (the primary is never touched and its dirt is
# irrelevant), CHECK EVERY STEP, and ABORT rather than continue non-fatally. A
# guard that cannot fail loudly is not a guard.
def merge_forward_release_branches(app_groups, gem_groups: [])
  groups = app_groups + gem_groups
  return if groups.empty?

  step("merge-forward guard: origin/#{RELEASE_BRANCH} must CONTAIN origin/main in every app + gem repo " \
       "(before the pre-QA gate certifies a SHA, and before any irreversible gem publish)")
  groups.each do |group|
    repo = group["repo"]

    if DRY
      step("  #{repo}: if origin/main isn't an ancestor of origin/#{RELEASE_BRANCH}, merge it forward " \
           "in a detached workspace → push origin #{RELEASE_BRANCH} (no-op when already contained)")
      next
    end

    path = repo_path(repo)
    unless Dir.exist?(path)
      abort!("repo not found at #{path} — clone it as a sibling at the projects root")
    end

    # Fail closed on the fetch: a stale origin/main would make the containment
    # check answer from a ref that no longer describes production.
    _, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet")
    abort!("git fetch failed in #{repo} — refusing to judge merge-forward against a possibly-stale " \
           "origin/main (fail closed); fix the remote, then re-run `bin/release prepare`") unless fetched

    # PROVE origin/main EXISTS before asking whether it is contained.
    # `merge-base --is-ancestor` exits 1 for "not an ancestor" but 128 for "no
    # such ref", and both are merely non-zero here — so a missing or renamed
    # origin/main would fall through to the merge path and the operator would be
    # told to hand-resolve a conflict that does not exist. `--verify --quiet`
    # answers the existence question on its own.
    _, main_ok = sh("git", "-C", path, "rev-parse", "--verify", "--quiet", "origin/main", capture: true)
    abort!("could not resolve origin/main in #{repo} — the merge-forward cannot judge containment " \
           "without it (does the branch exist on the remote?)") unless main_ok

    _, in_sync = sh("git", "-C", path, "merge-base", "--is-ancestor", "origin/main", "origin/#{RELEASE_BRANCH}",
                    capture: true)
    next if in_sync

    tip, ok = git_capture("-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}")
    abort!("could not resolve origin/#{RELEASE_BRANCH} in #{repo} for the merge-forward") unless ok
    tip = tip.strip

    step("  merge-forward: origin/main → #{RELEASE_BRANCH} in #{repo} (main moved ahead)")

    with_ship_workspace(repo) do
      workspace = ship_workspace!(repo, tip)

      _, merged = sh("git", "-C", workspace, "merge", "origin/main", "-m",
                     "Merge main into #{RELEASE_BRANCH} (merge-forward)", capture: true)
      unless merged
        # Leave no half-merged workspace behind for the next run to trip over.
        sh("git", "-C", workspace, "merge", "--abort", capture: true)
        # SCOPE THE CLAIM TO THIS REPO. "Nothing was pushed" is false at sweep
        # grain and dangerously so: by the time this runs the batch
        # accepted→release PRs have merged, earlier repos in THIS loop may
        # already have merged and pushed their own merge-forward, and a RESUMED
        # sweep may carry a prior run's gem publish (unrepeatable) and consumer
        # lock bumps on origin/release. An operator told "nothing was pushed"
        # may reach for a `reset release` cleanup that would drop the batch
        # merge and strand a published gem. prepare's rescue arm prints the
        # @prepare_live already-done ledger (which every landed merge-forward
        # below feeds); this message only speaks for the repo it failed in.
        abort!("merge-forward CONFLICT in #{repo}: origin/main → #{RELEASE_BRANCH}. Nothing was pushed " \
               "FOR #{repo} and no primary checkout was touched. This is mid-sweep, though, so earlier " \
               "steps HAVE already landed and are NOT undone by this abort — the accepted→release batch " \
               "merges, any earlier repo's merge-forward, and on a RESUMED sweep a prior run's gem " \
               "publish (a RubyGems version can never be un-pushed) or lock bump. Do NOT `reset` " \
               "#{RELEASE_BRANCH} to 'clean up': that would drop the batch merge and strand a published " \
               "gem. Resolve the conflict on a branch off origin/#{RELEASE_BRANCH}, merge origin/main " \
               "into it, push to #{RELEASE_BRANCH}, then re-run `bin/release prepare` — it resumes.")
      end

      # Fast-forward-checked ref push (no --force): a release branch that moved
      # under us fails closed here rather than clobbering it.
      _, pushed = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{RELEASE_BRANCH}", capture: true)
      abort!("could not push the merge-forward to origin/#{RELEASE_BRANCH} in #{repo} (did #{RELEASE_BRANCH} " \
             "move?) — re-run `bin/release prepare`, it resumes") unless pushed
    end

    # READ BACK the property we came for. The push reported success; that is not
    # the same as containment holding, and the whole point of this rewrite is to
    # stop trusting a step's exit status in place of its effect.
    #
    # THE FETCH MUST BE CHECKED, or the read-back is a TAUTOLOGY. The push came
    # from a worktree that SHARES this repo's .git, so it already advanced the
    # local `refs/remotes/origin/<release>` ref. If this fetch silently fails
    # (network, auth), the containment check below reads the ref OUR OWN PUSH just
    # wrote — and it holds by construction, because we merged origin/main into it
    # moments ago. The assertion would degrade into exactly the "trust the exit
    # status" it exists to replace.
    _, refetched = sh("git", "-C", path, "fetch", "origin", "--quiet")
    abort!("could not re-fetch origin in #{repo} to VERIFY the merge-forward landed. The push reported " \
           "success, but the local origin/#{RELEASE_BRANCH} ref was written by that push, so checking it " \
           "now would prove nothing (fail closed). Fix the remote, then re-run `bin/release prepare`.") unless refetched

    _, contained = sh("git", "-C", path, "merge-base", "--is-ancestor", "origin/main",
                      "origin/#{RELEASE_BRANCH}", capture: true)
    unless contained
      abort!("merge-forward containment STILL does not hold in #{repo}: origin/main is not contained in " \
             "origin/#{RELEASE_BRANCH} after the push. Either the push did not take, or origin/main MOVED " \
             "AGAIN mid-sweep (another commit landing on main while this ran) — the read-back cannot tell " \
             "the two apart, and neither is safe to gate: the candidate would leave production's own " \
             "commits out. Re-run `bin/release prepare` — it resumes and merges the newer origin/main " \
             "forward.")
    end

    # Feed the already-done ledger prepare's rescue arm prints on a later abort:
    # this push is real remote state a "reset release" cleanup would destroy.
    (@prepare_live ||= []) << "#{repo}: merge-forward origin/main merged + pushed to origin/#{RELEASE_BRANCH}"

    step("  #{repo}: origin/#{RELEASE_BRANCH} now contains origin/main — the gate + QA read the merged tree")

    # The merge-forward commit is on `release` alone; carry `accepted` onto it, so the
    # consumer lock bump below lands on `accepted` and the next promote fast-forwards.
    carry_release_onto_accepted(repo, path)
  end
end

# Best-effort: commit a generated doc (a `retro` doc or the frozen docs `archive`
# retires) onto `accepted` so it stops piling up as uncommitted dirt
# in the primary. NON-FATAL — any problem leaves the doc uncommitted in the primary's
# working tree (which no longer blocks anything: the ship deploys from its own
# workspace and only ADVISES on a dirty primary) and never aborts retro/archive.
# The IO seam around the pure Release::ArtifactCommit:
#   - commit ONLY when the doc is the SOLE uncommitted change (never sweep up dirt),
#   - build the commit on origin/accepted's tip, by SHA, so the push fast-forwards and
#     the NEXT promote carries it to `release` and the ship after it to `main`,
#   - `accepted`, never `release`: a commit on `release` alone is one `accepted`
#     lacks, and the next promote could not fast-forward (Release::PromotePlan),
#   - SKIP (doc stays uncommitted) when another invocation holds the primary
#     checkout (with_primary_checkout, wait: false).
#
# NO LOCAL BRANCH, NO FLIP (harden-artifact-commit-onto-accepted). This used to
# `checkout accepted` in the primary, ff-merge, commit, push and `ensure` back to
# `main`. The hub primary's local `accepted` sat 3,284 commits behind origin with a
# ledger file that differed from main's, so the checkout refused outright; and a
# push refused because a review merge landed meanwhile stranded the commit on local
# `accepted` while the ensure took the doc out of the working tree, under a step line
# that said "left uncommitted". Now artifact_commit_onto_accepted builds the commit in
# a throwaway index from origin/accepted and pushes the SHA. No local branch is read
# or written, HEAD never moves, and a refused push is rebuilt once on the new tip.
# Only after the push lands are the named paths put back to `main`'s state, which is
# exactly what the old flip back to `main` did to them.
#
# `abs_path` takes one path OR many — many for the archive beat's docs sweep,
# which retires a batch of frozen snapshots as ONE logical change. All of them must be named here, or the safety check reads the
# rest as unrelated work and strands the batch as dirt on the primary.
def commit_artifact_to_accepted(repo, abs_path, message)
  return if DRY

  path = repo_path(repo)
  rels = Array(abs_path).map { |p| p.to_s.delete_prefix("#{path}/") }
  rel  = rels.length == 1 ? rels.first : "#{rels.length} doc(s)"

  status, ok = git_capture("-C", path, "status", "--porcelain")
  unless ok
    step("left #{rel} uncommitted (git status failed) — commit it via a docs PR")
    return
  end

  # NOTHING TO COMMIT IS NOT A REFUSAL — and it is answered before any fetch, lock
  # or git write. The generated doc usually regenerates to the same bytes (measured
  # on the hub primary 2026-09-10: 191 checkout flips for ZERO commits, back when
  # this method flipped HEAD). It says one line rather than skipping silently:
  # every other outcome reports, so a silent arm would leave an operator reading an
  # archive log unable to tell a no-op from a crash.
  if Release::ArtifactCommit.nothing_to_commit?(status, rels)
    step("#{rel} unchanged — nothing to commit, and the checkout was not flipped")
    return
  end

  unless Release::ArtifactCommit.safe_to_commit?(status, rels)
    step("left #{rel} uncommitted (other changes present) — commit it via a docs PR")
    return
  end

  # A named path absent from the working tree is a REMOVAL (the source of a retired
  # doc's `git mv`); everything else is content to add. Naming the source matters:
  # rel-20261006-f6a119 committed a retired doc at both paths (e8f121d4) when only
  # the archive copy was named.
  gone, present = rels.partition { |r| !File.exist?(File.join(path, r)) }

  outcome = nil
  res = with_primary_checkout(repo, wait: false) do
    outcome = artifact_commit_onto_accepted(path, gone, present, message)
    restore_committed_artifacts(path, rels) if outcome.first == :landed
  end
  if res == :busy
    step("left #{rel} uncommitted (primary checkout busy — a concurrent bin/release gate/ship holds #{repo}) — commit it via a docs PR")
    return
  end

  kind, detail = outcome
  if kind == :landed
    step(detail ? "committed #{rel} to #{ACCEPTED_BRANCH} (#{detail}; ships on the next release)"                 : "committed #{rel} to #{ACCEPTED_BRANCH} (ships on the next release)")
  else
    step("left #{rel} uncommitted in the #{repo} primary's working tree (#{detail}) — no local branch was " \
         "written and origin/#{ACCEPTED_BRANCH} does not have it; commit it via a docs PR")
  end
end

# Build the artifact commit on origin/accepted's tip and push it by SHA, retrying
# ONCE when the push is refused (a review merge moved accepted between the fetch and
# the push). Returns [:landed, note_or_nil] or [:failed, reason]. Touches no branch,
# no HEAD and not the primary's own index: the tree is assembled in a throwaway index
# (GIT_INDEX_FILE) read from origin/accepted, then the named paths are taken from the
# working tree. `commit-tree` runs no commit hooks; the push still runs pre-push.
def artifact_commit_onto_accepted(path, gone, present, message)
  last = "push to #{ACCEPTED_BRANCH} refused twice: #{ACCEPTED_BRANCH} kept moving"
  2.times do |attempt|
    _, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet",
                    "+refs/heads/#{ACCEPTED_BRANCH}:refs/remotes/origin/#{ACCEPTED_BRANCH}", capture: true)
    return [:failed, "could not fetch origin/#{ACCEPTED_BRANCH}"] unless fetched

    base, = git_capture("-C", path, "rev-parse", "--verify", "refs/remotes/origin/#{ACCEPTED_BRANCH}^{commit}")
    sha = build_artifact_commit(path, base.strip, gone, present, message)
    return [:failed, "could not build the commit on origin/#{ACCEPTED_BRANCH}"] unless sha
    return [:landed, "#{ACCEPTED_BRANCH} already had it"] if sha == :unchanged

    _, pushed = sh("git", "-C", path, "push", "origin", "#{sha}:refs/heads/#{ACCEPTED_BRANCH}", capture: true)
    return [:landed, attempt.zero? ? nil : "rebuilt on the new tip after #{ACCEPTED_BRANCH} moved"] if pushed
  end
  [:failed, last]
end

# The commit object for `present` + `gone` on top of `base`, or :unchanged when the
# resulting tree is base's own, or nil on any git failure.
def build_artifact_commit(path, base, gone, present, message)
  Dir.mktmpdir("artifact-index") do |tmp|
    env = { "GIT_INDEX_FILE" => File.join(tmp, "index") }
    git = ->(*args) { sh("git", "-C", path, *args, capture: true, env: env) }
    return nil unless git.call("read-tree", base)[1]
    return nil if gone.any? && !git.call("rm", "-q", "-r", "--cached", "--ignore-unmatch", "--", *gone)[1]
    return nil if present.any? && !git.call("add", "--all", "--", *present)[1]

    tree, ok = git.call("write-tree")
    return nil unless ok
    base_tree, = git_capture("-C", path, "rev-parse", "#{base}^{tree}")
    return :unchanged if tree.strip == base_tree.strip

    sha, ok = git.call("commit-tree", tree.strip, "-p", base, "-m", message)
    ok ? sha.strip : nil
  end
end

# Put the named paths back to HEAD's state now that origin/accepted carries them —
# what the old `ensure { checkout main }` did to them, and nothing more: tracked
# paths are restored in index and working tree, and a named path HEAD does not
# track (a first-run retro doc) is removed. Best-effort; a failure only leaves the
# doc as harmless dirt on the primary.
def restore_committed_artifacts(path, rels)
  known, = git_capture("-C", path, "ls-files", "--", *rels)
  in_head, = git_capture("-C", path, "ls-tree", "-r", "--name-only", "HEAD", "--", *rels)
  tracked = (known.lines + in_head.lines).map(&:chomp).reject(&:empty?).uniq
  sh("git", "-C", path, "restore", "--source=HEAD", "--staged", "--worktree", "--", *tracked, capture: true) if tracked.any?
  (rels - tracked).each { |r| FileUtils.rm_f(File.join(path, r)) }
end

# Publish one gem's FINAL version from the QA-frozen SHA, then collapse its
# release → main there. `candidate` is the prerelease QA ran (ship_gem_candidates).
#
# THE ORDER, and what each refusal leaves behind:
#   1. final already live → skip the push, and compare the live final with the
#      candidate (a re-run after an abort lands here and resumes).
#   2. no candidate → refuse; nothing was published.
#   3. build the final → compare its contents with the candidate's, file by file →
#      refuse on any difference; nothing was published.
#   4. `gem push` (irreversible) → tag v<version>.
#   5. wait until RubyGems serves it → the served .gem's SHA-256 must be the built
#      artifact's → refuse on a mismatch; nothing is deployed.
# Yank safety is `gem push` failing closed: a yanked number is absent from the
# listing, the push is attempted, and RubyGems rejects it before any app deploys.
# `member_slugs` are stamped `merged: "main"` once the ff lands on origin.
def ship_gem(repo, version, frozen, member_slugs = [], candidate: nil)
  abort!("could not resolve a version for gem #{repo} — check #{repo}/#{gem_meta_for(repo)['version_file']}") if version.empty? && !DRY

  if DRY
    step("gem #{repo} #{version}: build from #{short(frozen)} → verify its contents equal the candidate QA ran → " \
         "publish to RubyGems (skip if already live) → verify the served .gem checksum → tag v#{version} → " \
         "push #{repo} origin main → #{short(frozen)}")
    return
  end

  remote = rubygems_versions(repo)
  if !Release::ShipSequence.publish_needed?(version, remote)
    say("  gem #{repo} #{version} already live on RubyGems — skip publish (idempotent)")
    if candidate
      verify_live_final!(repo, version, candidate)
      ensure_release_tag!(repo, version, frozen)
    end
  else
    if candidate.to_s.empty?
      abort!("gem #{repo} #{version} is not on RubyGems and NO candidate of it was found: no consumer in this " \
             "release locks one and no `#{Release::GemCandidate::TAG_PREFIX}#{version}.rc<n>` tag points at the " \
             "frozen SHA #{short(frozen)}. A final is published only for a tree QA ran as a candidate. NOTHING " \
             "was published or deployed. Re-run `bin/release prepare` (it publishes and QAs a candidate), then " \
             "`bin/release ship`.")
    end
    checkout_detached(repo, frozen) # build the artifact from the QA-frozen commit
    pushed_sha = nil
    publish_gem(repo, version, before_push: lambda do |artifact|
      verify_final_artifact!(repo, version, candidate, artifact, frozen)
      pushed_sha = Digest::SHA256.file(artifact).hexdigest
    end)
    # Before the checksum read, and before anything locks it: RubyGems must SERVE it.
    await_published_gems!({ repo => version }, "bin/release ship")
    confirm_published_checksum!(repo, version, pushed_sha)
  end
  @ship_live << "gem #{repo} #{version} live on RubyGems"
  push_frozen_main(repo, frozen)
  # The artifact build left the primary DETACHED at the frozen SHA (checkout_detached
  # — gems are the one repo class still built from their primary). Put it back on
  # main, best-effort: the gem is already published, so a checkout that won't restore
  # must never abort the train.
  restore_gem_primary(repo)
  record_merged_main(member_slugs)
end

# A ship that stopped between `gem push` and the tag left the final live with no
# `v<version>` on origin, and the next allocation refuses a gem in that state. The
# resume puts the tag where publish_gem would have: on the frozen SHA. Best-effort,
# like the tag push it completes.
def ensure_release_tag!(repo, version, frozen)
  path = repo_path(repo)
  tag  = "v#{version}"
  _, on_origin = sh("git", "-C", path, "ls-remote", "--exit-code", "--tags", "origin", "refs/tags/#{tag}", capture: true)
  return if on_origin

  step("git tag #{tag} in #{repo} at #{short(frozen)} — the final is live and its tag never reached origin")
  sh("git", "-C", path, "tag", "-a", tag, "-m", "Release #{repo} #{tag}", frozen, capture: true)
  _, pushed = sh("git", "-C", path, "push", "origin", tag, capture: true)
  say("  ⚠ tag #{tag} did NOT reach origin — push it now: git -C #{path} push origin #{tag}") unless pushed
end

# Download one published .gem from the RubyGems CDN (no credentials). The path, or
# nil when the CDN did not serve it.
#
# RELEASE_GEM_FETCH is the test seam: "none" (armed by test/support/outbound_seams.rb,
# so no test downloads anything) or a directory holding `<gem>-<version>.gem`.
def fetch_published_gem(gem_name, version)
  injected = ENV["RELEASE_GEM_FETCH"].to_s
  unless injected.empty?
    local = File.join(injected, "#{gem_name}-#{version}.gem")
    return injected != "none" && File.exist?(local) ? local : nil
  end

  path = File.join(Dir.tmpdir, "release-fetched-#{gem_name}-#{version}-#{Process.pid}.gem")
  _, status = Open3.capture2e("/usr/bin/curl", "-sfL", "--max-time", (GEM_CURL_MAX_TIME * 3).to_s, "-o", path,
                              format(GEM_FILE_URL, gem_name, version))
  status.success? && File.size?(path) ? path : nil
end

def gem_manifest(repo, path)
  Release::GemCandidate.manifest(path, version_file: gem_meta_for(repo)["version_file"].to_s)
end

# The candidate QA ran, downloaded, or an abort that says nothing moved.
def fetch_candidate!(repo, candidate, nothing)
  fetch_published_gem(repo, candidate) ||
    abort!("could not download #{repo} #{candidate} from RubyGems to compare it with the final. #{nothing} " \
           "Re-run `bin/release ship` once `curl -sfI #{format(GEM_FILE_URL, repo, candidate)}` answers.")
end

# BEFORE THE PUSH: the final just built must carry the candidate's contents. The
# two builds come from one commit, so any difference means the frozen SHA is not
# the tree QA ran, or the primary built something else.
def verify_final_artifact!(repo, version, candidate, artifact, frozen)
  nothing = "NOTHING was published or deployed."
  found = Release::GemCandidate.differences(gem_manifest(repo, fetch_candidate!(repo, candidate, nothing)),
                                            gem_manifest(repo, artifact))
  if found.any?
    abort!("#{repo} #{version} built from #{short(frozen)} does NOT match #{candidate}, the candidate QA ran: " \
           "#{found.first(8).join('; ')}#{found.size > 8 ? " (+#{found.size - 8} more)" : ''}. #{nothing} " \
           "A final is published only for the tree QA passed: re-run `bin/release prepare` to publish and QA " \
           "a candidate of this tree, then `bin/release ship`.")
  end
  step("checksum: #{repo} #{version} carries the same #{gem_manifest(repo, artifact)['files'].size} file(s) and " \
       "dependencies as #{candidate}, the candidate QA ran")
end

# THE RESUME PATH: the final is already live (a ship that pushed it and then
# stopped, or a hand publish). It is compared with the candidate all the same.
def verify_live_final!(repo, version, candidate)
  nothing = "Nothing was deployed by this run."
  final_path = fetch_published_gem(repo, version) ||
               abort!("could not download #{repo} #{version} from RubyGems to compare it with #{candidate}. " \
                      "#{nothing} Re-run `bin/release ship`.")
  found = Release::GemCandidate.differences(gem_manifest(repo, fetch_candidate!(repo, candidate, nothing)),
                                            gem_manifest(repo, final_path))
  if found.any?
    abort!("#{repo} #{version} is LIVE on RubyGems and does NOT match #{candidate}, the candidate QA ran: " \
           "#{found.first(8).join('; ')}. #{nothing} A published version cannot be replaced. Do not ship it: " \
           "advance the version past #{version} (qa-release.md, the STRANDED GEM WORK row), re-run " \
           "`bin/release prepare` and QA the new candidate.")
  end
  step("checksum: the live #{repo} #{version} carries the same contents as #{candidate}, the candidate QA ran")
end

# THE REUSE PATH'S SERVED CHECK (the final flow's prepare re-run): the final is
# already live, so there is no pushed artifact to compare bytes with, and a gem
# build is not byte-reproducible. So build this tree's artifact (never pushed) and
# compare its contents with the served .gem, file by file, the way the ship
# compares a final with its candidate. A difference means the live final was not
# built from this tree: a hand publish, or a tip that moved past its tag.
def verify_reused_final!(repo, tip, final)
  return if DRY

  nothing = "Nothing was published by this run."
  served = fetch_published_gem(repo, final) ||
           abort!("could not download #{repo} #{final} from RubyGems to confirm the live final is this tree. " \
                  "#{nothing} Re-run `bin/release prepare` once `curl -sfI #{format(GEM_FILE_URL, repo, final)}` answers.")
  built = build_gem_artifact(repo, tip, final)
  found = Release::GemCandidate.differences(gem_manifest(repo, built), gem_manifest(repo, served))
  if found.any?
    abort!("#{repo} #{final} is LIVE on RubyGems and does NOT match the tree at #{short(tip)}: " \
           "#{found.first(8).join('; ')}#{found.size > 8 ? " (+#{found.size - 8} more)" : ''}. #{nothing} A " \
           "published version cannot be replaced: advance the version past #{final} (qa-release.md, the " \
           "STRANDED GEM WORK row), then re-run `bin/release prepare`.")
  end
  step("checksum: the live #{repo} #{final} (SHA-256 #{Digest::SHA256.file(served).hexdigest[0, 12]}…) carries the " \
       "same contents as #{short(tip)}")
end

# Build one gem's artifact from `tip` in its primary, for a comparison only: it is
# never pushed. The primary goes back to main afterwards.
def build_gem_artifact(repo, tip, version)
  meta     = gem_meta_for(repo)
  gemspec  = meta["gemspec"].to_s.empty? ? "#{repo}.gemspec" : meta["gemspec"]
  artifact = File.join(Dir.tmpdir, "release-verify-#{repo}-#{version}-#{Process.pid}.gem")
  checkout_detached(repo, tip)
  begin
    step("gem build (compare only, never pushed): #{repo} #{gemspec} at #{short(tip)} → #{artifact}")
    _, built = sh("gem", "build", gemspec, "--output", artifact, chdir: repo_path(repo))
    abort!("gem build failed for #{repo} #{version} at #{short(tip)} — nothing was published") unless built
  ensure
    restore_gem_primary(repo)
  end
  artifact
end

# AFTER THE PUSH: what RubyGems serves must be the artifact this ship built.
def confirm_published_checksum!(repo, version, pushed_sha)
  path = fetch_published_gem(repo, version) ||
         abort!("#{repo} #{version} was PUBLISHED, but its .gem could not be downloaded to confirm the checksum. " \
                "Nothing is deployed. Re-run `bin/release ship`: the publish skips as live and the live gem is " \
                "compared with the candidate.")
  served = Digest::SHA256.file(path).hexdigest
  if served != pushed_sha
    abort!("#{repo} #{version} was PUBLISHED, but RubyGems serves SHA-256 #{served[0, 12]}… and this ship pushed " \
           "#{pushed_sha.to_s[0, 12]}…. Nothing is deployed. Someone else's build of #{version} is the one live. " \
           "Re-run `bin/release ship`: it skips the push and compares the LIVE gem's contents with the candidate " \
           "QA ran, proceeding only if they are equal. If it then refuses, advance past #{version} " \
           "(qa-release.md, the STRANDED GEM WORK row).")
  end
  step("checksum: RubyGems serves #{repo} #{version} with SHA-256 #{served[0, 12]}…, the artifact this ship built")
end

# The candidate QA ran for each gem, read from the trees QA ran, plus every reason
# the ship may not publish. Read-only: `git show` at the frozen SHAs and the `rc-`
# tags at the gem's frozen SHA. Returns [{ gem => candidate or nil }, problems].
def ship_gem_candidates(gem_groups, app_groups, ship_sha)
  candidates = {}
  problems = []
  finals = {}
  gem_groups.each do |group|
    gem_name = group["repo"]
    final = finals[gem_name] = gem_version_for(gem_name, group, ship_sha[gem_name])
    resolved = app_groups.to_h do |app|
      repo = app["repo"]
      lock, ok = git_capture("-C", repo_path(repo), "show", "#{ship_sha[repo]}:Gemfile.lock")
      [repo, ok ? Release::ShipSequence.locked_version(lock, gem_name) : nil]
    end
    candidate, found = Release::GemCandidate.qa_candidate(final, resolved)
    problems.concat(found.map { |f| "#{gem_name} #{final}: #{f}" })
    if candidate.nil? && found.empty? && resolved.values.compact.empty?
      # No consumer locks it (a gem-only release): the candidate is the one tagged
      # at the frozen SHA.
      tags, = git_capture("-C", repo_path(gem_name), "tag", "--points-at", ship_sha[gem_name].to_s,
                          "--list", "#{Release::GemCandidate::TAG_PREFIX}*")
      candidate = Release::GemCandidate.candidates_of(final, tags.to_s.lines).max_by { |c| Release::GemCandidate.number_of(c) }
    end
    candidates[gem_name] = candidate
  end
  problems.concat(stray_candidate_findings(app_groups, finals) { |repo| ship_sha[repo] })
  [candidates, problems]
end

# Is origin/release's head THIS RUN'S OWN re-pin of `frozen`, already pushed by a
# ship that died partway (so the retry must REUSE it, not mint a rival)? The I/O seam
# for Release::ShipSequence.resumable_repin? — it gathers the three facts and the
# pure model decides. All three reads run in the SHIP WORKSPACE, which shares the
# primary's object store, so the just-fetched origin/release commit resolves there.
#
# Any read that fails answers FALSE — never "probably fine". The caller then aborts
# as un-QA'd drift, which is the correct fail-closed direction: refusing a resumable
# ship costs a conversation, completing an unresumable one costs production.
def resumable_repin?(repo, workspace, frozen:, head:, expected_gemfile:, expect: {})
  # 1. ANCESTRY — head is frozen PLUS something, not a divergent line.
  _, ancestor = sh("git", "-C", workspace, "merge-base", "--is-ancestor", frozen, head, capture: true)
  return false unless ancestor

  # 2. SHAPE — that something touches ONLY Gemfile/Gemfile.lock (no code rides out).
  diff, diff_ok = git_capture("-C", workspace, "diff", "--name-only", frozen, head)
  return false unless diff_ok

  # 3. IDENTITY — its Gemfile is byte-identical to what this run would write.
  gemfile, gemfile_ok = git_capture("-C", workspace, "show", "#{head}:Gemfile")
  return false unless gemfile_ok

  return false unless Release::ShipSequence.resumable_repin?(
    ancestor: true,
    changed_files: diff.to_s.lines,
    head_gemfile: gemfile,
    expected_gemfile: expected_gemfile
  )

  # 4. THE LOCK — it resolves every version this run would lock. A candidate
  #    normally changes no Gemfile line, so the frozen tree itself has the right
  #    Gemfile and the wrong gem; only the lock tells a re-lock from it.
  lock, lock_ok = git_capture("-C", workspace, "show", "#{head}:Gemfile.lock")
  lock_ok && expect.all? { |gem, version| Release::ShipSequence.lock_bump_landed?(lock, gem, version) }
end

# RE-LOCK each consumer to the FINAL gem versions: after ALL gems are live, before
# any app deploys. QA ran each consumer on a candidate (x.y.z.rcN in its lock);
# production runs the final. So this runs `bundle lock --update <gem>
# --conservative`, reads the lock back, and commits on TOP of the QA-frozen SHA.
# Normally that commit is Gemfile.lock alone. It also carries the Gemfile when the
# candidate needed a floor on the line (the final escaped the old pin) or the line
# was a source ref: both are rewritten to `~> x.y`. Idempotent: a consumer already
# on the final is a no-op, and a re-lock a prior run pushed is reused.
#
# The commit changes Gemfile and Gemfile.lock only, and the tree that deploys is
# that commit, so run_relock_gate reads CI for it before any deploy.
#
# It builds that commit in the SHIP WORKSPACE, not the primary: the workspace is
# pinned (detached) at the frozen SHA, exactly the base this commit must sit on, and
# it is pushed by ref (`HEAD:refs/heads/release`, fast-forward-checked). The primary
# is never touched and never read.
def repin_consumers(app_groups, published_gems, ship_sha)
  return if published_gems.empty?

  gem_names = published_gems.keys
  # RubyGems must serve every final before a lock names it (a re-run arrives here
  # with the gems already live and this machine possibly without them).
  await_published_gems!(published_gems, "bin/release ship") unless DRY
  step("re-lock consumers of #{gem_names.join(', ')} to the final version (after all gems live, before any deploy)")
  # A lock-only app's failed re-pin DROPS it (lock_only_attempt); the caller prunes
  # it. Only a member app's failure stops the ship (review F4).
  app_groups.each do |group|
    lock_only_attempt(group, "re-pin") { repin_consumer!(group, gem_names, published_gems, ship_sha) }
  end
end

# Re-lock ONE consumer to the finals (repin_consumers).
def repin_consumer!(group, gem_names, published_gems, ship_sha)
  repo = group["repo"]
  path = repo_path(repo)

  if DRY
    step("  #{repo}: bundle lock --update <gem> --conservative (ship workspace @ frozen; a candidate floor or " \
         "a branch ref on the Gemfile line becomes ~> x.y) → read the lock back → commit + " \
         "push origin #{RELEASE_BRANCH} (idempotent; no-op if already on the final)")
    return
  end

  with_ship_workspace(repo) do
    workspace = ship_workspace!(repo, ship_sha[repo])

    # The workspace HEAD must BE the frozen SHA. It is by construction (it was
    # just reset --hard onto it), so this asserts the pin actually took rather
    # than trusting it: EVERY decision and edit below reads this tree, commits on
    # this HEAD, and pushes it to `release`, so a wrong HEAD here would ship
    # un-QA'd code. (The old check was the same invariant on the primary's local
    # `release` branch, where an un-pushed local commit could sit.)
    local_head, local_ok = git_capture("-C", workspace, "rev-parse", "HEAD")
    abort!("could not read the ship workspace HEAD in #{repo} for re-pin") unless local_ok
    if local_head.strip != ship_sha[repo]
      abort!("#{repo} ship workspace HEAD (#{short(local_head.strip)}) is not the QA-frozen SHA " \
             "(#{short(ship_sha[repo])}) — REFUSING to build the re-pin on the wrong base")
    end

    # DECIDE FROM THE FROZEN TREE — never from the primary.
    #
    # This read used to come from the PRIMARY's Gemfile, and it was safe only
    # because of two things this change removed: the ship ff'd the primary's `main`
    # to the frozen SHA, and the preflight refused a dirty/off-main primary. With
    # the invariant gone, a primary read is a silent, prod-affecting lie in BOTH
    # directions (carl, PR #517):
    #   * The primary's `main` is now one release behind BY DEFINITION (nothing
    #     ff's it). If the FROZEN tree branch-refs a gem while the primary's stale
    #     main still carries the previous `~> x.y` pin, the decision comes back
    #     EMPTY, prints a reassuring "already pinned", and the app DEPLOYS A FROZEN
    #     SHA WHOSE GEMFILE STILL POINTS AT A GIT BRANCH — prod building the gem
    #     from a branch instead of the published version, which is the exact hazard
    #     auto-re-pin exists to prevent. It FAILS GREEN.
    #   * The mirror: a dirty/feature-branch primary that branch-refs a gem the
    #     frozen tree already pinned would make the rewrite a no-op, stage nothing,
    #     and abort at the commit — AFTER THE GEMS PUBLISHED.
    # The tree the re-pin is built ON is the only tree entitled to decide whether
    # it is needed.
    ws_gemfile = File.join(workspace, "Gemfile")
    next unless File.exist?(ws_gemfile)

    frozen  = ship_sha[repo]
    text    = File.read(ws_gemfile)
    ws_lock = File.join(workspace, "Gemfile.lock")
    pending = Release::ShipSequence.gems_to_relock(gem_names, text, File.exist?(ws_lock) ? File.read(ws_lock) : "")
    if pending.empty?
      say("  #{repo}: Gemfile at the frozen SHA is already pinned for #{gem_names.join(', ')} — no re-pin")
      next
    end
    # What QA ran, for the commit message and the gate's abort text.
    frozen_lock = File.exist?(ws_lock) ? File.read(ws_lock) : ""
    was = pending.to_h do |gem|
      resolved = Release::ShipSequence.locked_version(frozen_lock, gem)
      [gem, Release::ShipSequence.prerelease_version?(resolved) ? resolved : nil]
    end
    branch_refd = pending.select { |gem| Release::GemfileRepin.references_branch?(text, gem) }
    pins = pending.map do |gem|
      was[gem] ? "#{gem} #{published_gems[gem]} (QA ran #{was[gem]})" : "#{gem} #{Release::GemfileRepin.pessimistic_constraint(published_gems[gem])}"
    end

    # EXACTLY what this run would write — computed up front, because it is both the
    # content we are about to commit AND the identity a prior partial ship's re-pin
    # must match to be reusable (see below).
    expected = text.dup
    pending.each { |gem| expected = Release::ShipSequence.locked_gemfile(expected, gem, published_gems[gem]) }

    # The re-pin must build on the QA-frozen SHA. Fetch first so the origin check
    # reads the TRUE remote (not a stale local origin/release ref), then require
    # origin/release == frozen so a post-prepare merge to origin can't sneak out
    # un-QA'd under cover of the re-pin. (A ref read + a fetch — no working tree.)
    _, fetched = sh("git", "-C", path, "fetch", "origin", "--quiet")
    abort!("could not fetch origin in #{repo} for re-pin — check the remote, then re-run `bin/release ship`") unless fetched

    head, ok = git_capture("-C", path, "rev-parse", "origin/#{RELEASE_BRANCH}")
    abort!("could not read origin/#{RELEASE_BRANCH} in #{repo} for re-pin") unless ok
    head = head.strip

    if head != frozen
      # origin/release MOVED. Before calling that un-QA'd drift, ask the only
      # question that matters: IS IT THIS RUN'S OWN RE-PIN, already pushed by a
      # ship that published the gems and then died? (Release::ShipSequence —
      # ancestry + Gemfile/Gemfile.lock-only + a BYTE-IDENTICAL Gemfile.) If it is,
      # the act is already done: ship THAT commit rather than mint a rival with the
      # same tree, which is what wedged the retry — its push is non-fast-forward
      # against the re-pin already on the branch, and the ship could never complete.
      if resumable_repin?(repo, workspace, frozen: frozen, head: head, expected_gemfile: expected,
                          expect: pending.to_h { |gem| [gem, published_gems[gem]] })
        say("  #{repo}: the re-pin for #{short(frozen)} is ALREADY on origin/#{RELEASE_BRANCH} " \
            "(#{short(head)}) — a prior partial ship pushed it. REUSING that commit (minting a second " \
            "one would be a non-fast-forward and could never land).")
        @ship_live << "re-pin already live on origin/#{RELEASE_BRANCH} in #{repo} (#{short(head)})"
        ship_sha[repo] = head
        relocked[repo] = { "from" => frozen, "to" => head, "pins" => pins }
        next
      end

      abort!("#{repo} origin/#{RELEASE_BRANCH} (#{short(head)}) drifted past the QA-frozen SHA " \
             "(#{short(frozen)}), and the drift is NOT this run's own re-pin (it changes more than " \
             "Gemfile/Gemfile.lock, or its Gemfile is not what this ship would write) — so code would " \
             "reach production un-QA'd. Re-run `bin/release prepare` to re-QA before re-pinning.")
    end

    File.write(ws_gemfile, expected)
    text = expected
    # Same read-back the prepare-side bump does, for the same reason: a
    # `bundle lock --update` that cannot see the version resolves the old one
    # and still exits 0. `expect:` puts that check INSIDE bundle_lock's
    # propagation ladder, so a slow index is waited out rather than aborting a
    # ship that has just published the final. This commit is the last thing
    # between the frozen SHA and a production deploy.
    # --conservative for a candidate: only the gem itself may move off the tree QA
    # ran. `expect:` is not optional here: a lock still on the candidate satisfies
    # the Gemfile, and bundler keeps it unless the update lands.
    pending.each do |gem|
      bundle_lock(workspace, gem, conservative: !branch_refd.include?(gem), expect: published_gems[gem])
    end

    sh("git", "-C", workspace, "add", "Gemfile", "Gemfile.lock")
    verb = was.values.any? ? "relock" : "repin"
    _, committed = sh("git", "-C", workspace, "commit", "-m", "#{verb} #{pins.join(', ')}", capture: true)
    abort!("could not commit the re-pin in #{repo}'s ship workspace") unless committed

    # Push the detached commit onto `release` BY REF. Fast-forward-checked (no
    # --force), so a release branch that moved under us fails closed here — before
    # any app deploys.
    _, pushed = sh("git", "-C", workspace, "push", "origin", "HEAD:refs/heads/#{RELEASE_BRANCH}", capture: true)
    abort!("could not push the re-pin to origin/#{RELEASE_BRANCH} in #{repo} (did #{RELEASE_BRANCH} move?)") unless pushed

    new_head, = git_capture("-C", workspace, "rev-parse", "HEAD")
    ship_sha[repo] = new_head.strip # ship the re-pin commit (frozen + re-pin)
    relocked[repo] = { "from" => frozen, "to" => new_head.strip, "pins" => pins }
    @ship_live << "re-pinned #{pins.join(', ')} in #{repo}"
  end
end

# { repo => { "from" => QA-frozen SHA, "to" => the re-lock commit, "pins" => [...] } }
# for every consumer this ship re-locked or found already re-locked.
def relocked
  @relocked ||= {}
end

# THE G4 READ FOR A RE-LOCK COMMIT. The re-lock moves a consumer one commit past the
# SHA QA froze, and that commit is what deploys, so its own settled CI verdict is
# read here: after the gems are final and the re-lock is pushed, before ANY app
# deploys. Not green means no deploy, in any repo.
def run_relock_gate(app_groups, ship_sha)
  gated = app_groups.select { |g| relocked.key?(g["repo"]) }
  if DRY
    step("re-lock gate: GitHub CI's settled verdict for each consumer's re-lock commit (the tree that deploys) — " \
         "read after the push, before any deploy; anything but green refuses the ship")
    return
  end
  return if gated.empty?

  say("")
  step("re-lock gate: GitHub CI's settled verdict for each re-lock commit — the tree that deploys " \
       "(read, not run — before any deploy)")
  gated.each do |group|
    lock_only_attempt(group, "re-lock gate") do
      test_gate(group["repo"], frozen_sha: ship_sha[group["repo"]], relock: relocked[group["repo"]])
    end
  end
end

# What the operator is told when a re-lock commit's CI is not green: what is already
# done, what is not, and the two ways forward.
def relock_gate_recovery(repo, relock)
  " THIS IS THE RE-LOCK COMMIT #{short(relock['to'])} (QA-frozen #{short(relock['from'])} + " \
    "#{Array(relock['pins']).join(', ')}). ALREADY DONE and not undone: the final gem version is published and " \
    "tagged, the gem repo's main is advanced, and origin/#{RELEASE_BRANCH} in #{repo} carries the re-lock. NOT " \
    "done: no app's main has moved and NOTHING is deployed. The commit differs from the tree QA passed only in " \
    "Gemfile and Gemfile.lock, and the final gem was verified to carry the candidate's contents. This gate " \
    "waited for the run to complete; it re-runs a red by itself ONCE only when every failing job shows bundler's " \
    "gem-resolution error (the RubyGems CDN race, recorded as `ci_infra_rerun`), and its lines above say whether it " \
    "did. Any other red is a defect with a cause, recorded as `ci_red` with its run id, jobs and specs: do NOT " \
    "re-run it by hand. Find the cause (infra, harness, test or product), fix it forward through a task on " \
    "`#{ACCEPTED_BRANCH}`, and re-run `#{RELEASE_SELF_CMD} prepare` (the final " \
    "stays published; consumers lock it directly and QA runs again)."
end

# "What's already live" pre-flight (live-only reads): per repo, is the gem
# version already on RubyGems / is the app's main already at the frozen SHA?
# Informational — the single confirm follows. A dry-run prints the plan instead.
def whats_live(repos, qa_shas)
  return if DRY

  say("")
  say("  Pre-flight — what's already live:")
  repos.each do |group|
    repo = group["repo"]
    if group["kind"] == "gem"
      version = gem_version_for(repo, group, frozen_sha_for(repo, qa_shas))
      # An unreadable listing aborts here, before the confirm: the publish step
      # would refuse on the same read, and nothing has moved yet.
      live    = !Release::ShipSequence.publish_needed?(version, rubygems_versions(repo))
      say("    gem #{repo} #{version}: #{live ? 'LIVE on RubyGems — will skip' : 'not published — will publish'}")
    else
      # The LAST-KNOWN origin/main — the ref the ship actually advances
      # (push_frozen_main). Reading the LOCAL `main` here would report on a branch
      # nothing in the deploy depends on any more (the ship stopped ff'ing it).
      #
      # Deliberately NOT fetched. Nothing else in the ship path fetches now (the old
      # ff_main_local did), so this ref can be stale — but this is an INFORMATIONAL
      # pre-flight report, and a fetch here would put network I/O into a line that
      # decides nothing. If it is stale the report merely says "will ff" for a repo
      # already at the frozen SHA; the push itself is a harmless no-op. The
      # AUTHORITATIVE check is push_frozen_main, which is fast-forward-checked
      # server-side and fails closed on a genuinely diverged main.
      frozen        = qa_shas[repo].to_s
      main_sha, ok  = git_capture("-C", repo_path(repo), "rev-parse", "origin/main")
      at            = ok && !frozen.empty? && main_sha.strip == frozen
      say("    app #{repo}: origin/main (last known) #{at ? "already at #{short(frozen)}" : "will ff → #{short(frozen)}"}")
    end
  end
end

# Steffon's ship gate: READ GitHub CI's settled verdict for each app's FROZEN ship
# SHA — the exact tree that ships — BEFORE the ship-authority gate, so approval can
# never authorize an untested tree (§1.2 "fixes shipped ≠ tested"). A non-green read
# scoped-aborts before the confirm. Satellites self-gate (their own deploy runs
# their suite) → no `test_cmd` → skipped. Nothing runs here: the registry test_cmd
# names the suite CI ran (see test_gate).
#
# IT MUTATES NOTHING. It used to fast-forward each app's `main` in the primary
# first, so a local suite could run on the frozen tree; that suite then moved to an
# isolated workspace and was finally deleted for a CI read, so NOTHING in the ship
# — not a ref, not a checkout, not a lock — is touched before ship authority. A red
# gate or a declined confirm leaves the entire machine exactly as it found it.
def run_ship_gate(app_groups, ship_sha)
  time_step("ship_gate")
  say("")
  step("Steffon ship gate: GitHub CI's settled verdict for each app's FROZEN ship SHA " \
       "(read, not run — before ship authority; nothing is mutated yet)")
  app_groups.each do |group|
    repo = group["repo"]
    lock_only_attempt(group, "ship gate") { test_gate(repo, frozen_sha: ship_sha[repo]) }
  end
end

# Deploy one app to prod via its registry adapter. Common prelude: advance
# origin/main to the frozen SHA (a ref push — the test gate already ran in
# run_ship_gate, before ship authority). Then the strategy-specific mechanic +
# smoke policy.
#
# NOTHING HERE READS THE PRIMARY'S WORKING TREE. That is the whole point of this
# region (2026-07-12): ask what the deploy actually NEEDS, and the answer splits
# cleanly in two — no working tree at all, or a private one. Which app takes which
# adapter is the registry's call (config/release_repos.yml `prod_deploy.strategy`),
# so read it there rather than from a list here: this comment once named two apps
# for git_push_heroku long after one of them had moved to github_actions and the
# other had been parked.
#
#   * github_actions needs NO WORKING TREE: it dispatches the repo's prod-deploy
#     workflow at the frozen SHA, and GitHub Actions does the Heroku push and the
#     hard /up smoke.
#
#   * git_push_heroku needs NO WORKING TREE either. "Deploy" is: hand a
#     commit to a git remote. So it is a ref push straight out of the shared object
#     store — `git push <remote> <frozen>:refs/heads/<branch>` — which is also
#     STRICTER than what it replaced: the old `git push heroku main` shipped
#     whatever the local `main` branch pointed at (correct only because an ff had
#     just moved it, in a checkout any concurrent session could disturb); this
#     ships the frozen SHA BY VALUE. Non-fast-forward is still refused by git (no
#     --force, ever), so a diverged remote fails closed exactly as before.
#
#   * repo_script (turf-monster) DOES need a working tree — its bin/deploy runs
#     the repo's own suite, hashes config/*.idl.json for the IDL pin, and pushes
#     from the checkout it runs in. It gets the SHIP WORKSPACE: a private detached
#     worktree pinned at the frozen SHA, prepared like a gate (bundle + a test DB
#     proven private), under the ship-workspace lock.
#
#     VERIFIED, not assumed (this is the assumption class that caused the bug being
#     fixed here): turf's bin/deploy computes `BRANCH=$(git rev-parse --abbrev-ref
#     HEAD)`, which in a DETACHED worktree is the literal "HEAD", and then pushes
#     `PUSH_SPEC="$BRANCH:main"` → `git push heroku-mainnet HEAD:main` — i.e. it
#     pushes the frozen commit to the Heroku app's main. Its `git remote get-url`
#     resolves because a linked worktree SHARES the repo config (no
#     extensions.worktreeConfig anywhere here), its `git diff-index --quiet HEAD`
#     clean-tree preflight passes (a freshly reset workspace is clean — where a
#     shared primary might not be), and the IDL files it hashes are TRACKED, so
#     they are present in the workspace. The one cosmetic difference is a "Not on
#     main (current: HEAD)" warn, which does not affect its exit status.
# --- resumable ship: is a group's frozen SHA ALREADY live on prod? -----------
# The I/O half of Release::ShipSequence.deploy_already_succeeded? — it gathers the
# live signals a killed watcher lost and hands them to the pure decision. Two
# callers: deploy_app skips a redundant re-dispatch on a `ship` RE-RUN, and
# `finalize` GUARDS against marking `shipped` a release that never deployed.
#
# All READS (they mutate nothing), so they run for real even in --dry-run — the
# same "a read previews without mutating" contract as git_capture / conductor
# (read_only:). They deliberately DO NOT go through `sh` (which would print
# "[dry-run]" and skip), so a dry-run finalize can preview the real verdict.
#   * origin/main via `git ls-remote` — the AUTHORITATIVE remote ref (never a
#     local branch: the ship no longer moves the primary's local main).
#   * prod /up via curl.
#   * github_actions ONLY: the deploy workflow's recent runs, scanned for a
#     completed+success run AT the frozen SHA (prod_run_succeeded?).
def origin_main_sha(repo)
  out, ok = git_capture("-C", repo_path(repo), "ls-remote", "origin", "refs/heads/main")
  ok ? out.to_s.split(/\s+/).first.to_s.strip : ""
end

def prod_up_ok?(base_url)
  url = base_url.to_s.strip
  return false if url.empty?

  out, status = Open3.capture2e("/usr/bin/curl", "-s", "--max-time", GEM_CURL_MAX_TIME.to_s, "-o", "/dev/null",
                                "-w", "%{http_code}", "#{url}/up")
  status.success? && out.strip == "200"
end

# The /up answer as [code, body], for the one case prod_up_ok? cannot settle: a
# Heroku app whose newest Deploy IS the frozen SHA and whose /up is not 200. The
# pure Release::ShipSequence.heroku_h82_response? reads the router's H82 page from
# it (why the body, not `heroku logs`: see that method). A READ, like prod_up_ok?,
# so it runs under --dry-run. ["", ""] when nothing answered.
def prod_up_response(base_url)
  url = base_url.to_s.strip
  return ["", ""] if url.empty?

  out, status = Open3.capture2e("/usr/bin/curl", "-s", "--max-time", GEM_CURL_MAX_TIME.to_s,
                                "-w", "\n%{http_code}", "#{url}/up")
  return ["", ""] unless status.success?

  body, _sep, code = out.to_s.rpartition("\n")
  [code.strip, body]
rescue StandardError
  ["", ""]
end

# The apps this run confirmed DEPLOYED-DARK, { repo => { "sha", "reason", "at" } }:
# filled by deploy_live_verdict(allow_dark: true), written to the release as
# metadata["dark_apps"] (through dark_apps_record_op, which guards
# Release::Conductor.record_dark_apps for an older production hub) and named on the seal.
def dark_apps = (@dark_apps ||= {})

# " (2 serving; main-only: turf-vault; deployed dark: dads-app)", or "" when every
# app is plainly serving, so the confirmed line names which apps are not.
def confirmation_breakdown(app_groups)
  main_only = app_groups.reject { |g| Release::ShipSequence.deploy_target?(g["prod_deploy"]) }.map { |g| g["repo"] }
  dark = app_groups.map { |g| g["repo"] }.select { |repo| dark_apps.key?(repo.to_s) }
  return "" if main_only.empty? && dark.empty?

  parts = ["#{app_groups.size - main_only.size - dark.size} serving"]
  parts << "main-only: #{main_only.join(', ')}" if main_only.any?
  parts << "deployed dark: #{dark.join(', ')}" if dark.any?
  " (#{parts.join('; ')})"
end

# The record op's dark_apps step, guarded. Finalize and the ship's record run this
# tooling's Ruby against PRODUCTION's hub, which may predate
# Release::Conductor.record_dark_apps: on rel-20261222-4011e2 the tooling that added
# it finalized the very release that ships it, and the record op aborted with
# "undefined method `record_dark_apps'". Without the method the dark apps go
# unrecorded in metadata, never the whole record; the ◐ line and the seal note still
# name them. Empty when no app is dark. Task finalize-dark-apps-prod-guard.
def dark_apps_record_op
  return "" if dark_apps.empty?

  "Release::Conductor.record_dark_apps(release: r, dark: #{dark_apps.inspect}) " \
    "if Release::Conductor.respond_to?(:record_dark_apps); "
end

def say_dark_apps
  dark_apps.each do |repo, info|
    say("  ◐ #{repo} DEPLOYED DARK at #{short(info['sha'])}: its newest Heroku Deploy is the frozen SHA, but the " \
        "router answers H82 (Eco dyno hours exhausted). Recorded as dark (#{info['reason']}), not as smoke-passed.")
  end
end

# The deploy workflow's recent runs, or nil when they could not be READ (as
# opposed to [] — read, and none). A credential refusal is retried once with a
# freshly minted lane token (GhAuthRetry), the same recovery member_code_shas
# makes: on rel-20261029-00560a a dry finalize reported "no successful
# prod-deploy.yml run whose headSha is the frozen SHA" for a hub whose run at that
# SHA had succeeded, because an unreadable list and an empty one read the same.
def deploy_workflow_runs(workflow, path)
  wf = workflow.to_s.strip
  return [] if wf.empty?

  argv = ["gh", "run", "list", "--workflow", wf, "--limit", "20",
          "--json", "databaseId,headSha,status,conclusion"]
  out, status = gh_read_refreshing(argv, chdir: path)
  return nil unless status.success?

  JSON.parse(out)
rescue JSON::ParserError, StandardError
  nil
end

# The prod smoke URL for a group: the adapter's smoke_url, or the hub's PROD_URL
# for github_actions (its adapter keeps smoke_url for the board, and the hub IS
# PROD_URL). Blank → prod_up_ok? returns false (fail closed).
def group_smoke_url(group)
  adapter = group["prod_deploy"] || {}
  smoke = adapter["smoke_url"].to_s.strip
  return smoke unless smoke.empty?

  group["repo"] == APP ? PROD_URL.to_s : ""
end

# Decide — over live signals — whether `group`'s frozen SHA is genuinely deployed.
# Fails closed on any unreadable signal. deployed_at_sha IS now computed for the
# inline strategies (see deploy_live_verdict below), so a repo_script deploy that
# landed is confirmed rather than re-dispatched. This comment said the opposite
# until 2026-09-22 — it described the strand the marker closed, sitting on top of
# the function that closes it.
def deploy_already_live?(group, frozen)
  deploy_live_verdict(group, frozen, allow_dark: true).first
end

# [live?, gap] — the deploy-confirmation probes, run ONCE, plus the phrase the
# finalize refusal needs when the answer is no. Splitting the two would mean a
# second `/up` poll and a second Heroku read per refusing repo; asking both
# questions of one set of reads costs nothing and cannot disagree with itself.
# UNDER --dry-run EVERY PROBE HERE READS LIVE, `heroku_releases` included. It used to
# short-circuit to [] on DRY, so a dry finalize preview refused every inline app
# (alex-build, voicebox, turf-monster on rel-20261029-00560a) for a reason the real
# run would not give. A read mutates nothing; the preview now shows the real verdict.
# post_ship: true is `bin/release cycle`'s prod verify, right after a ship: a Heroku
# app counts as live when its newest Deploy is the frozen SHA and only config-only
# releases (an EXPECTED_IDL_HASH set, a rotation) came after it
# (ShipSequence.heroku_live_at_sha_through_config?). The finalize guard calls it
# that way too (a finalize runs after a ship by definition). Only deploy_app's
# re-dispatch skip (deploy_already_live?) keeps the strict "the CURRENT release is
# our deploy" rule.
POST_SHIP_HEROKU_RELEASES = 20

# allow_dark: true (finalize, and the ship's re-dispatch skip) also confirms a
# DEPLOYED-DARK Heroku app (Release::ShipSequence.deployed_dark?) and records it in
# dark_apps. `bin/release cycle`'s prod verify leaves it off: it asks whether
# production SERVES the SHA, and a dark app serves nothing.
# A repo with NO prod_deploy (turf-vault) is confirmed when origin/main carries the
# frozen SHA — the ship's own and only proof for it (no_deploy_target_confirmed?).
def deploy_live_verdict(group, frozen, post_ship: false, allow_dark: false)
  frozen = frozen.to_s.strip
  return [false, "no frozen SHA recorded for this repo"] if frozen.empty?

  adapter  = group["prod_deploy"] || {}
  strategy = adapter["strategy"].to_s
  runs = strategy == "github_actions" ? deploy_workflow_runs(adapter["workflow"], repo_path(group["repo"])) : []
  run_success = (Release::ShipSequence.prod_run_succeeded?(runs, frozen) if strategy == "github_actions")

  # THE INLINE STRATEGIES' MARKER. git_push_heroku and repo_script deploy AFTER
  # main advances, so main_at_sha proves nothing about them and
  # deploy_already_succeeded? requires a deployed-marker AT the SHA instead. This
  # caller never computed one — it passed four arguments and let `deployed_at_sha`
  # default to nil, so `nil == true` was false and the predicate could not return
  # true for an inline-deploy app however live it was. Measured on
  # rel-20260921-e59955: `--finalize-only` refused for turf-monster while
  # `heroku releases` showed the frozen SHA as the CURRENT release, forcing a full
  # re-deploy of the app whose deploy is the LONG one. Resolved per-adapter, and ""
  # (no Heroku app named) keeps today's fail-closed behaviour exactly.
  # A static_cloudflare app has no Heroku release to read: its marker is the
  # static-release.json the deploy uploads last, naming the SHA it built.
  heroku_app = %w[github_actions static_cloudflare].include?(strategy) ? "" : Release::ShipSequence.heroku_app_for(adapter)
  deployed_at_sha =
    case strategy
    when "github_actions" then nil
    when "static_cloudflare" then static_release_sha(group_smoke_url(group)) == frozen
    else
      if post_ship
        Release::ShipSequence.heroku_live_at_sha_through_config?(
          heroku_releases(heroku_app, limit: POST_SHIP_HEROKU_RELEASES), frozen
        )
      else
        Release::ShipSequence.heroku_release_at_sha?(heroku_releases(heroku_app), frozen)
      end
    end

  # RESOLVED ONCE AND CARRIED, because `up_ok == false` has two causes and only the
  # gap reason can tell them apart: a probe that answered non-200, or NO PROBE AT ALL
  # (prod_up_ok? returns false on a blank URL, and group_smoke_url is blank for any
  # non-hub app declaring no smoke_url). Passing the URL lets ShipSequence say which.
  smoke_url = group_smoke_url(group)
  up_ok = Release::ShipSequence.deploy_target?(adapter) ? prod_up_ok?(smoke_url) : false
  signals = {
    strategy: strategy,
    up_ok: up_ok,
    main_at_sha: origin_main_sha(group["repo"]) == frozen,
    run_success: run_success,
    deployed_at_sha: deployed_at_sha
  }
  # Only a repo with no prod_deploy reads main's ancestry (a fetch at worst), and
  # only a Heroku deploy at the SHA that did not answer 200 re-reads /up's body.
  main_carries = (main_carries?(group["repo"], frozen) unless Release::ShipSequence.deploy_target?(adapter))
  up_code = nil
  h82 = false
  if up_ok != true && deployed_at_sha == true && !smoke_url.empty? && %w[git_push_heroku repo_script].include?(strategy)
    up_code, body = prod_up_response(smoke_url)
    h82 = Release::ShipSequence.heroku_h82_response?(code: up_code, body: body)
  end
  kind = Release::ShipSequence.deploy_confirmation(**signals, main_carries: main_carries, h82: h82, allow_dark: allow_dark)
  if kind == :dark
    dark_apps[group["repo"].to_s] = { "sha" => frozen, "reason" => Release::ShipSequence::DARK_REASON_H82,
                                      "at" => Time.now.utc.iso8601 }
  end
  return [true, ""] if kind

  gap = Release::ShipSequence.confirmation_gap_reason(
    **signals, main_carries: main_carries, up_code: up_code,
    heroku_app: heroku_app, workflow: adapter["workflow"].to_s, smoke_url: smoke_url
  )
  gap = "#{gap} (the `gh run list` read itself failed, so this is unproven rather than disproven)" if runs.nil? && !gap.empty?
  [gap.empty?, gap]
end

# An app's Heroku releases, newest first, or [] when they cannot be read. READ-ONLY
# and best-effort: [] fails the marker closed, which re-deploys — never the reverse.
#
# NOT `sh(capture: true)`, AND THE REASON IS MEASURED. That helper is
# `Open3.capture2e`, which merges stderr into stdout — and the Heroku CLI writes
# `Warning: heroku update available from 11.4.0 to 11.10.0` to stderr, so the
# captured text is a warning line followed by JSON and `JSON.parse` raises on the
# first character. The rescue would then swallow it as "unreadable" and this guard
# would refuse every finalize on a machine with a stale CLI, for a reason nothing
# printed. capture3 keeps the streams apart; stderr is deliberately discarded.
def heroku_releases(app, limit: 5)
  name = app.to_s.strip
  return [] if name.empty?

  out, _err, status = bounded_capture3("heroku", "releases", "--app", name, "--json", "-n", limit.to_s)
  return [] unless status.success?

  JSON.parse(out)
rescue JSON::ParserError, StandardError
  []
end

# --- static_cloudflare: an app served as plain files from R2 -------------------
# The SHA a static_cloudflare host says it serves (its static-release.json), or ""
# when it cannot be read. A READ, so it runs under --dry-run like prod_up_ok?.
def static_release_sha(base_url)
  url = base_url.to_s.strip
  return "" if url.empty?

  res = DomainCutover::Transport.new.call(:get, "#{url}/#{StaticCloudflare::MARKER}")
  res.status == 200 ? res.json["sha"].to_s : ""
rescue DomainCutover::Abort, StandardError
  ""
end

# The three seams the strategy's Deploy runs through, one method each so the CLI
# suite can replace them (test/lib/release_cli_deploy_app_test.rb): the upload
# keys (1Password, never printed), the build subprocess, and HTTP.
def static_cloudflare_uploader(target)
  StaticCloudflare::S3Uploader.new(StaticCloudflare::Credentials.r2(target.credential))
end

# The suite ruby's PATH (the one ensure_suite_bundle! checked the bundle under) and
# the agent-session keys unset, from Release::GateRuby via gate_env; but NOT its
# RAILS_ENV=test or test DATABASE_URL, and NOT ship_deploy_env: the static build is
# a PRODUCTION render (bin/static-build sets RAILS_ENV itself) of an app with no
# database at all.
def static_cloudflare_runner(repo)
  # nil UNSETS a key in the child, so neither the gate's overlay nor an operator
  # shell that exported RAILS_ENV=test reaches the production render.
  base = gate_env(repo, role: "ship").merge("RAILS_ENV" => nil, "DATABASE_URL" => nil, "TEST_DATABASE_URL" => nil)
  lambda do |argv, env, chdir|
    out, ok = sh(*argv, chdir: chdir, env: base.merge(env), capture: true)
    [out, ok]
  end
end

def static_cloudflare_http = DomainCutover::Transport.new

# Build `sha` in the repo's ship workspace, upload it, mark it, smoke it. Returns
# nil on success, else the failure (the caller records the gate SOP, then aborts).
def static_cloudflare_deploy!(repo, adapter, sha)
  target = StaticCloudflare::Target.from(repo, adapter)
  failure = nil
  with_ship_workspace(repo) do
    workspace = ship_workspace!(repo, sha)
    # The bundle only. prepare_ship_workspace! also runs db:test:prepare, which a
    # database-free app (every showcase app) does not even define.
    ensure_suite_bundle!(repo, workspace, role: "ship")
    deploy_presence_phase do
      result = StaticCloudflare::Deploy.new(
        target: target, workspace: workspace, sha: sha, uploader: static_cloudflare_uploader(target),
        runner: static_cloudflare_runner(repo), http: static_cloudflare_http, say: ->(line) { step(line) }
      ).call
      say("  ✓ #{result.files} file(s), #{result.keys} object(s) live at #{target.smoke_url}")
    end
  end
  nil
rescue StaticCloudflare::Abort => e
  e.message
end

def deploy_app(group, frozen)
  @ship_live ||= [] # ship() seeds this; never let a nil deref be the way a deploy fails
  repo    = group["repo"]
  path    = repo_path(repo)
  adapter = group["prod_deploy"] || {}
  target  = Release::ShipSequence.deploy_target?(adapter)
  handler =
    if target
      begin
        Release::ShipSequence.strategy_handler(adapter["strategy"])
      rescue ArgumentError => e
        abort!(e.message)
      end
    end
  # A static_cloudflare adapter missing its bucket or smoke_url is refused HERE,
  # before push_frozen_main moves anything, as an unknown strategy is above.
  static_target =
    if handler == :static_cloudflare
      begin
        StaticCloudflare::Target.from(repo, adapter)
      rescue StaticCloudflare::Abort => e
        abort!(e.message)
      end
    end

  say("")
  step(if target
         "app #{repo} → prod via #{adapter['strategy']} @ frozen #{short(frozen)}"
       else
         "app #{repo} → main @ frozen #{short(frozen)} (no production deploy target — nothing to dispatch)"
       end)

  # A LOCK-ONLY app (Release::LockOnlyConsumers) deploys FIRST and moves its `main`
  # only after the deploy and its smoke pass (review F1 of
  # release-ships-lock-only-consumers). A failure of its own drops it from the
  # release, and nothing redeploys a dropped app: if its `main` had moved, its bumps
  # would leave `main..accepted`, so no later sweep would carry it again and
  # `status` would read no lag while production ran the old tree. Deploying first
  # keeps `main` (and `accepted`, which advance_accepted re-baselines) where they
  # were until production runs the release tree. A member app keeps the order it
  # had: its members' merged:"main" stamp marks the ff before the deploy.
  if lock_only_group?(group)
    step("lock-only #{repo}: deploy first; `main` moves only after the deploy passes")
    deploy_app_dispatch(group, frozen, adapter: adapter, target: target, handler: handler, static_target: static_target)
    begin
      push_frozen_main(repo, frozen)
    rescue SystemExit => e
      # The deploy PASSED, so production runs `frozen`; only `main` stayed behind.
      # Say both (review note 2): the drop records the app as live, not "not shipped".
      note_lock_only_live!(repo, frozen) if target && !DRY
      abort!("its deploy passed and production runs #{short(frozen)}, but its `main` push failed: " \
             "#{e.message.to_s.sub(/\A✗ /, '').lines.first.to_s.strip}")
    end
    return
  end

  push_frozen_main(repo, frozen)
  # The ff landed on origin — stamp this repo's members merged:"main" (matrix:
  # assembled+main = prod-in-flight; an interrupted re-run reads it as "ff done").
  record_merged_main(Array(group["members"]).map { |m| m["slug"] })
  deploy_app_dispatch(group, frozen, adapter: adapter, target: target, handler: handler, static_target: static_target)
end

# Dispatch one app's production deploy through its strategy, after (a member app)
# or before (a lock-only app) its `main` moves; see deploy_app.
def deploy_app_dispatch(group, frozen, adapter:, target:, handler:, static_target:)
  repo = group["repo"]
  path = repo_path(repo)

  # NO DEPLOY TARGET — a registered app with no `prod_deploy` (turf-vault). Its
  # main is advanced and its members stamped merged:"main" above; there is simply
  # nothing to dispatch. Ship continues to the NEXT app instead of aborting, and
  # the record says what actually happened — never "deployed to production".
  # This is the honest half of the 2026-08-22 wedge fix; the other half is the
  # registry telling the truth (config/release_repos.yml).
  unless target
    step("deploy: #{repo} has NO production deploy target — nothing dispatched (main advanced only)")
    gate_sop("deploy:#{repo}", "no prod_deploy declared — nothing dispatched", true, 0)
    @ship_live << "app #{repo} main advanced to #{short(frozen)} (no production deploy target — nothing dispatched)"
    return
  end

  # RESUMABLE SHIP (fix option b): on a RE-RUN after a watcher-process kill left the
  # deploy landed but the ship stranded, skip re-dispatching a deploy that ALREADY
  # concluded success — a re-dispatch would re-run the whole deploy for nothing.
  # Only skips on affirmative, strategy-appropriate proof (deploy_already_live? →
  # ShipSequence.deploy_already_succeeded?, which fails closed); anything less falls
  # through to a normal deploy. Gated on !DRY so a dry-run preview always shows the
  # full dispatch plan.
  if !DRY && deploy_already_live?(group, frozen)
    if dark_apps.key?(repo)
      # DEPLOYED-DARK (Release::ShipSequence.deployed_dark?): the frozen SHA is the
      # app's Deploy and the Heroku router answers H82. A re-push changes nothing
      # and its /up smoke would abort the ship for a quota no deploy can fix.
      step("deploy: #{repo} DEPLOYED DARK at frozen #{short(frozen)} (newest Heroku Deploy; router H82, Eco dyno hours exhausted) — skipping re-dispatch")
      gate_sop("deploy:#{repo}", "skip re-dispatch (deployed dark @ #{short(frozen)}, H82)", true, 0)
      @ship_live << "app #{repo} deployed to production DARK (Heroku H82: Eco dyno hours exhausted; not smoked)"
      return
    end
    step("deploy: #{repo} ALREADY live at frozen #{short(frozen)} (prod-deploy previously concluded success) — skipping re-dispatch")
    gate_sop("deploy:#{repo}", "skip re-dispatch (already deployed @ #{short(frozen)})", true, 0)
    @ship_live << "app #{repo} already deployed to production (resumed — re-dispatch skipped)"
    return
  end

  case handler
  when :git_push_heroku
    remote = adapter["remote"] || HEROKU_REMOTE
    branch = adapter["branch"] || "main"
    # A LOCK-ONLY app reads its Heroku release list before the push, so it can wait
    # on the release the push makes and roll back to the one before it
    # (lock_only_heroku_baseline). A member app keeps its old path exactly.
    lock_only = lock_only_group?(group) && !DRY
    heroku_app, before = lock_only ? lock_only_heroku_baseline(adapter) : ["", 0]
    step("deploy: git -C #{repo} push #{remote} #{short(frozen)}:refs/heads/#{branch} (ref push — no checkout)")
    deploy_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    _, ok = DRY ? [nil, true] : sh("git", "-C", path, "push", remote, "#{frozen}:refs/heads/#{branch}", capture: false)
    # The G4 gate's per-app deploy SOP — recorded BEFORE the abort so a failed
    # push still shows on the gate run the SystemExit wrapper closes.
    gate_sop("deploy:#{repo}", "git push #{remote} #{short(frozen)}:refs/heads/#{branch}", ok || DRY,
             ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - deploy_started) * 1000).round)
    abort!("Heroku deploy failed for #{repo}") unless ok || DRY

    lock_only_release_phase!(group, heroku_app, before) if lock_only
    smoke = adapter["smoke_url"].to_s
    if smoke.empty?
      say("  (no smoke_url for #{repo} — smoke skipped)")
    else
      step("smoke: GET #{smoke}/up")
      # Block form so the emitted pass/fail reflects the HTTP code, not curl's
      # exit (curl exits 0 even on a 500 with -o/-w); abort semantics unchanged.
      code, = run_test_scope("prod_up_smoke", repo: repo, label: "curl #{smoke}/up") do
        out, = sh("/usr/bin/curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "#{smoke}/up", capture: true)
        [out, out.strip == "200"]
      end
      say("  /up → #{code}") unless DRY
      if !DRY && code.strip != "200"
        failure = "smoke failed for #{repo} (#{smoke}/up != 200)"
        # A lock-only app: a booting dyno gets a short window, then the push is
        # rolled back to the release before it (review note 1). It never returns.
        abort!(failure) unless lock_only && lock_only_smoke_failed!(group, heroku_app, before, smoke, failure)
      end
    end
  when :repo_script
    command = adapter["command"].to_s
    args    = Array(adapter["args"])
    abort!("repo_script adapter for #{repo} has no `command`") if command.empty? && !DRY
    # The suite the script would run already ran green in CI for exactly this SHA
    # (test_gate read it): say so, and let the script skip its local copy. With no
    # green read for THIS SHA the script runs its own suite, as before.
    verified = ci_verified_args(repo, adapter, frozen)
    if verified.any?
      say("  #{repo}: GitHub CI read GREEN for #{short(frozen)} by this ship — passing #{verified.first.sub(/=.*/, '')} " \
          "so bin/deploy skips re-running that suite (its pre-deploy checks, smoke and rollback still run)")
      args += verified
    elsif !adapter["ci_verified_arg"].to_s.strip.empty?
      say("  #{repo}: no green CI read for #{short(frozen)} in this ship — its deploy runs its own suite")
    end
    step("deploy: (cd #{repo} ship workspace @ frozen #{short(frozen)}) #{command} #{args.join(' ')} " \
         "— repo owns its smoke + rollback")
    if DRY
      gate_sop("deploy:#{repo}", "#{command} #{args.join(' ')}".strip, true, 0)
      @ship_live << "app #{repo} deployed to production"
      return
    end

    deploy_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    ok = false
    # Under the SHIP-workspace lock (never the gate's, never the primary's): the
    # path is fixed, so a concurrent conductor could otherwise reset the tree — or
    # purge its DB — under a live production deploy.
    with_ship_workspace(repo) do
      workspace = ship_workspace!(repo, frozen)
      prepare_ship_workspace!(repo, workspace)
      # Refresh the index's stat cache before handing the tree to the repo's deploy
      # script. Our OWN prep dirties the stat cache without changing content: the
      # `reset --hard` writes files + index in the same clock-second (racy git), and
      # `db:test:prepare`/`bundle` bump tracked files' mtimes (a byte-identical
      # Gemfile.lock rewrite; a rails-boot touch). A deploy script that gates on
      # `git diff-index --quiet HEAD` (turf's bin/deploy) then misreads the stat-stale
      # tree as "uncommitted changes" and refuses a legitimate ship. `update-index
      # --refresh` re-hashes ONLY the stat-dirty entries and clears those whose content
      # is unchanged — a genuine content diff stays dirty (and is reported), so this
      # corrects the false positive without hiding real dirt. Never reset/checkout here.
      #
      # THE DEPLOY BELOW IS WRAPPED AT SUITE WEIGHT, EXPLICITLY, because it does NOT pass
      # through `run_test_scope` — it is a deploy, not a registered test scope, so no
      # registry row can reach it and it published only the conductor's ambient `light`
      # for its entire duration. That is the single worst place in this CLI to
      # under-report: turf-monster's `bin/deploy` runs `bin/rails test` INSIDE this call,
      # so the heaviest local workload the ship ever creates was the one telling peers the
      # machine was three-quarters free.
      #
      # The rationale sits HERE, above the refresh, rather than beside the wrap: the
      # refresh must stay within a few lines of the deploy it protects (pinned by
      # test/models/release/ship_index_refresh_test.rb), and a long comment between them
      # is exactly the drift that guard exists to catch. It caught this one.
      sh("git", "-C", workspace, "update-index", "-q", "--refresh", capture: true)
      # ship_deploy_env, NOT gate_env: a production deploy script gets its private
      # test DB and nothing else — no RAILS_ENV=test, no ruby pin. See ship_deploy_env.
      _, ok = deploy_presence_phase do
        sh(command, *args, chdir: workspace, env: ship_deploy_env(repo))
      end
    end
    # The G4 gate's per-app deploy SOP (see the git_push_heroku twin above).
    gate_sop("deploy:#{repo}", "#{command} #{args.join(' ')}".strip, ok,
             ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - deploy_started) * 1000).round)
    abort!("#{repo} deploy script failed (#{command}) — its own rollback applies; fix + re-run `bin/release ship`") unless ok
  when :static_cloudflare
    # Like repo_script, it needs a WORKING TREE: the static build renders the app at
    # the frozen SHA, so it runs in the SHIP WORKSPACE under its lock, never the
    # primary. Then the upload and the smoke, which reads /up AND the release
    # marker: the old Heroku dyno answers /up too, so /up alone proves nothing.
    target = static_target
    plan = "#{target.build_command} @ #{short(frozen)} → r2://#{target.bucket} → smoke #{target.smoke_url}/up + " \
           "#{StaticCloudflare::MARKER}"
    step("deploy: (cd #{repo} ship workspace @ frozen #{short(frozen)}) #{plan}")
    if DRY
      say("  [dry-run] build in the ship workspace, upload every object, write the marker, smoke — nothing uploaded")
      gate_sop("deploy:#{repo}", "static_cloudflare #{plan}", true, 0)
      @ship_live << "app #{repo} deployed to production"
      return
    end

    deploy_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    failure = static_cloudflare_deploy!(repo, adapter, frozen)
    # The G4 gate's per-app deploy SOP (see the git_push_heroku twin above).
    gate_sop("deploy:#{repo}", "static_cloudflare #{plan}", failure.nil?,
             ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - deploy_started) * 1000).round)
    abort!("static deploy failed for #{repo}: #{failure} — fix + re-run `bin/release ship`") if failure
  when :github_actions
    # DevOps v2 Phase 2 (the hub): the Heroku push AND the hard /up smoke run
    # INSIDE the dispatched workflow, so there is NO separate conductor curl-smoke
    # here — dispatch_and_watch's success return already means "deployed AND
    # smoked green". push_frozen_main above still advanced origin/main by ref; the
    # workflow deploys the frozen SHA it is handed, independent of that push (which
    # is exactly why prod-deploy.yml is workflow_dispatch, not push:[main]).
    workflow = adapter["workflow"].to_s
    abort!("github_actions adapter for #{repo} has no `workflow`") if workflow.empty? && !DRY
    step("deploy: gh workflow run #{workflow} -f sha=#{short(frozen)} — GitHub Actions does the Heroku push + hard /up smoke")
    deploy_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    ok = dispatch_and_watch(workflow, { "sha" => frozen }, chdir: path)
    gate_sop("deploy:#{repo}", "gh workflow run #{workflow} -f sha=#{short(frozen)}", ok || DRY,
             ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - deploy_started) * 1000).round)
    abort!("GitHub Actions prod deploy failed for #{repo} (#{workflow}) — check the run; fix + re-run `bin/release ship`") unless ok || DRY
  end
  @ship_live << "app #{repo} deployed to production"
end

# --- a lock-only app's Heroku push: release phase, smoke, rollback ------------
# Task lock-only-deploy-hardening (review notes 1 and 6). A lock-only app rides for
# nobody's card, and its `main` moves only after its deploy passes (deploy_app). A
# drop used to leave a git_push_heroku app's FAILED push live: the push had made a
# new Heroku release, the smoke said it was down, and nothing rolled it back. Now:
#
#   1. BEFORE the push, read the newest Heroku release version (the baseline).
#   2. AFTER the push, wait for the release it made to settle. Heroku's release
#      phase (`release: bin/rails db:migrate`) runs after the build is accepted;
#      Heroku's docs say a failed one is "not deployed, leaving the current
#      release unaffected" and do not say that `git push` exits non-zero. So a
#      smoke right after the push can read 200 from the OLD slug (bin/qa-server
#      reads `heroku releases` after its push for this reason). A failed release
#      phase therefore drops the app with nothing to roll back; a release that
#      never settles drops it with a warning and NO rollback (rolling back over a
#      pending release is not safe).
#   3. A smoke that stays red after a short boot window: `heroku rollback
#      v<baseline>`, wait for that release, smoke again, record the gate SOP, and
#      abort with what happened, so the drop reason says it.
#
# Member apps are untouched: their `main` moved first and they are not dropped.
LOCK_ONLY_RELEASE_POLLS = Integer(ENV.fetch("RELEASE_LOCK_ONLY_RELEASE_POLLS", "60"))
LOCK_ONLY_RELEASE_POLL_DELAY = Integer(ENV.fetch("RELEASE_LOCK_ONLY_RELEASE_POLL_DELAY", "5"))
LOCK_ONLY_SMOKE_POLLS = 6

# [heroku_app, newest version] read before the push; [app, 0] when the list is
# unreadable, ["", 0] when the adapter names no Heroku app.
def lock_only_heroku_baseline(adapter)
  heroku_app = Release::ShipSequence.heroku_app_for(adapter)
  return ["", 0] if heroku_app.empty?

  # A rollback target must be what Heroku SERVES: the newest row only when it is
  # current and succeeded. A failed or pending newest row gives 0 (no auto rollback).
  newest = heroku_releases(heroku_app, limit: 5).select { |r| r.is_a?(Hash) }.max_by { |r| r["version"].to_i }
  [heroku_app, newest && newest["current"] == true && newest["status"] == "succeeded" ? newest["version"].to_i : 0]
end

# :succeeded, :failed or :pending for the first Heroku release after `after`.
def lock_only_await_release(heroku_app, after:)
  verdict = :pending
  LOCK_ONLY_RELEASE_POLLS.times do |i|
    verdict = Release::RollbackPlan.release_phase_verdict(heroku_releases(heroku_app, limit: 5), after: after)
    return verdict unless verdict == :pending

    sleep(LOCK_ONLY_RELEASE_POLL_DELAY) unless i == LOCK_ONLY_RELEASE_POLLS - 1
  end
  verdict
end

def lock_only_release_phase!(group, heroku_app, before)
  repo = group["repo"]
  if heroku_app.empty? || before.to_i <= 0
    say("  ⚠ #{repo}: no current, succeeded Heroku release read before the push — the release phase is not checked and a " \
        "failed smoke cannot be rolled back automatically")
    return
  end

  step("wait for the Heroku release after v#{before} on #{heroku_app} (lock-only #{repo})")
  case lock_only_await_release(heroku_app, after: before)
  when :succeeded
    say("  release succeeded and is current")
  when :failed
    abort!("the Heroku release phase on #{heroku_app} FAILED after the push; Heroku keeps v#{before}, so " \
           "production still runs the previous release and nothing needs a rollback " \
           "(`heroku releases:output --app #{heroku_app}`)")
  else
    abort!("the Heroku release after v#{before} on #{heroku_app} did not settle within " \
           "#{LOCK_ONLY_RELEASE_POLLS * LOCK_ONLY_RELEASE_POLL_DELAY}s; NOT rolled back (rolling back over a " \
           "pending release is not safe) — read `heroku releases --app #{heroku_app}`, and `heroku rollback " \
           "v#{before} --app #{heroku_app}` if it lands down")
  end
end

# The smoke of a lock-only app was red after its push: give the dynos a boot
# window (true when /up answers 200 in it), else roll the push back to `before`
# and abort (the caller's lock_only_attempt turns that into the drop, whose reason
# is this message).
def lock_only_smoke_failed!(group, heroku_app, before, smoke, failure)
  repo = group["repo"]
  return true if wait_for_boot(smoke, attempts: LOCK_ONLY_SMOKE_POLLS, delay: 5)

  if heroku_app.empty? || before.to_i <= 0
    abort!("#{failure}; NOT rolled back: no current, succeeded Heroku release was read before the push — production may run the " \
           "release tree; read `heroku releases` for #{repo} and `heroku rollback` by hand")
  end

  command = "heroku rollback v#{before} --app #{heroku_app}"
  step("rollback (lock-only #{repo}, smoke red after the push): #{command}")
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  pushed = Release::RollbackPlan.newest_version(heroku_releases(heroku_app, limit: 5))
  ok = sh("heroku", "rollback", "v#{before}", "--app", heroku_app).last
  ok &&= lock_only_await_release(heroku_app, after: [pushed, before].max) == :succeeded
  ok &&= wait_for_boot(smoke, attempts: 12, delay: 5)
  gate_sop("rollback:#{repo}", command, ok, ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round)
  if ok
    abort!("#{failure}; rolled back automatically to v#{before} on #{heroku_app}, so production runs the " \
           "previous release again")
  end
  abort!("#{failure}; the automatic `#{command}` FAILED or its /up stayed down — production may still run the " \
         "release tree: read `heroku releases --app #{heroku_app}`")
end

# The suite-weight presence phase around one app's heavy deploy work. Inside the
# parallel satellite batch the batch already holds it (ReleasePresence keeps one
# phase stack, which concurrent pushes and pops would scramble), so a deploying
# thread just runs its block.
def deploy_presence_phase(&block)
  return yield if Release::ParallelDeploy.current_repo

  ReleasePresence.with_phase(phase: ReleasePresence::PHASE_WORKING, weight: ReleasePresence::WEIGHT_SUITE, &block)
end

# Deploy every app: the hub first and alone (Release::ShipSequence::HUB — no
# satellite goes live against a hub that has not caught up; its failure aborts the
# ship before any satellite moves), then the satellites at once
# (Release::ParallelDeploy). One satellite, or a dry run, deploys in the old
# sequence: there is nothing to overlap, and a preview prints in a fixed order.
def deploy_apps(app_groups, ship_sha, rel_slug)
  hub, satellites = Release::ParallelDeploy.waves(app_groups)
  hub.each { |group| deploy_app(group, ship_sha[group["repo"]]) }
  record_deployed_apps(rel_slug, hub, ship_sha) if hub.any?
  return if satellites.empty?

  if satellites.size == 1 || DRY
    satellites.each do |group|
      next unless lock_only_attempt(group, "production deploy") { deploy_app(group, ship_sha[group["repo"]]) }

      record_deployed_apps(rel_slug, [group], ship_sha)
    end
    return
  end

  deploy_satellites_in_parallel(satellites, ship_sha, rel_slug)
end

def deploy_satellites_in_parallel(satellites, ship_sha, rel_slug)
  limit = Release::ParallelDeploy.concurrency(ENV["RELEASE_DEPLOY_CONCURRENCY"])
  log_dir = Dir.mktmpdir("release-deploy-#{rel_slug}-")
  say("")
  step("deploy: #{satellites.size} satellites CONCURRENTLY, up to #{limit} at a time " \
       "(#{satellites.map { |g| g['repo'] }.join(', ')}) — each line is prefixed [<repo>]; per-app logs in #{log_dir}")
  # Memos the threads write into, made before they start so no two threads race
  # to create one (a lost `||=` would drop a repo's evidence).
  ship_evidence
  ci_green_shas
  dark_apps
  @ship_live ||= []
  @gate_env ||= {}
  @gate_database_url ||= {}

  results = ReleasePresence.with_phase(phase: ReleasePresence::PHASE_WORKING, weight: ReleasePresence::WEIGHT_SUITE) do
    Release::ParallelDeploy.with_prefixed_output do
      Release::ParallelDeploy.run(satellites, concurrency: limit, log_dir: log_dir) do |group|
        deploy_app(group, ship_sha[group["repo"]])
      end
    end
  end

  live = Release::ParallelDeploy.live(results).map(&:repo)
  record_deployed_apps(rel_slug, satellites.select { |g| live.include?(g["repo"]) }, ship_sha)
  say("")
  say("  satellite deploys (#{results.count(&:ok)}/#{results.size} live):")
  Release::ParallelDeploy.summary_lines(results).each { |line| say(line) }
  # A lock-only app's failed deploy or smoke DROPS it; only a member app's failure
  # stops the ship. Its `main` moves only after its deploy passes (deploy_app).
  only = satellites.select { |g| lock_only_group?(g) }.map { |g| g["repo"] }
  results.each do |r|
    next if r.ok || !only.include?(r.repo)

    drop_lock_only!({ "repo" => r.repo, "lock_only" => true },
                    "production deploy failed: #{r.error.to_s.lines.first.to_s.strip[0, 300]}",
                    main_moved: ship_evidence.key?(r.repo.to_s), production: true)
  end
  failure = Release::ParallelDeploy.failure_message(results.reject { |r| !r.ok && only.include?(r.repo) },
                                                     resume_cmd: "#{RELEASE_SELF_CMD} ship")
  abort!(failure) if failure
end

# Record on the release which apps are LIVE on production at which SHA
# (metadata["deployed_apps"]), as each deploy lands: the record a partial ship
# leaves names exactly the apps that went live. Best-effort: the deploy has
# happened either way, and a resumed ship proves liveness from production itself.
def record_deployed_apps(rel_slug, groups, ship_sha)
  deployed = Array(groups).to_h { |g| [g["repo"], ship_sha[g["repo"]].to_s] }.reject { |_r, sha| sha.empty? }
  return if DRY || deployed.empty? || rel_slug.to_s.empty?

  conductor("Release::Conductor.record_deployed_apps(release: Release.find_by!(slug: #{rel_slug.inspect}), " \
            "deployed: #{deployed.inspect}); puts({deployed_apps: #{deployed.keys.inspect}}.to_json)")
rescue SystemExit, StandardError => e
  say("  ⚠ deployed apps not recorded for #{deployed&.keys&.join(', ')} (#{e.message}); they are live — " \
      "a re-run proves it from production")
end

# --- ship preflight: prove the ship can build its own trees -----------------
# WHAT THIS USED TO BE, and why it changed (2026-07-12). ship ff'd each app repo's
# `main` in the SHARED PRIMARY and ran the satellites' bin/deploy there, so the
# preflight REFUSED any app primary that was dirty or off `main`. That refusal
# ABORTED a production ship — after the gems had already published — because a
# concurrent feature session had staged work in the primary. The work could not be
# discarded (it was a live session's), so recovery meant a delicate
# stash-to-a-labeled-branch rescue at the worst possible moment.
#
# The deploy no longer reads those trees (push_frozen_main is a ref push;
# repo_script runs in the ship workspace), so an app primary's state is simply not
# input any more, and refusing on it would be theatre. What this step does now:
#
#   1. MATERIALIZE each app's ship workspace at the frozen SHA — the tree the
#      deploy will actually use — BEFORE anything is published or pushed. If a
#      worktree can't be created or pinned, the ship aborts HERE, where nothing is
#      live yet, instead of mid-train.
#   2. GATE the gem repos: a gem artifact is built from its primary and `gem build`
#      packages what is ON DISK, so a modified TRACKED file there would be
#      PUBLISHED. That is the one primary-state hazard left, and it is genuinely
#      unrecoverable (RubyGems forbids re-pushing a version) — so it aborts, and
#      the abort PRINTS THE RESCUE (commit the stranded work to a labeled branch;
#      never stash, never discard).
#   3. ADVISE on any dirty/off-main app primary — a note plus the same rescue,
#      never a blocker.
# The PURE decisions (offenders, advisory, rescue) live in Release::ShipSequence;
# this owns only the git reads. A dry-run prints the plan and runs NO git (so a
# preview never aborts on a legitimately-dirty dev sibling).

# The current branch + dirty-file list for a checkout (live git reads). Split out
# as the I/O seam ship_preflight calls per repo (stubbed in tests).
#
# `tracked_dirty` is the subset that would be PACKAGED by `gem build` — porcelain
# lines that are NOT "??" (untracked). Untracked files are invisible to the
# gemspec's `git ls-files`, so they are not a publish hazard and must not gate a
# ship; a modified tracked file is both.
def repo_git_state(repo, path)
  branch, = git_capture("-C", path, "rev-parse", "--abbrev-ref", "HEAD")
  status, = git_capture("-C", path, "status", "--porcelain")
  lines   = status.to_s.lines.map(&:chomp).reject { |l| l.strip.empty? }
  files   = lines.map { |l| l[3..].to_s.strip }.reject(&:empty?)
  tracked = lines.reject { |l| l.start_with?("??") }.map { |l| l[3..].to_s.strip }.reject(&:empty?)
  { "repo" => repo, "branch" => branch.to_s.strip, "dirty" => files.any?,
    "dirty_files" => files, "tracked_dirty" => tracked }
end

def ship_preflight(app_groups, gem_groups = [], ship_sha = {})
  say("")
  step("ship preflight: pin each app's ship workspace at its frozen SHA; check the gem builds")
  # 0. Before the DRY return on purpose: the read mutates nothing, and a dry run is
  #    exactly where an operator should learn the identity is blind somewhere.
  ship_pr_access_preflight(app_groups.map { |g| g["repo"] })
  if DRY
    gem_groups.each { |g| say("  [dry-run] check #{g['repo']} (#{repo_path(g['repo'])}) has no modified tracked files (it is BUILT from its primary)") }
    app_groups.each { |g| say("  [dry-run] pin #{g['repo']} ship workspace (#{Release::GateWorkspace.path(repo_path(g['repo']), role: 'ship')}) at the frozen SHA") }
    return
  end

  # 1. The GEM gate — the one primary-state hazard that survives, because a gem is
  #    built from its primary checkout. Aborts BEFORE anything is published.
  gem_states = gem_groups.map { |g| repo_git_state(g["repo"], repo_path(g["repo"])) }
  gem_dirt   = Release::ShipSequence.gem_build_offenders(gem_states)
  abort!(Release::ShipSequence.gem_build_message(gem_dirt, root: projects_root)) if gem_dirt.any?

  # 2. Prove every app's ship workspace materializes at the frozen SHA NOW — an
  #    env failure (no disk, a wedged worktree registration) aborts here, where the
  #    release is still fully recoverable, rather than after the gems went out.
  app_groups.each do |group|
    repo = group["repo"]
    with_ship_workspace(repo) { ship_workspace!(repo, ship_sha[repo]) }
  end
  say("  ✓ #{app_groups.size} app ship workspace(s) pinned at the frozen SHA — the deploy runs from these, " \
      "not from the primaries")

  # 3. The app primaries: a NOTE, never a blocker. The ship does not read them.
  app_states = app_groups.map { |g| repo_git_state(g["repo"], repo_path(g["repo"])) }
  advisory   = Release::ShipSequence.advisory_message(
    Release::ShipSequence.preflight_offenders(app_states), root: projects_root
  )
  say(advisory) if advisory
end

# The PR-read preflight (ShipPrAccess): ask GitHub for one merged PR in each app
# repo, as the ship identity, with the same gh read and auth retry the containment
# check uses (member_code_shas), and WARN on every repo that refuses. Never aborts.
def ship_pr_access_preflight(repos)
  identity = GhIdentity.item_for(GhIdentity.resolve.to_s) || ENV["GH_APP_ITEM"].to_s.strip
  identity = "github.mcritchie-agent" if identity.empty?
  unreadable = ShipPrAccess.unreadable(repos, reader: ->(repo) { ship_pr_readable(repo) })
  message = ShipPrAccess.warning(unreadable, identity: identity)
  say(message ? "  #{message}" : "  ✓ PR read: the ship identity (#{identity}) reads pull requests in every app repo")
rescue StandardError => e
  say("  ⚠ PR READ PREFLIGHT could not run (#{e.class}: #{e.message.to_s[0, 140]}); the ship goes on")
end

# One repo's PR read: [ok, output]. RELEASE_PR_UNREADABLE is the test seam: when it
# is SET, its comma list names the unreadable repos and no gh call runs (armed ""
# by test/support/outbound_seams.rb, so no test reaches GitHub).
def ship_pr_readable(repo)
  if ENV.key?("RELEASE_PR_UNREADABLE")
    denied = ENV["RELEASE_PR_UNREADABLE"].to_s.split(",").map(&:strip)
    return denied.include?(repo.to_s) ? [false, "RELEASE_PR_UNREADABLE names #{repo}"] : [true, ""]
  end

  # The origin read goes around `sh`, whose --dry-run arm answers "" without running
  # it: every repo then read as "no GitHub origin" on exactly the dry run this serves.
  origin, read = bounded_capture2e("git", "-C", repo_path(repo), "remote", "get-url", "origin")
  nwo = read.success? ? CiStatus.name_with_owner(origin) : ""
  return [false, "no GitHub origin for #{repo}"] if nwo.empty?

  argv = ["gh", "pr", "list", "--repo", nwo, "--state", "merged", "--json", "number", "--limit", "1"]
  # A missing grant ("resource not accessible") is the answer, not a stale token: a
  # forced mint (a 1Password read) per private repo would only hear it again.
  out, status = gh_read_refreshing(argv, permission_refreshes: false)
  [status.success?, out.to_s]
end

# --- step 5c: production smoke SEAL -----------------------------------------
# AFTER every app deployed + the existing `/up` hard-gate passed (deploy_app), run
# the read-only @qa-readonly suite against PROD (bin/prod-smoke) and record a
# 🟢/🔴 SEAL on the release. A SEAL, NOT a gate: the deploy already happened, so a
# red seal ALERTS + prints the EXACT rollback but NEVER aborts the ship or
# auto-rolls-back — the operator stays the gate. Smokes the HUB only (the
# @qa-readonly spec is the hub's; turf owns its own bin/post_deploy_smoke).
#
# Runs BEFORE step 6's post_release_notes so the notes/Discord/board all read the
# SAME verdict (the seal write commits here; step 6 reloads the release by slug). The
# WRITE is best-effort: a prod-board blip on the seal record warns + continues —
# the red alert still prints from the LOCAL verdict, independent of the write.
#
# Returns the seal status ("green"/"red"), Release::SealTree::UNSEALED when the
# shipped specs could not run, or nil when there was nothing to seal — the G4 gate
# close records it as metadata.seal (the seal is G4's NON-blocking closing beat: a
# red seal rides in sops + metadata but never flips the gate's success, exactly as
# it never aborts the ship).
#
# THE SHIPPED TREE'S SPECS (rel-20260925-3b1f5c): the seal ran bin/prod-smoke from
# the hub PRIMARY, which still held the PRE-ship tree (step 7 restores it only
# after this), so it smoked the OLD specs against the NEW prod and sealed a false
# red. The seal now runs from the ship workspace pinned at ship_sha[APP], under the
# ship-workspace lock so no concurrent conductor can reset the tree mid-smoke, and
# never from the primary. When it cannot run those specs it records UNSEALED, not
# red — see Release::SealTree. `reseal:` (the note string) is `bin/release reseal`:
# the same run against an already-shipped release, overwriting its recorded seal.
def production_smoke_seal(app_groups, ship_sha, rel_slug, reseal: false)
  step("production smoke seal: bin/prod-smoke #{APP} (@qa-readonly vs prod) from the shipped tree — post-ship SEAL, non-blocking")

  # Seal what we DEPLOYED: only when the hub (mcritchie-studio, whose @qa-readonly
  # spec this is) was actually part of this ship. A gem-only / satellite-only ship
  # changes nothing on the hub, so there is nothing to seal.
  unless app_groups.any? { |g| g["repo"] == APP }
    say("  (#{APP} not deployed in this ship — nothing to seal; skipped)")
    return nil
  end
  unless PROD
    say("  (local ship — the seal smokes the LIVE prod host only; skipped)")
    return nil
  end
  if DRY
    say("  [dry-run] pin the #{APP} ship workspace at #{short(ship_sha[APP])}, run its bin/prod-smoke → " \
        "record 🟢/🔴 seal on #{rel_slug} (non-blocking; unsealed if the shipped specs cannot run)")
    return nil
  end

  record_release_event(rel_slug, "prod_smoke", "started") unless reseal
  # The workspace lock is held across pin → smoke, so a concurrent `bin/release`
  # cannot reset the tree under the running specs.
  with_ship_workspace(APP) do
    tree = resolve_seal_tree(ship_sha[APP])
    return record_unsealed_seal(rel_slug, tree.reason) unless tree.runnable?

    say("  running the shipped specs from #{tree.root} @ #{short(ship_sha[APP])}")
    run_seal_smoke(tree.root, ship_sha, rel_slug, reseal: reseal)
  end
end

# Pin the ship workspace at the frozen hub SHA and judge whether the seal can run
# there. NEVER raises and NEVER falls back to the primary: a failed pin (ship_workspace!
# abort!s on an env failure) or a git error becomes a refusal Verdict, because the
# seal is non-blocking by contract. Called holding the ship-workspace lock.
def resolve_seal_tree(frozen)
  frozen = frozen.to_s.strip
  return Release::SealTree.refuse("no frozen ship SHA was recorded for the hub") if frozen.empty?

  path = ship_workspace!(APP, frozen)
  deps_failure = ensure_seal_playwright!(path)
  return Release::SealTree.refuse(deps_failure) if deps_failure

  link_failure = link_seal_node_tooling!(path)
  return Release::SealTree.refuse(link_failure) if link_failure

  head, = git_capture("-C", path, "rev-parse", "HEAD")
  Release::SealTree.resolve(workspace: path, frozen_sha: frozen, head_sha: head)
rescue SystemExit, StandardError => e
  Release::SealTree.refuse("could not pin the ship workspace at #{short(frozen)} (#{e.message.to_s.sub(/\A✗ /, '')})")
end

# The ship workspace is a bare checkout: node_modules is gitignored, so a virgin
# workspace has no playwright. Install the SHIPPED lockfile's deps there (npm ci
# is lockfile-exact; the workspace's `git clean -fd` keeps the result warm across
# ships) — and RE-install when the shipped package-lock.json differs from the one
# last installed (Release::SealTree.deps_current?), so a Playwright bump never
# runs on stale deps. Bounded by SealTree.npm_ci_timeout: this runs after prod
# deployed, holding the ship-workspace lock. Returns nil, or the reason the seal
# must record unsealed (a timeout). A plain failure returns nil too: the deps are
# then not current, and SealTree.resolve refuses with its own reason.
def ensure_seal_playwright!(path)
  return nil if Release::SealTree.deps_current?(path)

  timeout = Release::SealTree.npm_ci_timeout
  say("  installing the shipped tree's node deps in the ship workspace (npm ci, #{timeout.to_i}s limit)")
  FileUtils.rm_f(File.join(path, Release::SealTree::DEPS_STAMP))
  out, ok, timed_out = sh_bounded(*seal_npm_ci_cmd, chdir: path, timeout: timeout)
  return "npm ci timed out after #{timeout.to_i}s in the ship workspace" if timed_out

  if ok
    Release::SealTree.stamp_deps!(path)
  else
    say("  ⚠ npm ci failed in #{path}:\n#{out}")
  end
  nil
end

# The install command — a seam so the tests can stand in a fake npm.
def seal_npm_ci_cmd = %w[npm ci --no-audit --no-fund]

# The shipped playwright.config.js builds on studio-engine's Node tooling, linked at
# node_modules/.studio-engine, and the `npm ci` above deletes that link. Relink it in
# the workspace before the smoke, so a tree that cannot link is UNSEALED (the specs
# could not run) rather than a red seal. A shipped tree from before the hub adopted
# the package (no lib/tasks/node_tooling.rake) has nothing to link. bin/prod-smoke
# links too, for a run outside the seal; the second link is a no-op.
SEAL_NODE_LINK_TIMEOUT_SECONDS = 120

def link_seal_node_tooling!(path)
  return nil unless File.exist?(File.join(path, "lib", "tasks", "node_tooling.rake"))

  out, ok, timed_out = sh_bounded(*seal_node_link_cmd, chdir: path, timeout: SEAL_NODE_LINK_TIMEOUT_SECONDS)
  return "linking studio-engine's Node tooling timed out after #{SEAL_NODE_LINK_TIMEOUT_SECONDS}s in the ship workspace" if timed_out
  return nil if ok

  "could not link studio-engine's Node tooling in the ship workspace (#{out.to_s.lines.last.to_s.strip})"
end

def seal_node_link_cmd = %w[bin/rails node_tooling:link]

# Run a command with a wall-clock limit. Returns [output, ok, timed_out]. The
# child runs in its own process group, so a timeout kills npm AND the node
# processes it spawned (TERM, then KILL after 5s).
def sh_bounded(*cmd, chdir:, timeout:)
  reader, writer = IO.pipe
  pid = Process.spawn(*cmd, chdir: chdir, out: writer, err: writer, pgroup: true)
  writer.close
  out = +""
  drain = Thread.new { out << reader.read.to_s }
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout.to_f
  status = nil
  loop do
    _, status = Process.waitpid2(pid, Process::WNOHANG)
    break if status
    if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      kill_group(pid)
      drain.join(1)
      return [out, false, true]
    end
    sleep 0.2
  end
  drain.join
  [out, status.success?, false]
rescue SystemCallError => e
  [e.message, false, false]
ensure
  reader&.close unless reader&.closed?
end

def kill_group(pid)
  Process.kill("TERM", -pid)
  5.times do
    return if Process.waitpid(pid, Process::WNOHANG)
    sleep 1
  end
  Process.kill("KILL", -pid)
  Process.waitpid(pid)
rescue SystemCallError
  nil
end

# Record UNSEALED: the release event names why, and NO seal is written — an absent
# seal is what the board, the notes, and finalize already read as unsealed. A
# prior seal (a reseal that could not run) is left as it was. No rollback guidance:
# nothing says prod is broken.
#
# The event is COMPLETED with metadata seal: "unsealed", never FAILED: the board and
# the duration readers count a failed prod_smoke as a failure, and nothing failed —
# the seal step finished without judging anything.
def record_unsealed_seal(rel_slug, reason)
  summary = Release::SealTree.summary(reason)
  record_release_event(rel_slug, "prod_smoke", "completed",
                       message: summary, metadata: { "seal" => Release::SealTree::UNSEALED },
                       idempotency_key: "#{rel_slug}:prod_smoke:unsealed")
  say("")
  say("⚪ PRODUCTION SMOKE SEAL NOT RECORDED — #{summary}")
  say("   This is NOT a red seal: the shipped specs never ran, so nothing was judged.")
  say("   Re-seal once the cause is fixed: #{RELEASE_SELF_CMD} reseal #{rel_slug}")
  say("")
  Release::SealTree::UNSEALED
end

# Run the shipped tree's bin/prod-smoke through the boot-window retry and record
# the 🟢/🔴 verdict. A script that could not be EXECUTED on the final attempt
# (Open3 raises SystemCallError — it never returns ok=false) is UNSEALED, not red.
def run_seal_smoke(root, ship_sha, rel_slug, reseal: false)
  # BOOT-WINDOW RETRY (rel-20260720-c06235): this seal runs seconds after the
  # Actions deploy, and a smoke landing inside the dyno boot/restart window can
  # fail against a HEALTHY prod (GET /tasks non-OK; 5/5 green on re-run). So on
  # a first failure Release::SealRetry waits ~30s and retries ONCE — only a
  # PERSISTING failure seals red, and a first-attempt pass never sleeps. The
  # retry is CALLER-SIDE so bin/prod-smoke stays an honest single-shot tool.
  # The VERDICT composition (retry + seal + summary) lives in Release::SealRun so
  # it is testable on real objects; this script keeps the IO — chdir, capture,
  # telemetry, and the ship-log narration.
  smoke_error = nil
  result = Release::SealRun.call(
    host: PROD_URL,
    error: -> { smoke_error },
    on_retry: ->(delay) { say("  🔁 first smoke attempt failed — waiting #{delay}s for the dyno boot window, retrying once") }
  ) do |_attempt|
    smoke_error = nil # the FINAL attempt's error is the one that decides
    begin
      # Routed through the telemetry wrapper WITHOUT changing the seal's semantics:
      # run_test_scope RE-RAISES a raised SystemCallError after emitting its FAILED
      # action, so the rescue below still catches it.
      out, ok = run_test_scope("prod_smoke_seal", Release::SealTree::SCRIPT, APP,
                               capture: true, chdir: root, repo: APP)
    rescue SystemCallError => e
      out, ok, smoke_error = "", false, e.message
    end
    print out unless out.to_s.empty? # each attempt's output prints as it lands
    [out, ok]
  end
  return record_unsealed_seal(rel_slug, "#{Release::SealTree::SCRIPT} could not execute (#{smoke_error})") if smoke_error

  ok      = result.ok
  seal    = result.seal
  summary = seal.summary
  summary = "#{summary} (#{reseal})" if reseal.is_a?(String)
  # A green seal must not read as "every app is live" when a lock-only app was
  # dropped (review F3): the seal names the drops.
  dropped_note = Release::LockOnlyConsumers.seal_note(lock_only_drops)
  summary = [summary, dropped_note].reject { |part| part.to_s.strip.empty? }.join(" · ") if dropped_note
  # Nor when an app is DEPLOYED-DARK: it deployed, and nothing smoked it.
  dark_note = Release::ShipSequence.dark_apps_seal_note(dark_apps)
  summary = [summary, dark_note].reject { |part| part.to_s.strip.empty? }.join(" · ") if dark_note
  smoke_status = ok ? "completed" : "failed"

  # Record the seal on prod (best-effort). conductor() abort!s on a heroku-run
  # failure → SystemExit; the deploy already happened, so a board blip on this
  # write must NOT abort the ship. The verdict + rollback below stand regardless.
  begin
    conductor(
      "r = Release.find_by!(slug: #{rel_slug.inspect}); " \
      "r.record_smoke_seal!(Release::SmokeSeal.from_result(" \
      "passed: #{ok ? 'true' : 'false'}, summary: #{summary.inspect}, checked_at: Time.current)); " \
      "Release::Conductor.record_event!(release: r, step: 'prod_smoke', status: #{smoke_status.inspect}, " \
      "source: 'conductor', message: #{summary.inspect}, idempotency_key: \"\#{r.slug}:prod_smoke:#{smoke_status}\"); " \
      "puts({ sealed: r.smoke_seal&.status }.to_json)"
    )
    say("  seal recorded on #{rel_slug}: #{seal.badge} #{seal.status}")
  rescue SystemExit, StandardError => e
    say("  ⚠ seal not recorded — board write failed (#{e.message}); the verdict below still stands")
  end

  return seal.status if ok

  # RED SEAL — alert + the EXACT rollback. NON-BLOCKING: no abort, no auto-rollback.
  say("")
  say("🔴 PRODUCTION SMOKE SEAL FAILED — #{PROD_URL}")
  say("   The deploy already landed; this is a post-ship SEAL, so the ship is NOT aborted.")
  say("   Roll back ONLY if you decide to (the seal never auto-rolls-back):")
  seal.rollback_commands(repo: APP, deployed_sha: ship_sha[APP], release_slug: rel_slug).each { |c| say("     #{c}") }
  say("")
  seal.status
end

# --- ship -------------------------------------------------------------------
def ship
  # RESUMABLE SHIP: `--finalize-only [<release>]` runs ONLY the record+seal+install
  # steps a watcher-process kill skipped, against an already-deployed frozen SHA.
  # It NEVER deploys — it guards that the SHA is genuinely live first, then records.
  # `bin/release finalize <release>` is the same path with its own verb.
  return finalize(Release::Cli.positional_slugs(ARGV).first) if Release::Cli.take_flag(ARGV, "--finalize-only")

  by = ShipAuthority.confirmer(opt_value("--by"))
  # The production-authority MODE, resolved before anything moves so a bad --mode
  # or a bad config default aborts here: explicit --mode > `--yes` (auto) > the
  # config default (config/release_builder.yml production_ship.mode, `timed`).
  ship_mode = begin
    ShipAuthority.resolve_mode(explicit: opt_value("--mode"), assume_yes: ASSUME_YES,
                               config_mode: -> { Devops::Windows.production_ship_mode })
  rescue ArgumentError => e
    abort!(e.message)
  end
  # `cleared`: Alex McRitchie's clearance in chat is the grant. The words are required and
  # travel onto the release with the completion, so a bare `--mode cleared` aborts
  # here, before anything moves, rather than reading as a silent `auto`.
  clearance = opt_value("--clearance").to_s.strip
  # The owner, by his full name (ShipAuthority::OWNER): a bare "alex" names the
  # client-facing agent since ritch-renamed-alex, and the record says who cleared,
  # never who typed.
  cleared_by = ShipAuthority.confirmer(opt_value("--cleared-by"))
  if ship_mode == "cleared" && clearance.empty?
    abort!("--mode cleared needs --clearance \"<Alex McRitchie's words>\": his clearance in chat is the grant, " \
           "and the words are recorded on the release")
  end
  # The words are recorded only in cleared mode; any other mode would drop them.
  if ship_mode != "cleared" && !clearance.empty?
    abort!("--clearance is recorded only by --mode cleared; this ship resolved to --mode #{ship_mode}. " \
           "Add --mode cleared, or drop --clearance")
  end
  @ship_live = [] # the "what's live this run" trail for the partial-ship report
  steffon_span = false # set once the Steffon deploy-lane activity opens (gates its close)
  g4_gate = nil    # :open once the G4 Ship gate opens; :closed once a verdict lands

  say("Run Deployment#{PROD ? ' (PROD)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  # LOCAL PRESENCE — see the twin in `prepare`. A ship reads CI for its gate (nothing
  # runs here) and then deploys — a repo_script deploy runs that repo's own suite in
  # the ship workspace, so the machine cost is real for that leg — and it publishes
  # the same claim a sweep does. Opened before the first read so it covers the whole
  # run. Best-effort and non-fatal.
  ReleasePresence.open!(kind: ReleasePresence::SHIP, root: repo_path(APP),
                        lane: "release:ship", session_id: conductor_session_id)

  # 1a. MINIMAL, STABLE read — resolve WHICH release ships + its slug, BEFORE the claim.
  #     If the prior run already promoted the release card but did not finish member flips,
  #     this resolves that shipped release by slug (Release.current || Release.last_shipped).
  #     A release's existence/slug don't change under a concurrent ship — only its member
  #     stages / state do — so this is safe pre-claim. read_only bypasses the dry gate.
  step("record (read-only): resolve the release to ship")
  head = conductor(
    "r = #{rel_current} || #{rel_last_shipped}; " \
    "abort('no active release to ship') unless r; " \
    "puts({slug: r.slug}.to_json)",
    read_only: true
  )
  rel_slug = head["slug"].to_s
  abort!("no active release to ship") if rel_slug.empty?

  # 1b. DEPLOYER CLAIM — take it BEFORE the MUTABLE decision snapshot below (carl: "ship
  #     snapshots mutable state before claiming"). The per-RELEASE `deployer` lock replaces
  #     the old `bin/devops-shift acquire avi` shift lease. A second concurrent `bin/release
  #     ship` on this release STANDS DOWN (exit 10) instead of double-shipping; a
  #     same-instance re-acquire is a no-op renew, so an INTERRUPTED ship re-run RESUMES its
  #     claim; a telemetry hiccup fails open. Released on EVERY exit via the rescue-SystemExit
  #     arm + the method-level ensure. Inert under --dry-run. No role span is open yet.
  acquire_conductor_claim!("deployer", rel_slug)

  # 1c. The MUTABLE decision snapshot — read UNDER the claim, addressed by the resolved
  #     rel_slug (no longer re-resolving current/last_shipped, which could drift). state /
  #     member stages / repo_plan / qa_shas drive resuming_member_ship + the assembled gate,
  #     so a concurrent ship/finalize must not be able to change them between the read and the
  #     deploy — hence under the claim.
  step("record (read-only): repo_plan + qa_shas + member/ship state")
  result = conductor(
    "r = Release.find_by!(slug: #{rel_slug.inspect}); " \
    "unfinished = r.tasks.where.not(stage: 'shipped').count; " \
    "abort('no active release to ship') unless r.active? || unfinished.positive?; " \
    "puts({slug: r.slug, state: r.state, branch: r.branch, " \
    "resuming_member_ship: (!r.active? && unfinished.positive?), unfinished_members: unfinished, " \
    "repos: Release::Conductor.repo_plan(r), qa_shas: (r.metadata['qa_shas'] || {}), " \
    "gem_candidates: (r.metadata['gem_candidates'] || {}), " \
    "lock_only_dropped: Release::LockOnlyConsumers.dropped(r.metadata || {}), " \
    "#{Release::DevnetGauntlet::SNAPSHOT_RUBY}}.to_json)",
    read_only: true
  )
  abort!("no active release to ship") if result["slug"].to_s.empty?
  state    = result["state"]
  repos    = result["repos"] || []
  qa_shas  = result["qa_shas"] || {}
  # The lock-only apps an earlier step (the prepare) dropped: already out of the
  # plan, and named by the seal beside this run's own drops.
  (result["lock_only_dropped"] || {}).each { |repo, why| lock_only_drops[repo.to_s] ||= why.to_s }
  resuming_member_ship = !!result["resuming_member_ship"]
  # Don't ship a candidate that hasn't been assembled + QA'd (the model would
  # otherwise allow assembling→shipped, bypassing the QA gate). The only
  # exception is retrying the final member flips for a release already marked
  # shipped by a prior production deploy record step.
  if !DRY && state != "assembled" && !resuming_member_ship
    abort!("release is '#{state}', not assembled — `bin/release prepare` + QA it first")
  end

  # THE DEVNET GAUNTLET (Release::DevnetGauntlet): a release carrying turf-monster or
  # turf-vault work ships only after a green contest-rehearsal on QA is recorded on
  # it. Read from the snapshot above, before anything is published or pushed. A
  # resumed member flip has already deployed, so it is not asked again.
  unless resuming_member_ship
    gauntlet, gauntlet_note = Release::DevnetGauntlet.verdict(
      repos: repos.map { |g| g["repo"] }, snapshot: result, waiver: opt_value("--skip-devnet-gauntlet"),
      # The SHAs this ship ships, per Turf repo: a green record covers only those.
      shas: Release::DevnetGauntlet.turf_repos(repos.map { |g| g["repo"] }).to_h { |r| [r, frozen_sha_for(r, qa_shas)] }
    )
    case gauntlet
    when :refused then DRY ? say("  [dry-run] the ship would refuse: #{gauntlet_note}") : abort!(gauntlet_note)
    when :recorded then say("  #{gauntlet_note}")
    when :waived, :unknown then say("  ⚠ #{gauntlet_note}")
    end
  end

  gem_groups = repos.select { |g| g["kind"] == "gem" } # already producer-first
  app_groups = Release::ShipSequence.ordered_app_groups(repos.select { |g| g["kind"] == "app" }) # hub first
  say("  shipping #{rel_slug} (#{state}): #{gem_groups.size} gem(s) → hub → #{[app_groups.size - 1, 0].max} satellite(s)")
  say("  resuming final member flips: #{result['unfinished_members']} unfinished") if resuming_member_ship
  say("  partial-ship: the hub deploys first and alone, then the satellites concurrently; a satellite failure stops " \
      "no other, then aborts before the seal; re-run resumes (gems skip, ref pushes no-op, re-pins idempotent, " \
      "live apps skip)")

  # The QA-frozen SHA to ship per repo (advanced by a re-pin commit in step 4).
  # Resolved BEFORE the preflight, which pins each app's ship workspace at it.
  ship_sha = {}
  repos.each { |g| ship_sha[g["repo"]] = frozen_sha_for(g["repo"], qa_shas) }
  # A repo prepare never froze (a release prepared before QA-exempt repos were
  # frozen) just resolved origin/#{RELEASE_BRANCH} live. Record that SHA now, before
  # anything moves, so a RESUMED ship freezes it at the same commit instead of at
  # the re-lock this ship is about to push there.
  backfill_qa_shas!(rel_slug, qa_shas, ship_sha) unless resuming_member_ship

  # PREFLIGHT — before ANYTHING is published, pushed, or deployed: materialize the
  # ship workspaces at the frozen SHA (so an env failure aborts while the release is
  # still fully recoverable) and refuse a gem repo whose primary would publish
  # uncommitted tracked changes. A dirty APP primary is now only a note — the deploy
  # does not read it.
  ship_preflight(app_groups, gem_groups, ship_sha)

  # 2. "What's already live" pre-flight, then Steffon's ship gate, then explicit
  #    ship authority — turf included (its bin/deploy keeps its own smoke + rollback).
  whats_live(repos, qa_shas)

  # 2a. Steffon's ship gate (§1.2): READ GitHub CI's settled verdict for the FROZEN
  #     ship SHA's tree — the exact prod code — BEFORE ship authority, so "shipped"
  #     can never mean "untested". Nothing runs here: the local suite is gone, and
  #     one tree earns one verdict (devops-v3 §5). A non-green read scoped-aborts
  #     here, before the confirm and before any push, leaving origin untouched.
  #     (Browser-level verification is the post-deploy prod smoke SEAL.)
  #
  #     G4 SHIP opens HERE, spanning the frozen-SHA gate, the prod deploys,
  #     /up smokes, post-deploy hooks, and the smoke seal; the ship_gate
  #     ReleaseEvents STAY (they light the pizza tracker's stage stamps — gates
  #     record verdicts, never replace stamps). Closed success after the seal
  #     records, failed by the SystemExit wrapper below on any abort.
  record_release_event(rel_slug, "ship_gate", "started", actor: by)
  record_gate_open(rel_slug, "g4_ship", actor: by)
  g4_gate = :open
  run_ship_gate(app_groups, ship_sha)
  prune_lock_only!(rel_slug, app_groups, repos)
  record_release_event(rel_slug, "ship_gate", "completed", actor: by)

  # 2a-bis. DEPLOY-TARGET PREFLIGHT — refuse BEFORE anything moves.
  #
  # Every registered `repo_script` deploy command must exist on disk. chain-ops
  # declared one that never did (2026-08-22): ship ran it, it failed, and the
  # abort landed AFTER push_frozen_main had advanced chain-ops' origin/main —
  # wedging G4 and blocking turf-monster from shipping in the same release. This
  # asks the question while the answer is still free. Placed BEFORE the ship
  # authority prompt so a bogus registry never even gets confirmed.
  # Probed at the FROZEN SHA, not in the primary working tree. The deploy runs in
  # a ship workspace checked out at that commit, so the frozen tree is the FACT
  # and the primary — whatever branch a session left it on — is only a proxy.
  bad_targets = Release::ShipSequence.missing_deploy_commands(app_groups) do |repo, command|
    _out, status = bounded_capture2e("git", "-C", repo_path(repo), "cat-file", "-e",
                                     "#{ship_sha[repo]}:#{command}")
    status.success?
  end
  if bad_targets.any?
    reasons = bad_targets.join("; ")
    # A DRY RUN previews the plan against a world it does not own (its SHAs are
    # placeholders, and its sibling repos may be fixtures), so it SAYS this
    # rather than aborting — the same `&& !DRY` convention the repo_script
    # adapter's own empty-command check already follows.
    if DRY
      say("  (dry-run) deploy target(s) unreadable at the frozen SHA: #{reasons}")
      say("  (dry-run) a real ship REFUSES here, before anything moves")
    else
      abort!("deploy target(s) missing: #{reasons}. Nothing has moved. Add the real " \
             "script, or drop `prod_deploy` if the app has no production target (ship then advances " \
             "main and dispatches nothing). Do NOT add a no-op deploy script.")
    end
  end

  # 2a-ter. GEM CANDIDATE PREFLIGHT — read-only, before authority. Names the
  # candidate QA ran for each gem (from the locks at the frozen SHAs) and refuses a
  # release whose consumers disagree, lock something else, or hold a candidate of a
  # gem this release does not carry.
  qa_candidates = {}
  if !DRY
    qa_candidates, candidate_problems = ship_gem_candidates(gem_groups, app_groups, ship_sha)
    candidate_problems += gem_stamp_problems(result["gem_candidates"], qa_candidates)
    if candidate_problems.any?
      abort!("gem candidate preflight FAILED — #{candidate_problems.join('; ')}. Nothing has moved and nothing " \
             "was published. #{STRAY_CANDIDATE_REMEDY}")
    end
    qa_candidates.each do |gem_name, candidate|
      say("  gem #{gem_name}: #{candidate ? "QA ran candidate #{candidate}" : 'no candidate in the QA locks (the final is expected live)'}")
    end
  end

  # 2b. The ship-authority gate — explicit, AFTER Steffon's test confirmation and
  #     BEFORE any deploy. `--mode ask|timed|auto|cleared` decides HOW (ship_authority!):
  #     ask is the confirm prompt (honours --yes + --dry-run as before), timed posts
  #     the request and waits on the operator window, auto proceeds on green,
  #     cleared records Alex McRitchie's chat clearance and proceeds.
  step("ship authority: Steffon's ship gate passed on the frozen SHA — taking production authority (--mode #{ship_mode})")
  ship_authority!(rel_slug, by, ship_mode, clearance: clearance, cleared_by: cleared_by)

  # Deploy-lane narration: the ship is authorized — Steffon is shipping to prod. Open a
  # role activity (best-effort) so the heartbeat attributes the deploy to him, matching
  # the board's Steffon→shipped intent recorded just below. Opened AFTER ship authority
  # so a declined ship never shows Steffon shipping.
  open_role_span("steffon", "ship → prod")
  steffon_span = true

  # 2c. The ship is now authorized + proceeding — record the Steffon → shipped intent for
  #     every member so /deployments shows him shipping LIVE (a green ticking timer)
  #     through the deploy, instead of an empty dashed ship slot until `ship!` lands
  #     (the 2026-06-25 unfilled-ship-slot incident). Recorded AFTER ship authority
  #     so a declined ship never shows Steffon shipping. Append-only + idempotent
  #     (record_intent_event reuses the open intent; `ship!` supersedes it). On a
  #     partial-ship abort the intent stays open — correct (Steffon is still shipping) and
  #     a re-run reuses it. A board WRITE → suppressed in --dry-run. BEST-EFFORT
  #     (record_deploy_intent): a transient prod-board failure on this cosmetic ship-slot
  #     write must never abort the production deploy — it warns and continues.
  step("record: Steffon shipped intent (live crew ticker)")
  record_deploy_intent(
    "Steffon shipped intent",
    "r = #{rel_current}; n = Release::Conductor.record_deploy_intents!(r, to_stage: 'shipped', actor: 'steffon'); " \
    "puts({ intent: 'shipped', actor: 'steffon', members: n.size }.to_json)"
  )
  record_release_event(rel_slug, "deploy_prod", "started", actor: by)

  time_step("deploy", release: rel_slug)
  # 3. Gems FIRST (producer-first): publish each FINAL version. prepare published
  #    only a candidate, so this is the first and only push of x.y.z: built from the
  #    frozen SHA, compared with the candidate QA ran, pushed, tagged, then checked
  #    against what RubyGems serves (ship_gem). An already-live final skips the push.
  published_gems = {} # repo => version — every gem now live; consumers re-lock to these
  gem_groups.each do |group|
    repo    = group["repo"]
    version = gem_version_for(repo, group, ship_sha[repo])
    ship_gem(repo, version, ship_sha[repo], Array(group["members"]).map { |m| m["slug"] }, candidate: qa_candidates[repo])
    published_gems[repo] = version
  end

  # 4. Re-lock consumers to the finals (after ALL gems live, before any app deploy).
  repin_consumers(app_groups, published_gems, ship_sha)
  prune_lock_only!(rel_slug, app_groups, repos)

  # 4b. The re-lock commit is the tree that deploys: read ITS CI before any deploy.
  run_relock_gate(app_groups, ship_sha)
  prune_lock_only!(rel_slug, app_groups, repos)

  # 4c. THE BACKSTOP: no tree whose lock names a prerelease of a registered gem
  #     deploys, whatever prepared it and whatever the steps above concluded.
  refuse_prerelease_deploy!(app_groups, ship_sha)
  refuse_unshipped_final_deploy!(app_groups, ship_sha, published_gems)
  prune_lock_only!(rel_slug, app_groups, repos)

  # 5. Apps: the hub FIRST and alone, then the satellites CONCURRENTLY (deploy_apps).
  #    A hub failure aborts before any satellite moves; a satellite failure stops
  #    no other satellite, and the ship then aborts naming which apps are live.
  deploy_apps(app_groups, ship_sha, rel_slug)
  prune_lock_only!(rel_slug, app_groups, repos)

  # 5b. Post-deploy hooks on PROD — after every app deployed + smoked, run each
  #     member's declared post_deploy_cmd against its PRODUCTION app, record the
  #     [post-deploy] outcome, and ABORT ship on a non-zero exit. Aborting here (a
  #     post-deploy failure) lands BEFORE the ship! record (step 6), so the release
  #     stays `assembled` (recoverable) and a re-run resumes (the command is
  #     idempotent). dry-run prints the plan.
  run_post_deploy(repos, target: :prod)

  # 5c. Post-ship production smoke SEAL — run the read-only @qa-readonly suite
  #     against PROD and record a 🟢/🔴 seal on the release. NON-BLOCKING (a red
  #     seal alerts + prints the rollback but never aborts the ship). BEFORE step 6
  #     so post_release_notes reads the SAME verdict. See production_smoke_seal.
  seal_status = production_smoke_seal(app_groups, ship_sha, rel_slug)

  # 5d. A gem repo is a consumer too (studio-engine locks solana-studio). Its own
  #     lock moves to the FINAL here, on its `accepted`; never to a candidate.
  #     Best-effort: production is already deployed.
  settle_producer_locks(published_gems)

  # 5e. Every live engine app this release did NOT carry moves to the final on its
  #     own `accepted`, in parallel; each push runs that app's CI. Best-effort.
  relock_cardless_consumers(app_groups, published_gems)

  # G4 verdict: every repo deployed, /up green, post-deploy hooks green — the
  # gate PASSED. The seal is G4's non-blocking closing beat: its result already
  # rides the sops (run_test_scope collector) and lands in metadata.seal here,
  # but a red seal does NOT flip success (the deploy landed; the operator stays
  # the gate on rollback, exactly as the seal never aborts the ship).
  record_gate_close(rel_slug, "g4_ship", true, metadata: seal_status ? { "seal" => seal_status } : {})
  g4_gate = :closed

  time_step("record")
  # 6. Record LAST — only after EVERY repo deployed. Stamp the hub's shipped SHA,
  #    promote the release card to Last Release immediately, then flip member
  #    tasks to `shipped` one second apart so live viewers see the deployment land
  #    before the task cards walk across the board. Address the release by slug:
  #    Release.current becomes nil as soon as the release is marked shipped.
  deployed_sha = ship_sha[APP].to_s
  # Fallback: read the ref the ship ACTUALLY advanced (origin/main), never the
  # primary checkout's HEAD. The ship no longer moves the primary's local branch, so
  # its HEAD may sit on a feature branch or a stale main — recording that as the
  # deployed SHA would put a commit on the release card that never went to prod.
  deployed_sha = git_capture("-C", repo_path(APP), "rev-parse", "origin/main").first.strip if deployed_sha.empty? && !DRY
  # Best-effort per-member usage for the assembled→shipped flips, captured from
  # the conductor's LOCAL transcript (the flips run on prod, transcript-less).
  ship_usage = move_usage_map(repos.flat_map { |g| Array(g["members"]).map { |m| m["slug"] } }.compact.uniq)
  # Commit-level evidence: which members' own commits are NOT in the main this run
  # pushed (Release::MemberContainment). Read from git + GitHub here, recorded on
  # the release beside shipped_shas, honoured by Release#ship!.
  ship_holds = ship_containment_holds(app_groups)
  ship_checked = ship_checked_slugs(repos)
  step("record: Release::Conductor.ship! + post_release_notes")
  # record_shipped_shas FIRST, in the same call: it is what each repo's `main`
  # actually landed, and Release#ship! refuses to stamp a member spanning a repo
  # with no entry there (2026-08-13: turf's main never moved, the task said
  # otherwise).
  shipped = conductor(
    "r = Release.find_by!(slug: #{rel_slug.inspect}); " +
    dark_apps_record_op +
    "Release::Conductor.record_shipped_shas(release: r, shas: #{ship_evidence.inspect}); " \
    "Release::Conductor.record_ship_holds(release: r, holds: #{ship_holds.inspect}, checked: #{ship_checked.inspect}); " \
    "Release::Conductor.ship!(release: r, deployed_sha: #{deployed_sha.inspect}, by: #{by.inspect}, production_url: #{PROD_URL.inspect}, usage_by_slug: #{ship_usage.inspect}, member_pause: #{BOARD_FLIP_CADENCE}); " \
    "Release::DurationCache.refresh_recent!(limit: 3); " \
    "notes = Release::Conductor.post_release_notes(release: r); " \
    "puts({slug: r.slug, state: r.reload.state, sha: r.deployed_sha.to_s[0,7], notes_delivered: notes[:delivered], " \
    "notes_already: notes[:already_delivered] ? true : false, " \
    "notes_error: notes[:error], notes_messages: notes[:messages].size}.to_json)"
  )

  say("")
  say("🚀 Shipped #{rel_slug} → production#{DRY ? ' (DRY RUN — nothing executed)' : " (#{short(deployed_sha)})"}.")
  say(Release::Cli.release_notes_line(shipped, rel_slug)) unless DRY
  say(announce_hint(rel_slug)) unless DRY

  time_step("post_ship")
  # 7. Restore each app's PRIMARY checkout to a clean `main`, now fast-forwarded to
  #    what shipped — the COMPLEMENT of ship_preflight's ADVISORY. The ship itself
  #    never touches these trees any more, so this is pure courtesy for the next
  #    session (a review/QA cycle can leave a primary on a leftover branch, and the
  #    next session would otherwise integrate from the wrong floor —
  #    retro-rel-20260623 line 54). Best-effort + non-fatal: the ship has already
  #    succeeded, and a primary carrying uncommitted/unpushed work is REFUSED and
  #    left exactly as its owner left it.
  restore_primaries(app_groups)

  # 7b. Sync the installed agent docs from the tree that just shipped — the OWNED
  #     pipeline run of bin/install-agent-docs (task name-install-agent-docs-owner).
  #     It must be POST-SHIP, not post-merge: the installer syncs from its own root,
  #     and only the hub's SHIP WORKSPACE (pinned at the shipped SHA) is guaranteed
  #     to hold exactly what shipped — the primary may be a release behind, or busy
  #     with a live session's work (a qa-release-time prepare run would install
  #     main's STALE docs and leave the drift in place). See sync_agent_docs.
  sync_agent_docs
  # 7c. Re-render each always-on local service's launchd plist (the dispatcher, the
  #     client build launcher: config/local_services.yml) from the restored primary,
  #     only when it is installed here and its template changed (code alone needs
  #     nothing: each service restarts itself). Warn-only. See refresh_local_services.
  refresh_local_services
  # Drop the deployer claim on a clean ship so the release frees immediately. Best-effort.
  release_conductor_claim!
  close_role_span("shipped #{rel_slug} → prod")
rescue SystemExit => e
  # G4 close-fail wrapper: an abort inside the gate window (a red frozen-SHA
  # gate, a failed deploy//up smoke, a post-deploy hook failure) IS the gate
  # failing — close the attempt `failed` with the collected SOPs. Best-effort
  # (record_gate_close can never raise) and the abort ALWAYS proceeds below
  # (raise in dry-run, exit(status) otherwise) — the close never masks it.
  record_gate_close(rel_slug, "g4_ship", false, metadata: { "aborted" => true }) if g4_gate == :open
  # Drop the deployer claim on an aborted ship (best-effort). A re-run is same-instance
  # and re-acquires (renews) to RESUME, so releasing here — rather than waiting out the
  # TTL — lets the release free sooner if this session is genuinely done. A stand-down
  # abort never acquired, so this is a no-op there.
  release_conductor_claim!
  # Close the Steffon activity on a partial-ship abort too (best-effort) so the
  # heartbeat activity resolves instead of hanging open. Gated by steffon_span so an
  # abort BEFORE the activity opened (e.g. no active release) never emits a stray
  # `end`.
  close_role_span("ship aborted partway") if steffon_span
  # Partial-ship recovery: abort! (Kernel#abort) raised SystemExit mid-train. The
  # abort message already printed; add what's live + the idempotent re-run path.
  raise if DRY # a dry-run abort (e.g. no active release) surfaces as-is

  if @ship_live&.any?
    warn("")
    warn("✗ Ship ABORTED partway — the release record is recoverable; re-run finishes unfinished deploy/member steps.")
    warn("  Already live this run:")
    @ship_live.each { |line| warn("    ✓ #{line}") }
    warn("  Re-run `bin/release ship` to resume: published gems skip, fast-forwards no-op, re-pins are idempotent.")
  end
  exit(e.respond_to?(:status) && e.status ? e.status : 1)
ensure
  # A raw StandardError (not a SystemExit) raised after the deployer claim was acquired
  # would escape BOTH the success path and the rescue-SystemExit arm above with the
  # renewer still holding the claim. The ensure frees it on EVERY exit — idempotent with
  # the releases above. Crash/SIGKILL still relies on the TTL; the same-session resume is
  # unchanged (a re-run re-acquires either way).
  release_conductor_claim!
  # The LOCAL presence claim closes exactly where the BOARD claim does. THIS IS AN
  # OPTIMIZATION, NOT THE CORRECTNESS STORY: a SIGKILLed conductor runs no ensure and
  # leaves its claim file behind ON PURPOSE, and the reader grades it a corpse against the
  # process table on the very next read — no timeout to elapse, no renewal to miss, so the
  # wedge window is ZERO rather than one TTL. Clearing here just keeps the report tidy.
  ReleasePresence.close!
end

# FINALIZE AND A LOCK-ONLY APP (task lock-only-deploy-hardening, review note 3). A
# lock-only app deploys BEFORE its `main` moves (deploy_app). A ship killed between
# the two leaves it LIVE with `main` behind, and the guard below counts it live (an
# inline strategy's proof is the Heroku release, not `main`), so finalize recorded
# it in shipped_shas: "main moved" when it had not, and no sweep would carry its
# bumps again. Finalize moves no ref, so it drops such an app instead, recorded as
# live (deployed_apps) — `bin/release ship` resumes the push, or the next sweep
# carries it. A lock-only app finalize cannot prove live drops too: it rides for
# nobody's card, so it never refuses the members' finalize. Changes the lists in place.
def finalize_lock_only_drops!(rel_slug, app_groups, repos, verdicts, ship_sha)
  app_groups.select { |g| lock_only_group?(g) }.each do |group|
    repo = group["repo"]
    sha = ship_sha[repo].to_s
    live, gap = verdicts[repo]
    if !live
      drop_lock_only!(group, "finalize: not confirmed live at #{short(sha)} (#{gap})", production: true)
    elsif !main_carries?(repo, sha)
      note_lock_only_live!(repo, sha) unless DRY
      drop_lock_only!(group, "finalize: live at #{short(sha)}, but its `main` did not move (the ship stopped " \
                             "between its deploy and its `main` push)", production: true)
    end
  end
  prune_lock_only!(rel_slug, app_groups, repos)
end

# Does origin's `main` for `repo` carry `sha` (at it, or past it)? A read; a SHA the
# clone lacks is fetched first. false when it cannot tell.
def main_carries?(repo, sha)
  main = origin_main_sha(repo)
  return false if main.empty? || sha.to_s.empty?
  return true if main == sha

  path = repo_path(repo)
  git_capture("-C", path, "fetch", "--quiet", "origin", "main") unless git_capture("-C", path, "cat-file", "-e", "#{main}^{commit}").last
  git_capture("-C", path, "merge-base", "--is-ancestor", sha, main).last
end

# --- finalize: record the steps a KILLED ship skipped ------------------------
# `bin/release finalize <release>` (also `bin/release ship --finalize-only <release>`).
#
# THE STRAND IT HEALS. The github_actions hub ship WATCHES prod-deploy.yml as a
# long-lived process; GitHub Actions owns the Heroku push + /up smoke INDEPENDENTLY,
# so a harness/OS kill of the watcher (IOError, stream-closed) leaves the deploy
# LANDED but the board at `assembled` — Conductor.ship!, the smoke seal, and
# install-agent-docs never ran. This finishes exactly those steps, IDEMPOTENTLY,
# and REFUSES to run against a SHA that did not actually deploy. It replaces the
# fragile hand-run `heroku run` recovery recipe with one guarded command; the
# deploy mechanics (push_frozen_main, deploy_app) are untouched — this only wraps
# the record+seal+install tail.
#
# It is IDEMPOTENT: the pure Release::ShipSequence.finalize_pending? decides which
# of {seal, ship, notes} still need running from the release's own state, so a
# re-run on an already-finalized release is a clean NO-OP (no double Discord notes,
# no double records). install-agent-docs + primary-restore ride along (idempotent
# file ops) whenever any step is pending.
def finalize(slug = nil)
  by = ShipAuthority.confirmer(opt_value("--by"))
  @ship_live = []
  say("Finalize release (record the steps a killed ship skipped)#{PROD ? ' (PROD)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  # 1. Resolve rel_slug with a MINIMAL, STABLE read FIRST — just `r.slug`. A release's
  #    existence and slug do NOT change under a concurrent finalize, so this is safe to
  #    read BEFORE the deployer claim. Address by the given slug, else the last
  #    shipped/active release (a strand sits at either `assembled` (nothing recorded) or
  #    `shipped` (a partial finalize)). read_only bypasses the dry gate, so it runs in a
  #    dry-run too.
  slug = slug.to_s.strip
  slug = opt_value("--slug").to_s.strip if slug.empty?
  step("record (read-only): resolve the release to finalize")
  lookup = slug.empty? ? "#{rel_current} || #{rel_last_shipped}" : "Release.find_by(slug: #{slug.inspect})"
  head = conductor(
    "r = #{lookup}; " \
    "abort('no release to finalize' + (#{slug.inspect}.empty? ? '' : \" for slug #{slug}\")) unless r; " \
    "puts({slug: r.slug}.to_json)",
    read_only: true
  )
  rel_slug = head["slug"].to_s
  abort!("no release to finalize") if rel_slug.empty?

  # 2. DEPLOYER CLAIM — take it BEFORE the MUTABLE decision snapshot below, so the
  #    snapshot (state/sealed/notes/members → finalize_pending?) is read UNDER the claim.
  #    Reading it before the claim is the bug jasper flagged: a concurrent finalizer
  #    could complete the pending steps in the gap and leave us replaying stale work.
  #    Two concurrent finalizes (or a finalize racing a fresh ship) now can't both
  #    proceed — one stands down. A same-instance re-acquire RENEWS, so a `ship →
  #    finalize` in one session, or a resumed finalize, resumes rather than standing
  #    down; a telemetry hiccup fails open. Inert under --dry-run (conductor_claim
  #    no-ops). finalize has NO outer rescue, so the claim is released on EVERY exit —
  #    the pending-empty/DRY `return`s, the guard/confirm `abort!`s, and clean
  #    completion — via the ensure (Ruby runs ensure on return AND on abort's SystemExit).
  acquire_conductor_claim!("deployer", rel_slug)
  begin
    # 3. The MUTABLE decision snapshot — read UNDER the claim, addressed by the resolved
    #    rel_slug (no longer re-resolving current/last_shipped, which could drift). It
    #    drives finalize_pending?, so it must be inside the claim: no concurrent
    #    finalizer can change these between the read and the mutations.
    step("record (read-only): release state + repo_plan + qa_shas + finalize state")
    result = conductor(
      "r = Release.find_by!(slug: #{rel_slug.inspect}); " \
      "puts({slug: r.slug, state: r.state, sealed: r.smoke_sealed?, " \
      "notes_completed: r.event_completed?('release_notes'), " \
      "members_all_shipped: r.tasks.where.not(stage: 'shipped').empty?, " \
      "repos: Release::Conductor.repo_plan(r), qa_shas: (r.metadata['qa_shas'] || {})}.to_json)",
      read_only: true
    )
    abort!("no release to finalize") if result["slug"].to_s.empty? # defensive (a --local dry with no DB)
    state   = result["state"]
    repos   = result["repos"] || []
    qa_shas = result["qa_shas"] || {}
    sealed  = !!result["sealed"]
    notes_completed = !!result["notes_completed"]
    members_all_shipped = result.fetch("members_all_shipped", true)

    # A release must be `assembled` (the strand) or `shipped` (a partial finalize) —
    # never finalize something still in QA (that would mark shipped a release the
    # deploy never even started).
    unless %w[assembled shipped].include?(state)
      abort!("release #{rel_slug} is '#{state}', not assembled/shipped — nothing to finalize (run `bin/release ship` to deploy it first)")
    end

    app_groups = Release::ShipSequence.ordered_app_groups(repos.select { |g| g["kind"] == "app" })
    ship_sha   = {}
    repos.each { |g| ship_sha[g["repo"]] = frozen_sha_for(g["repo"], qa_shas) }

    # 4. GUARD — REFUSE unless the frozen SHA is genuinely LIVE on prod for EVERY app.
    #    finalize records, it never deploys, so it must never mark shipped a release
    #    that did not deploy. deploy_already_live? fails closed on any unreadable /
    #    unconfirmed signal (per strategy — see Release::ShipSequence).
    say("")
    step("finalize guard: prove every app's frozen SHA is already live on prod")
    # NAME WHAT COULD NOT BE PROVEN, per repo. "NOT confirmed live: turf-monster @
    # ba098b6" tells the reader that something is unproven and nothing about which
    # thing — and the remedies diverge completely (deploy the app / add one line to
    # the registry / wait for a run). deploy_live_verdict returns the phrase from
    # the same probes the verdict came from.
    # post_ship: true — the SAME tolerant proof `bin/release cycle`'s prod verify
    # uses: a Heroku app is live when its newest Deploy is the frozen SHA and only
    # config-only releases came after it. finalize runs after a ship by definition,
    # and turf-monster's bin/deploy sets EXPECTED_IDL_HASH after its push, so the
    # strict "the CURRENT release is our Deploy" read refused a healthy ship
    # (rel-20261029-00560a). A rollback, another Deploy, or an unknown release on
    # top still refuses.
    # allow_dark: true — a Heroku app whose newest Deploy is the frozen SHA and whose
    # router answers H82 (Eco dyno hours exhausted) is confirmed DEPLOYED-DARK and
    # recorded as such (metadata["dark_apps"]), never as smoke-passed.
    verdicts = app_groups.to_h { |g| [g["repo"], deploy_live_verdict(g, ship_sha[g["repo"]], post_ship: true, allow_dark: true)] }
    # Only while something is left to record: a re-run on a finalized release must
    # not write a drop onto it after its apps moved on.
    if Release::ShipSequence.finalize_pending?(state: state, sealed: sealed, notes_completed: notes_completed,
                                               members_all_shipped: members_all_shipped).any?
      finalize_lock_only_drops!(rel_slug, app_groups, repos, verdicts, ship_sha)
    end
    not_live = app_groups.reject { |g| verdicts[g["repo"]].first }
    if not_live.any?
      names = not_live.map { |g| "#{g['repo']} @ #{short(ship_sha[g['repo']])} — #{verdicts[g['repo']].last}" }
                      .join("; ")
      # A DRY preview REPORTS the guard verdict but does not abort (so the plan still
      # prints); a real finalize REFUSES — it records an already-deployed release and
      # must never mark shipped a deploy that did not land.
      abort!("refusing to finalize — NOT confirmed live on prod: #{names}. " \
             "finalize records an already-deployed release; it never deploys. " \
             "If the deploy really did not land, run `bin/release ship` to deploy it.") unless DRY
      say("  ⚠ [dry-run] would REFUSE: NOT confirmed live on prod: #{names}")
    else
      say("  ✓ #{app_groups.size} app(s) confirmed live on prod at the frozen SHA#{confirmation_breakdown(app_groups)}")
    end
    say_dark_apps
    # This guard is per-repo ship evidence, MEASURED against prod rather than
    # remembered from a push — so record it, exactly as a live ship records what it
    # pushed. Without it a resumed ship (whose push_frozen_main already ran, in a
    # process that is gone) would find no shipped_shas and Release#ship! would
    # correctly refuse to stamp its members — a jam where finalize already holds
    # the stronger proof. Gem groups ride the same record; ship evidence exempts
    # them, so a missing entry costs nothing.
    (app_groups - not_live).each { |g| ship_evidence[g["repo"]] = ship_sha[g["repo"]].to_s }

    # 5. What did the killed ship skip? (pure, from the release's own state.)
    pending = Release::ShipSequence.finalize_pending?(state: state, sealed: sealed,
                                                      notes_completed: notes_completed,
                                                      members_all_shipped: members_all_shipped)
    say("")
    if pending.empty?
      say("✓ #{rel_slug} is already finalized (state=#{state}, sealed, notes delivered) — nothing to do (clean no-op).")
      return
    end
    say("  pending finalize steps: #{pending.join(', ')}")

    # DRY stops here: the guard verdict + the pending plan are shown, nothing mutated.
    if DRY
      say("")
      say("✓ Finalize plan previewed (DRY RUN — nothing executed). Re-run without --dry-run to record #{pending.join('/')}.")
      return
    end

    abort!("aborted — finalize not confirmed") unless confirm("Finalize #{rel_slug} — record #{pending.join('/')} + install docs?")

    # 6. Run ONLY the skipped steps, in the live-ship order (seal 5c → ship! 6 →
    #    notes 6 → restore/install 7). Each is idempotent; finalize_pending? gates
    #    the two non-idempotent-by-nature ones (notes' Discord delivery; the ship!
    #    member cadence) so a re-run never double-fires.
    seal_status = production_smoke_seal(app_groups, ship_sha, rel_slug) if pending.include?(:seal)

    if pending.include?(:ship)
      deployed_sha = ship_sha[APP].to_s
      deployed_sha = git_capture("-C", repo_path(APP), "rev-parse", "origin/main").first.strip if deployed_sha.empty?
      # The same commit-level check a live ship makes, against the main proven live.
      ship_holds = ship_containment_holds(app_groups - not_live)
      ship_checked = ship_checked_slugs(repos)
      step("record: Release::Conductor.ship! + DurationCache.refresh_recent!")
      # The live-on-prod verdict above IS this run's per-repo ship evidence — record
      # it before the member stamps read it (see the guard block).
      conductor(
        "r = Release.find_by!(slug: #{rel_slug.inspect}); " +
        dark_apps_record_op +
        "Release::Conductor.record_shipped_shas(release: r, shas: #{ship_evidence.inspect}); " \
        "Release::Conductor.record_ship_holds(release: r, holds: #{ship_holds.inspect}, checked: #{ship_checked.inspect}); " \
        "Release::Conductor.ship!(release: r, deployed_sha: #{deployed_sha.inspect}, by: #{by.inspect}, production_url: #{PROD_URL.inspect}, usage_by_slug: {}, member_pause: #{BOARD_FLIP_CADENCE}); " \
        "Release::DurationCache.refresh_recent!(limit: 3); " \
        "puts({slug: r.slug, state: r.reload.state, sha: r.deployed_sha.to_s[0,7]}.to_json)"
      )
    end

    if pending.include?(:notes)
      step("record: Release::Conductor.post_release_notes")
      notes = conductor(
        "r = Release.find_by!(slug: #{rel_slug.inspect}); " \
        "n = Release::Conductor.post_release_notes(release: r); " \
        "puts({notes_delivered: n[:delivered], notes_already: n[:already_delivered] ? true : false, " \
        "notes_error: n[:error], notes_messages: n[:messages].size}.to_json)"
      )
      say(Release::Cli.release_notes_line(notes, rel_slug))
      say(announce_hint(rel_slug))
    end

    # 7. The idempotent tail: restore each app primary to a clean `main`, then sync
    #    the installed agent docs from the shipped hub tree (the install-agent-docs
    #    the killed ship skipped). Both best-effort + non-fatal.
    restore_primaries(app_groups)
    sync_agent_docs
    refresh_local_services

    say("")
    say("✓ Finalized #{rel_slug} — recorded #{pending.join(', ')}. The board now reflects the shipped release.")
  ensure
    # Drop the deployer claim on EVERY finalize exit (the pending-empty/DRY returns, the
    # guard/confirm aborts, a conductor failure, or clean completion) — the anti-leak the
    # missing outer rescue would otherwise cause.
    release_conductor_claim!
  end
end

# Return each app's PRIMARY checkout to a clean `main` after a ship — the
# COMPLEMENT of ship_preflight's offender DETECTION (Release::ShipSequence). A
# review/QA cycle can leave a primary on a leftover `pr-NNN` branch, so the next
# session integrates/deploys from the wrong floor (retro-rel-20260623 line 54).
# Shells the same `bin/agent-worktree restore-primary` an operator runs by hand —
# which REFUSES (non-zero) any primary with uncommitted/unpushed work — so this is
# best-effort: a refusal is reported but NEVER fails an already-completed ship.
# No-op under --dry-run (the ship deployed nothing to restore around).
def restore_primaries(app_groups)
  return if DRY

  say("")
  step("restore primaries: return each app checkout to a clean `main` for the next session")
  Array(app_groups).each do |group|
    repo = group["repo"]
    out, status = bounded_capture2e(hub_bin("agent-worktree"), "restore-primary", repo,
                                    deadline: command_deadline, deadline_env: COMMAND_DEADLINE_ENV)
    print(out)
    say("  ⚠ #{repo}: primary left as-is (uncommitted/unpushed work) — restore by hand") unless status.success?
  end
end

# Post-ship agent-docs sync — the OWNED pipeline step that runs
# bin/install-agent-docs after every prod ship, so adapter/skill/SOP merges stop
# leaving the installed docs (~/.claude + ~/.codex skills, the projects-root
# AGENTS.md/CLAUDE.md) drifted until someone happens to run the installer by hand
# (previously the only owned run was Alex McRitchie's share-insights act).
#
# It installs from the hub's SHIP WORKSPACE — the tree pinned at the exact SHA that
# just shipped — falling back to the primary if there is no workspace (a ship that
# resolved no hub member). The installer syncs from its own $ROOT, so the tree it
# runs in IS the docs it installs, and the workspace is the only tree GUARANTEED to
# hold what shipped: the ship no longer fast-forwards the primary's local `main`
# (restore_primaries does, best-effort, and it correctly REFUSES a primary carrying
# a live session's work) — so reading the primary could install docs from a `main`
# that is one release behind. Runs unconditionally (idempotent file copies — a ship
# with no docs changes is a cheap no-op that also heals prior drift), and is
# NON-FATAL by construction (rescue-and-warn, like the merged:main stamps): a
# docs sync must never abort or fail an already-completed ship. Under --dry-run,
# `sh` prints the command and skips. Steffon owns this step; the warn line hands
# the by-hand fix to whoever is watching the ship — and BOTH warn branches must hand
# over an ABSOLUTE path, for the reason spelled out at the seed below.
def sync_agent_docs
  say("")
  step("sync installed agent docs: bin/install-agent-docs from the shipped hub tree")
  # SEED THE BY-HAND PATH BEFORE ANYTHING THAT CAN RAISE.
  #
  # The `rescue` below is METHOD-LEVEL, so it does not cover only the `sh` call — it
  # also covers the three lines that resolve `root`. A raise there (GateWorkspace.path,
  # repo_path, or File.join on a nil root) reaches the rescue with `installer` in
  # LEXICAL scope but still NIL, because Ruby defines a local at the parser's first
  # sight of the assignment whether or not it executed. So "just interpolate
  # #{installer} in the rescue" is not the fix it looks like: on an early raise it
  # renders "run `` by hand" — an empty backtick pair, strictly worse than a bare name.
  #
  # This seed is TOTAL — __dir__ is this file's own bin/, where the installer is its
  # sibling — so `installer` holds an absolute path from here on and every warn branch
  # prints something the operator can actually execute. The workspace resolution below
  # still refines it; the seed only decides what a warn says when that resolution never
  # got the chance to run.
  #
  # Why absolute matters more here than in a normal warn line: a bare
  # `bin/install-agent-docs` resolves against whatever directory the READER is sitting
  # in, and this installer PUBLISHES GLOBALLY (the projects-root AGENTS.md/CLAUDE.md,
  # ~/.claude + ~/.codex skills, ~/.claude/settings.json, /etc/codex/requirements.toml,
  # and an append to ~/.zprofile, which keeps no reflog). On 2026-09-08 a builder ran it
  # from a feature worktree and published unshipped mid-branch text to every session on
  # the machine. A cwd-relative prescription is one `cd` from repeating that.
  installer = File.expand_path("install-agent-docs", __dir__)
  root = Release::GateWorkspace.path(repo_path("mcritchie-studio"), role: "ship")
  root = repo_path("mcritchie-studio") unless File.exist?(File.join(root, "bin", "install-agent-docs"))
  installer = File.join(root, "bin", "install-agent-docs")
  out, ok = sh(installer, capture: true)
  print(out)
  say("  ⚠ agent-docs install failed — run `#{installer}` by hand (the ship already succeeded)") unless ok
rescue StandardError => e
  say("  ⚠ agent-docs install skipped (#{e.message}) — run `#{installer}` by hand (the ship already succeeded)")
end

# Post-ship refresh of the always-on local services: every entry in the hub
# primary's config/local_services.yml that names a `refresh` (as of 2026-10-19 the
# agent dispatcher and the client build launcher, both `install --if-changed`).
# Both run under launchd from the hub's PRIMARY checkout, which restore_primaries
# has just moved to the shipped `main`. Each restarts itself when its code changes
# (AgentMailbox::CodeFingerprint), but a restart reuses the plist launchd already
# holds, so a change to a plist TEMPLATE (config/launchd/*.plist) still needs an
# install. `install --if-changed` does nothing on a Mac without the service,
# nothing when the installed plist matches the new template, and otherwise
# reinstalls (AgentMailbox::LaunchAgent#install_if_changed). An entry with no
# `refresh` is named and skipped.
#
# The registry is the PRIMARY's (the shipped one), read with this tooling's
# parser. Always the PRIMARY's script, never the ship workspace's or the
# fixed-path tooling's: the plist bakes in the tree it was installed from, install
# refuses a .worktrees/ tree (the ship workspace is one), and a tooling snapshot
# would point the service at a frozen copy. NON-FATAL by construction, like
# sync_agent_docs: a refresh can only warn, never fail the completed ship, and one
# service's failure never stops the next. Under --dry-run, `sh` prints and skips.
def refresh_local_services
  say("")
  step("refresh the always-on local services (config/local_services.yml): each one's refresh from the hub primary")
  hub = "the hub primary" # seeded before anything that can raise
  hub = repo_path("mcritchie-studio")
  registry = File.join(hub, "config", "local_services.yml")
  unless File.exist?(registry)
    say("  · no #{registry}; nothing to refresh")
    return
  end
  LocalServices::Registry.load(registry).each { |service| refresh_local_service(hub, service) }
rescue StandardError => e
  say("  ⚠ local services refresh skipped (#{e.message}) — run each service's install from #{hub} by hand " \
      "(the ship already succeeded)")
end

# One registry entry's refresh: its `refresh` command, the script made absolute
# against the hub primary. Warn-only.
def refresh_local_service(hub, service)
  by_hand = "#{service.name}'s install" # seeded before anything that can raise
  install = Shellwords.split(service.install)
  by_hand = [ File.join(hub, install.first), *install.drop(1) ].join(" ")
  if service.refresh.nil?
    say("  · #{service.name}: no refresh registered; nothing to do")
    return
  end
  argv = Shellwords.split(service.refresh)
  script = File.join(hub, argv.first)
  unless File.exist?(script)
    say("  · #{service.name}: no #{script}; nothing to refresh")
    return
  end
  out, ok = sh(script, *argv.drop(1), capture: true)
  print(out)
  say("  ⚠ #{service.name} refresh failed — run `#{by_hand}` by hand (the ship already succeeded)") unless ok
rescue StandardError => e
  say("  ⚠ #{service.name} refresh skipped (#{e.message}) — run `#{by_hand}` by hand (the ship already succeeded)")
end

# --- archive (the DevOps loop's conclusion) --------------------------------
# THE ARCHIVE'S OWN DEADLINES. The archive is not a ship: its board write flips
# every archivable task one BOARD_FLIP_CADENCE beat apart, and a backlog of a few
# hundred tasks outlasts the 300 s record-op bound (RELEASE_RECORD_OP_DEADLINE),
# which then killed a write that was working. So every archive step, its board
# reads and writes and each sweep tool, carries RELEASE_ARCHIVE_STEP_DEADLINE
# (default 1800 s), and the archive write grows past that with its task count.
ARCHIVE_STEP_DEADLINE_ENV = "RELEASE_ARCHIVE_STEP_DEADLINE"
ARCHIVE_STEP_DEFAULT_DEADLINE = 1800
# Seconds a single flip may take, cadence included, before the write's bound grows.
ARCHIVE_SECONDS_PER_FLIP = 3

def archive_step_deadline = env_deadline(ARCHIVE_STEP_DEADLINE_ENV, ARCHIVE_STEP_DEFAULT_DEADLINE)

# The bound on Conductor.archive_completed! for +count+ tasks: the step bound, or
# a dyno boot plus a generous beat per flip when that is longer.
def archive_write_deadline(count)
  [archive_step_deadline, record_op_deadline + count.to_i * [ARCHIVE_SECONDS_PER_FLIP, BOARD_FLIP_CADENCE * 2].max].max
end

# One archive step's child, bounded by the archive step deadline.
def archive_capture2e(*cmd)
  bounded_capture2e(*cmd, deadline: archive_step_deadline, deadline_env: ARCHIVE_STEP_DEADLINE_ENV)
end

# Run the worktree-reclaim batch. PREVIEW (apply: false) runs the reclaim tool's
# OWN dry-run (no --yes) — it only LISTS reclaimable worktrees, mutating nothing —
# so it runs for real even under bin/release --dry-run (a read, like
# conductor(read_only:), it bypasses sh's dry-run gate). With apply: true it adds
# --yes to actually stop each stack, flush its Redis DB, remove the worktree +
# branch, and refresh the registry (reclaims squash-merged legacy worktrees too).
# Streams the tool's output and returns [output, ok?] so the caller can count
# reclaimed worktrees for the summary.
def reclaim_worktrees(apply:)
  cmd = [hub_bin("agent-worktree"), "cleanup", "--reclaim"]
  cmd << "--yes" if apply
  out, status = archive_capture2e(*cmd)
  print(out)
  [out, status.success?]
end

# Parse the "reclaimed N worktree(s)" summary bin/agent-worktree prints after a
# --reclaim --yes teardown; 0 when nothing was reclaimed / the line is absent.
def reclaimed_count(out)
  out.to_s[/reclaimed (\d+) worktree/, 1].to_i
end

# The desks a guard HELD in that same run: one `withheld <desk>: <reason>` line per desk
# the partition held, plus one `skipping <desk>: …` per candidate the under-lock re-check
# refused. Dirty or unmerged desks never enter the partition, so they are not counted.
# A desk withheld only for sitting OUTSIDE the managed root (a reviewer's scratch checkout,
# a Claude Code worktree) is not one the guards are protecting from this sweep — the sweep
# never touches it — so it is tallied apart (reclaim_outside_count), not as held.
def reclaim_held_count(out)
  out.to_s.scan(/^(?:withheld|skipping) \S+: /).size - reclaim_outside_count(out)
end

RECLAIM_OUTSIDE_ROOT_LINE = /^withheld \S+: outside the managed desk root /

def reclaim_outside_count(out)
  out.to_s.scan(RECLAIM_OUTSIDE_ROOT_LINE).size
end

RECLAIM_RERUN = Remedy.command("agent-worktree", __dir__, "cleanup", "--reclaim", "--yes").freeze

# The line that CLOSES an archive whose reclaim failed. The mid-run warning scrolls away
# above the artifact sweep, the doc retirement and the summary; this is the one the operator
# reads last. The archive still exits 0 — the board write landed — so this is the only place
# the failure survives to the end of the run.
def reclaim_failed_closing_line
  "⚠ worktree reclaim failed — run `#{RECLAIM_RERUN}` (clean-infra) to free the desks this archive left standing"
end

# Archive step 8: the FULL fail-closed sweep, exactly `bin/agent-worktree cleanup
# --reclaim --yes` (every desk, bound or not, each re-verified under the worktree lock).
# There is no bypass here and there must not be one: the sweep's holds are the safety.
#
# IT NEVER FAILS THE ARCHIVE. The board write already landed, and the sweep is
# idempotent, so a broken sweep costs only desks left standing until the next run. It
# used to cost more: a non-zero exit was dropped without a word, and a raise (the tool
# missing from the cwd) killed the run before the artifact sweep, the doc retirement and
# its commit. Either now prints a warning naming the re-run, and the rest goes on.
#
# Returns an ArchiveReclaim: the reclaimed count for the Exit Seam line, and whether the
# sweep failed, which the archive's closing line repeats (reclaim_failed_closing_line).
ArchiveReclaim = Struct.new(:reclaimed, :failed, keyword_init: true)

def archive_reclaim
  out, ok = reclaim_worktrees(apply: true)
  unless ok
    say("⚠ worktree reclaim exited non-zero; archive continues. Its output is above. " \
        "Re-run `#{RECLAIM_RERUN}` (clean-infra) once it is fixed.")
  end
  reclaimed = reclaimed_count(out)
  say("  worktree reclaim: reclaimed #{reclaimed}, held #{reclaim_held_count(out)}, " \
      "outside managed root #{reclaim_outside_count(out)}")
  ArchiveReclaim.new(reclaimed: reclaimed, failed: !ok)
rescue StandardError => e
  say("⚠ worktree reclaim failed (#{e.class}: #{e.message}); archive continues with nothing reclaimed. " \
      "Re-run `#{RECLAIM_RERUN}` (clean-infra) once it is fixed.")
  ArchiveReclaim.new(reclaimed: 0, failed: true)
end

# The regenerable-artifact sweep, run exactly like the worktree reclaim above:
# apply: false is the tool's own --dry-run (report only, mutates nothing, so it
# runs for real even under bin/release --dry-run); apply: true performs it.
#
# It sweeps EVERY managed Rails repo and EVERY worktree under them, and boots
# each app to check whether a real log rotation cap is installed. That audit is
# the self-healing half: add a satellite that never inherits studio-engine's cap
# and the next archive run NAMES it, instead of it surfacing at 400 MB in six
# months.
#
# MACHINE-LOCAL. Unlike everything else in archive, this reads and writes THIS
# machine's disk — never the board. A fresh Mac's first archive sweeps almost
# nothing, and that is correct, not an anomaly.
def sweep_artifacts(apply:)
  cmd = [hub_bin("clean-artifacts")]
  cmd << "--dry-run" unless apply
  out, status = archive_capture2e(*cmd)
  print(out)
  [out, status.success?]
end

# Pull the sweep's tagged JSON summary out of its output. Returns an empty hash
# when the line is absent, so a sweep hiccup degrades the archive's summary
# rather than aborting a run whose board work already succeeded.
def sweep_summary(out)
  ArtifactSweep.parse_summary(out) || {}
end

# The two pruners, driven like the artifact sweep: apply: false is each tool's own
# dry run (counts and the first 20 names, nothing removed), apply: true removes.
# Each returns its parsed summary hash ({} when the line is absent), and a pruner
# that fails or refuses is a warning, never a failed archive: the board write has
# landed, and both are idempotent, so the next run picks up what this one left.
#
# prune_session_markers is MACHINE-LOCAL like the artifact sweep. prune_branches
# deletes on the hub REMOTE, as the agent GitHub App; what it refuses is in
# bin/lib/branch_prune.rb.
def prune_session_markers(apply:)
  run_pruner([hub_bin("prune-session-markers"), apply ? "--yes" : "--dry-run"]) { |out| MarkerPrune.parse_summary(out) }
end

def prune_branches(apply:)
  cmd = [hub_bin("prune-branches"), "--repo", repo_path("mcritchie-studio"), apply ? "--yes" : "--dry-run"]
  run_pruner(cmd) { |out| BranchPrune.parse_summary(out) }
end

def run_pruner(cmd)
  out, = archive_capture2e(*cmd)
  print(out)
  yield(out) || {}
rescue StandardError => e
  say("⚠ #{cmd.first} failed (#{e.class}: #{e.message}); archive continues")
  {}
end

# The archive's line for one pruner's summary, preview or applied.
def prune_report_line(label, summary)
  return "⚠ #{label}: no summary (the pruner's output is above)" if summary.empty?
  return "⚠ #{label}: refused — #{summary[:refusal]}" if summary[:refusal]

  verb = summary[:applied] ? "removed" : "would remove"
  sample = summary[:sample].to_a.first(5)
  more = summary[:count].to_i > sample.size ? ", …" : ""
  "✓ #{label}: #{verb} #{summary[:count]}#{sample.empty? ? '' : " (#{sample.join(', ')}#{more})"}"
end

# The DOC sweep, driven the same way as the log sweep: apply: false is the tool's
# own --dry-run. It `git mv`s frozen snapshots — dated audits, release retros,
# misfiled dated designs — out of the LIVE doc tree into docs/agents/archive/.
#
# NOTHING IS EVER DELETED, and a snapshot something still cites is left exactly
# where it is and NAMED in the report: a referenced snapshot is someone's live
# citation, and the referrer gets fixed first, deliberately.
#
# Unlike the log sweep this touches TRACKED files, so its output is staged and
# then committed to `accepted` in one artifact commit — leaving
# the primary checkout clean rather than carrying a dozen staged renames as dirt.
#
# ITS EXIT STATUS IS LOAD-BEARING, and that is what separates this sweep from the
# two above it. The reclaim and the artifact sweep are MACHINE-LOCAL and
# best-effort: they run after the board write, and a hiccup there just means fewer
# worktrees freed this run, so both call sites take `.first` on purpose. This one
# refuses — and the caller must HONOUR that refusal, because the very next thing the
# beat does is commit what the sweep staged. Taking `.first` here (which both call
# sites did until this was fixed) printed the refusal and committed anyway. See the two `abort!`s below and
# test/lib/release_archive_docs_refusal_test.rb.
#
# THE EXIT STATUS SAYS "IT FAILED". IT DOES NOT SAY WHY. bin/archive-docs exits
# non-zero for an argument its guard does not account for and for any crash inside
# the sweep. See DocsArchive.failure_report, which is why the pieces of the
# answer (the repo swept, the command, the exit status, and stderr SEPARATED from
# stdout) are carried out of here instead of being flattened into one string.
DocsSweep = Struct.new(:repo, :command, :out, :err, :status, keyword_init: true) do
  def ok? = status.success?

  # Printable exit status. A signal death has a nil exitstatus, and printing "exit:"
  # blank there would hide the most interesting failure of the lot.
  def exit_label = status.exitstatus ? status.exitstatus.to_s : "killed by signal #{status.termsig}"
end

def sweep_docs(apply:)
  repo = repo_path("mcritchie-studio")
  cmd = [hub_bin("archive-docs"), "--repo=#{repo}"]
  cmd << "--dry-run" unless apply
  # capture3, not capture2e: the failure report quotes STDERR specifically, and a
  # merged stream cannot say which lines were the complaint. Both are still printed,
  # on their own streams, so a passing run reads exactly as it always did.
  out, err, status = bounded_capture3(*cmd, deadline: archive_step_deadline, deadline_env: ARCHIVE_STEP_DEADLINE_ENV)
  print(out)
  warn(err) unless err.to_s.empty?
  DocsSweep.new(repo: repo, command: cmd.join(" "), out: out, err: err, status: status)
end

def docs_summary(out)
  DocsArchive.parse_summary(out) || {}
end

# "Archive completed tasks": the conclusion of the Deploy lane. Archive every
# shipped task that ISN'T carried by the last shipped release (those stay as the
# board's "Last Release"), then reclaim the merged/shipped feature worktrees.
# Idempotent. The PURE rule lives in the unit-tested
# Release::Conductor.archive_completed! / .archivable_completed_slugs; this CLI
# owns the board WRITE + the worktree-reclaim I/O around it.
def archive
  say("Archive completed tasks#{PROD ? ' (PROD board)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  # 1. Plan FIRST — a board READ (read_only:, so it runs even in --dry-run): the
  #    shipped tasks that WOULD archive + the last-release members KEPT shipped.
  step("record (read-only): plan archivable shipped tasks")
  plan = with_record_op_deadline(archive_step_deadline, ARCHIVE_STEP_DEADLINE_ENV) do
    conductor(
      "puts({ archivable: Release::Conductor.archivable_completed_slugs, " \
      "kept: (Release::Conductor.respond_to?(:last_shipped_member_slugs) ? Release::Conductor.last_shipped_member_slugs : " \
      "(Release.last_shipped&.tasks&.pluck(:slug) || [])) }.to_json)",
      read_only: true
    )
  end
  archivable = plan["archivable"] || []
  kept       = plan["kept"] || []

  sample = archivable.first(8).join(", ")
  sample += ", …(+#{archivable.size - 8})" if archivable.size > 8
  say("  #{archivable.size} shipped task(s) to archive#{archivable.empty? ? '' : ": #{sample}"}")
  say("  #{kept.size} last-release member(s) KEPT shipped#{kept.empty? ? '' : ": #{kept.first(8).join(', ')}"}")

  # 2. Worktree-reclaim PREVIEW — the reclaim tool's own dry-run (no --yes): it
  #    only LISTS reclaimable worktrees, mutating nothing, so it runs for real
  #    even under bin/release --dry-run.
  say("")
  step("worktree reclaim preview: bin/agent-worktree cleanup --reclaim")
  reclaim_worktrees(apply: false)

  # 3. Artifact-sweep PREVIEW — the sweep tool's own --dry-run, same contract as
  #    the reclaim above: it reports reclaimable bytes and names any app missing
  #    a log rotation cap, mutating nothing.
  say("")
  step("artifact sweep preview: bin/clean-artifacts --dry-run")
  sweep_preview = sweep_summary(sweep_artifacts(apply: false).first)

  # 4. Frozen-doc retirement PREVIEW — same contract again: it lists what would
  #    move out of the live doc tree and names anything a live citation pins.
  say("")
  step("docs archive preview: bin/archive-docs --dry-run")
  # A failing PREVIEW is the sweep tool itself being broken. Confirming a sweep you
  # were unable to preview is the worst moment to carry on. Nothing has been mutated
  # yet, so aborting here costs nothing and stops short of the confirm.
  docs_preview_sweep = sweep_docs(apply: false)
  unless docs_preview_sweep.ok?
    abort!(DocsArchive.failure_report(
             command: docs_preview_sweep.command,
             exit_label: docs_preview_sweep.exit_label,
             stderr: docs_preview_sweep.err,
             consequence: "Nothing has been archived, reclaimed, or swept, and the confirm was never reached."
           ))
  end
  docs_preview = docs_summary(docs_preview_sweep.out)

  # 4b. Pruner PREVIEWS — each tool's own dry run: the session markers of ended
  #     sessions, and the merged feat/* branches on the hub remote.
  say("")
  step("session marker prune preview: bin/prune-session-markers --dry-run")
  markers_preview = prune_session_markers(apply: false)
  say("")
  step("branch prune preview: bin/prune-branches --dry-run")
  branches_preview = prune_branches(apply: false)

  # 5. --dry-run stops here: the plan + all three previews are shown, nothing mutated.
  if DRY
    say("")
    say("✓ Archive plan previewed (DRY RUN — nothing executed). Re-run without --dry-run to archive + reclaim + sweep.")
    say("  would reclaim #{sweep_preview[:reclaimed_human]} of regenerable artifacts") if sweep_preview[:reclaimed_human]
    if docs_preview[:moved]
      say("  would retire #{docs_preview[:moved]} frozen doc(s)")
    end
    say("  #{prune_report_line('session markers', markers_preview)}")
    say("  #{prune_report_line('merged branches', branches_preview)}")
    return
  end

  # 6. ONE confirm authorizes the board write, the worktree teardown, the
  #    artifact sweep, and the doc retirement (--yes skips).
  abort!("aborted — archive not confirmed") unless confirm("Archive #{archivable.size} shipped tasks + reclaim worktrees + sweep artifacts + " \
                                                          "retire #{docs_preview[:moved] || 0} frozen doc(s) + prune " \
                                                          "#{markers_preview[:count] || 0} marker(s) and #{branches_preview[:count] || 0} branch(es)?")

  # 7. Archive on the board (shipped → archived). A board WRITE.
  step("record: Release::Conductor.archive_completed!")
  # BOARD_FLIP_CADENCE: archive one task every beat, from the top of the
  # Shipped column down, so /deployments plays the sweep instead of blinking it.
  result = with_record_op_deadline(archive_write_deadline(archivable.size), ARCHIVE_STEP_DEADLINE_ENV) do
    conductor(
      "r = Release::Conductor.archive_completed!(pause: #{BOARD_FLIP_CADENCE}); " \
      "puts({ archived: r[:archived], kept: r[:kept], count: r[:count] }.to_json)"
    )
  end
  archived_count = result["count"] || (result["archived"] || []).size
  kept_count     = (result["kept"] || kept).size

  # 8. The full reclaim sweep (--yes = real teardown of every desk the guards clear,
  #    bound or not). The board archive already succeeded, so a reclaim failure is a
  #    warning and fewer desks freed this run, never a failed archive (archive_reclaim).
  say("")
  step("worktree reclaim: bin/agent-worktree cleanup --reclaim --yes")
  reclaim = archive_reclaim
  reclaimed = reclaim.reclaimed

  # 9. Sweep the regenerable artifacts — AFTER the reclaim, so the worktrees that
  #    just went away are not swept first and counted twice. Machine-local, and
  #    best-effort for the same reason as the reclaim: the board write is done.
  say("")
  step("artifact sweep: bin/clean-artifacts")
  sweep = sweep_summary(sweep_artifacts(apply: true).first)

  # 9b. Prune the ended sessions' markers and the merged branches. Best-effort for
  #     the same reason as the sweep: the board write is done.
  say("")
  step("session marker prune: bin/prune-session-markers --yes")
  markers = prune_session_markers(apply: true)
  say("")
  step("branch prune: bin/prune-branches --yes")
  branches = prune_branches(apply: true)

  # 10. Retire the frozen docs. This STAGES tracked changes (git mv), which the
  #     commit below then carries to `accepted` as ONE artifact commit.
  say("")
  step("docs archive: bin/archive-docs")
  docs_sweep = sweep_docs(apply: true)
  # THE REFUSAL, HONOURED. The commit below pushes what the sweep staged, so stop here
  # on a non-zero exit: the board archive, the reclaim and the artifact sweep have
  # already succeeded and are all idempotent, so a re-run picks up where this left off.
  unless docs_sweep.ok?
    abort!(DocsArchive.failure_report(
             command: docs_sweep.command,
             exit_label: docs_sweep.exit_label,
             stderr: docs_sweep.err
           ))
  end
  docs = docs_summary(docs_sweep.out)

  # The doc retirement moved frozen snapshots: commit ALL of it to `accepted` so it rides
  # the next ship instead of becoming ship-preflight dirt (best-effort). Every path must
  # be named: the safety check refuses when anything ELSE is dirty, so omitting the
  # retirements would strand them. BOTH SIDES of every move: the archive copy AND the
  # live source's removal. Naming only the destination is how rel-20261006-f6a119 left a
  # retired doc on `release` at two paths (e8f121d4). No move means no commit to make.
  hub = repo_path("mcritchie-studio")
  artifact_paths = docs[:moved_paths].to_a.flat_map do |rel|
    [File.join(hub, DocsArchive.archive_path_for(rel)), File.join(hub, rel)]
  end
  if artifact_paths.any?
    commit_artifact_to_accepted(
      "mcritchie-studio",
      artifact_paths,
      "docs: retire #{docs[:moved] || artifact_paths.size / 2} frozen doc(s) after archive " \
      "(#{archived_count} archived, #{reclaimed} reclaimed)"
    )
  end

  # 11. Summary. The disk numbers are MACHINE-LOCAL, not board state — say so in
  #     the Exit Seam report rather than filing them as pipeline facts.
  say("")
  say("✓ Archived #{archived_count} tasks; reclaimed #{reclaimed} worktrees; SHIPPED → #{kept_count}")
  say("✓ Swept #{sweep[:reclaimed_human] || '0 B'} of regenerable artifacts " \
      "across #{sweep[:repos]} repo(s) / #{sweep[:worktrees]} worktree(s) (this machine only)")
  # THE ROTATION VERDICT ALWAYS PRINTS — silence here was the defect.
  # Both branches this replaced fired only on a NON-EMPTY list, and an empty list
  # is what three different situations produce: a fully capped machine, a sweep
  # run with --skip-audit, and a summary line sweep_summary could not parse (it
  # returns {} by design, so a sweep hiccup cannot abort a run whose board work
  # already landed). The Exit Seam therefore reported an UNAUDITED machine exactly
  # as it reported a capped one, which is how five loose apps went unnamed for a
  # month. ArtifactSweep.rotation_report_lines owns the wording for all five
  # verdicts and never returns nothing.
  ArtifactSweep.rotation_report_lines(sweep).each { |line| say(line) }
  say("✓ Retired #{docs[:moved] || 0} frozen doc(s) into #{DocsArchive::ARCHIVE_DIR}/ — moved, never deleted")
  say(prune_report_line("session markers", markers))
  say(prune_report_line("merged branches", branches))
  if docs[:skipped].to_a.any?
    say("⚠ Left in place, still referenced (fix the referrer first, then they retire on the next run):")
    docs[:skipped].each { |s| say("    #{s[:path]} — cited by #{s[:referrers].join(', ')}") }
  end
  # The CLOSING line: a failed reclaim is the last thing the run says (see
  # reclaim_failed_closing_line). Exit stays 0 — the archive itself succeeded.
  say(reclaim_failed_closing_line) if reclaim.failed
end

# --- retro -----------------------------------------------------------------
# Where the durable retro doc lands: the PRIVATE agent tree, never this public repo
# (cleanup audit 2026-11-28: retros and audits named people, money and incidents).
# RETRO_DOCS_DIR overrides it (the test points it at a tmpdir). Mirrors
# Release::Retro.private_dir.
def retro_docs_dir
  return File.expand_path(ENV["RETRO_DOCS_DIR"]) if ENV["RETRO_DOCS_DIR"].to_s != ""

  Release::Retro.private_dir
end

# --- retro follow-up identity + idempotency ---------------------------------
# Two compounding defects put 38 byte-identical "fix flake" findings (45% of the
# open inbox) in front of the operator, and fixing either alone leaves the noise:
#
#   1. NO IDEMPOTENCY — every run filed every follow-up again, so re-running a
#      retro, or running one per release, refiled the same text indefinitely.
#   2. TITLE COLLAPSE — the title was literally the follow-up's first 8 words, so
#      every short/generic follow-up ("fix flake") collapsed to the SAME title.
#
# The guard below matches VERBATIM (title AND body, byte-for-byte) and never
# fuzzily. A fuzzy match would silently swallow genuinely distinct findings —
# strictly worse than a duplicate, because a duplicate is VISIBLE at /triage and
# a swallowed finding is not. Nothing here dismisses or dedupes what is already
# filed: dismissal is the operator's admin-gated lane (TriageController), and the
# existing 38 stay theirs to clear. This stops the bleeding, not the wound.

# Words below which a follow-up cannot identify itself. "fix flake" (2) is the
# measured floor case; five words is roughly "verb + object + where".
RETRO_FOLLOWUP_MIN_WORDS = 5
# How many leading words become the finding title (the board path uses 5 — see
# retro's --file-tasks branch — because Task titles read best at 3-5 words).
RETRO_FOLLOWUP_TITLE_WORDS = 8

def retro_followup_words(text) = text.to_s.split(/\s+/).reject(&:empty?)

# A follow-up too short to identify itself. It is still FILED (see retro) — this
# only decides whether it gets warned about and slug-tagged.
def retro_followup_vague?(text) = retro_followup_words(text).size < RETRO_FOLLOWUP_MIN_WORDS

# The finding title for a follow-up. A vague one carries its RELEASE SLUG so it
# is self-identifying: two real "fix flake" occurrences from different releases
# stay distinguishable, while one occurrence refiled twice stays byte-identical
# and is caught by the verbatim guard. A long one is truncated with an ellipsis
# so the operator can SEE that the title is a prefix, not the whole finding.
def retro_followup_title(text, release_slug, words: RETRO_FOLLOWUP_TITLE_WORDS)
  parts = retro_followup_words(text)
  return "#{parts.join(' ')} (#{release_slug})" if retro_followup_vague?(text)

  parts.size > words ? "#{parts.first(words).join(' ')}…" : parts.join(" ")
end

# The finding body. Unchanged wording — an existing open finding filed by the old
# code still matches verbatim, so this fix does not orphan what is already there.
def retro_followup_body(text, release_slug) = "Retro follow-up from #{release_slug}: #{text}"

# VERBATIM duplicate test — title AND body, byte-for-byte, over OPEN findings
# only. Deliberately not fuzzy, not title-only: two different long follow-ups can
# share their first 8 words (identical titles, different bodies) and both are
# real, so the body is what keeps them.
def retro_finding_open?(rows, title, body)
  rows.any? { |r| r["title"].to_s == title && r["body"].to_s == body }
end

# Read the OPEN inbox through bin/triage (no new API — index already exists).
# Returns [rows, ok?]. Fails OPEN: on a read failure the caller files anyway and
# says so, because the retro is non-blocking by contract and a duplicate finding
# is cheaper than a lost one.
def retro_open_findings(triage_bin)
  out, ok = sh(triage_bin, "list", "--status", "open", "--json", capture: true)
  return [[], false] unless ok

  parsed = JSON.parse(out)
  parsed.is_a?(Array) ? [parsed, true] : [[], false]
rescue JSON::ParserError
  [[], false]
end

# Prompt for a repeatable free-text answer: read lines until a blank one, return
# the collected non-blank entries. Used for the interactive judgment questions.
def prompt_list(question)
  say("#{question} (one per line; blank line to finish)")
  items = []
  loop do
    $stdout.print("  - ")
    line = $stdin.gets
    break if line.nil?

    line = line.strip
    break if line.empty?

    items << line
  end
  items
end

# Build the read-only conductor snippet that gathers + renders the retro on the
# board. The retro answers are operator FREE TEXT — they can carry quotes,
# parens, &&, pipes, backticks. Earlier this raw-interpolated `answers.to_json`
# as a \"-escaped string literal into the `rails runner "<code>"` command, but
# `heroku run`'s remote re-quoting EATS that escaping: parens triggered a remote
# `bash: syntax error near unexpected token '('` and even EMPTY answers arrived
# corrupted (`JSON::ParserError ... got 'worked:[],riction:[],ollowups:'`). So
# the payload now rides as a url-safe Base64 blob (alphabet [A-Za-z0-9_-]=, zero
# shell metacharacters) that the remote runner decodes — as quote-free as the
# bare `slug.inspect` literal the other conductor callers already pass safely.
# Pure (no Rails) so it's unit-tested standalone in test/lib/release_cli_retro_test.rb.
def retro_record_ruby(slug, answers)
  answers_b64 = Base64.urlsafe_encode64(answers.to_json)
  "rel = Release::Retro.resolve(#{slug.inspect}); " \
  "answers = JSON.parse(Base64.urlsafe_decode64(#{answers_b64.inspect})); " \
  "puts((rel ? { slug: rel.slug, markdown: Release::Retro.render(Release::Retro.gather(rel), answers: answers) } : {}).to_json)"
end

# The post-ship "review & learn" step. NON-BLOCKING by construction: it only
# READS the board (gather/render via a read_only conductor) and WRITES a doc to
# the local tree — nothing in the pipeline (archive included) depends on it.
def retro
  # Optional positional release-slug (default = current/last-shipped). Guard so a
  # flag isn't mistaken for the slug when retro is run with no slug.
  slug = (ARGV.first && !ARGV.first.start_with?("--")) ? ARGV.shift : nil
  worked    = opt_values("--worked")
  friction  = opt_values("--friction")
  followups = opt_values("--followup")
  file_tasks = Release::Cli.take_flag(ARGV, "--file-tasks")

  say("Release retro#{slug ? " #{slug}" : ' (current/last-shipped)'}#{PROD ? ' (PROD board)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  # 1. Gather + render server-side (a pure READ → runs even in --dry-run). The
  #    operator's free-text answers ride as a Base64 blob (see retro_record_ruby)
  #    so quotes/parens/&& survive the `heroku run` round-trip. Returns
  #    { slug, markdown } (or {} when no release resolves).
  interactive = !(ASSUME_YES || DRY)
  if interactive
    say("")
    worked    += prompt_list("What worked well?")
    friction  += prompt_list("What caused friction?")
    followups += prompt_list("Follow-up tasks to file?")
    say("")
  end
  answers = { "worked" => worked, "friction" => friction, "followups" => followups }

  step("record (read-only): gather + render retro for #{slug || 'the current/last-shipped release'}")
  result = conductor(retro_record_ruby(slug, answers), read_only: true)
  resolved = result["slug"].to_s
  abort!("no release to retro (no active release and nothing shipped yet)") if resolved.empty?

  markdown = result["markdown"].to_s
  path = File.join(retro_docs_dir, "retro-#{resolved}.md")

  # 2. Write the durable doc to the LOCAL tree (skipped in --dry-run).
  if DRY
    say("")
    step("would write retro doc: #{path} (#{markdown.lines.size} lines)")
    say("✓ Retro previewed for #{resolved} (DRY RUN — nothing written).")
    return
  end

  require "fileutils"
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, markdown)
  say("✓ wrote #{path}")

  # The retro lives in the private agent tree, so there is nothing to commit. A
  # RETRO_DOCS_DIR inside the hub checkout still commits, as before.
  if path.start_with?("#{repo_path('mcritchie-studio')}/")
    commit_artifact_to_accepted("mcritchie-studio", path, "retro: #{resolved}")
  end

  # 3. File the follow-ups. DEFAULT: the TRIAGE inbox (bin/triage) — a finding
  #    costs nothing sitting there, and only an operator promote mints a task
  #    (the slop-damping rule: retro discoveries are not board tasks by default).
  #    --file-tasks keeps the old behavior as an explicit opt-in. The doc is
  #    already written, so a filing hiccup just means fewer entries filed.
  if followups.any?
    say("")
    # WARN, never refuse, on a follow-up too short to identify itself — and warn
    # BEFORE the branch, because the defect is in the INPUT and both destinations
    # inherit it. Refusing would discard text the operator just typed at the end
    # of a ship, turning a low-value finding into a LOST one and handing the
    # retro a failure mode its own contract disclaims ("NON-BLOCKING"). A warning
    # puts the pressure on the person who can still fix it, right when they can.
    followups.select { |f| retro_followup_vague?(f) }.each do |f|
      say("  ⚠ vague follow-up #{f.inspect} — under #{RETRO_FOLLOWUP_MIN_WORDS} words, so it cannot identify " \
          "itself. Filing it anyway, tagged with #{resolved}; re-run with a fuller sentence for a better record.")
    end

    if file_tasks
      step("file #{followups.size} follow-up task(s) via bin/task create (--file-tasks)")
      task_bin = File.expand_path("../bin/task", __dir__)
      followups.each do |f|
        # NOT slug-tagged like the triage title: a "(rel-…)" suffix would push every
        # title past the 3-5 words the board reads best at (Task::TITLE_WORD_RANGE).
        # The release stays in agent_context below.
        title = f.split(/\s+/).first(5).join(" ")
        # --no-claim: filing a retro follow-up must not repoint the conductor's
        # active-feature marker (and its live build-claim) onto each fresh task.
        _, ok = sh(task_bin, "create", "--no-claim", "--title", title, "--kind", "chore",
                   "--agent-context", retro_followup_body(f, resolved), capture: true)
        say("  - #{ok ? '✓' : '✗'} #{title}")
      end
    else
      step("file #{followups.size} follow-up finding(s) into the triage inbox (default; --file-tasks opens tasks instead)")
      triage_bin = File.expand_path("../bin/triage", __dir__)
      open_findings, read_ok = retro_open_findings(triage_bin)
      say("  ⚠ could not read the open inbox — filing without the duplicate check (a duplicate beats a lost finding)") unless read_ok

      followups.each do |f|
        title = retro_followup_title(f, resolved)
        body  = retro_followup_body(f, resolved)
        if retro_finding_open?(open_findings, title, body)
          say("  - ↻ #{title} (already open — skipped)")
          next
        end

        _, ok = sh(triage_bin, "file", "--title", title, "--source", "release-retro",
                   "--body", body, capture: true)
        say("  - #{ok ? '✓' : '✗'} #{title}")
        # Count it as open for the REST of this run too, so the same follow-up
        # passed twice in one invocation files once, not twice.
        open_findings << { "title" => title, "body" => body } if ok
      end
    end
  end

  say("")
  say("✓ Retro for #{resolved} written to #{path}. NON-BLOCKING — `bin/release archive` is unaffected.")
end

# --- reseal (re-run the post-ship seal for an already-shipped release) --------
# `bin/release reseal <release>`.
#
# WHY (rel-20260925-3b1f5c): the seal ran the primary's PRE-ship specs and
# recorded a false red on a healthy ship. Fixing the seal step does not fix a seal
# already on the board, and finalize will not touch a release that is already
# sealed. This re-runs production_smoke_seal for ONE shipped release, from ITS
# shipped tree (the ship workspace pinned at its frozen hub SHA), and overwrites
# the recorded seal. It deploys nothing, flips no task, and posts no notes.
#
# A release that prod has since MOVED PAST is still re-sealable — that is the
# normal case, since the fix reaches the conductor only in a later release — but
# the recorded summary says so: the verdict is "this release's specs vs the prod
# of today", and the board should not let it read as anything more.
def reseal(slug = nil)
  say("Re-seal a shipped release (the post-ship smoke seal, from its shipped tree)#{PROD ? ' (PROD)' : ' (local)'}#{DRY ? ' — DRY RUN' : ''}")
  warn_local!

  slug = slug.to_s.strip
  slug = opt_value("--slug").to_s.strip if slug.empty?
  abort!("reseal needs a release: bin/release reseal <release-slug>") if slug.empty?

  step("record (read-only): the release's state, repo plan, frozen SHAs, and current seal")
  result = conductor(
    "r = Release.find_by(slug: #{slug.inspect}); " \
    "abort('no release #{slug}') unless r; " \
    "later = Release.where(state: 'shipped').where.not(slug: r.slug)" \
    ".where('shipped_at > ?', r.shipped_at || Time.current).order(:shipped_at).last; " \
    "puts({slug: r.slug, state: r.state, deployed_sha: r.deployed_sha, " \
    "repos: Release::Conductor.repo_plan(r), qa_shas: (r.metadata['qa_shas'] || {}), " \
    "seal: r.smoke_seal&.verdict_line, superseded_by: later&.slug}.to_json)",
    read_only: true
  )
  rel_slug = result["slug"].to_s
  abort!("no release #{slug}") if rel_slug.empty?
  plan = Release::SealTree.reseal_plan(
    state: result["state"], repos: result["repos"], qa_shas: result["qa_shas"],
    deployed_sha: result["deployed_sha"], app: APP, superseded_by: result["superseded_by"]
  )
  abort!("refusing to re-seal #{rel_slug}: #{plan.refusal}") if plan.refusal

  say("  current seal: #{result['seal'] || '(unsealed)'}")
  say("  re-seal from the #{APP} ship workspace at #{short(plan.frozen_sha)}")
  say("  ⚠ prod has moved past this release (#{result['superseded_by']}): the seal judges this release's specs against today's prod") if result["superseded_by"]
  if DRY
    say("")
    say("✓ Re-seal previewed (DRY RUN — nothing run or recorded).")
    return
  end
  abort!("aborted — re-seal not confirmed") unless confirm("Re-seal #{rel_slug} — run its shipped specs against #{PROD_URL} and overwrite its seal?")

  status = production_smoke_seal([plan.group], { APP => plan.frozen_sha }, rel_slug, reseal: plan.note)
  restamp_g4_seal(rel_slug, status)
  say("")
  say("✓ #{rel_slug} re-sealed: #{status || 'nothing to seal'}")
end

# The ship closed G4 with metadata.seal; a re-seal re-stamps it so the /deployments
# G4 column shows the verdict the re-seal recorded. Only a JUDGED verdict (green/red)
# replaces it: an unsealed re-seal ran nothing, and leaves G4's seal as it was — the
# same rule record_unsealed_seal follows for the release's own seal. Best-effort, like
# the seal write: a board blip warns and the re-seal stands.
def restamp_g4_seal(rel_slug, status)
  return unless %w[green red].include?(status.to_s)

  conductor(
    "run = GateRun.restamp_seal!(subject_slug: #{rel_slug.inspect}, seal: #{status.to_s.inspect}); " \
    "puts({ gate: run&.key, seal: run&.metadata&.dig('seal') }.to_json)"
  )
  say("  G4 gate seal re-stamped: #{status}")
rescue SystemExit, StandardError => e
  say("  ⚠ G4 gate seal not re-stamped — board write failed (#{e.message})")
end

# --- rollback: redeploy the previous shipped SHA per app ---------------------
# `bin/release rollback [<release>] [--mode ask|auto] [--by NAME]`.
#
# A red seal used to print advice (a `heroku rollback` for the hub only, a revert
# pushed to Heroku, an abandon! that cannot touch a shipped release). This runs it,
# for every app the release deployed, through Release::RollbackPlan:
#
#   * PLAN BY DEFAULT. With no authority (and always under --dry-run) it reads the
#     board and the git trees, prints the plan, and deploys nothing. A real run
#     takes production authority the way `ship --mode` does: `--mode ask` confirms
#     at the prompt, `--mode auto` or `--yes` proceeds. `--mode timed` is refused.
#   * REFUSALS before anything moves: the release is not the newest shipped one, a
#     ship is in flight, an app has no earlier shipped SHA, or the shipped SHA
#     carries db/migrate files the previous SHA lacks (named; the release phase
#     already ran them, so old code would meet a newer schema).
#   * THE REDEPLOY per strategy, satellites first and the hub last: the hub's
#     prod-deploy workflow with sha=<previous>, a force push for git_push_heroku,
#     `heroku rollback v<N>` for repo_script. Each non-hub app is smoked on /up.
#   * NO REF MOVES. main, release and accepted stay put; the release's code stays
#     on main, so the next ship redeploys it unless a revert lands on accepted.
#   * THE RECORD: a `rollback` release event (started, then completed or failed)
#     carrying both SHAs per app, a red seal whose summary names the rollback, the
#     release's metadata["rolled_back"], and G4's seal re-stamped red. The release
#     stays `shipped` and its members stay `shipped`: their code is still on main.
#     Every record write is best-effort once a deploy has run.
#   * GEMS are named and left published: a gem version cannot be unpublished.
def rollback(slug = nil)
  by = ShipAuthority.confirmer(opt_value("--by"))
  slug = slug.to_s.strip
  slug = opt_value("--slug").to_s.strip if slug.empty?
  authority = begin
    Release::RollbackPlan.authority(explicit: opt_value("--mode"), assume_yes: ASSUME_YES, dry: DRY)
  rescue ArgumentError => e
    abort!(e.message)
  end

  say("Roll back a shipped release (redeploy the previous shipped SHA per app)#{PROD ? ' (PROD)' : ' (local)'}" \
      "#{authority == 'plan' ? ' — PLAN ONLY' : ''}")
  warn_local!

  step("record (read-only): the release, its shipped SHAs, and the releases shipped before it")
  read = conductor(rollback_read_ruby(slug), read_only: true)
  plan = Release::RollbackPlan.build(target: read["release"], history: read["history"],
                                     later: read["later"], shipping: read["shipping"], hub: APP)
  rel_slug = plan.release_slug
  unless plan.refused?
    step("git (read-only): db/migrate files each shipped SHA adds over the previous one")
    plan.check_migrations!(->(repo, from, to) { rollback_migrations_added(repo, from, to) })
  end
  backfill = rollback_devops_backfill_step(plan)
  plan.resolve_heroku_versions!(->(app) { DRY ? nil : heroku_releases(app, limit: 50) }) unless plan.refused?

  say("")
  plan.lines.each { |line| say(line) }
  say("  #{backfill}") if backfill
  if plan.refused?
    say("")
    abort!("refusing to roll back #{rel_slug.empty? ? 'a release' : rel_slug} — nothing deployed:\n  " +
           plan.refusals.join("\n  "))
  end

  if authority == "plan"
    say("")
    say("✓ Plan only — nothing deployed, nothing recorded. Run it with --mode ask (confirm at the prompt) " \
        "or --mode auto: #{RELEASE_SELF_CMD} rollback #{rel_slug} --mode ask")
    return
  end

  refusal = plan.authority_refusal(authority)
  abort!("refusing to roll back #{rel_slug} — nothing deployed: #{refusal}") if refusal

  if authority == "ask"
    abort!("aborted — rollback not confirmed; nothing deployed") unless
      confirm("Roll back #{rel_slug} in production — redeploy #{plan.apps.size} app(s) to the previous SHA?")
    rollback_confirm_config_reverts!(plan)
  end

  acquire_conductor_claim!("deployer", rel_slug)
  # The plan's later/shipping read predates the prompt, which can wait any length of
  # time. Read them again under the claim, before anything deploys.
  recheck = conductor(rollback_read_ruby(rel_slug), read_only: true)
  if recheck["later"] || recheck["shipping"]
    abort!("refusing to roll back #{rel_slug} — nothing deployed: while waiting, " \
           "#{recheck['later'] ? "#{recheck['later']} shipped" : "#{recheck['shipping']} started deploying to production"}")
  end
  open_role_span("steffon", "rollback #{rel_slug} → prod")
  @rollback_span = true
  run_key = Time.now.utc.strftime("%Y%m%dT%H%M%SZ")
  @rollback_failed_event = lambda do
    record_release_event(rel_slug, "rollback", "failed", actor: by, metadata: plan.evidence,
                                                         idempotency_key: "#{rel_slug}:rollback:failed:#{run_key}")
  end
  record_release_event(rel_slug, "rollback", "started",
                       actor: by, message: "authority: --mode #{authority}", metadata: plan.evidence,
                       idempotency_key: "#{rel_slug}:rollback:started:#{run_key}")

  plan.apps.each { |app| rollback_app(plan, app) }
  @rollback_failed_event = nil

  rollback_record(plan, rel_slug, by, run_key)
  say("")
  say("⏪ Rolled back #{rel_slug}: #{plan.seal_summary.delete_prefix('rolled back: ')}.")
  say("   main is untouched — the release's code is still on main and accepted. Land a revert on accepted " \
      "through a task before the next ship, or that ship redeploys it.")
  say("   #{backfill}") if backfill
  close_role_span("rolled back #{rel_slug}")
rescue SystemExit
  @rollback_failed_event&.call
  close_role_span("rollback aborted") if @rollback_span
  raise
ensure
  release_conductor_claim!
end

# A config revert needs its own answer. --yes cannot give it: the operator has to
# read the list, so a --yes run with config to revert refuses here.
def rollback_confirm_config_reverts!(plan)
  reverts = plan.config_reverts
  return if reverts.empty?

  if ASSUME_YES
    abort!("refusing to roll back #{plan.release_slug} — nothing deployed: it reverts config (#{reverts.join('; ')}) " \
           "and --yes cannot confirm that; run --mode ask without --yes and answer the prompt")
  end
  say("")
  say("⚠ heroku rollback reverts these config changes (names only; values are never read):")
  reverts.each { |line| say("   #{line}") }
  return if confirm("Revert those config changes along with the code?")

  abort!("aborted — config revert not confirmed; nothing deployed")
end

# The board read behind the plan: the release (Release.last_shipped when no slug is
# named), up to 30 releases shipped before it with their rolled_back marks, the
# newest shipped after it, and any release whose production deploy started but has
# not shipped. Ordered on COALESCE(shipped_at, created_at), as last_shipped is, so a
# NULL shipped_at sorts neither first nor out.
def rollback_read_ruby(slug)
  find = slug.empty? ? rel_last_shipped : "Release.find_by(slug: #{slug.inspect})"
  "r = #{find}; " \
  "abort(#{(slug.empty? ? 'no shipped release to roll back' : "no release #{slug}").inspect}) unless r; " \
  "at = r.shipped_at || r.created_at; " \
  "shipped = Release.where(state: 'shipped').where.not(id: r.id); " \
  "earlier = shipped.where('COALESCE(shipped_at, created_at) < ?', at)" \
  ".order(Arel.sql('COALESCE(shipped_at, created_at) DESC')).limit(30); " \
  "later = shipped.where('COALESCE(shipped_at, created_at) > ?', at)" \
  ".order(Arel.sql('COALESCE(shipped_at, created_at) DESC')).first; " \
  "cur = #{rel_current}; " \
  "puts({release: {slug: r.slug, state: r.state, deployed_sha: r.deployed_sha, " \
  "shipped_shas: (r.metadata['shipped_shas'] || {}), rolled_back: r.metadata['rolled_back'], " \
  "lock_only_dropped: Release::LockOnlyConsumers.dropped(r.metadata || {}), " \
  "lock_only_live: Release::LockOnlyConsumers.live_after_drop(r.metadata || {}), " \
  "repos: Release::Conductor.repo_plan(r)}, " \
  "history: earlier.map { |e| {slug: e.slug, deployed_sha: e.deployed_sha, shipped_shas: (e.metadata['shipped_shas'] || {}), " \
  "lock_only_dropped: Release::LockOnlyConsumers.dropped(e.metadata || {}), " \
  "rolled_back: e.metadata['rolled_back']} }, " \
  "later: later&.slug, shipping: (cur && cur.event_started?('deploy_prod') ? cur.slug : nil)}.to_json)"
end

# The db/migrate files `shipped` adds over `previous`, read from git objects in the
# app's checkout (never a checkout of either SHA). A SHA the clone lacks is fetched
# from origin first. nil when the trees cannot be compared, which the plan refuses.
def rollback_migrations_added(repo, shipped, previous)
  path = repo_path(repo)
  missing = [shipped, previous].reject { |sha| git_capture("-C", path, "cat-file", "-e", "#{sha}^{commit}").last }
  git_capture("-C", path, "fetch", "--quiet", "origin") if missing.any?
  # --no-renames: a renumbered migration is a NEW version to the schema, but git's
  # rename detection would report it as R and the A filter would drop it.
  out, ok = git_capture("-C", path, "diff", "--name-only", "--no-renames", "--diff-filter=A", previous, shipped,
                        "--", Release::RollbackPlan::MIGRATE_DIR)
  ok ? out.lines.map(&:strip).reject(&:empty?) : nil
end

# The plan's devops backfill line (see RollbackPlan#devops_backfill_step), with the
# rake's presence read from the hub's target tree as a git object, never a checkout.
# A SHA the clone lacks was already fetched by the migration check. nil when the plan
# has no hub app, or was refused before the trees were read.
def rollback_devops_backfill_step(plan)
  hub = plan.apps.find { |a| a.repo == APP }
  return nil unless hub

  rake = git_capture("-C", repo_path(APP), "cat-file", "-e",
                     "#{hub.to_sha}:#{Release::RollbackPlan::DEVOPS_BACKFILL_RAKE}").last
  plan.devops_backfill_step(rake_in_target: rake)
end

# Redeploy one app at its previous SHA through its strategy. Aborts on a failed
# deploy or a /up that never answers 200: a rollback that leaves an app down must
# say so, not record success.
def rollback_app(plan, app)
  path = repo_path(app.repo)
  say("")
  step("rollback #{app.repo} → #{short(app.to_sha)} via #{app.strategy}: #{plan.command_for(app)}")
  ok =
    case app.strategy
    when "github_actions"
      dispatch_and_watch(app.adapter["workflow"].to_s, { "sha" => app.to_sha }, chdir: path)
    when "git_push_heroku"
      sh("git", "-C", path, "push", "--force", plan.remote_for(app), "#{app.to_sha}:refs/heads/#{plan.branch_for(app)}").last
    when "static_cloudflare"
      failure = DRY ? nil : static_cloudflare_deploy!(app.repo, app.adapter, app.to_sha)
      say("  #{failure}") if failure
      failure.nil?
    when "repo_script"
      abort!("#{app.repo}: no Heroku release resolved for #{short(app.to_sha)}") unless app.heroku_version || DRY
      if app.already_live
        say("  #{app.repo} already runs the rollback to v#{app.heroku_version} — skipped")
        true
      else
        sh("heroku", "rollback", "v#{app.heroku_version}", "--app", app.adapter["heroku_app"].to_s).last &&
          rollback_await_heroku_release(app)
      end
    end
  abort!("rollback of #{app.repo} failed (#{plan.command_for(app)}) — later apps were not touched") unless ok || DRY

  url = plan.smoke_url_for(app)
  return if url.empty?
  return if wait_for_boot(url, attempts: 24, delay: 5)

  abort!("rollback of #{app.repo} deployed #{short(app.to_sha)} but #{url}/up never returned 200")
end

# `heroku rollback` returns once Heroku creates the release, before it goes live, and
# the old dynos keep answering /up meanwhile. So /up proves nothing until the new
# release (the first version newer than the one read for the plan) is current and
# succeeded. True on success; false on a failed release or after ~5 minutes.
def rollback_await_heroku_release(app, attempts: 60, delay: 5)
  return true if DRY

  heroku_app = app.adapter["heroku_app"].to_s
  step("wait for the Heroku release after v#{app.heroku_current} on #{heroku_app} to succeed")
  attempts.times do |i|
    verdict = Release::RollbackPlan.release_phase_verdict(heroku_releases(heroku_app, limit: 5), after: app.heroku_current)
    if verdict == :succeeded
      say("  release succeeded and is current")
      return true
    end
    if verdict == :failed
      say("  ✗ the new Heroku release on #{heroku_app} FAILED (`heroku releases:info --app #{heroku_app}`)")
      return false
    end
    sleep(delay) unless i == attempts - 1
  end
  say("  ✗ the new Heroku release on #{heroku_app} did not succeed within #{attempts * delay}s")
  false
end

# The board record of a completed rollback, in one conductor call: the red seal
# naming the rollback and metadata["rolled_back"] first, then the completed event,
# so a hub rolled back to code that predates the `rollback` step still keeps the
# seal and the mark when the event's validation refuses. Then G4's seal is
# re-stamped red. Best-effort: the deploys already ran.
def rollback_record(plan, rel_slug, by, run_key)
  step("record: rollback completed + red seal on #{rel_slug}")
  rolled = plan.evidence.merge("at" => Time.now.utc.iso8601, "by" => by)
  conductor(
    "r = Release.find_by!(slug: #{rel_slug.inspect}); " \
    "r.record_smoke_seal!(Release::SmokeSeal.from_result(passed: false, summary: #{plan.seal_summary.inspect}, " \
    "checked_at: Time.current)); " \
    "r.update!(metadata: r.metadata.merge('rolled_back' => #{rolled.inspect})); " \
    "Release::Conductor.record_event!(release: r, step: 'rollback', status: 'completed', source: 'conductor', " \
    "actor: #{by.inspect}, message: #{plan.seal_summary.inspect}, metadata: #{plan.evidence.inspect}, " \
    "idempotency_key: #{"#{rel_slug}:rollback:completed:#{run_key}".inspect}); " \
    "puts({ rolled_back: r.slug, sealed: r.smoke_seal&.status }.to_json)"
  )
  restamp_g4_seal(rel_slug, "red")
rescue SystemExit, StandardError => e
  say("  ⚠ rollback not recorded on the board (#{e.message}); the deploys above stand")
end

# `bin/release notes <release> [--post] [--force]` — re-post a shipped release's
# notes to Discord, e.g. after the ship's own delivery failed. A DRY RUN by default:
# it prints the notes and the planned message split (each message measured against
# Discord's limits) and sends nothing — only `--post` delivers. Writes no new
# release event; a delivery is recorded on the ship's release_notes event.
#
# Notes that event says were ALREADY DELIVERED are not posted again without
# `--force`: the repost is for a delivery that failed, and a second post of a good
# one duplicates it in the channel.
def release_notes_ruby(slug, post:, force: false)
  "r = Release.find_by!(slug: #{slug.inspect}); " \
  "n = Release::Conductor.repost_release_notes(release: r, dry_run: #{!post}, force: #{force ? 'true' : 'false'}); " \
  "puts({slug: r.slug, message: n[:message], messages: n[:messages], notes_delivered: n[:delivered], " \
  "notes_error: n[:error], notes_messages: n[:messages].size, " \
  "notes_already_delivered: n[:already_delivered], notes_refused: n[:refused]}.to_json)"
end

def notes
  post = Release::Cli.take_flag(ARGV, "--post")
  force = Release::Cli.take_flag(ARGV, "--force")
  slug = Release::Cli.positional_slugs(ARGV).first
  abort!("usage: bin/release notes <release> [--post] [--force]") if slug.to_s.empty?

  sending = post && !DRY
  say("Release notes #{slug}#{PROD ? ' (PROD board)' : ' (local)'} — #{sending ? 'POSTING to Discord' : 'DRY RUN (pass --post to send)'}")
  warn_local!
  step("#{sending ? 'post' : 'preview (read-only)'}: Release::Conductor.repost_release_notes")
  result = conductor(release_notes_ruby(slug, post: sending, force: force), read_only: !sending)
  return if result.empty? # global --dry-run with --post: conductor printed the snippet

  Array(result["messages"]).each_with_index do |m, i|
    say("  message #{i + 1}: #{m['content_chars']} content chars (limit 2000), #{m['embeds']} embeds (limit 10), " \
        "#{m['embed_chars']} embed chars (limit 6000)")
  end
  if result["notes_refused"]
    say("  ⚠ #{slug}'s release notes were already delivered — nothing posted.")
    say("  post them again anyway with: #{RELEASE_SELF_CMD} notes #{slug} --post --force")
    exit 1
  end
  say("  ⚠ #{slug}'s release notes were already delivered#{force ? ' — posting again (--force)' : ''}.") if result["notes_already_delivered"]
  if sending
    say(Release::Cli.release_notes_line(result, slug))
    exit 1 unless result["notes_delivered"]
  else
    say("")
    say(result["message"].to_s)
    say("")
    say("✓ Previewed #{slug} — nothing posted. Send it with: #{RELEASE_SELF_CMD} notes #{slug} --post")
  end
end

# `bin/release announce <release> [--post]` — tell a SHIPPED release on Slack
# (bin/lib/release_announce.rb, ReleaseNotes::SlackAnnouncement): smoke each
# production app the release carries (/up and home answer 200, the app runs the
# shipped SHA), then one #general summary as Mason, one post per shipped app
# in its channel as that app's soul, and the smoke verdict in that post's thread.
# A DRY RUN by default: it smokes and prints what would post. `bin/release cycle`
# runs it with --post once prod verify is green; after a ship run on its own, run it
# by hand. Each post is keyed, so a re-run sends only what never went out.
#
# NEVER FATAL: a Slack (or board) failure prints and the exit stays 0 unless no
# post could be made at all with --post, so a script can see it; nothing it does
# touches the ship.
def announce
  post = Release::Cli.take_flag(ARGV, "--post")
  slug = Release::Cli.positional_slugs(ARGV).first
  abort!("usage: bin/release announce <release> [--post]") if slug.to_s.empty?

  sending = post && !DRY
  say("Release announce #{slug}#{PROD ? ' (PROD board)' : ' (local)'} — #{sending ? 'POSTING to Slack' : 'DRY RUN (pass --post to send)'}")
  warn_local!
  result = announce_release(slug, post: sending)
  exit 1 if sending && result["sent"].to_i.zero? && result["failed"].to_i.positive?
end

# Where the Slack posts come from after a ship: the cycle's prod verify, else by hand.
def announce_hint(slug)
  "  Slack posts: `bin/release cycle` posts this release once its prod verify is green; " \
    "after a ship run on its own: #{RELEASE_SELF_CMD} announce #{slug} --post"
end

# The announce, for the subcommand and the cycle. +repos+ and +verdicts+ are what
# the caller already read (the cycle's prod verify); nil reads them. Answers the
# hub's result hash ({ "line", "sent", "failed", "posts" }); NEVER raises.
def announce_release(slug, post:, repos: nil, verdicts: nil, deps: ReleaseCycleDeps.new)
  if repos.nil?
    plan = conductor("r = Release.find_by!(slug: #{slug.to_s.inspect}); " \
                     "puts({ state: r.state, repos: r.tasks.flat_map(&:release_repos).uniq }.to_json)", read_only: true)
    unless plan["state"] == "shipped"
      say("  ✗ #{slug} is #{plan['state'] || 'unknown'}, not shipped: nothing to announce")
      return { "line" => "Slack posts: 0 sent / 0 failed (#{slug} is not shipped)", "sent" => 0, "failed" => 0 }
    end
    repos = Array(plan["repos"])
  end
  verdicts ||= deps.deployed_sha_verdicts(slug)
  smoke = ReleaseAnnounce.smoke(deps.verify_targets(repos, :prod), http_status: deps.method(:http_status),
                                                                   sha_verdicts: verdicts)
  ReleaseAnnounce.smoke_lines(smoke).each { |line| say(line) }
  step("#{post ? 'post' : 'preview (read-only)'}: Release::Conductor.announce_release")
  result = conductor(ReleaseAnnounce.ruby(slug, smoke, dry_run: !post), read_only: !post)
  ReleaseAnnounce.result_lines(result).each { |line| say(line) }
  result
rescue SystemExit, StandardError => e
  line = "Slack posts: 0 sent / 1 failed (#{e.message.to_s.lines.first.to_s.strip[0, 200]})"
  say("  ⚠ Slack announce for #{slug} did not complete; the ship stands. #{line}")
  say("  re-run with: #{RELEASE_SELF_CMD} announce #{slug} --post")
  { "line" => line, "sent" => 0, "failed" => 1 }
end

# --- bin/release cycle (bin/lib/release_cycle.rb) ----------------------------------
# The whole release as one resumable command: prepare → QA verify → ship (--mode
# cleared) → prod verify → archive. The state machine is ReleaseCycle::Runner, pure
# and unit-tested with fake steps; this is its live wiring: one board read for the
# stage, the claims and the ETA; each act as a `bin/release <step>` child with the
# lane's credentials; and `curl` for the URLs.
class ReleaseCycleDeps
  MINT_DEADLINE = 120
  ADMIN_PROFILE_DEADLINE = 30
  # Lines of a step's output kept for classifying its failure.
  TAIL_LINES = 400

  def initialize(wait_for_1password: nil)
    @wait = wait_for_1password
  end

  def now = Time.now

  # The session the release claim is keyed by: ReleaseClaimCli#session_id's rule.
  def session_id
    explicit = ENV["RELEASE_CONDUCTOR_CLAIM_SESSION"].to_s.strip
    explicit.empty? ? SessionIdentity.id(ENV).to_s : explicit
  end

  # ONE read-only board call: the active release (state, repos, gauntlet), the last
  # shipped one and how many tasks the archive owes, and the DevOps estimate; then
  # every conductor claim on the active release and the forming sentinel, over the
  # claim API (claim_holders). nil when either is unreadable.
  def snapshot
    forming = forming_slug
    ruby = <<~RUBY.lines.map(&:strip).join(" ")
      r = #{rel_current}; l = #{rel_last_shipped};
      repos = ->(rel) { rel ? rel.tasks.flat_map(&:release_repos).uniq : [] };
      turf = repos.call(r) & #{Release::DevnetGauntlet::REPOS.inspect};
      g = r && r.release_events.where(step: '#{Release::DevnetGauntlet::STEP}', status: %w[completed failed]).order(:occurred_at, :id).last;
      est = begin; e = r && Release::Flow.estimate_for(r, default: Release::Flow.recent); e && { eta: e.eta.utc.iso8601, remaining: e.remaining, phase: e.phase }; rescue StandardError; nil; end;
      puts({ current: (r && { slug: r.slug, state: r.state, repos: repos.call(r), gauntlet_required: turf.any?, gauntlet_status: g&.status,
                              gauntlet: g&.slice('occurred_at', 'actor', 'metadata', 'status'), qa_shas: (r.metadata['qa_shas'] || {}) }),
             last_shipped: (l && { slug: l.slug, repos: repos.call(l) }),
             archivable: Release::Conductor.archivable_completed_slugs.size,
             estimate: est }.to_json)
    RUBY
    board = conductor(ruby, read_only: true)
    holders = claim_holders([board.dig("current", "slug"), forming].compact)
    return nil if holders == :unreadable

    board.merge("holders" => holders)
  rescue SystemExit, StandardError => e
    warn("  board read failed: #{e.message}")
    nil
  end

  # Every conductor claim on these slugs, both roles, read over the claim API the way
  # `release-claim status` reads it. :unreadable when any read failed: a lane the
  # cycle cannot see is not a free lane.
  def claim_holders(slugs)
    cli = ReleaseClaimCli.new(out: StringIO.new, err: StringIO.new)
    found = slugs.product(ReleaseClaimCli::ROLES).map { |slug, role| cli.holder(slug, role) }
    return :unreadable if found.include?(:unreadable)

    found.compact
  end

  def verify_targets(repos, target)
    ReleaseCycle.verify_targets(repos, target, app_repos: RELEASE_REPOS.fetch("apps", {}) || {},
                                               qa_environments: QA_ENVIRONMENTS, hub: APP)
  end

  # Prod verify's SHA leg: for each app the release DEPLOYS (a prod_deploy strategy,
  # Release::ShipSequence.deploy_target?, as the URL check and the ship read it; a
  # turf-vault group has none), does production run the SHA the release
  # shipped? That SHA is release.metadata["shipped_shas"] (what the ship pushed: a
  # candidate-gem re-pin commit is newer than qa_shas), else qa_shas.
  # [{ "repo", "sha", "ok", "reason" }], or nil when the release cannot be read.
  # The answer is deploy_live_verdict(post_ship: true): per strategy, the Heroku
  # release history, the deploy workflow's run, or the static marker, plus /up and
  # origin/main. All READS. The workflow-run read is `gh run list`, run under a
  # freshly minted AGENT GitHub token (the cycle's own lane, never whatever `gh`
  # login the shell holds); nothing prints a credential.
  def deployed_sha_verdicts(slug)
    plan = conductor("r = Release.find_by!(slug: #{slug.to_s.inspect}); " \
                     "puts({ repos: Release::Conductor.repo_plan(r), qa_shas: (r.metadata['qa_shas'] || {}), " \
                     "shipped_shas: (r.metadata['shipped_shas'] || {}) }.to_json)",
                     read_only: true)
    return nil unless plan.is_a?(Hash)

    apps = Array(plan["repos"]).select do |g|
      g.is_a?(Hash) && g["kind"] == "app" && Release::ShipSequence.deploy_target?(g["prod_deploy"])
    end
    with_agent_gh_token do
      ReleaseCycle.sha_verdicts(Release::ShipSequence.ordered_app_groups(apps), plan["qa_shas"],
                                shipped_shas: plan["shipped_shas"],
                                live: ->(group, sha) { deploy_live_verdict(group, sha, post_ship: true) })
    end
  rescue SystemExit, StandardError => e
    warn("  deployed-SHA read failed: #{e.message}")
    nil
  end

  def pause(seconds) = sleep(seconds)

  # After a green prod verify: post the release on Slack (announce_release), with
  # the repos and SHA verdicts prod verify already read. Answers the Exit Seam line.
  def announce(slug, repos:, verdicts:)
    announce_release(slug, post: true, repos: repos, verdicts: verdicts, deps: self)["line"].to_s
  end

  # The HTTP status code as a string, or nil when nothing answered.
  def http_status(url)
    out, status = Open3.capture2e("/usr/bin/curl", "-s", "-L", "--max-time", "20", "-o", "/dev/null",
                                  "-w", "%{http_code}", url)
    code = out.to_s.strip
    status.success? && !code.empty? && code != "000" ? code : nil
  end

  # Runs `bin/release <argv>` as a child on this terminal with the lane's
  # credentials, streaming its output and keeping the tail for the failure
  # classifier. [exit status, tail].
  def run_step(name, argv)
    env, minted = ReleaseCycle.step_env(name, mint: method(:mint), admin_token: method(:admin_token))
    unless minted
      lane = name == "ship" ? :deployer : :agent
      if @wait.nil?
        msg = "✗ could not mint the #{name == 'ship' ? 'DEPLOYER' : 'agent'} GitHub token for #{name}: " \
              "#{OpVaults.diagnose(lane)}\n  (pass --wait-for-1password if 1Password is hanging). Nothing ran."
        puts(msg)
        return [ReleaseCycle::CREDENTIAL_MISSING, msg]
      end
      puts("  ⚠ no GitHub token minted for #{name}; running it with gh's own login and --wait-for-1password")
    end
    # No Heroku token here: the snapshot's board op ran ensure_heroku_token!, which
    # exported HEROKU_API_KEY into this process, and every child inherits it.
    stream_child(env, argv)
  end

  # `bin/release preflight` as a child under the SHIP's credentials (the deployer
  # App), so its GitHub read check judges the identity the ship and its containment
  # check run as. The exit status.
  def ship_identity_preflight(argv)
    run_step("ship", argv).first
  end

  # The cycle's ONE result summary (ReleaseCycle.result_summary), kept where the next
  # session can read it: <results dir>/<release>.json, and one line appended to
  # results.jsonl. The dir is RELEASE_RESULTS_DIR, else ~/.release-results.
  # Best-effort: a write that fails warns and the release stands.
  def record_result(summary)
    dir = release_results_dir
    FileUtils.mkdir_p(dir)
    name = summary["release"].to_s.empty? ? "no-release-#{Time.now.utc.strftime('%Y%m%dT%H%M%SZ')}" : summary["release"]
    File.write(File.join(dir, "#{name.gsub(/[^A-Za-z0-9._-]/, '_')}.json"), "#{JSON.pretty_generate(summary)}\n")
    File.open(File.join(dir, "results.jsonl"), "a") { |f| f.puts(JSON.generate(summary.merge("at" => Time.now.utc.iso8601))) }
  rescue StandardError => e
    warn("  ⚠ release result not written (#{e.class}: #{e.message})")
  end

  private

  # Runs the block with the agent lane's env (ReleaseCycle.step_env, as prepare
  # gets it: a fresh GH_TOKEN, GH_APP_ITEM and the admin-only secrets unset) in
  # THIS process, restoring every key after. A failed mint leaves GH_TOKEN unset
  # (gh's own login), and says so; the read then fails closed if gh cannot answer.
  def with_agent_gh_token
    env, minted = ReleaseCycle.step_env("prepare", mint: method(:mint))
    warn("  ⚠ no agent GitHub token minted for the deployed-SHA read; gh uses its own login") unless minted
    saved = env.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    env.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    yield
  ensure
    saved&.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  def mint(identity, env)
    out, _err, status = BoundedCommand.capture3(env, File.join(__dir__, "gh-token"), "--identity", identity,
                                                deadline: MINT_DEADLINE, in: File::NULL)
    status&.success? ? out.to_s.strip : ""
  rescue StandardError
    ""
  end

  # The admin 1Password token, as `source ~/.zprofile.admin` would export it. The
  # value goes into the ship child's env only and is never printed.
  def admin_token
    path = OpVaults.profile_path(:deployer)
    return "" unless path && File.exist?(path)

    script = "source #{Shellwords.escape(path)} >/dev/null 2>&1; printf %s \"$OP_ADMIN_SERVICE_ACCOUNT_TOKEN\""
    out, _err, status = BoundedCommand.capture3({}, "/bin/zsh", "-c", script, deadline: ADMIN_PROFILE_DEADLINE, in: File::NULL)
    status&.success? ? out.to_s : ""
  rescue StandardError
    ""
  end

  def stream_child(env, argv)
    reader, writer = IO.pipe
    pid = Process.spawn(env, RbConfig.ruby, File.expand_path(__FILE__), *argv, in: :in, out: writer, err: writer)
    writer.close
    tail = []
    buffer = +""
    begin
      while (chunk = reader.readpartial(4096))
        $stdout.write(chunk)
        $stdout.flush
        buffer << chunk
        *lines, buffer = buffer.split("\n", -1)
        tail.concat(lines)
        tail.shift(tail.size - TAIL_LINES) if tail.size > TAIL_LINES
      end
    rescue EOFError
      nil
    end
    tail << buffer unless buffer.empty?
    _, status = Process.wait2(pid)
    [status.exitstatus || (128 + status.termsig.to_i), tail.join("\n")]
  rescue Interrupt
    Process.wait2(pid) if pid
    raise
  ensure
    reader&.close unless reader&.closed?
  end
end

def release_results_dir
  explicit = ENV["RELEASE_RESULTS_DIR"].to_s.strip
  explicit.empty? ? File.join(Dir.home, ".release-results") : explicit
end

# `caffeinate -is -w <this pid>`: the Mac stays awake exactly as long as the cycle
# runs. Never under the test suite, a dry run, or a machine without it.
def keep_awake!
  return if DRY || ENV["RAILS_ENV"] == "test"

  bin = "/usr/bin/caffeinate"
  return unless File.executable?(bin)

  Process.detach(Process.spawn(bin, "-is", "-w", Process.pid.to_s, out: File::NULL, err: File::NULL))
rescue SystemCallError
  nil
end

def cycle
  clearance = opt_value("--clearance")
  extra = hub_train? ? [] : ["--train", TRAIN.to_s]
  extra << "--local" unless PROD
  if DRY
    say("bin/release cycle --dry-run: runs, from the board's current stage, `bin/release prepare` → QA verify " \
        "(each QA app /up and / answer 200) → `bin/release ship --mode cleared --clearance …` → prod verify " \
        "(/up and / answer 200, each app runs its frozen SHA) → the Slack posts (`bin/release announce --post`) → " \
        "`bin/release archive`. A dry run starts none of them; preview each act with its own --dry-run.")
    return 0
  end
  keep_awake!
  ReleaseCycle::Runner.new(clearance: clearance, deps: ReleaseCycleDeps.new(wait_for_1password: WAIT_FOR_1PASSWORD),
                           assume_yes: ASSUME_YES, wait_for_1password: WAIT_FOR_1PASSWORD, extra_args: extra).run
end

# `bin/release qa-on-merge <slug>` (bin/lib/qa_on_merge.rb): started by bin/pr-review
# in the background right after a reviewed merge into `accepted`. When the trigger is
# on and no release is active, it runs `bin/release prepare --task <slug> --yes` as a
# child with the agent lane's credentials (ReleaseCycleDeps#run_step, as the cycle
# runs prepare), so the task reaches QA without waiting for a batch. It never ships.
# Exits 0 on a skip; otherwise prepare's own exit status.
def qa_on_merge(slug)
  enabled = QaOnMerge.enabled?
  active = enabled && !DRY ? active_release_slug : nil
  verdict, detail = QaOnMerge.decide(slug: slug, enabled: enabled, active: active)
  if verdict == :skip
    say("qa-on-merge: not starting a QA release — #{detail}")
    return 0
  end

  argv = detail + (hub_train? ? [] : ["--train", TRAIN.to_s]) + (PROD ? [] : ["--local"])
  say("qa-on-merge: no release is active — starting a QA release for #{slug}: bin/release #{argv.join(' ')} " \
      "(it stops at QA; production still takes Alex McRitchie's clearance)")
  return 0 if DRY

  status, = ReleaseCycleDeps.new.run_step("prepare", argv)
  status
end

# The active release's slug, "" when none, nil when the board cannot be read (an
# unread board is not a free lane: qa-on-merge then skips).
def active_release_slug
  read = conductor("r = #{rel_current}; puts({ slug: r&.slug }.to_json)", read_only: true)
  read.is_a?(Hash) ? read["slug"].to_s : "unknown (the board could not be read)"
rescue SystemExit, StandardError
  "unknown (the board could not be read)"
end

# prepare's outcome as the process exit status: a NOT-green QA exits
# Release::Cli::PREPARE_QA_NOT_GREEN_EXIT, anything else returns normally (exit 0).
# Outside prepare on purpose: an exit inside it would land in prepare's own
# `rescue SystemExit`, which reports an ABORT.
def exit_after_prepare(outcome)
  status = Release::Cli.prepare_exit_status(outcome)
  exit(status) unless status.zero?
end

# Guarded so the file can be `require`d (helper coverage) without dispatching.
if __FILE__ == $PROGRAM_NAME
  # BEFORE the dispatcher, always. Every mutation this CLI can perform is reached
  # through the `case` below, so this is the one line that has to run first: it
  # answers `--help` from any position and REFUSES an argument no subcommand
  # accounts for, instead of shifting the subcommand and letting the flag fall on
  # the floor. Unknown subcommands still fall through to the `else`.
  guard_argv!
  refuse_bad_train!
  abort!(WAIT_FOR_1PASSWORD_ERROR) if WAIT_FOR_1PASSWORD_ERROR
  # `cycle` carries the flag to its own prepare and ship children instead.
  exit(supervise_for_1password!(ARGV.first)) if WAIT_FOR_1PASSWORD && ARGV.first != "cycle"
  $release_started_at = Time.now if %w[prepare ship archive].include?(ARGV.first)
  # A long run starts with GitHub tokens that cannot expire mid-run: bin/secret
  # prewarm mints any with under 45 minutes left (docs/agents/modules/secret-cache.md).
  # Never fatal; a failure prints the contingency and the run goes on. Not under
  # the test suite, which must never reach a real mint.
  if %w[prepare ship].include?(ARGV.first) && ENV["RAILS_ENV"] != "test"
    # Bounded like every other child: the prewarm reads 1Password, and a hung
    # `op` must cost this run a minute, not the run.
    begin
      BoundedCommand.run(nil, [File.join(__dir__, "secret"), "prewarm"], deadline: SECRET_PREWARM_DEADLINE,
                                                                        pgroup: true, stream: $stderr,
                                                                        err: [:child, :out], in: File::NULL)
    rescue SystemCallError
      nil
    end
  end
  # The act's name rides on its step_timings ReleaseEvent (record_step_timings_event).
  $release_act = ARGV.first
  case ARGV.shift
  when "init"    then init
  when "merge"   then merge
  # The step's moment card prints after prepare's own output on every way out
  # (a return, an abort); DreamBank.after_moment never raises in prepare's place.
  when "prepare"  then exit_after_prepare(DreamBank.after_moment(sop: "qa-release", step: "prepare") { prepare })
  when "refreeze" then exit_after_prepare(DreamBank.after_moment(sop: "qa-release", step: "prepare") { refreeze })
  when "preflight" then preflight
  when "eject"    then eject
  when "ship"     then ship
  when "finalize" then finalize(Release::Cli.positional_slugs(ARGV).first)
  when "reseal"   then reseal(Release::Cli.positional_slugs(ARGV).first)
  when "rollback" then rollback(Release::Cli.positional_slugs(ARGV).first)
  when "status"   then status
  when "archive"  then archive
  when "retro"    then retro
  when "notes"    then notes
  when "announce" then announce
  when "drop-lock-only" then drop_lock_only
  when "cycle"    then exit(cycle)
  when "qa-on-merge" then exit(qa_on_merge(Release::Cli.positional_slugs(ARGV).first))
  else
    # The usage string moved to Release::Cli::USAGE so the guard's per-subcommand
    # help and this fall-through print the SAME text from one place.
    warn Release::Cli::USAGE
    exit 1
  end
end
