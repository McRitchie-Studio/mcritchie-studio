# Fast lane — the builder's entry rules in full
<!-- kind: reference -->

The entry map ([`../index.md`](../index.md), installed as `AGENTS.md`) carries the
fast lane in one table. This page is the long form: where each command runs, how
the author set is stamped, how `bin/submit` waits, and the long-form fallback. The
step-by-step build flow is [`building-sop.md`](building-sop.md); board mechanics
are [`devops-task-board.md`](devops-task-board.md). The rationale and measurements
this page no longer carries are frozen verbatim in
[`fast-lane-2026-09-25.md`](../archive/README.md).
To time one task from Alex McRitchie's prompt to production, run Mason's [`ship-clock`](../agents/mason/sops/ship-clock.md) SOP.

## DevOps Routing — read before writing ANY code

If your work will produce a code diff — a feature, a bug, or a chore, **even a
"small" one** — you are a Feature agent and you follow the cycle. There is **no
size exemption**.

### The fast lane — the DEFAULT path

Two wrappers collapse the cycle's bookends into one command each. Reach for
them first; the long form below is the fallback.

```bash
/Users/alex/projects/.agents/bin/task begin --title "Three To Five Words" \
  --repo <app> --kind <kind> \
  --shape <shape> --risk <tag> --accept "criterion" --test "[unit] ..."

cd <desk>   #   ... the worktree begin printed; build there ...

/Users/alex/projects/.agents/bin/submit <task-slug> -m "Commit message"
```

**Run the tooling from its fixed path.** `bin/install-agent-docs`, which the
production ship runs from the tree it just shipped, installs the fast-lane scripts
(and the `bin/lib/**`, `config/` and pure `app/models/` files they load) to
`/Users/alex/projects/.agents/tooling/<sha>/`, and atomically swaps the symlink
`/Users/alex/projects/.agents/bin` onto it. Nothing checks that directory out, so a
command can no longer die with `cannot load such file` because another session ran
`git checkout` in the hub primary — the cause the old desk-handoff re-exec and
hub-move diagnosis only patched, and which are now deleted. The installed scripts
still act on the tree you stand in (they root at the cwd), and they read the hub's
`.env` through a symlink. The hub path `/Users/alex/projects/mcritchie-studio/bin/…`
stays a working fallback for one release, and wherever this page says
"hub-absolute", the fixed path works too.

The same installer wires everything that runs on every session or git operation
at the fixed path: the Claude hooks and status line in `~/.claude/settings.json`,
the Codex hooks, and the github.com credential helper in `~/.gitconfig`. Each
names `/Users/alex/projects/.agents/bin/<script>`, and the hub primary's `bin/`
only on a machine where no ship has installed the tooling yet. The scripts there
resolve the projects root through `bin/lib/projects_root.rb`, which climbs out of
the tooling tree exactly as it climbs out of a desk (a shell script runs that file
instead of requiring it).

The tooling tree is deliberately **not a Rails app** — no `Gemfile`, no `app/assets`,
no `db/` — so any `bin/` script that boots the application is installed there as a
**shim that execs the hub primary's copy**, never as a copy. The set is derived at
install time by grepping `bin/`, so it grows on its own; today it is `rails`, `rake`,
`jobs` and `reviewer-select`. Call them at the fixed path like
any other script and they delegate — **but only from a tree the shims were installed
into, and that happens at a production ship.** Until the next one, those scripts are
still plain copies there and die with `Bundler::GemfileNotFound` naming the tooling
directory, a trace that reads like a broken Ruby install rather than a wrong path; run
`bin/install-agent-docs check`, which names any tree still carrying them, and use the
hub path for those scripts meanwhile. They alone still depend on the hub, so they wait
out a `git checkout` window and then name the file they could not reach — nothing that
boots Rails can have the checkout immunity the rest of the tooling has.

**Name the hub's script; stand in the desk.** Every fast-lane command —
`bin/task`, `bin/submit`, `bin/submit-wait`, `bin/fast-check`, `bin/dor-check` —
lives ONLY in `/Users/alex/projects/mcritchie-studio/bin`. A **satellite** desk
(the table below names all five) carries none of them, so the bare `bin/submit`
dies there as `nohup: bin/submit: No such file or directory`. Only a **hub** desk
has them.

