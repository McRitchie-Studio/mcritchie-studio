# Clean Infra
<!-- registry: worktrees, disk, "no space" -->

## Status: Active

This is Steffon's `clean-infra` SOP. It reclaims **this machine's** local
infrastructure: finished worktrees, the Redis band they hold, regenerable disk
(logs, caches, coverage), orphaned per-desk databases, and stale stack pids.

It is the house's answer to **"an agent says there is no space."** That report
arrives in several disguises — a worktree that will not allocate, a suite that
dies on disk, a stack that will not boot — and they share one cause: the machine
is carrying work that finished. This act is where that gets swept, whatever the
symptom looked like.

It is Steffon's because every resource it touches is platform state, and the
gates it must respect are release gates.

## What this act is NOT

- **It is not `archive-shipped`.** That act closes out the BOARD — shipped tasks,
  completed releases — and retires frozen docs into the archive as a tracked
  commit. This act touches no board row and no tracked file. `archive-shipped`
  runs this sweep as part of its own procedure; running this act alone never
  archives anything.
- **It is not `clean-up`.** Mason's act drives the BOARD to zero and triages open
  tasks and orphaned PRs. It calls this act for the infra half.
- **It never reviews, merges, promotes, or deploys.**

## The one thing to get right before reporting numbers

Everything here is **machine-local**. Reclaimed desks, swept bytes, band width,
rotation verdicts — all describe the machine the command ran on, and none of it
is pipeline state. **A fresh Mac sweeps almost nothing, and that is correct.**
Never file these numbers as board state and never compare them across machines.

## Entry

Run from the McRitchie Studio primary checkout:

```bash
cd /Users/alex/projects/mcritchie-studio
bin/agent-activity heartbeat steffon
```

Use the production board by default for any read. Do not add `--local`.

## Preconditions

1. **No release is in flight.** A live `bin/release prepare` or `bin/release
   ship` holds a conductor claim, and the reclaim withholds `_ship` / `_gate`
   while it does. Check first:

   ```bash
   bin/release status
   ```

   If a release is live, the sweep still runs — it simply leaves those two
   workspaces alone and says so. Do not override it.

2. **Know your carve-out.** Any worktree, desk, or database belonging to work
   this session or another live session is invisible to this act. Name it before
   you start. **A missed sweep costs one command next time; a reclaimed desk
   costs somebody's uncommitted work.**

## Procedure

**Direct-drive this act — do NOT delegate it to a subagent.** It mutates shared
machine state over many minutes. A detached subagent leaves a half-torn desk with
no terminal to finish it. Re-running is safe: every step below is idempotent.

### Step 1 — Census, before you judge

```bash
bin/agent-worktree list            # per desk: clean/dirty, merged/unmerged, redis=<n>, +N/-M vs BASE
bin/agent-worktree scale status    # band: floor, current, used, free, physical cap
bin/clean-artifacts --dry-run --skip-audit   # what disk is reclaimable, per repo and worktree
```

Read the numbers before deciding anything. The band's `free` count is what a
"no space" report usually means; `physical` is the hard ceiling that only
`scale --provision` can raise.

### Step 2 — Reclaim the finished desks

```bash
bin/agent-worktree cleanup                   # dry run — read it
bin/agent-worktree cleanup --reclaim         # dry run: what is SAFE (clean + merged + unoccupied)
bin/agent-worktree cleanup --reclaim --yes   # full teardown + Redis band shrink
```

- **Clean + merged is NOT sufficient, and never was.** A brand-new worktree is
  git-identical to a merged one — clean, nothing ahead of base — so it passes the
  git test vacuously. On 2026-08-13 that destroyed a live builder's desk
  mid-task. The reclaim now also withholds a desk younger than 1h29m, one written
  to inside that window, or one whose holder has a gate in flight (a cert writes
  nothing into its desk for up to 94 minutes). **Expect a bound desk to stand until
  its task reaches a stage in `bin/agent-worktree#RECLAIMABLE_STAGES`** — a full release cycle, per the stage
  rule below; 1h29m is the floor, and it is the whole wait only for an unbound
  desk. That is the trade, and it is deliberate. Use `bin/agent-worktree
  remove <app> <task-slug> --yes` when you need a specific one gone now.
- **An OPEN unmerged PR withholds a desk, and so does a live reviewer.** A branch
  whose diff against base is empty is git-eligible while its PR is still open, and
  a reviewer works a builder's desk without ever taking the build claim. Both are
  channels of the same gate.
