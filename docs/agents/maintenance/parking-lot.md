# Parking Lot
<!-- kind: record -->

Work that is **deliberately not on the board** — evaluated, judged worth keeping,
and parked with its evidence intact.

## Why this file exists

A task board is a **commitment** surface: everything on it is work we mean to do
soon. A board that carries every good idea stops being a plan and becomes fog —
and [`clean-up`](../agents/mason/sops/clean-up.md) exists to burn that fog off.

But the opposite failure is worse, and we have now paid for it twice: **a fix that
is written and then left unlanded does not stay written — it rots.** PR #361
carried four guardrails. Three never landed anywhere, the PR went conflicted, and
the ecosystem spent months **re-learning each lesson by hand** — re-deriving fixes
it had already authored, and re-suffering the bugs in between.

This file is the third state, between *on the board* and *gone*:

- **Not a task.** It does not count against the zero-task goal.
- **Not lost.** The reasoning, the evidence, and the diff are all here.
- **Cheap to resurrect.** Every entry names the code and the artifact.

> **Rule: nothing is closed as "superseded" unless you can point at the code that
> supersedes it.** Being conflicted is not evidence of being obsolete.

---

## Parked — from PR #361 (`feat/harden-the-devops-gate`)

Closed 2026-07-14 during the founding `clean-up` run. Two of its four guardrails
were built and shipped that day; these two were parked.

**Full diff preserved:** `pr361-guardrails.diff` (1,164 lines, including ~520
lines of tests).

### 1. Lint — no `@qa-readonly` spec may assert a seed fixture

**What.** A lint (`bin/lib/qa_readonly_lint.rb` in the preserved diff, ~97 lines)
asserting that no Playwright spec tagged `@qa-readonly` references a slug that
exists only in `e2e/seed.rb`.

**Why it matters.** The post-ship prod-smoke seal runs `--grep @qa-readonly`
against **production**, which has no seed data. A spec that pins a seed fixture
therefore **red-seals a perfectly healthy production ship.** This has already
happened once, via `e2e/board_cleared_block.spec.js`.

**Status.** The *incident* was patched — that spec is no longer `@qa-readonly`. The
*class* was not: nothing stops the next `@qa-readonly` spec from doing the same
thing. The lesson currently lives only in an agent's memory file.

**Why parked.** Prophylactic, not an active hazard: no offending spec sits on
`release` today.

**Resurrect when:** a prod-smoke seal goes red on a fixture assertion, or anyone
adds a new `@qa-readonly` spec.

### 2. Ship-preflight auto-clean of a falsely-dirty primary

**What.** `autocleanable?` / `partition_autocleanable` / `reconcile_offender` /
`file_on_release?` in `ship_sequence.rb` + `bin/release.rb`: auto `git reset --hard
origin/main` **only** when every piece of dirt is byte-identical to
`origin/release`, HEAD is not ahead, and we are on `main`. Refuse otherwise.

**Why it matters.** The production ship aborts on a dirty primary checkout, and
background processes routinely dirty it. Today this costs a manual hand-reset on
every ship.

**Why parked.** The largest of the four and the most conflict-prone —
`bin/release.rb` has been heavily rewritten since #361, so this is a
**re-derivation, not a port.** It also touches the production ship path, which
deserves its own change rather than a ride-along in a cleanup.

> ### ⛔ Defect to avoid if you revive this
> The original `working_tree_changes` called `git status --porcelain` with **no
> `git update-index --refresh` first.** A stale-mtime index reads as falsely dirty
> — so the guard written to cure a false dirty-abort would **inherit the very false
> positive it exists to prevent.** Refresh the index before you read it.

**Resurrect when:** the hand-reset becomes annoying enough to price, or the ship
path is being touched anyway.

---

## Parked — give the e2e lane its own database

Filed and archived 2026-07-14 during the founding `clean-up` run (task
`e2e-lane-owns-its-db`). **Nothing in the repo references it** — checked before
archiving, per the SOP's archive rubric.

**What.** The **producer-side** half of the e2e/minitest database collision. Give
Playwright's `webServer` its own database — a distinct `TEST_DATABASE_URL` in
`playwright.config.js` (e.g. `mcritchie_studio_e2e`) — and **boot-check it** by
reading back `connection_db_config.database` rather than trusting the env var.