**The path picks the SCRIPT, the cwd picks the TREE it acts on.** Both halves are
load-bearing, and the two writers disagree about what a wrong cwd costs you:

- **The pre-flight REFUSES.** `bin/fast-check` roots at the cwd's git toplevel
  and takes `TaskTree#refusal` (`bin/lib/task_tree.rb`), so from the hub against a
  satellite task it exits 1: *"this run roots at
  /Users/alex/projects/mcritchie-studio (branch main), which is not <slug>'s tree —
  refusing to run against it."*
- **`bin/submit` RE-ROOTS — loudly, not silently.** When the task's desk is on disk
  it prints `re-rooting at the task worktree <desk> (you ran from <cwd>)` and
  carries on THERE. It dies only when no desk resolves — absent from disk, or a
  multi-repo tie. Every gate it then runs re-verifies the root from its own cwd.

| Desk | Fast lane from that desk |
|------|--------------------------|
| `mcritchie-studio` | Hub-absolute **or** bare `bin/…` — a hub desk checks the scripts out, so both resolve |
| `turf-monster` · `mcritchie-industries` · `cyvasse` · `dads-app` · `prisoners-dilemma` · `weekly-lock` · `rantly` · `portfolio` · `10and5` · `search-position` · `moms-app` · `commercial-welding` · `alex-build` · `voicebox` · `colorado-commercial-cooling` · `tax-studio` | **Hub-absolute only.** The desk has no fast-lane scripts; only the cwd is the desk's |
| `studio-engine` · `solana-studio` · `turf-vault` | **No `ship`; `begin` for the gems only.** studio-engine and solana-studio are gems (`gems:` in the release registry), so `bin/task begin --repo <gem>` cuts the desk at `<repo>/.worktrees/<slug>`, binds it and stamps its identity, with no port, Redis slot or database; its plan names the suite (`bin/release-check`). turf-vault is no gem and `begin` answers `unknown app`: create with `bin/task create`, make the desk with a plain `git worktree add` at `<repo>/.worktrees/<slug>`, and stamp it with hub-absolute `bin/agent-worktree identity <repo> <slug> <soul>` (a hand-cut desk gets no stamp and no `UNSTAMPED` warning). All three run the handoff steps by hand and still get the pre-flight; see below |

Row 2 is the REGISTRY, not the machine: it names every satellite in
`config/satellites.yml`, including `tax-studio`, which has no checkout yet.

**Row 3 is about the desk and the handoff, NOT a missing test lane.** From a gem
desk or a plain `git worktree add` desk, hub-absolute `bin/fast-check <task>` runs the repo's
DECLARED gate (`ReleaseRegistry.release_check_cmd`) as the whole mapped lane.
All three repos declare `bin/release-check` in `config/release_repos.yml`: a
script each repo owns. If a repo ever hits `COULD NOT RUN` here, the remedy is a
`release_check:` on its registry row, not a task to go and ask. Never record a
"no tests" skip for turf-vault: it has a suite and a lane.

**Re-derive turf-vault's figures; never re-copy them.** Its lane runs two Node
lanes, then `cargo check`, `cargo clippy` and `cargo test`, and a cold tree pays
over a minute. `bin/release-check --list` prints the lane table, and
`npm run test:scripts` and `cargo test --workspace --locked` print their own
totals. Without `node_modules`, three `node:test` cases self-skip as
`ok <n> … # SKIP`, which is pass-shaped: install the deps before you quote a
count. Read the script from `origin/accepted`, never the local primary:
`git -C /Users/alex/projects/turf-vault fetch origin && git show
origin/accepted:bin/release-check`.

### The desk logs in