- **A task the pipeline has not finished with withholds its desk, whatever git
  says.** The gate reads the bound task's **board stage** and frees a desk only at a
  stage in `bin/agent-worktree#RECLAIMABLE_STAGES`. Every other stage is withheld,
  and the hold prints the stage. This is the
  only channel that can see the rungs above `accepted`: a `reviewed` task IS merged
  onto accepted (that is what `reviewed` means), its PR was closed on the way there,
  its builder's lease lapsed at the handoff and its reviewer has finished — so every
  other channel reads honestly clear while its release is still assembling. On
  2026-09-20 that was 5 of 19 candidates, every one riding `rel-20260920-b16744`,
  and `--yes` would have taken all five. **So `cleanup --reclaim --yes` is usable
  during a live release again** — the mid-flight desks name themselves.
- **An unresolvable desk is withheld, not freed.** A board that could not be read,
  a bound task the board says does not exist, and a record carrying no stage each
  withhold with their own wording — a failed read is never a clean read, and an
  answer you could not get must not buy more freedom than one you got and disliked.
  An unreadable board says *re-run once the board is reachable*; the other two name
  `bin/agent-worktree remove <app> <task-slug> --yes`, because the board answered
  and waiting would change nothing. A desk with **no bound task** (including
  `_ship`/`_gate`) is the one exception and says so: there is no stage to ask for,
  and the desk and release-claim channels cover it.
- **Read the `rationale:` line, not just `safe:`.** `safe: merged on
  origin/accepted (clean)` is a git fact, and on 2026-08-14 it was true of all
  three load-bearing desks a 29-candidate dry run offered up. Each candidate
  prints what every channel asked and answered; a channel that could not be asked
  says so (`GitHub unreachable`). That line is the approval packet — a blind
  channel gets fixed before the batch is approved. **Do not go hunting there for a
  blind stage channel**: a stage the board could not establish WITHHOLDS, so it
  prints as a hold and the desk is never nominated at all (`reclaim_evidence`
  renders a rationale only when nothing holds). A cleared desk does carry its stage
  there (``board stage `shipped` (terminal — the pipeline is done with it)``), so
  the safe/unsafe split is readable rather than implicit.
- **Hand-written ignored files hold a desk; generated residue does not.** A changed
  `.env.local` or `config/master.key` holds it. An engine `test/dummy/tmp/` or
  `test/dummy/log/`, a `playwright/` that holds only `.auth`, `.cache`, `test-results`
  or `playwright-report`, and an ignored folder with no files in it (an empty nested
  `.worktrees/`) do not. Until 2026-12 those three held 93 desks that no sweep could free.
- **Trust the gate over the description.** If the count you were told and the
  count the dry run finds disagree, surface the discrepancy and believe the gate.
- **Exit 3 is a finished sweep that left a process running, not a failure.** A
  teardown spares a process it cannot prove is the desk's, prints a
  `teardown-leak:` line per spared pid, closes that desk's ledger record `leaked`,
  runs on through the batch, and exits 3 once at the end. Read each pid with
  `ps -o pid,etime,comm -p <pid>` and its cwd (`lsof -a -p <pid> -d cwd`) and stop it by hand only if it is the desk's. Exit 0
  is not proof on a turf-monster desk: its `bin/tm down` reports no leaks yet.
- **`_ship` and `_gate` are infrastructure, not desks.** Safe to reclaim BETWEEN
  releases (`bin/release.rb` re-creates them on demand); withheld automatically
  while any conductor claim is live in either role. Re-run once the release
  completes.

> ### ⛔ The reclaim refuses a desk whose commits live nowhere else — LISTEN to it
> `bin/agent-worktree remove` refuses with *"branch content is not represented on
> origin/release"*. That is the gate catching a detached-HEAD worktree whose
> commits are reachable from nothing but that directory. Delete it and the work is
> garbage-collected. Make the commits safe first:
>
> ```bash
> SHA=$(git -C .worktrees/<name> rev-parse HEAD)
> git tag archive/<name> "$SHA" && git push origin refs/tags/archive/<name>
> git worktree remove --force .worktrees/<name> && git worktree prune
> ```
>
> The gate cannot see a tag, so it keeps refusing — but the tag satisfies its
> actual concern. **Record the override in the ledger.**