**Why parked.** PR #548 already closed the **consumer** side, which was the live
hazard: `test_helper` purges every table at boot, so the minitest database is
hermetic *no matter who polluted it* — and the purge now **fails closed**, refusing
any database it cannot prove is the test database. The remaining benefit is
defence-in-depth plus the ability to run both lanes **concurrently**, which nothing
does today.

**Worth knowing if you pick it up:** the **reverse** hazard already exists and
pre-dates all of this — minitest truncates `tasks`, `users`, `agents` and
`activities` (they have fixtures), so it would wipe a *running* e2e server's data.
Running both lanes against one database was always fatal; isolation is what fixes
that direction.

**Resurrect when:** anyone wants to run e2e and minitest concurrently.

---

## Solved — the /tasks board-filter flake (`close-board-filter-flake`)

**Unparked and fixed 2026-08-18.** Kept here, shortened, because this entry is what
made the fix possible: it is the record that stopped the third investigation from
re-deriving the first two.

**The cause, named.** `find(...).click` dispatches at fixed viewport COORDINATES —
the driver hit-tests the element, then sends `pointerdown` and `pointerup` at that
point. The filter chips are sized by Montserrat, fetched from
`fonts.googleapis.com`; that stylesheet blocks the load event but the font FILES do
not, so they land after `visit` returns and every chip is re-measured. A reflow
between down and up leaves them on different elements, and the browser fires
`click` on the nearest COMMON ANCESTOR — the row, not the button. Nothing raises,
`toggleApp` never runs, and the failure surfaces downstream on a negative assertion
about a card that was never at fault.

**How the two refuted theories were skipped.** Both were about the board reacting
wrongly. The CI failure screenshot — recovered from the run's `screenshots`
artifact — showed the rolio chip **un-pressed and un-struck-through** at the moment
of failure, so `hiddenApps` had never contained `rolio`. That single frame moved
the question from "why did the card not react" to "why did the filter never
toggle", which is a different half of the page.

**This entry's own open suspect was right.** "The chip's width depends on
`app_emoji(app)` and headless CI renders emoji at different widths, so a layout
shift between locating the chip and dispatching the click fits *3× in CI, never
locally* far better than any init race." Correct in mechanism; the mover is the
webfont rather than the emoji.

**Where it landed.** `ApplicationSystemTestCase#click_when_settled`, used by both
board filter specs, pinned by `test/system/board_filter_click_stability_test.rb`
(mutation-verified 3 red / 3 green), written up in
[`testing.md`](../modules/testing.md).

**The lesson that outlived it, unchanged:** one green CI run **cannot** retire an
intermittent failure. A single green run is equally consistent with "fixed" and
"got lucky", so it is not evidence — demand a mechanism you can point at in the
source, or say the cause is still unknown. The corollary this fix adds: for a
timing bug, a test that merely passes proves nothing, because the broken state
passed too. Reintroduce the defect and watch the test go red.