`bin/task begin` ends by logging the desk's soul in to the task (an agent session;
[`credentials.md`](credentials.md#how-a-soul-logs-in-to-the-board)). It presents
the machine's harness key to mint the login, or the shared token on a machine
that holds none. A `bin/task`
write to that task, run from inside the desk by the harness session that ran
`begin`, then carries the session, and the board stamps the soul from it. Run from
any other tree, about any other task, or by another harness session (a reviewer
acting from the builder's desk), the same command keeps the shared token, so the
board records the soul that command names. A refused session (revoked, expired, the
task moved on) is dropped and the write retries with the shared token, so a login
never blocks a ship; that retry and every later fallback write name the dropped
session's slug, and the board's `[agent-auth] legacy` log line carries it.

### The board derives; nobody stamps

Three facts are no longer hand-written (devops-v3 piece 4c-i). The board derives
each from GitHub and keeps its old column as a cache:

| Fact | Derived from | Cache refreshed by |
|------|--------------|--------------------|
| `merged` | the rung that contains the PR's merge commit (`Task#merged_rung`) | the move to `reviewed`, a merged-PR webhook, the release record steps |
| `pr_url` | the PR whose head is the task branch (`Task#pr_url_or_derived`) | `bin/task show` of a building-or-later task queues `TaskPrUrlCacheJob` to fill a blank one; the request never waits on GitHub |
| authors | the PR's commits: `<soul>@mcritchie.studio` emails and soul `Co-Authored-By` trailers (`Task#derived_authors`) | read live on every review |

So review does not run `bin/task merged` (it remains a manual override for a PR
GitHub cannot place, and prints "no longer needed"), `bin/submit` writes `pr_url`
only when the board names a different PR, and `bin/reviewer-select` plus the
review-claim backstop exclude the derived authors UNION any stamps.

### The author set

**`--agent <soul>` is optional.** Without it, `begin` names the session's acting
soul (its `.acting-agent` marker), else `pokemon`, and prints one line saying so,
unless the task already carries a builder, a persona or a soul assignee. A blank
author set fails review closed, which stranded the 2026-10-14
`approve-intent-brief-dream` PR. Review excludes the souls on the PR's commits,
so the thing that keeps you off your own review is the desk's commit identity:
`begin --agent <soul>` sets it, and so does `bin/agent-worktree identity <repo>
<slug> <soul>`. A desk that commits under no soul yields no derived author, and
with no stamp either the selector still fails CLOSED. `--agent` also stamps
`devops.built_by` + `devops.builders`, which review unions with the derived set.

**THE BUILD CLAIM STAMPS THE AUTHOR SET — a create alone does not.** `--agent`
writes two independent facts, and only one of them is what review reads:

- **AUTHOR SET** (`devops.built_by` + `devops.builders`) — stamped by the build
  CLAIM (`move <task> building`), which `begin` makes on BOTH forms. This is
  what `bin/reviewer-select` excludes on. The claim is only the TRIGGER; the
  soul it records comes from a PRECEDENCE CHAIN (`Task#builder_to_stamp`) —
  **`--actor <soul>`** first, else `devops.persona`, else **the task's assigned
  `agent_slug`**, the no-flag default that keeps a bare `bin/task move <task>
  building` attributed. An existing `built_by` is KEPT, so only an explicit
  `--actor` re-points a recorded builder.
- **ASSIGNEE** (the `agent_slug` column) — written by a create body, or by
  `bin/task update <slug> --agent <soul>`. **A resume does not write it**: the
  resume branch builds no `top_body`, so `--agent` reaches the claim as
  `--actor` and never lands on the column. The same resume PATCH does write
  `dev_size` (`bin/task#resume_claim`, the PATCH body it builds).

No single write sets both:

```text
bin/task create --agent avi           → assignee avi     · authors NOT STAMPED
bin/task begin <slug> --agent avi     → assignee unset   · authors ["avi"]
bin/task begin --title … --agent avi  → assignee avi     · authors ["avi"]
bin/task begin --title …  (no --agent) → assignee unset   · authors ["pokemon"]  (or the acting soul)
bin/task begin <slug>     (no --agent) → kept if on record, else ["pokemon"]      (or the acting soul)
```

Every row above reaches the author set through `--actor` — both `begin` forms
forward `--agent` to the claim — so none of them exercises the `agent_slug`
fallback. The path that does:

```text
bin/task create --agent avi, then a BARE
  bin/task move <slug> building       → assignee avi     · authors ["avi"]
```

So `assignee: unassigned builders: avi` is a correctly attributed task, while a
blank assignee on a task NOBODY claimed by name is a real gap, because
`agent_slug` is the last source the chain has. `bin/task show <slug>` prints the
two lines separately for exactly this reason.

**It works on BOTH forms of `begin`, and the value must be a soul SLUG** —
lowercase with single hyphens (`steffon`, `turf-monster`). `--agent Steffon` or
`--agent turf_monster` is REFUSED. The resume form
(`bin/task begin <slug> --agent <soul>`) forwards the builder to the claim as
`--actor`. A RESUME HONOURS SIX FLAGS — `--slug`, `--repo`, `--agent`,
`--dev-size`, `--steal`, and `--title` itself — and refuses every OTHER create
flag on `begin <slug>` with the `bin/task update` remedy rather than dropping it.
The first five are `BEGIN_RESUME_FLAGS`; `--title` is legal only when you re-run
the create line on a task that already exists, because it is how that re-run
NAMES the task. Re-running the create line resumes cleanly, and its OTHER create
flags (say `--shape`) are forwarded to `bin/task update <slug>` (guard catalog
row 3.7).

### What the wrappers run

`bin/task begin` runs steps 1-3 (create → `agent-worktree new` → `bind-task` →
`move building` → `session-preflight`) and prints the worktree path, port, and
task URL, launches Avi's intent scout detached in the background
(`docs/agents/agents/avi/sops/intent-scout.md`), and prints the scout lines last,
after the dream bank (a paste-ready launch only when it could not launch). `bin/submit` — the HUB's script, run with that worktree as the cwd —
runs steps 5-6 (`bin/dor-check --precheck` → the intent-brief read, which only
warns → commit → `bin/fast-check`
pre-flight → push → **non-draft** PR into `accepted` led by the task URL → record
`pr_url` (skipped when the board already derives it) → **wait for CI to settle** →
`bin/dor-check` → `move submitted`). The pre-check and the pre-flight come BEFORE
the push and either one stops it: what they refuse, CI would turn red a cycle
later. `--skip-preflight` pushes past a red pre-flight the builder judges
unrelated. On a red CI the refusal prints each failing test from the job logs. One ship mints one board token and hands it to
every `bin/task` and `bin/dor-check` it spawns (`AGENT_API_TOKEN`; a CLI run on
its own still mints from the secret chain). Re-running either after a failure
**resumes** — each skips the steps already durably recorded. Resume `begin` **by
slug** (`bin/task begin <task-slug>`). Mechanics:
`docs/agents/modules/devops-task-board.md`.

**`bin/submit` waits for CI before the verdict** (`gate-submit-on-green-ci`). CI
runs the full suite in ~9 min on the PR, so `submitted` carries a settled GREEN
CI, and a red CI is caught while the desk is still warm. The wait decides
nothing — `bin/dor-check` runs next and owns the verdict — and it is bounded at
both ends: a run that never appears or never finishes reaches the verdict as a
WAIT. `SHIP_CI_WAIT=off` disarms it. The running budget is MEASURED per repo: the
p90 of its recent green PR CI plus 300s, floored at 900s and capped by release's
structural budget (`bin/lib/ci_wait_budget.rb`). A wait that runs out writes a
`SUBMIT CI WAIT TIMED OUT` comment on the task, and `bin/submit-wait` stretches its
own default bound to cover the budget `bin/submit` announces.

**Budget ~12 minutes for a cold `bin/submit`.** That exceeds what some agent
harnesses allow one foreground command, so **run it in the background — and wait
for it with `bin/submit-wait`**:

```bash
cd <desk>   #   ... the worktree begin printed; submit-wait roots the ship at the cwd ...
/Users/alex/projects/.agents/bin/submit-wait <task-slug> --launch -m "Commit message"
/Users/alex/projects/.agents/bin/submit-wait <task-slug>   # attach to one already running
```

It exits **0 succeeded · 1 failed · 2 still running at the timeout**, returns
IMMEDIATELY when the ship has already finished, and takes its verdict from the
ship's LOG — `bin/submit` can exit 0 on a run that never reached the seam, so
"the process is gone" is never an outcome. **Do not hand-roll a `pgrep`
watcher.** A pattern naming the ship also matches every sibling watcher shell
that names it, so the condition is true forever and the wait can never fire.
If a wait is cut short, re-run it; if the SHIP is cut short, re-run `bin/submit`
(it resumes and finishes in seconds once CI has settled). A killed ship leaves
the task in `building` with its PR already open, which the review sweep does not
pop.

**Reading a ship you did not launch.** A `building` task with an open green PR is
three different states, and each one has a different move:

- **Live:** `bin/submit-wait <task-slug>` from the desk attaches and says live,
  succeeded or failed. Ask it before resuming, even when the agent that launched
  the ship reports "completed".
- **Unfinished:** a desk with modified or untracked files is a build still in
  progress. Report it; resuming would commit someone's half-done work.
- **Bounced:** a send-back also leaves the task in `building` with a green PR.
  Read `resubmission` and `unresolved_feedback` before resuming.

Only a finished-and-failed or absent ship on a clean desk with no open send-back
is stranded; re-run the ship. Stopping an agent can stop the ship it launched, so
check the ship's process before you believe a FAILED verdict. A watcher or
monitor line describes a log at some past moment, often an earlier attempt: the
board's stage and the check-runs at the head SHA are the verdicts. Never cut a
long command's output with `| tail`; give it its own log from the first line.

**Watch it on the board.** While ship waits, the task's card in `building` shows
the PR's CI meter — `PR: <n>`, one mark per check, and a clock that freezes to the
run's duration when checks settle. Before a PR exists, the card shows the current
local lane; if its heartbeat stops, the board flips that lane to `STALLED`.

**What the wrappers do NOT do — read before trusting them:**

- They change **no gate semantics**. Every gate still runs and owns its verdict.
- `bin/submit` **stops at `submitted`**. It never merges, never deploys, never
  touches `release`/`main`.
- `bin/submit` has **no `--steal`**. The desk is the build claim: ship refuses only
  when another live session's desk is bound to the task with uncommitted changes,
  and names that desk. Claim over it with `bin/task begin <task-slug> --steal`,
  then ship. Your own desk never refuses you.
- **You still write the tests** (step 4). Neither wrapper invents test tiers.
- `bin/submit` is **not** `bin/release ship`. `bin/release ship` is the **G4
  production deploy** (`release → main`, ship-authority only).
- `begin` passes `--root <worktree>` to `bin/session-preflight`, so its verdict
  describes the worktree it just created, not the primary checkout.

Use the long form for multi-repo tasks, a bespoke PR body, a task someone else
shaped, or any single step you need to rerun piecemeal.

### The long form (fallback)

Before editing a single file:

1. **Create the production task** (`bin/task create`, or the board UI at
   https://mcritchie.studio) with `kind` and `shape`. The `shape` selects the
   tests you must write (`config/feature_shapes.yml`): `ui-only`
   (copy/styling) · `ui+db` (UI that persists) · `backend` (job/service, no UI)
   · `library` (studio-engine / solana-studio) · `onchain` (turf-vault /
   `Solana::*`) · `onchain-vertical` (wallet+DB+UI+program) · `docs`
   (prose only) · `test-only` (the diff is 100% `test/`, `tests/`, `e2e/`).
   The last two carry **no tiers**. `test-only` is claimable **only** on a diff
   dor-check OBSERVES to be all test code, it still owes the **CI gate**, and it
   owes a `[control]` line naming a file in the diff: *does the changed test
   still bite?* The CI gate it owes is the ORDINARY one: the PR's settled green
   GitHub CI is the one verdict, and `bin/fast-check` is the pre-flight
   before it, never evidence the gate reads. Read "owes the CI gate" as "is not
   exempt", never as "must run the full suite locally".
   **Shape by the files.** `bin/lib/code_diff.rb` classifies by file type, with one
   exception: `docs` admits prose, guard tests (`test/docs/*_test.rb` or
   `test/**/*_guard_test.rb`), and Ruby files whose edit changed only comments
   (`bin/lib/ruby_comment_diff.rb`), and nothing else. A studio-engine change a
   consumer can assert on is `library`, not `ui-only`. A `.github/workflows` change
   is `backend`, and its honest `[integration]` line is the PR's own CI run of the
   changed workflow.
2. **Allocate an isolated worktree** (`bin/agent-worktree new <app> <task>`) on
   an allocated port. Do not edit on a primary checkout.
3. **Run `/Users/alex/projects/mcritchie-studio/bin/session-preflight <task> --root <desk>`**
   before editing. Bare, it inspects the checkout it lives in (`DEFAULT_ROOT`),
   never your desk. Fix the branch drift, blocker feedback, generated-doc drift,
   stale terminology, or PR overlap it reports first.

While building:

4. Write the **test tiers your shape requires as you go**, unit-first. Record them
   tier-tagged: `bin/task update <task> --checks "[unit] ..." --checks
   "[integration] ..."`. For a **bug**, write the failing regression test FIRST,
   at the lowest tier that reproduces it, as a new test case in the owning file
   when one exists. A `ui+db` tier line names a test path, new or existing: red on
   revert for new logic, or the covering test, said so, for none.

Before handoff:

5. Run `bin/dor-check <task> --precheck` (every DoR rule but CI) and the
   pre-flight (`mcritchie-studio/docs/agents/modules/pre-flight.md`):
   `bin/fast-check <task>` (diff-mapped tests + core spine + rubocop + the
   whole-repo ratchets, ~1 min). Fix any red BEFORE you push: neither records
   anything and the PR's settled green CI is the verdict, but a red here is a
   red CI later. Then commit, push, and open a PR **into `accepted`** (base
   `accepted`, not `release`/`main`) whose body **leads with the task URL**. From a satellite desk name it
   `/Users/alex/projects/mcritchie-studio/bin/…`, still standing in the desk.
6. Run **`bin/dor-check <task>`** and fix whatever it flags — it refuses an
   under-tested PR and its verdict closes the gate. Then
   `bin/task move <task> submitted`: a pending CI is a WAIT (re-run once it
   settles), a red CI blocks, and review's gate-zero holds the authoritative CI
   verdict — a CI that flips red mid-review is bounced back with the failing
   checks named.

### A good session prompt

For a new feature session, Alex McRitchie should only need to say the target app
and the feature. A good prompt is:

```text
Work from /Users/alex/projects. Build this feature in <app>: <feature>.
Use the fast lane: /Users/alex/projects/mcritchie-studio/bin/task begin --title "Three To Five Words" --repo <app>
--kind feature --shape (ui-only|ui+db|backend|library|onchain|onchain-vertical|docs|test-only)
--risk <tag> --accept "<criterion>" --test "<tier>". It creates the task,
allocates the isolated worktree on an allocated port, preflights it (pinning the
worktree via --root), and claims the task. Read the preflight output and fix what
it reports before implementation.
Write the test tiers your shape requires as you go (unit-first); record them
tier-tagged in devops["checks_run"]. Before PR handoff, mark local validation
with `/Users/alex/projects/mcritchie-studio/bin/task update <task> --local-url http://localhost:<port>/<path>
--approval waiting`, return `Local Demo: http://localhost:<port>/<path>` in
chat. The request rides through the handoff and keeps pulsing in review, so hand
off rather than stalling on an answer. Update docs if behavior changes. Then hand
off, WITH THE DESK AS CWD, using the hub's copy of the script —
/Users/alex/projects/mcritchie-studio/bin/submit <task> -m "<commit message>" (a
satellite desk carries no copy of it; only the cwd is the desk's) — it
pre-checks the DoR rules, commits, runs the pre-flight (a red stops it before
the push), pushes, opens the non-draft PR into accepted led by the task URL,
waits for the PR's CI to settle, runs dor-check, and moves the task to submitted (review's gate-zero still holds the
authoritative CI verdict). Fall back to
the long-form commands if the task spans repos or needs a bespoke PR body.
Do not merge or deploy unless I explicitly assigned that lane.
```