### Step 3 — Stale unmerged desks, by hand

The reclaim can never take these: a clean desk on a genuinely **unmerged** branch
is invisible to its safety gate, and these accumulate until they pin the band
wide (2026-08-08: 14 of 27 surviving slots were exactly this). `remove --force`
does not help — it clears the content guard only for the merged-PR case.

Exclude first, then triage what survives. Never reach a desk whose task is in any
OPEN stage, whose stack is `up`, which holds a live builder claim, which is
`_ship`/`_gate`, or which is in this run's carve-out.

For each survivor, with `<wt>` = `/Users/alex/projects/<app>/.worktrees/<slug>`:

```bash
git -C <wt> status --porcelain                       # MUST be empty; a dirty desk EXITS this
                                                      # protocol — it may hold unlanded work
git -C <wt> branch --show-current                     # EMPTY = detached → the block above, not this
git -C <wt> rev-list --count HEAD --not --remotes=origin   # UNPUSHED: on no origin ref. Still
                                                      # right once the merged branch is deleted
bin/task show <slug>                                  # board stage
```

**Preserve before removing** — no case falls through to deletion:

- **Task in an open stage** — stop; it belongs to its lane.
- **Zero unpushed, task archived or absent** — nothing owed; origin holds it.
- **Unpushed commits, or branch absent from origin** — push it:
  `git -C <wt> push -u origin feat/<slug>`.
- **Push refused as non-fast-forward** — never force-push an archived task's
  branch. Tag the local HEAD instead:
  `git -C <wt> tag archive/<slug>-local $(git -C <wt> rev-parse HEAD) && git -C <wt> push origin refs/tags/archive/<slug>-local`.

**Before writing any desk off, diff its ideas against its base branch and ask:
did this land, or did we re-suffer it?** A branch is superseded only if you can
point at the code that supersedes it. Record the verdict or the debt in
[`../../../maintenance/parking-lot.md`](../../../maintenance/parking-lot.md).

Then tear down in the launcher's own order — this hand-path drives raw git and
bypasses every check above, so **re-assert the carve-out and the exclusions
immediately before this block**:

```bash
bin/agent-worktree down <app> <slug>       # STOP THE STACK FIRST. Skip when the list row
                                            # says missing-env: `down` aborts without a stack env.
[ -z "$(git -C <wt> status --porcelain)" ] || { echo "DIRTY — STOP"; exit 1; }
redis-cli -n <db> flushdb                  # <db> from step 1's list row; skip when blank
git -C /Users/alex/projects/<app> worktree remove .worktrees/<slug>   # UN-forced — keep the guard
git -C /Users/alex/projects/<app> branch -D feat/<slug>               # only after the tip is on origin
git -C /Users/alex/projects/<app> worktree prune
```

Record the override yourself — no CLI path files an unmerged desk on the desk ledger.
File it by hand with `bin/agent-worktree cleanup --write` if the desk is a candidate, or
post the record directly (`POST /api/v1/desk_records`, `status: "removed"`), so the
teardown has an audit row like every other one.

### Step 4 — Sweep the regenerable disk

```bash
bin/clean-artifacts --dry-run     # report only, change nothing
bin/clean-artifacts               # APPLIES the sweep
bin/clean-artifacts --skip-audit  # sweep without booting any app (fast)
```

> ### ⛔ `bin/clean-artifacts` has NO `--help`, and a bare run APPLIES
> Only `--dry-run` previews. It reads the flags shown above (`--skip-audit`,
> plus `--json`, `--verbose`, `--root=`, `--audit-envs=`) and silently IGNORES
> every UNRECOGNIZED argument — `--help` included — then sweeps for real.
> Probing it to "see the options" truncates live logs and clears every
> `tmp/cache` across all managed repos and worktrees. Nothing tracked is lost,
> so this is recoverable; it is still a mutation you did not intend. **Preview
> with `--dry-run`, never with a flag you are guessing at.**

It reclaims live logs (truncated in place, so a running server keeps its handle),
rotated logs, `tmp/cache`, `tmp/brakeman.json`, `coverage/`, and the run folders in
`tmp/pr-review` and `tmp/avi-heartbeat` that nothing has written to in 30 days, across every
managed Rails repo and every worktree under them. It never touches `tmp/pids`,
`tmp/sockets`, `tmp/storage`, `db/`, `storage/`, `.env`, or any tracked file.
Repos are **discovered** (anything with `config/environments`), so a new
satellite is swept the day it lands.