**Nothing is still parked from this thread.** Real users hit the same reflow, so
Montserrat was vendored into `layouts/studio/_head.html.erb` — served from the
asset pipeline at `font-display: optional`, joining the Alpine, SortableJS and
confetti that file already vendored. `/tasks/vendor-the-montserrat-webfont`
(studio-engine #172) is `reviewed` and rides the next release sweep. The test-side
guard and the user-side cause are both closed.

---

## Parked — commit the silence corpus probe

Filed and archived 2026-07-14 (task `commit-silence-corpus-probe`). Flagged
**independently by both reviewers** at review of PR #544, non-blocking; #544 was
approved. Nothing in the repo references it.

**The gap.** `PROGRESS_QUIET_SECONDS` is derived from `MEASURED_SILENCE_SECONDS` —
six numbers describing a 243-window corpus of how long healthy agent sessions go
quiet. Those six numbers are **hand-transcribed from an uncommitted one-off
production probe.** No query, rake task, SQL, or dataset in the repo regenerates
them.

**Why that itches.** The constant's own comment says *"re-measure the corpus and the
threshold moves with it"* — **but there is nothing committed to re-measure with.**
It is a number claiming to be derived from evidence that does not live in the
repository. That is the same shape as everything else this cleanup dug out: a
declaration with no mechanism behind it.

**Why parked, not built.** No live exposure. The threshold is deliberately
conservative (a 1.5× safety factor over the worst measured window, precisely because
the corpus does not support a confident p99 at n=243), so being wrong costs a chip
appearing late — not a false alarm. The numbers ARE written down, with their
provenance stated.

**Resurrect when:** anyone wants to move the threshold, or the quiet chip starts
firing on healthy work. Then the first question will be "where did 7500 come from?"
— and the answer must not be "a probe someone ran once."

---

## Parked — devnet on-chain CI

Parked by Alex McRitchie on 2026-07-14. **These two remain live board tasks** by his
explicit decision — the only parked items that do — because they may belong to a
concurrent CI/CD session.

- **`build-devnet-e2e-lane`** — turf-vault, the Anchor program that moves real
  money, runs **no test lane**. It is no longer uncovered outright: the repo
  ships `.github/workflows/ci.yml` (`name: CI`, on `pull_request` plus `push` to
  `[accepted, release, main]`), whose two jobs are `program` (`cargo check` and
  `clippy -D clippy::correctness`) and `guards` (a doc `op://` reference check).
  That is compile-and-lint coverage — **nothing executes the program's
  instructions**, which is what this task is for. Corrected 2026-09-01: this
  bullet used to say the repo had "zero CI: no `.github/workflows` at all",
  which stopped being true when that workflow shipped.
- **The scheduled devnet workflow: decided, delete.** turf-monster's scheduled
  devnet workflow never once executed, and task `turf-devnet-config-truth` deleted
  it on 2026-10-24. The devnet signal is the per-release `contest-rehearsal`
  gauntlet, recorded on the release by `qa-release`; the `@devnet` Playwright
  specs run by hand (`turf-monster/e2e/DEVNET_RUNBOOK.md`).

**The decision the first item waits on is not technical:** fund a validator lane so
the program's instructions execute in CI, or say plainly that they do not. That is
Alex McRitchie's call.

---

## release-gate-orphans-its-suite — 9 unlanded local commits (2026-08-08)

The archived task's desk held nine commits diverged from its pushed branch,
preserved as tag `archive/release-gate-orphans-its-suite-local` (`f32687e4`)
during the stale-desk sweep. **Six of the nine already landed on `release`;
three are absent:** `f32687e4`, `bf36425e`, `58eda198`. **Orphaned-fix review
owed on those three:** diff their ideas against current `release` and either
point at the code that superseded them or land what didn't. See the clean-up
SOP's "stale unmerged desks" protocol.

---

## Parked — the `.edge-rotate-glow` specimen demos a card effect at chip scale

Parked by Alex McRitchie on 2026-08-08, found while building
[`glow-changed-release-meter`](https://mcritchie.studio/tasks/glow-changed-release-meter).
**Repo: `studio-engine`** (`app/views/style/_tricks.html.erb`), shape `library`.

**Not a CSS bug — a teaching bug.** `.edge-rotate-glow` (named `.studio-team-glow`
until engine 0.130.0, which keeps the old name as an alias) computes exactly what
`engine-motion.css` §9b declares; measured live on `/admin/style`:

| | Measured |
|---|---|
| `Selected` / `Ravens` chips | 105×54px and 94×54px |
| ring (`::before`) | inset −4px, z −1, opacity 1 |
| bloom (`::after`) | inset −8px, `blur(10px) saturate(1.35)`, z −2 |
| host background | `rgb(60, 56, 83)` — opaque, correct |

The primitive was ported from Turf Monster's selected **team card**, and its own
usage line demos `p-5` — a real card, where 4px/10px is proportionate. On a 54px
chip the halo spreads ~18px in every direction, and a blur bleeds INWARD as well
as out, so the chip's face washes solid purple/red and its `bg-surface` never
shows. The style guide therefore teaches the effect at the one scale it does not
work at.

**The knobs cannot fully solve the small-host case, and that is the thing worth
writing down:** `::after` is pinned at `inset: -(thickness + 4px)` in the engine,
so the bloom always reaches ≥4px past the ring no matter how small
`--edge-rotate-glow-bloom` goes. A small host wants the ring alone
(`::after { content: none }`) or a host large enough to carry the halo.

**Resurrect as:** a `studio-engine` task that makes the specimen teach BOTH
scales — keep a card-sized example showing the effect as designed, add a
small-host example with scaled knobs — so the next person sizing it down reads
the answer instead of rediscovering it. `mcritchie-studio`'s
`tasks/_deployments_live_fx` (its `.release-meter-glow` CSS) carries a worked small-host override
(2px ring, 4px bloom, on a wrapper sized to the bar) to copy from.

---

## Retired delete-later ledger

Alex McRitchie ruled on 2026-11-01 to retire `docs/agents/maintenance/delete-later.md`,
its archive, `bin/ledger-guard` and the harvest. Desk teardown records are `DeskRecord`
rows on the board. A file or doc that looks removable once some condition holds is
parked here, in this section, with its condition.

**Where the old rows are.**

- 166 rows stranded in stashes are on the production board with `source: import`, read
  back on 2026-11-01. `GET /api/v1/desk_records` has no `source` filter, so count them by
  paging the whole list. The stashes in the hub primary were left in place.
- 598 resolved rows committed to the two files (590 `removed <date>`, 8
  `archive-only <date>`) stay in git history, with the 9 open rows below as first filed. Find
  them by path, never by a pinned SHA: a history purge of this repo rewrites every SHA, and the
  rows survive it. The copy they live in is the parent of the commit that deleted them:

```bash
c=$(git log --all -1 --format=%H --diff-filter=D -- docs/agents/maintenance/delete-later.md)
git show "$c^:docs/agents/maintenance/delete-later.md"
git show "$c^:docs/agents/archive/maintenance/delete-later-archive.md"
```

### Open items carried from the ledger

Measured 2026-11-01. Each row holds what you need to act on it; the original wording is in
the copy above.

| Item | State | What closes it |
|------|-------|----------------|
| `SOLANA_DEVNET_RPC_URL` on Heroku `mcritchie-studio` | Still set. No hub code reads it since `retire-signing-console`, which reached `main` in `rel-20260905-d6c266`. Its value carries a Helius key **shared** with `turf-monster-mainnet`'s `SOLANA_RPC_URL`. | `heroku config:unset SOLANA_DEVNET_RPC_URL -a mcritchie-studio`. Do not route it through `post_deploy_cmd`, which also fires on the QA deploy. Unsetting is safe alone; **rotating the key is not**: rotate only alongside `turf-monster-mainnet`. |
| Postgres per-desk databases | The 498 `*_development_*` orphans filed on 2026-08-25 are gone. 354 databases remain: 32 `*_development_*`, 277 `*_test*`. `bin/agent-worktree remove` now drops a desk's database. | Needs Alex McRitchie's go-ahead for any bulk drop, with a `pg_stat_activity` check per database, because a drop cannot be undone. |
| `feat/ai-builder-cache-run` (was the worktree `mcritchie-studio-ai-builder-cache`) | The worktree is gone from disk. `origin/feat/ai-builder-cache-run` is still at `c7d5d3267`. Its last 5 commits carry 517 insertions across 27 files, and it shares **no history** with `accepted` (no merge base), so a plain merge refuses; port them. No board task. | Point at the code that supersedes those commits, or file a task to land them. Record the verdict here. |

**Closed on measurement, 2026-11-01.** Four desks filed `pending approval` are gone from
disk, so there is nothing left to approve: `mcritchie-studio/devops-scout-launcher-v1`,
`mcritchie-studio/devops-scout-control-v1`, `mcritchie-studio/task-board-devops-contract`
and `turf-monster/sidebar-back-qa-sync`. Each branch is still on its origin, which is
`bin/prune-branches`' concern. The harvest took only resolved rows, so the board holds no
record of these four; the copy above does.

Two more rows were `reference only`, with no action owed: Claude's local memory
(`~/.claude/projects/-Users-alex-projects/memory/*`) and character files
(`~/.claude/agents/*.md`). Promote durable lessons into repo docs and leave those files alone
unless Alex McRitchie asks. The character files now have sources: edit
`docs/agents/agents/<soul>/claude-agent.md`, and the ship installs it with
`bin/install-claude-agents`.
