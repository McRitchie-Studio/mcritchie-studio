# G4 Ship — the frozen-SHA production gate

## Status: Active

G4 Ship is the fourth and final branded testing gate: the **release-grain**
record (GateRun key `g4_ship`, subject = the release slug) that the **frozen
ship SHA was certified and deployed to production**. It is produced by Steffon's
`production-deploy` act — `bin/release ship` opens it at the ship gate and
closes it after the post-ship smoke seal.

The gates in order: [DoR](dor.md) → [G2 Review](g2-review.md) →
[G3 Candidate](g3-candidate.md) → **G4 Ship** (this doc).

## What this gate verifies

Before the window opens, the ship's decision snapshot also refuses a release that
carries turf-monster or turf-vault work unless the NEWEST `devnet_gauntlet` event on
the release is completed and its `metadata.shas` match the Turf SHAs being shipped: a
green Turf contest-rehearsal on QA, run and recorded automatically by `bin/release
prepare` (`Release::DevnetGauntlet.covers?`; waived only by
`--skip-devnet-gauntlet "<Alex McRitchie's words>"`).

The gate window spans the whole irreversible half of the ship:

- **The frozen-SHA test gate** (`ship_test_gate` SOPs) — **GitHub CI's settled
  verdict for the repo's QA-frozen SHA's TREE** is read BEFORE ship authority and
  before any push, so "shipped" can never mean "untested". Nothing runs on the
  conductor's machine: the frozen SHA is resolved through the **same credit-or-poll
  read G3 runs on the release tip** (`resolve_release_ci_verdict`) — its own run,
  polled to a conclusion, or a same-SHA / same-tree green credited from the
  accepted head — and **only green ships** (fail-closed). The registry `test_cmd`
  is the gate's SWITCH and names the suite CI ran; it is recorded on the SOP beside
  the verdict's source, never executed. CI's run covers the repo's full suite
  INCLUDING the browser `test:system` lane. See
  [The tree-verdict read](#the-tree-verdict-read-one-tree-one-verdict) below.
- **Ship authority** — the explicit production confirm, after the gate and
  before any deploy.
- **The final gem publish** — under the default flow, `prepare` already published
  each gem member's `x.y.z` and every consumer locks it, so the ship finds it live and
  publishes nothing; it also refuses a tree locking a published version past a gem's
  `main` that this release does not ship, or a `burned-v<x.y.z>` one. Under the
  `RELEASE_GEM_FLOW=candidate` rollback, the ship builds `x.y.z` from its frozen SHA
  and pushes it only when its contents equal the release candidate QA ran. See
  [The final gem publish and the re-lock read](#the-final-gem-publish-and-the-re-lock-read).
- **The re-lock read** (candidate rollback only: a second `ship_test_gate` SOP per
  re-locked consumer that has a registry `test_cmd`) — GitHub CI's settled verdict for
  the commit that moves a consumer's lock from the candidate to the final, read before
  the first deploy. turf-monster has one too: it registers `test_cmd`, and a green
  read of its re-lock commit is what lets its `bin/deploy` skip its local suite
  (`--ci-verified=<sha>`). Under the default flow there is no re-lock commit, and a
  green read of the frozen SHA plays that part.
- **The prerelease backstop** — the lock at every SHA about to deploy is read, and
  a prerelease of a registered gem refuses the ship.
- **The prod deploys** (`deploy:<repo>` SOPs) — per-app `git push` to Heroku
  or the repo's own `bin/deploy`, each with its `/up` hard-gate.
- **Post-deploy hooks** — each member's `devops.post_deploy_cmd` against
  PRODUCTION; a non-zero exit aborts before the ship record. Duplicate
  commands fold to one run **only on the same app**, and only across the
  interchangeable `rake`/`bin/rails` runner spellings — the rest of the command
  is compared verbatim.
  The app is the repo's `production_app` in `config/qa_environments.yml`, or
  else the Heroku app its `prod_deploy` names (cyvasse, dads-app, the six showcase apps); if neither names one,
  ship aborts.
- **The smoke seal** (`prod_smoke_seal` SOP) — the read-only `@qa-readonly`
  suite against prod. A SEAL, not a blocker: its verdict rides the gate
  (`metadata.seal: green|red|unsealed`) but a red seal never flips the gate's
  success and never aborts the ship — the deploy already landed; the operator
  stays the gate on rollback.
  - **It retries once through the boot window.** The seal fires seconds after
    the deploy, so a smoke can land mid dyno boot/restart and fail against a
    HEALTHY prod (rel-20260720-c06235 red-sealed on `GET /tasks`; a re-run
    minutes later sealed 5/5 green). On a first failure the seal now waits
    **30s** and re-runs the suite **exactly once**. A first-attempt pass never
    waits — the happy path is unchanged.
  - **Reading the verdict.** A green seal whose summary says *"retried once
    after 30s boot-window wait"* passed on the second attempt — prod is fine,
    the first run caught the boot window. A **red seal now means the failure
    PERSISTED through the retry**: a confirmed failure, not a timing blip, so
    treat it with more weight than before. The seal's contract is otherwise
    unchanged — still non-blocking, still never auto-rolls-back.
  - **It reaches Slack.** The hub's smoke verdict in #mcritchie-studio
    (`bin/release announce`, after the cycle's prod verify) reads the recorded
    seal: a red seal turns that verdict red and @-mentions Alex McRitchie
    ([`production-deploy`](../../agents/steffon/sops/production-deploy.md),
    "Tell the release on Slack").
- **It runs the SHIPPED tree's specs.** The seal runs `bin/prod-smoke` from
  the hub's ship workspace (`mcritchie-studio/.worktrees/_ship`), pinned at
  the frozen ship SHA under the ship-workspace lock, and never from the
  primary. rel-20260925-3b1f5c sealed a false red because the seal ran the
  primary's PRE-ship specs against the new prod. The workspace gets its node
  deps from `npm ci`, re-run whenever the shipped `package-lock.json` differs
  from the one last installed (so a Playwright bump never runs on stale deps),
  and bounded at 600s so a hung install cannot stall the ship. The `npm ci`
  deletes `node_modules/.studio-engine`, which the shipped `playwright.config.js`
  loads, so the seal relinks it (`bin/rails node_tooling:link`) before the smoke.
- **Unsealed is not red.** When the shipped specs cannot run (the pin fails,
  the SHA does not match, `bin/prod-smoke` or playwright is missing, the deps
  do not match the shipped lockfile, `npm ci` times out, the Node tooling cannot be linked, or the script cannot
  execute), the seal records **unsealed**: no seal is written,
  the `prod_smoke` event is `completed` with `metadata.seal: "unsealed"` and
  the message `unsealed: could not run the shipped specs — <reason>`, and no
  rollback prints. It is never `failed`, so the board and the duration readers
  do not count it as a failure. A red seal means the shipped specs RAN and
  failed.
- **Re-seal a shipped release** with `bin/release reseal <release-slug>`
  (`--dry-run` to preview). It pins the ship workspace at that release's
  frozen hub SHA, runs its specs against prod, and overwrites the recorded
  seal; the summary says it was re-sealed, and names the later release when
  prod has since moved on. A green or red re-seal also re-stamps the G4 gate's
  `metadata.seal` (with `resealed_at`), so the /deployments G4 column matches; an
  unsealed re-seal leaves both seals as they were. It deploys nothing and flips
  no task.

## The tree-verdict read (one tree, one verdict)

**One tree earns one verdict** (devops-v3 §5): L0–L3 run once, on the PR's tree,
in CI; every later gate READS that verdict. G3 and G4 do not run suites, and G4
no longer consults G3's record either — the self-skip against
`release.metadata["qa_gates"]` (`Release::ShipSequence.ship_gate_skip?`) went
with the local suite it used to spare. The frozen ship SHA is resolved through
the **same path G3 runs on the release tip** (`resolve_release_ci_verdict`,
`bin/release.rb`), in order:

1. **Same-SHA credit** — the frozen SHA IS the accepted head (a fast-forward
   promote) and its completed greens cover every pending duplicate by check name
   (`ci_credit_verdict` → `CiStatus.credit_for_sha`).
2. **Same-TREE credit** — the frozen SHA is a batch-PR merge commit whose tree
   equals the accepted head's (`tree_identical_promote`), and the accepted
   head's own run is green — or still in flight, in which case the gate waits on
   it inside the poll bound (`tree_identical_ci_outcome`).
3. **Its own run** — otherwise the frozen SHA's own run is polled until it
   settles, re-asking for credit 1 or 2 on each held read (`credit_on_poll`; an
   identical tree on a PR head also counts), up to `RELEASE_CI_POLL_TIMEOUT` (default ~1200s, re-read every
   `RELEASE_CI_POLL_INTERVAL`, default 15s). Red and unreadable return at once.

The gate classifies what it read (`Release::ShipSequence.ship_gate_kind`,
unit-tested) and records a `ship_test_gate` SOP naming the **source** of the
verdict — `GitHub CI GREEN @ <sha> — credited — tree-identical promote — accepted
head <sha> … shares tree <tree> …`, or `… — the SHA's own run, polled to a settled
conclusion` — plus the registry command CI ran. Exactly two kinds pass:

| Kind | What was read | G4 result |
|------|---------------|-----------|
| `green` | The frozen SHA's own run concluded green. | **PASS** — the SOP names the own run. |
| `credited` | A same-SHA or same-tree green vouched for the frozen tree. | **PASS** — the SOP names the credit (both SHAs and the shared tree). |
| `red` | A check failed or was cancelled. | **ABORT** — a broken frozen commit: read the failing check, fix on `release`, re-run `bin/release ship`. |
| `unreadable` | The API refused the read (401/403). | **ABORT at once** — a token fault polling cannot heal; the abort prints the credential remedy. Never polled. |
| `diverged` | The frozen tree shares neither SHA nor tree with the accepted head (a consumer lock-bump commit; `accepted` moved on), AND its own run gave no green within the bound. | **ABORT** — names both halves: why no credit applied, and what the own run read. |
| `held` | `pending` / `none` / `unverified` past the poll bound (a just-pushed re-pin still building). | **ABORT** — let CI conclude on the frozen SHA (or widen the bound), re-run `bin/release ship`. |

Every non-pass row records a **failed** SOP and aborts BEFORE ship authority,
before any push, leaving origin untouched. G3's record cannot talk a red or held
read past the gate: a green `qa_gates` row beside a red frozen SHA still aborts
(`test_ship_test_gate_ignores_the_g3_record_and_reads_ci_for_the_frozen_tree`).

**It fetches nothing.** The read uses whatever `origin/accepted` the last fetch
left, because the ship path touches no ref before ship authority. A stale
accepted ref can only decline a credit (the SHA's own run is the fallback) or
credit an OLDER accepted head whose tree is identical — and a green for
identical content is a verdict for this tree, which is the whole rule.

A repo with **no registry `test_cmd` self-gates** at its own deploy and is
skipped with its own step note. turf-monster no longer does: it registers CI's
`test` job and is read like the hub, and only a green read for the exact SHA it
deploys passes its declared `prod_deploy.ci_verified_arg` to `bin/deploy`, which then
skips re-running that suite. A red read stops the gate and is recorded as `ci_red`
(run id, jobs, specs); only the named infra cause, the RubyGems CDN race, earns one
re-run, recorded as `ci_infra_rerun`. The rule is in
[`production-deploy`](../../agents/steffon/sops/production-deploy.md#the-frozen-sha-test-gate-is-a-read);
the re-run rides the CI reads' refreshed GitHub token, so a sweep
that outlived its ambient token still spends it. **Do not blank `test_cmd` to get past a red
gate** — a blank reads as "self-gates" and skips the READ, which silently disarms
the last gate before production; the supported override is
[`--skip-test-gate`](#overriding-a-ship-gate-you-believe-is-a-false-negative).

## Where the verdict comes from

**GitHub CI**, for the frozen ship SHA's tree — the credit-or-poll resolution
above, the same one G3 ran on the release tip minutes or hours earlier. Nothing
runs on this machine; the verdict comes off the laptop.

**Which checks count.** Every check-run on the SHA, except one `CiStatus.for_sha`
can PROVE was triggered by a `schedule` event: its `check_suite.id` matches a
workflow run for that exact SHA whose `event` is `schedule`. A nightly report on
`main`'s head (UI Budget, r2-backup) tests production, not the commit, so it never
holds a ship. An unprovable run (the workflow-runs read failed, no suite id, no
match, mixed events) still counts, and the verdict names what it left out under
`ignored:` (task `ui-budget-report-never-gates`).

> **Deleted, in order:** the suite in the repo's isolated gate workspace
> (`Release::GateWorkspace`, role `gate`) — demoted at DevOps v2 Phase 3, deleted
> in Phase 4; then the single un-polled `ci_verdict` read and the self-skip against
> G3's record (`ship_gate_skip?` / `auditor_red?`) — replaced by the tree-verdict
> read above (devops-v3 piece 2b-ii). The `GateWorkspace` primitive lives on under
> role `ship` for the gem build, the consumer lock bump / re-pin, and a
> `repo_script` satellite's own pre-prod deploy suite — never for a gate.

## Where the DEPLOY runs — the ship has its own checkout too

The gate moved off the primary before the ship did, and for a while the deploy
still fast-forwarded the primary's `main`, re-pinned Gemfiles there, and ran the
satellites' `bin/deploy` there — so **ship's preflight refused a dirty primary**.
That refusal **aborted a production ship after the gems had already published**,
because a concurrent feature session had staged work in the primary. Since
2026-07-12 the deploy owns its own tree, and the question "what does the deploy
actually need a checkout FOR?" has a two-line answer:

| Step | Needs a working tree? | Where it runs now |
|------|----------------------|-------------------|
| advance `main` → frozen SHA | **no** | `git push origin <frozen>:refs/heads/main` — a ref push out of the shared object store |
| `github_actions` deploy (the hub) | **no** | `gh workflow run <prod-deploy workflow> -f sha=<frozen>` — Actions does the Heroku push and the `/up` smoke |
| `git_push_heroku` deploy (mcritchie-industries, cyvasse, dads-app, prisoners-dilemma, weekly-lock, rantly, portfolio, 10and5, search-position; rolio) | **no** | `git push <remote> <frozen>:refs/heads/main` — ships the frozen SHA *by value* |
| `repo_script` deploy (turf-monster) | **yes** (its `bin/deploy` hashes the IDL, pushes, and runs the repo's suite unless the ship passed `--ci-verified=<sha>` for a green CI read) | the **ship workspace**: `<repo>/.worktrees/_ship`, detached at the frozen SHA, own lock, own test DB (`<app>_ship_test`) |
| `static_cloudflare` deploy (none yet; an app after its cutover) | **yes** (`bin/static-build` renders the app at the frozen SHA) | the **ship workspace**, bundle checked, no test DB; then the R2 upload and the `/up` + `static-release.json` smoke ([`../static-cloudflare.md`](../static-cloudflare.md)) |
| consumer re-lock commit (candidate rollback only: candidate → final, normally `Gemfile.lock` alone; a candidate floor or a branch ref on the line → `~> x.y`) | **yes** (`bundle lock` writes `Gemfile.lock`) | the ship workspace, pushed as `HEAD:refs/heads/release` |
| final gem artifact build | **yes** (`gem build` packages what is on disk) | the gem's **primary**, detached at the tip — the one residual (see below). Under the default flow that build runs at `prepare` and the ship builds nothing; under the candidate rollback the ship builds the final there, and the candidate builds at prepare in the gem's ship workspace |

Ref pushes keep every safety property of the old fast-forward: git refuses a
**non-fast-forward** ref update without `--force` (which the ship never passes),
so a diverged `main` still **fails closed**; and they are idempotent, so a re-run
of a partial ship no-ops. Nothing is mutated before ship authority at all now — a
red gate or a declined confirm leaves the machine exactly as it found it.

**A refused `main` push does NOT mean `main` diverged** — and until 2026-08-29
the ship said it did. `push_frozen_main` ran `git push` without capturing its
output and then asserted the only cause it knew: *"origin/main has diverged from
the frozen SHA (someone pushed to main) — reconcile main, re-run `bin/release
prepare` to re-freeze."* Measured twice that day on a real ship, the true cause
was `remote: Invalid username or token`, three lines above in git's own output;
`main` was strictly **behind** `release` and a dry-run fast-forward succeeded. A
confident, specific, wrong diagnosis whose prescribed remedy — reconciling a
branch that needed nothing and re-freezing a good freeze — was pure waste.

The push output is now captured, echoed, and CLASSIFIED, the same way
`advance_accepted` already classified a refused `accepted` push:

| Outcome | What git said | What you do |
|---|---|---|
| **NETWORK** | `Could not resolve host`, `getaddrinfo`, `no such host`, a timeout, a refused connection. Checked first: a credential helper that cannot reach its host also leaves `could not read Username`. | Restore the network, then re-run `bin/release ship`; it resumes. No token needs refreshing and nothing needs reconciling. |
| **AUTH** | `Invalid username or token`, `Authentication failed`, `could not read Username`, `Permission denied (publickey)`, a 401/403 | `source ~/.zprofile.admin` and `export GH_APP_ITEM=github.mcritchie-admin` BEFORE the push — the ship pushes as the **deployer**, whose credential lives in `studio-agents-admin`, and it is never cached, so those two lines are the whole fix. Then re-run `bin/release ship`; it resumes. **Do NOT re-run `prepare`** — the freeze is still good. |
| **DIVERGED** | `non-fast-forward`, `[rejected] … (fetch first)`, `Updates were rejected because…` | Reconcile `main`, re-freeze with `bin/release prepare --task <an assembled member of the release> --yes` (a plain `prepare` also sweeps every `reviewed` task), then re-run `bin/release ship`. |
| **UNRECOGNISED** | anything else | Read git's output above before acting — **both** standard remedies may be the wrong errand. The ship says so rather than guessing. |

`error: failed to push some refs to …` appears in **both** failures, so it is
never the discriminator. Nothing forces in any case.

The ship mints a fresh **deployer** token before each `main` push (`mint_push_token`).
The push itself authenticates through `gh-app-git-credential`, which reads `GH_APP_ITEM`
and mints its own token; the pre-minted one rides the push as `GH_TOKEN`, which only the
fallback helper (`gh auth git-credential`) reads. A failed mint is retried once after 5
seconds; a second failure aborts before the push with the mint's own error. `bin/gh-token`
carries `op`'s last stderr line in that error (`op said: …`, scrubbed and capped), so
1Password unreachable over DNS is classified NETWORK. Any other mint failure reads MINT:
act on what the error names; `source ~/.zprofile.admin` is the remedy only when it says
the vault could not be read on credentials.

**A dirty app primary no longer blocks a ship.** The preflight prints a NOTE plus
a rescue (commit the stranded work to a labeled `rescue/<repo>-<timestamp>`
branch — never `git stash`, never discard: it may be a live session's work) and
deploys anyway.

### Resuming a PARTIAL ship (the re-pin is idempotent by identity)

A ship aborts on the first failure, and the re-run resumes: published gems skip,
ref pushes no-op, and **the auto-re-pin is idempotent**. That last one is not free,
and it used to be a **wedge**:

Auto-re-pin mints a NEW commit on top of the frozen SHA and advances the ship SHA
to it — but `qa_shas` still holds the **original** frozen SHA and nothing ever
rewrites it. So a ship that published the gems, pushed the re-pin, and *then* died
left `origin/release = repin₁` while `qa_shas = frozen`. The retry re-derived its
SHA from `qa_shas`, saw the frozen tree's Gemfile still branch-ref'd, decided a
re-pin was needed — and then read **its own re-pin commit** as un-QA'd drift:
`origin/release drifted past the QA-frozen SHA — re-run bin/release prepare`. After
the gems had published. (Underneath that guard sat a second failure: the retry would
mint `repin₂`, a distinct commit with an identical tree, whose push is
non-fast-forward against `repin₁`.)

The ship now asks whether a moved `origin/release` **is the re-pin this run would
have written**, and reuses it instead of minting a rival. It qualifies on all four
or not at all (`Release::ShipSequence.resumable_repin?`, then the lock read in
`bin/release.rb#resumable_repin?`):

1. **Ancestry** — the frozen SHA is an ancestor of the head.
2. **Shape** — the diff touches **only** `Gemfile` / `Gemfile.lock`. This preserves
   the original guard's whole intent: no code reaches production un-QA'd under cover
   of a re-pin.
3. **Identity** — the head's Gemfile is **byte-identical** to what this run would
   write. Not merely "no branch refs left" — that weaker test would wave through a
   Gemfile someone pinned to the *wrong* version, and prod would build it.
4. **The lock** — the head's `Gemfile.lock` resolves every version this run locks.
   A candidate normally changes no Gemfile line, so the right Gemfile over a lock
   still on the candidate is valid to Bundler and is not this run's re-lock.

Anything else **fails closed** and aborts as drift. Refusing a resumable ship costs
a conversation; completing an unresumable one costs production.

A reused re-lock is still handed to the re-lock read: its CI verdict is read on
every run that ships it.

### The final gem publish and the re-lock read

Under the default flow `prepare` has already published `x.y.z` and every consumer
locks it ([`gem-release-flow.md`](../../system/gem-release-flow.md)). Acts 1 to 3 skip
it as live, act 5 finds nothing to re-lock, act 6 reads nothing, and the SHAs that
deploy are the ones QA gated. Before any deploy the ship also refuses a tree that locks
a published version past a gem's `main` that this release does not ship. The table
below is the full sequence a candidate release (`RELEASE_GEM_FLOW=candidate`) runs.

Under the candidate rollback, `prepare` publishes a gem's release candidate and locks
consumers to it; the ship publishes the final. The acts, in order, after ship authority:

| # | Act | Undoable? | Refuses when |
|---|---|---|---|
| 1 | Build `x.y.z` from the gem's frozen SHA; compare it with the candidate QA ran (`Release::GemCandidate.differences`: every packaged file and the dependency list, the version literal aside) | yes | any difference, no candidate, or the candidate cannot be downloaded: **nothing is published** |
| 2 | `gem push`, then tag `v<version>` | **no** | RubyGems rejects the push |
| 3 | Wait until RubyGems serves it; the served `.gem`'s SHA-256 must be the built artifact's | read | the wait runs out, or the checksum differs: **nothing is deployed** |
| 4 | Advance the gem repo's `main` | ref push | a refused push, classified as above |
| 5 | Re-lock each consumer: `bundle lock --update <gem> --conservative`, read the lock back, push one commit onto `release` (`Gemfile.lock`; plus `Gemfile` when the line held a candidate floor or a branch ref) | a commit on `release` | the lock does not resolve `x.y.z`, or `release` moved |
| 6 | Read CI's settled verdict for each re-lock commit of a consumer with a `test_cmd` | read | anything but green: **no app deploys** |
| 7 | Read the lock at every SHA about to deploy | read | a prerelease of a registered gem: **no app deploys** |
| 8 | Deploy the hub first and alone, then the satellites concurrently, each with its own smoke and rollback | | the hub fails: no satellite moves. A satellite fails: every other satellite still runs to its end, the live ones are recorded (`metadata.deployed_apps`), and the ship aborts before the seal; a re-run deploys only the unfinished apps |
| 9 | After the deploy: re-lock every live engine app the release did not carry to `x.y.z` on its `accepted`, in parallel (`relock_cardless_consumers`); each push runs that app's CI. The next full `bin/release prepare` carries each such app with no member (`Release::LockOnlyConsumers`) | a commit on `accepted` | never: best-effort, a failure warns and the ship continues |

The candidate QA ran is read from each consumer's `Gemfile.lock` at its frozen SHA
(a gem-only release: the `rc-` tag at the gem's frozen SHA), before authority; a
consumer on another version, or on a candidate of a gem the release does not carry,
refuses the ship with nothing moved. A final already live (a re-run) skips act 2 and
is compared with the candidate all the same.

**Why act 6 exists.** The re-lock commit is one commit past the SHA QA froze, and it
is what deploys. Its diff is the lock (and the Gemfile line in the floor case), and
act 1 proved the gem behind the new lock line is the gem QA ran, but the tree is
new, so it earns its own verdict: one tree, one verdict. The read costs one CI run
per consumer, about nine minutes for the hub, inside the poll window.

**Which ship may follow a candidate.** `prepare` publishes a candidate only when the
fixed-path install and the hub primary (working tree and `origin/main`) carry the
candidate flow line, because a ship without it would publish the final and deploy
the candidate lock. It stamps the release with the flow and the candidates; this
gate refuses a candidate the stamp does not name, and act 7 refuses a prerelease
lock whatever produced it.

**A red re-lock commit gets the same rule as any red.** The read waits for its
workflow run to complete. It re-runs the red once only when every failing job shows
bundler's gem-resolution error (the infra re-run); any other red is recorded as
`ci_red`. **It then refuses the ship before any deploy, with the final already
published.** The refusal says so, and names the way forward: find the cause, fix it
through a task on `accepted`, and re-run `bin/release prepare`. Never a hand re-run.
The interruption table is in
[`production-deploy.md`](../../agents/steffon/sops/production-deploy.md).

**The one residual primary dependency: gem builds.** A gem is built from its own
primary checkout, and `gem build` packages the files on disk — so a **modified
tracked file** in a gem repo would be *published* to RubyGems, where a version can
never be re-pushed. The preflight therefore still **aborts** on that (and only
that: untracked files are invisible to the gemspec's `git ls-files`), *before*
anything is published, printing the same labeled-branch rescue. Under the default
flow the build, and so this exposure, sits at `prepare`, which publishes the final.

**Operator note — ship is FAST when the tree already earned its green, and a
non-green CI HOLDS it.** The ship gate reads GitHub CI's settled verdict for the
frozen tree — near-instant when that run settled at prepare, or when the accepted
head's green credits it; a still-building run is **polled** for up to
`RELEASE_CI_POLL_TIMEOUT` (~20 min) rather than failed on the first read. The
trade: an uncertified tree (a re-pin whose CI has not concluded, a red frozen
commit) **fails the gate closed** and holds the ship until CI is green — or you
take the `--skip-test-gate` override below. An uncertified tree must not reach
production unchecked.

## Overriding a ship gate you believe is a false negative

`bin/release ship --skip-test-gate --reason "…"`

It demands a reason, **confirms** before skipping, reads no verdict, and records a
**red** `ship_test_gate` gate SOP for every gated app, each carrying the one reason — so a skipped gate is visible in the release
record forever. Use it only when the code is verified green elsewhere and the
instrument is the thing that's broken; then **fix the instrument**.

This replaces the old trick of blanking the registry's `test_cmd`/`qa_test_cmd`.
Do not do that: it **silently disarmed** this gate while printing "already green"
(see above), and it no longer works.

## Reading an interrupted ship

- **A killed ship is an interruption, not an abort.** A background kill (a harness
  timeout, a low-memory stop) lands most often in a satellite's `bin/deploy` local
  suite, before anything reaches Heroku. Confirm no ship is alive
  (`pgrep -f 'ruby .*bin/release[.]rb'`, which prints PIDs only and never a command line: no output means none; a `ps | grep` once
  matched its own wrapping shell and reported a false hold), free memory if that was the cause, and re-run
  the ship with the flags it ran with (after a cleared ship, `bin/release ship --mode
  cleared --clearance "<his words>" --yes`; a bare `--yes` is `--mode auto` and drops the
  clearance record), or `bin/release cycle --clearance "<his words>" --yes`; it resumes. Run that `pgrep` check before every merge onto
  `accepted` while a release is in flight, too: a running ship is easy to miss.
- **A local-suite red with green CI on the same frozen SHA** is usually machine
  load (a ship that ran turf's suite locally: `--skip-test-gate`, or no green read
  for that SHA). turf-monster's `bin/deploy` deletes its test log on failure, so
  compare `check-runs` for that SHA and `uptime`, then re-run at lower load.
- **No seal line is not always a dead ship.** When the hub is not a member, the
  seal prints `nothing to seal; skipped`, and a satellite-only release reaches
  production with only its own health check. Read the line above before reporting.
- **"primary left as-is (uncommitted/unpushed work)" is a guess.** It prints
  whenever `restore-primary` refuses, including for a repo it does not know.
  Measure before acting: `git status --porcelain`, then
  `git merge-base --is-ancestor HEAD origin/main`. Clean and behind means
  `git merge --ff-only origin/main`.

## Who runs it

**Steffon**, via the `production-deploy` SOP
([`../../agents/steffon/sops/production-deploy.md`](../../agents/steffon/sops/production-deploy.md))
— ship authority is granted per session by Alex McRitchie. The gate writes are
conductor-owned (actor = the ship's `--by`, defaulting to the operator's
`$USER`; source `conductor`); you never post G4 markers by hand on the happy
path.

## Procedure

From the McRitchie Studio primary checkout (never a worktree), with a
QA-green `assembled` release:

```bash
cd /Users/alex/projects/mcritchie-studio
bin/release ship --mode cleared --clearance "<Alex McRitchie's words>" --yes
```

`--mode` picks the production authority (production-deploy's mode table); a bare
`--yes` with no `--mode` is `auto`. Inside the full lane, `bin/release cycle` runs this
step for you.

The conductor records the gate for you:

1. **Open** — `g4_ship` opens as the ship gate starts (right after the
   `ship_gate started` release event; those `ship_gate` /
   `ship_authorized` ReleaseEvents STAY — they stamp the tracker's
   `confirming`/`confirmed` beats. Gates record verdicts; they never replace
   stamps).
2. **Collect** — every test scope inside the window appends an executed-SOP
   entry: `ship_test_gate` per app (the tree-verdict read, naming its source), `deploy:<repo>` per
   deploy, `prod_post_deploy` per hook, `prod_smoke_seal`.
3. **Close** —
   - **`success`** after every repo deployed, `/up` came back green, the
     post-deploy hooks passed, and the seal recorded — with
     `metadata.seal: green|red|unsealed` (a red seal alerts + prints the exact
     rollback but does not flip success; unsealed prints the re-seal command).
   - **`failed` with `metadata.aborted: true`** on any abort inside the
     window — a red frozen-SHA gate, a failed deploy or `/up` smoke, a
     post-deploy hook failure. The close never masks the abort; the
     partial-ship report still prints, and the idempotent re-run resumes
     (gems skip, ffs no-op) on attempt n+1.

## Success, failure, and attempt semantics

- One GateRun attempt per ship run that enters the window; a re-run after an
  abort opens **attempt n+1** (visible `×n` badge), a still-open attempt is
  re-entered.
- The seal is G4's **non-blocking closing beat**: seal result ∈ metadata +
  SOPs; gate success reflects the deploy train, not the seal.
- All gate writes are **best-effort** — a board blip warns and the deploy
  continues; `--dry-run` suppresses every gate write (the plan still prints).

## UI surfaces

- **/deployments table** — the **G4 Ship** column
  (`Release::DEPLOYMENT_STAGES`: Assembled | G3 Candidate | G4 Ship |
  Deployed) is **gate-backed**: latest attempt's duration, fail tint, `×n`
  retry badge.
- **Pizza tracker** — node 4 (Confirming/Confirmed) is the G4 confirm beat:
  lit by the `ship_gate` / `ship_authorized` stage stamps, not by the gate
  record. Node 1 ≈ the [G2 wave](g2-review.md); node 4 ≈ this gate's opening
  beat.
- **CLI read:** `bin/gate show release <release-slug>`.

## Related

- [`../../agents/steffon/sops/production-deploy.md`](../../agents/steffon/sops/production-deploy.md)
  — the owning SOP; run that end-to-end, this doc explains the gate it
  produces.
- [`g3-candidate.md`](g3-candidate.md) — the gate that ran the same read on the
  release tip; its `qa_gates` record is the audit trail, not an input here.
- [`../task-board-api.md`](../task-board-api.md) — the `/api/v1/gates` write
  surface.