It also boots each app and reads its live logger, so the run reports any app
whose local logs are not capped. That check is behavioral on purpose: a cap set
at the wrong point in the boot reads correct in the config file and does nothing
at runtime.

| Verdict | Meaning | What to do |
|---|---|---|
| `OK` | bounded at a sane cap | nothing |
| `LOOSE` | rotating at Rails' own 100 MB default — the studio-engine cap is **not** installed | the app needs `studio-engine >= 0.33.0`, the version whose `studio.logger` initializer installs the cap |
| `NONE` | not rotating at all | same, and more urgent |
| `?` | the app could not be booted (reason given) | inconclusive — never read it as pass or fail |

**Then read the run's own verdict, the last line of the audit.** The per-app table
is not the whole answer, because three different situations print an empty
`rotation_missing`: a machine where every app is capped, a run made with
`--skip-audit`, and a summary line nothing could parse. Those used to end the run
in the same silence. The sweep now states which one it was, and carries it in the
tagged JSON as `rotation_verdict`:

| `rotation_verdict` | What the run proved |
|---|---|
| `capped` | the audit ran and **every** app it reached is capped — the only pass |
| `uncapped` | at least one app read `LOOSE` or `NONE`; they are named on the line |
| `unproven` | nothing read loose, but an app could not be booted — its cap is UNKNOWN |
| `unaudited` | the audit did not run (`--skip-audit`); **no** app was checked |
| `unreadable` | the sweep emitted no audit fields at all — treat every app as unchecked |

Only `capped` is a pass. The other four print a `LOG CAP NOT PROVEN` or `MISSING
LOG ROTATION` line naming what could not be proven, so an unchecked app can never
read as a clean one.

Two things rotation can never reach are **reported and never deleted**: scratch
validator ledgers (`*/test-ledger`) and stray files at the projects root.
Removing a whole data directory is a different risk class from truncating a log,
so that call stays with Alex McRitchie.

#### turf-vault build output: never `cargo clean`

`turf-vault/target` is Cargo build output, and it grows to gigabytes. **But
`target/deploy/` holds the program keypairs**: `turf_vault-keypair.json` (devnet),
`turf_vault-mainnet-keypair.json` and `turf_vault-mainnet-v2-keypair.json`.
`.gitignore` ignores them, so git cannot bring them back. Delete only the three
build folders, and keep `target/deploy` and `target/idl`:

```bash
cd /Users/alex/projects/turf-vault
ls target/deploy                       # before: the 3 keypairs
rm -rf target/debug target/release target/sbpf-solana-solana
ls target/deploy                       # after: the same 3 keypairs
```

Never run `cargo clean`, `anchor clean` or `rm -rf target`: each one deletes the
keypairs. The same rule applies to the `target/` in a turf-vault desk; compare its
`target/deploy` keypair hashes with the primary's before you remove the desk.

### Step 5 — Contract the band, then check the machine

```bash
bin/agent-worktree snapshot --write   # registry only — does NOT touch the band
bin/agent-worktree scale in           # contracts ONE 10-slot step per call — repeat
bin/agent-worktree scale status       # read the result
bin/agent-worktree doctor             # stale pids, missing DBs, orphaned Redis
```

`scale in` **refuses the whole step if ANY allocated DB sits above the target**,
so one live session near the top of the band blocks the entire contraction. Free
the highest desks first, and expect the band to stay wide until they close. A
full 55 → 20 contraction is four calls, not one.

`doctor` names the databases of the desks it knows. The databases of desks removed
before the teardown dropped them need the orphan sweep. It keeps every database a live
desk owns, and it refuses the whole run when a repo or the cluster cannot be read:

```bash
bin/agent-worktree sweep-orphan-dbs           # dry run: the list, with open connections
bin/agent-worktree sweep-orphan-dbs --apply   # drop them; a DB with a connection is skipped
```

Kill stale stack pids and drop orphaned per-desk databases that `doctor` names. File
anything you are unsure about on the desk ledger (`bin/agent-worktree cleanup --write`)
rather than deleting it.

> **The reclaim no longer dirties the primary.** Its audit rows land on the board
> (`DeskRecord`, visible on the Desks panel at `/deployments`). A markdown ledger used to
> take them, and because a sweep runs from the primary — which sits on `main` — the rows
> could never be committed: **166** of them were stranded across twelve "restore later"
> stashes and the primary's own uncommitted tree. They reached the board on 2026-11-01
> (`source: import`), and the markdown ledger is retired. **A
> teardown now REFUSES when the board is unreachable**, and it refuses *before* anything
> is destroyed, so a failed write costs a re-run and nothing else. If you see that
> refusal, fix the board access and re-run the same command.

### Step 6 — Merged remote branches

```bash
bin/prune-branches --repo /Users/alex/projects/<app>         # dry run
bin/prune-branches --repo /Users/alex/projects/<app> --yes   # delete from origin
```

A `feat/*` branch goes only when it is merged and its task is shipped or archived,
with no open PR and no desk on it. "Merged" is a tip in `origin/main`, or a merged PR
whose head SHA is exactly the branch tip. The second rule reaches the hub branches
that the 08-13 history cut left outside main's ancestry. Each delete is leased on
the tip the plan saw.

## The "no space" fast path

When an agent reports it cannot allocate, run the census (step 1) and read one
number:

| What the census says | What it means | Do |
|---|---|---|
| band `free: 0`, `current` < `physical` | the band is full but the machine has room | step 2, then step 5's `scale in` is not needed — allocation auto-grows |
| band `free: 0`, `current` == `physical` | the hard Redis ceiling | step 2 to free slots. Only `bin/agent-worktree scale --provision` raises it, and it RESTARTS Redis and bounces every running stack — leave that for the QA/infra lane |
| disk pressure, band healthy | regenerable disk | step 4 |
| a desk will not boot or its DB is missing | orphaned per-desk state | step 5's `doctor` |

Report which of these it was. "Ran out of space" and "the band hit its physical
ceiling" are different problems with different fixes, and only one of them is
solved by sweeping.

## Exit Seam

The machine is carrying only live work. Report:

- worktrees reclaimed, and **any withheld and why** (the `rationale:` line)
- Redis band before → after, and whether the floor or a high desk stopped it
- **reclaimed bytes** from the artifact sweep, labelled **this machine only**
- **the audit's `rotation_verdict`**, and **any app named `LOOSE` or `NONE`** by
  the logger audit — name each one, and say plainly that its local logs are still
  growing to Rails' 100 MB default
- **any app the audit could not boot, with the reason** — a `LOG CAP NOT PROVEN`
  app is reported alongside the loose ones, never folded into the clean count
- stale pids killed, orphaned databases dropped
- **any `teardown-leak:` pid** the reclaim left running, and what `ps` said it was
- anything appended to the ledger rather than removed

On a clean run, report "nothing to reclaim" — and note that a no-op reclaim can
still sweep real disk. The two halves are independent.

## Conclude with an improvement — REQUIRED

**Every run of this act ends with one concrete suggestion for making the next run
smaller.** Not a summary of what was swept: a proposal about the architecture or
the process that produced the mess.

This is the point of the act. Sweeping is maintenance; the sweep's own numbers
are the only regular evidence the house gets about which of its habits leak.
A run that reports bytes and stops has thrown that evidence away.

Ground the suggestion in what THIS run measured:

- **What came back?** A desk class, an app, a directory that also filled last
  time is a design problem wearing a housekeeping costume.
- **What was withheld, repeatedly?** A gate that keeps refusing the same desk is
  either protecting something real that nobody has resolved, or miscalibrated.
- **What needed a hand-path?** Step 3 exists because the reclaim cannot take
  unmerged desks. Every desk that reached it is a candidate for automation.
- **What surprised you?** A trap you hit is a trap the next agent hits.

State it as: **the observation, the cost, and the proposed change** — one short
paragraph, no more. File it in
[`../../../maintenance/parking-lot.md`](../../../maintenance/parking-lot.md) when
it needs building, and say in the report where it went. If the run genuinely
surfaced nothing new, say that plainly rather than inventing a suggestion — but
say it, so the silence is a finding rather than an omission.

## Related

- [`archive-shipped.md`](archive-shipped.md) - Steffon's board closeout, which
  runs this sweep as part of its own procedure.
- [`../../mason/sops/clean-up.md`](../../mason/sops/clean-up.md) - Mason's
  board-to-zero act, which calls this one for the infra half.
- [`../../../modules/worktrees.md`](../../../modules/worktrees.md) - the worktree
  launcher, the Redis band, and the lifecycle verbs.
