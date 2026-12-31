# DevOps Task Board
<!-- kind: reference -->

McRitchie Studio's task board is the durable coordination surface for feature,
bug, QA, release, and cleanup work. Chat can start work, but task metadata is
the handoff that survives across agents, PRs, QA deploys, production deploys,
and cleanup.

This file covers the **workflow** (stages, metadata, duties). For the **HTTP
API** an agent uses to authenticate and create/move tasks — auth secret, bearer
token, endpoints, writable fields, and the normalizer footguns — see
[`task-board-api.md`](task-board-api.md).

## Board Addresses

The board and its insight pages live under `/devops`, and their crumb trail
starts at **DevOps** (Alex McRitchie, 2026-11-07). The older addresses answer
`301` to the new ones, with the path suffix and the query string kept, so a
printed link still works. Print the new address.

| Page | Address | Was |
|------|---------|-----|
| Board home (the Deploy lane) | `/devops` | `/deployments` |
| Build lane board | `/devops/tasks` | `/tasks` |
| One task (and its `edit`, `sizing`, `review_events`, `local_review`) | `/devops/tasks/<slug>` | `/tasks/<slug>` |
| Recent tasks | `/devops/tasks/recent` | `/tasks/recent` |
| Every release | `/devops/deployments` | `/deployments/all` |
| One release | `/devops/deployments/<release>` | `/deployments/<release>` |
| Triage | `/devops/triage` | `/triage` |
| Stages · the SOP | `/devops/stages` · `/devops/stages/sop` | `/stages` · `/stages/sop` |
| Epics · one epic | `/devops/epics` · `/devops/epics/<slug>` | `/epics` · `/epics/<slug>` |
| Sessions (every agent session of the last 60 days, whether it ran `/wrap`, and its copyable `claude --resume` command) | `/devops/sessions` | new |
| Review hub | `/devops/review_events` | `/review_events` |
| Intelligence | `/devops/intelligence` | `/intelligence` |
| Insight Bank | `/devops/insights` | `/mason/insights` |
| Pipeline | `/devops/pipeline` | `/mason/pipeline` |

The agent pages (Agents, Pokédex, Activities, Dreams), the per-session heartbeat
(`/mason/heartbeat`) and the API (`/api/v1/...`) did not move.

## Flat Tasks First

Do not create parent/child task trees by default. Deliver increments of work as
flat tasks. Tasks that must ship together do so by riding the same release
candidate — the sweep promotes everything on `accepted` in one batch, so
"promoted together" is the default, not something you tag for.

Use parent/child modeling only after flat tasks prove too weak in operations.

- **The board holds only startable work** (Alex McRitchie, 2026-09-19). Do not file a
  `designed` card for work that waits on a gem release, another PR or his ruling: a
  `--depends-on` edge records why it is stuck, not that anyone can start it. Keep
  the note where the next worker meets it; file the card when the blocker clears.
- **Fold small follow-ups; keep the board clean** (2026-10-09: "I'm getting task
  fatigue"). Small, low-risk follow-ups from one epic are one task with one commit
  each, and a reviewer's small note is fixed inside the open PR.
- **Fold two larger cards into one task only on a shared artifact**: a file, constant
  or test both touch, where one fix needs the other's. A shared theme is not a
  seam: no single test certifies it, and a revert of one half takes the other.

## Required Task-Tracking Rule

Every feature, bug, QA, release, cleanup, or active-doc change that may produce
a branch, PR, QA deployment, production deployment, or cleanup follow-up must
have a McRitchie Studio task-board item. Chat, `bin/agent-worktree`, GitHub PRs,
and `bin/qa-intake` are supporting channels; they do not replace the task.

Create or update the durable handoff task in production McRitchie Studio at
`https://mcritchie.studio` before implementation starts. Local, QA, and
worktree task boards are only for testing task-board behavior; they are not
durable handoff records. If an agent records task metadata outside production
while implementing, the agent must backfill or update the production task before
PR handoff.

If Alex McRitchie starts work in chat and no task exists yet, the feature agent
creates a flat production task from the ask before allocating a worktree or
editing files. If a task already exists, the agent updates that task instead of
creating a duplicate.

`bin/task begin` runs `bin/session-preflight <task-slug>` on the desk before the
claim. It is the start-of-session counterpart to `bin/dor-check`: it reads latest
task feedback, the branch's distance from `origin/accepted`, PR merge/check state,
same-file overlap with open or recent PRs, the installed entry docs, stale
terminology in the branch's own changed files, and the required test tiers from
`config/feature_shapes.yml`. It fails on a tree it cannot describe (the wrong
checkout, an unreadable task), on an open PR's failures (a conflict, no CI, a red
check), and on stale terminology the branch added; everything else is
information. `begin` validates the shape and its
metadata when it creates the task, `bin/submit` and the merge gate check duplicate
migration installs on the final diff (`bin/lib/migration_collision.rb`), and
`bin/dor-check` holds the shape gate. Non-code kinds (`chore`, `cleanup`, `docs`)
skip that gate only when the **observed diff** earns it: a file is
non-behavioral only if it is provably prose (`*.md`) or inert media, judged by
**file type, never by directory**, so `docs/agents/setup.sh` gates like any other
script while `docs/agents/sop.md` skips. Anything else (`.github/workflows/*`,
`Gemfile`, `config/*.yml`, `bin/*`, migrations, `test/**`) forfeits the
exemption. See [gates/dor.md](gates/dor.md).

Feature agents should first identify the feature and accumulate acceptance
criteria until the agent and Alex McRitchie are aligned on the goal. The task is
the durable version of that alignment. Exceptions are narrow conductor sessions
such as Avi running the DevOps/QA cycle, pure read-only audits, and explicit
release/deploy lanes; those sessions still update tasks when they change
handoff state.

Use one task per independently reviewable increment. For a vertical feature
that touches multiple repos and ships together, either use one task with all
repos listed in `repositories`, or separate flat tasks whose ordering you record
in `dependencies` when one must ship before another.

Minimum task setup before implementation:

- `title` and `description` summarize the user-visible ask.
- `kind` is `feature`, `bug`, `chore`, `qa`, `release`, or `cleanup`.
- `worktree_slug` is the human-readable feature handle used for the branch,
  worktree path, terminal context, and local stack. The app-generated
  `Task.slug` remains the immutable production task id.
- `repositories` lists every repo expected to change.
- `acceptance` records concrete acceptance criteria. If the ask is ambiguous,
  confirm criteria with Alex McRitchie before building.
- `risk_tags` captures likely risk such as `auth`, `email`, `solana`,
  `payment`, `migration`, `ui`, `provider`, `docs`, or `deploy`.
- `test_plan` records the checks the agent expects to run.
- `checks_run` records the checks actually completed before handoff.
- `requires_release_conductor` is `true` when production deploy, gem publish,
  provider config, env vars, data correction, credentials, or migration/backfill
  handling may be needed.

Stage movement:

1. Create captured work in `designed` once acceptance criteria are clear enough
   to track.
2. Move to `building` when an agent claims the task and creates or enters the
   worktree.
3. Before opening the PR, use the Operator Validation Gate when the work has a
   local UI or inspectable workflow Alex McRitchie should approve.
4. Move to `submitted` only after the branch is pushed, the PR exists, the
   local URL is recorded when applicable, and `checks_run` records actual
   feature-agent verification.
5. `reviewed` is review's move, not yours: on a merge-ready verdict the
   pr-review primary merges the PR into `accepted`, stamps `merged: accepted`,
   and moves the task (`reviewed` ⟺ the code is on `accepted`).
6. `assembled` is the `qa-release` sweep's move: it promotes all of `accepted`
   onto `release` per repo (a fast-forward, or the batch PR only when `release` has
   diverged), deploys QA, and flips members to
   `assembled` only on QA-green, recording QA URL, release SHA, and checks.
7. Move to `shipped` only after the final approved target is deployed or otherwise
   complete, post-deploy verification is recorded, and cleanup status is clear.
8. Use `blocked` for a real blocker that needs new action, and `archived` for
   historical or cleaned-up work.

Handoff connections:

- Set `devops.worktree_slug` to the human-readable worktree slug. The generated
  `Task.slug` is not human-readable and should not be manually changed.
- Bind the production task to the local stack with
  `bin/agent-worktree bind-task <app> <worktree-slug> <task-slug-or-url>`.
- The PR body and final handoff should lead with the task URL before the PR URL.
- The task must record `branch`, `pr_url`, `local_url` when applicable,
  `qa_url` after QA deployment, `production_url` after production deploy,
  `test_plan`, and `checks_run`.
- `bin/qa-intake` should be used by Avi to discover worktree/PR state, but Avi
  should join that queue back to tasks and leave feedback on the task or PR when
  metadata is missing.
- Final handoff should name the task, PR, release slug when present, URLs,
  `checks_run`, deployment SHA/release, and cleanup decision.

## Operator Validation Gate

Use this gate when a feature agent has built enough for Alex McRitchie to inspect
locally. Ask BEFORE opening the PR — that is still the flow — but a request you
set at `building` now SURVIVES the handoff and keeps pulsing while the task sits
in review, so a ship no longer costs you the request (fixed 2026-09-09).

1. Start or verify the task worktree stack, and record the reviewable URL:

   ```bash
   bin/agent-worktree up <app> <task-slug>
   bin/task update <task-slug> --local-url http://localhost:<port>/<path> --approval waiting
   ```

2. Add a `handoff` note describing what changed, what to inspect, and any known
   caveats. The task remains in `building` while waiting for operator approval.
3. In chat, put the local URL in a standard top-level line:

   ```text
   Task: https://mcritchie.studio/devops/tasks/<task-slug>
   Local Demo: http://localhost:<port>/<path>
   Local Inbox: http://localhost:<port>/_studio/local_emails   # only for email/auth flows
   ```

4. The board treats `devops.approval_status=waiting` as an attention state: the
   card ranks above its stage peers, pulses, and flashes a card-width **WAITING
   APPROVAL** bar. Clicking that bar bounces to the LOCAL stack's dev-only mint
   endpoint (`/_studio/local_review`, studio-engine >= 0.19), which signs
   Alex McRitchie in on THAT server and lands him on the page under review — the
   board itself cannot mint a session for another server, which is why it hands
   off instead of minting. It refuses any `local_url` that is not loopback.
5. If Alex McRitchie approves, finish DoR, commit, push, open the PR, and hand off.
   If he has not answered yet, hand off anyway — `bin/submit` carries the request
   into `submitted` and the card keeps pulsing in the review column.
6. If changes are requested, set `--approval changes_requested` and keep the task
   in `building` until the next validation packet is ready.
7. A `waiting` request is legal for as long as the LOCAL DEMO it points at can be
   served: `designed`, `building` and `submitted` (plus `blocked`, which parks the
   task on `building`). The window closes at `reviewed` — the work has merged onto
   `accepted`, so the question the request was asking (*ship it as built?*) has
   already been answered by the merge, and the branch the demo was served from is
   no longer the thing under review. **Not** because the desk is gone: this
   paragraph used to say `cleanup --reclaim` could take it from that moment, and
   since the stage channel landed (`stage_hold`, 2026-09-20) the reclaim WITHHOLDS
   a bound desk until `shipped` or `archived` — the desk outlives the window it
   once explained. **Any** save at `reviewed` or later settles an open request to
   `none` — settled, NOT
   `approved`: the operator never granted anything, and faking a grant would
   misreport the acceptance metric. This is an invariant re-asserted on every
   save, not a one-shot transition: until 2026-07-27 it fired only on the one
   stage-move save, so a later wholesale devops echo restored `waiting` and the
   badge rode all the way to `shipped`.

   **The seam used to sit at `submitted`, and that was the bug** (fixed
   2026-09-09). The documented flow above tells a builder to ask before the PR,
   and the documented `bin/submit` then discarded the request on its move to
   `submitted` — measured three times in one night, on turf PRs 644, 647 and 653.
   Following the docs produced the discard every time, and the pulse is the only
   mechanism that asks for Alex McRitchie's attention at all.

8. **Already past `reviewed`? Record his answer where you stand — never move the
   task back.** From `reviewed` on, the code is on `accepted`: moving the task back
   to `building` un-merges nothing, it only makes the board show `building` for code
   that already landed, and the desk the request pointed at may already be
   reclaimed. If he answered in words, record it — `--approval approved` and
   `--approval changes_requested` are legal at every stage:

   ```bash
   bin/task update <task-slug> --approval approved
   bin/task update <task-slug> --approval changes_requested
   ```

   If you still need his eyes on merged work, point him at the QA candidate once
   the `qa-release` sweep deploys it. `--approval waiting` at `reviewed` or later is
   refused (a 422 naming the stage and the value). That 422 and the warning `bin/task
   move` prints when it announces a discarded request
   (`bin/task#warn_dropped_approval_request!`; its test runs both commands) carry
   one sentence, `lib/approval_request_remedy.rb#sentence`, which is the remedy
   above in full.

## Operator windows

Three clocks give Alex McRitchie a bounded time to answer, and name what happens
when he does not (design: `docs/agents/system/devops-v3-design.md`, section 6).
Every window is **derived** — a timestamp the task or release already carries
plus a length from `config/release_builder.yml` (`operator_windows:`) — so there
is no window column, and changing a length moves every countdown at once.

| Window | Opens from | Default | While it runs | On lapse |
|---|---|---|---|---|
| UI approval | `devops.approval_requested_at`, while `approval_status` is `waiting` | 10 min | the card's countdown chip beside the WAITING APPROVAL bar | review proceeds as today; the chip reads `unanswered, proceeding`; a later answer is still recorded |
| Escalation | `blocked_at` on a `dependency` block whose summary leads `Escalated:` | 20 min | the countdown chip on the card | the session applies the recommendation the block's feedback carries, labeled `auto-decision` |
| Production authority | the `ship_authorized` request `bin/release ship --mode timed` posts | 30 min | the Next Release card's countdown chip and its **Approve** button | the ship proceeds if G3 is green and no member carries an open escalation; otherwise it refuses and names why. `bin/release ship --mode cleared --clearance "<Alex McRitchie's words>"` records his chat clearance instead: no request, no window, no button, and the card names it as cleared in chat and unsigned |

The chip (`tasks/_window_chip`) sits beside the epic chip on the card and in the
Next Release card's badge cluster, ticks `mm:ss` from the server-painted value,
and renders identically on the page and on the live push. The task API carries
the same facts under `windows` (kind, `ends_at`, `remaining_seconds`, `lapsed`,
`label`), escalation first.

**Wait on a window from a session:**

```bash
bin/task wait-window <slug> [--interval 15] [--grace 60] [--json]
```

It polls the board until the open window is **answered** (the `Escalated:`
block cleared, or the approval request out of `waiting`) or **lapses**, and
prints what it saw. Exit `0` answered · `2` lapsed (the window end plus the
grace passed with it still open — proceed on the default above) · `1` the board
could not be read · `3` usage. It is bounded by construction: the loop's deadline
is the latest open end plus the grace, recomputed on every read.

**Grant production authority:** the Approve button on `/devops` (admin)
posts `POST /devops/deployments/<release>/ship_authorization`, which records the one
`ship_authorized completed` event under the conductor's own idempotency key —
so a grant and the ship's own completion stamp are one row. `bin/release ship
--mode ask|timed|auto|cleared` picks how authority is taken (default `timed`, from
`production_ship.mode`); `--yes` alone is `auto`; `cleared` records Alex McRitchie's chat
clearance from `--clearance "<his words>"` and opens no window; the recipe lives
in Steffon's `production-deploy` SOP.

**The release lane on the card.** The Next Release card says who is assembling the
release, who is shipping it, and what the production grant covers, in the sentences
`bin/release status` and a claim stand-down print (`Release::LaneLease` is the one
source). A holder is named by mascot, soul, the last four characters of its session
id, and since when. A grant covers everything on the release at ship time: the
`ship_authorized completed` event keeps the member set it was given over
(`metadata.scope`), and the card counts and names every member that joined after
it. The card names a person as approver only for the Approve button, which stamps
`metadata.owner_grant` from the signed-in admin and signs it; the board strips that
key from every other write and counts a marker only when its signature verifies for
its own row, so any other answer reads as recorded, with no approver (the
lines are tabled in Steffon's `production-deploy` SOP). The Last Release card keeps
the grant line as the record of what the approval carried. A claim taken or released and a grant recorded each update an open
`/devops` without a reload.

## Task Conversation and QA Feedback

The task board owns the durable conversation for an increment. `/devops/tasks` cards
show the latest feedback inline so agents can scan the queue without opening a
separate tool. Open the task detail page when you need the full thread or need
to add a note. The response taxonomy lives in
[`review-comment-taxonomy.md`](review-comment-taxonomy.md); use it when deciding
whether a note is a non-blocking clarification or blocking review feedback.

Use these activity types:

- `comment` for general coordination notes.
- `clarification` for non-blocking questions or answers that should not send the
  task back for rework by themselves.
- `qa_feedback` for review send-backs (the pr-review primary's `bin/task block
  --kind rework --agent carl` posts one), QA blockers, failed checks, missing metadata, or
  changes requested before merge/deploy.
- `handoff` for feature-agent responses, rebase notes, local proof URLs, or
  "ready again" messages after addressing feedback.

Reviewers record their structured verdicts as `comment` activities with
`metadata.kind=scout_report`, written by `bin/devops-cycle --record-scout-report`,
which both review role SOPs run
([primary](../agents/carl/sops/pr-review-primary.md) step 5,
[light](../agents/carl/sops/pr-review-light.md)). The outcomes are `merge-ready`,
`wait-for-ci`, `request-changes`, and `conductor-review`.

A report is evidence; the **primary** owns the verdict and acts on it. On
`merge-ready` it merges the feat PR into `accepted` (`gh pr merge --merge`) and moves
the task to `reviewed`; the board derives `merged` from GitHub, so nobody stamps it. On
`request-changes` it blocks the task back to the builder with `bin/task block
<slug> --kind rework --feedback "…" --agent carl`, which posts the `qa_feedback` the builder
reads — plus a PR comment when the feedback is tied to changed code or CI. Nobody
in review deploys, publishes a gem, rotates credentials, force-pushes, or takes over
a branch.

When the feature agent returns, the agent should read the task conversation,
address each open `qa_feedback` item, add a `handoff` note with what changed,
update branch/PR/local URL/check metadata if needed, and move the task back to
`submitted` when ready.

Agents can read or write the same thread through the Activities API:

```bash
GET /api/v1/activities?task_slug=<task-slug>
POST /api/v1/activities
```

Post payloads should include `task_slug`, `activity_type`, `description`,
optional `agent_slug`, and optional `metadata`. API calls require the app's API
bearer token. The HTML task page remains the operator-friendly source of truth.

⚠️ **PARSE THE BODY — AND NEVER COUNT THROUGH A LENIENT PARSE.** A hand-rolled
read of this endpoint is a documented trap with two layers.

The first: `TaskBoard.request` returns a `Net::HTTPResponse`, and
`Net::HTTPResponse#[]` is the HTTP **header** reader — so `response["data"]` is
`nil`, `Array(nil)` is `[]`, and a row count comes out **0 with no error
raised**. It cost the two-bounce circuit breaker its entire working life
(`/tasks/circuit-breaker-check-always-zero`).

The second survives the obvious fix: `TaskBoard.parse_body` is **lenient by
design** — `{}` on an empty or non-JSON body — so parsing correctly and *then*
reading `["data"]` still scores an unreadable answer as **zero rows**. A proxy's
HTML error page, a truncated response, and an expired 24h token all land there,
and for a safety count empty is the reassuring answer
(`/tasks/board-parse-silently-returns-empty`).

So pick the reader by what you are about to do with the answer:

| Doing what | Use | On an unreadable body |
|---|---|---|
| Rendering, logging, plucking an optional field, reading an error page | `TaskBoard.parse_body(res)` | `{}` — renders something |
| **Counting, testing `.empty?`, concluding "none, therefore proceed"** | **`TaskBoard.rows!(res)`** | raises `TaskBoard::UnreadableResponse` |

`rows!` takes either a response or an already-parsed payload, so a CLI whose
`api` wrapper parses leniently for its error line can still count strictly:
`TaskBoard.rows!(payload)`. An `[]` from `rows!` means genuinely none.

Prefer an existing command over a fresh hand-roll: **`bin/task bounces <slug>`**
counts prior send-backs and refuses to answer a read it could not make.

## Stage Flow

> **Canonical stages (two-workflow model).** The live board runs **Build**
> (`designed → building → submitted`) and **Deploy** (`submitted → reviewed →
> assembled → shipped`), plus `blocked` (side) and `archived` (terminal). The code
> walks a three-rung ladder, **`accepted` → `release` → `main`**. A feature PR
> targets **`accepted`**; **`reviewed`** = review merged it there (`reviewed` ⟺
> code on `accepted`); **`assembled`** = the `qa-release` sweep (`bin/release
> prepare`) promoted all of `accepted` onto `release` (a fast-forward per repo, or
> the batch PR only when `release` has diverged) and QA went green; **`shipped`** = `production-deploy` (`bin/release ship`)
> fast-forwarded `release → main`. Full spec:
> [`devops-cycle-design.md`](../system/devops-cycle-design.md) §1.

The board stages should mirror the release path, not generic activity buckets:

| Stage | Use when |
|---|---|
| `designed` | Scope and acceptance criteria are clear enough to track |
| `building` | A feature agent is actively implementing or fixing the task |
| `submitted` | Branch is pushed and the PR (into `accepted`) is ready for review |
| `reviewed` | Review merged the PR into `accepted` — the code is on `accepted` |
| `assembled` | The sweep promoted `accepted` onto `release` and the QA candidate is green |
| `shipped` | Production or final approved target is shipped and verified |
| `archived` | Historical or cleaned-up work that should not appear on the active board |

`blocked` is **not a stage** — it's an ATTRIBUTE of a `building` task (`blocked_at`
+ `blocked_from` + `blocked_by` + `block_kind`, set via `bin/task block` / `PATCH
/api/v1/tasks/:slug/block`). A blocked task rides the Building column with a red
glow until it's resumed or advances.

### "Was this task sent back?" — do NOT ask the block fields

A `--kind rework` block returns the task to **`building`**, deliberately: `blocked`
reads as *not in the pipeline's court* (an env blocker, a dependency, QA waiting on
someone else), and a rework is squarely in the **builder's**. The cost is that a
resubmission and a fresh build are the same shape, and three fields will confidently
tell you nothing is wrong:

| Field | What it actually answers | What it CANNOT answer |
|-------|--------------------------|------------------------|
| `blocked_at` / `block_kind` / `blocked_from` | Is there a LIVE block right now? | Was this task ever sent back? They are null after a rework block, **by design**, and `Task#clear_block_on_forward_move` NULLs them on any forward move. |
| `unresolved_feedback` | The TEXT of an open send-back | Whether the work answering it landed. It is cleared only by an explicit `bin/task note <slug> --handoff "…" --resolves-feedback`, never by the fix landing — so it reads blocked forever after an un-ceremonied fix, and reads clear after a ceremony with no fix behind it. |
| `bin/task list --stage blocked` | Tasks carrying a LIVE block right now. It resolves through the `Task.blocked` scope — a `building` task with `blocked_at` set — not the stage column. | Whether this task was ever sent back. A resubmission moves the task forward, which NULLs `blocked_at`, so a bounced-then-resubmitted task drops out of this listing exactly like one that was never blocked. |

**Measured, 2026-09-01→02** (`stale-engine-web3-comments` / turf PR #513): all three
answered "no block" while `bin/task bounces` read `BREAKER: TRIPPED` and the PR head
had not moved since the send-back. The task was promoted to `submitted` and a
reviewer briefed that a merge-ready verdict was on record — one step from a correct
verdict becoming send-back 2 of 2, which escalates to Alex McRitchie over a
resubmission that never happened.

**Ask the tree instead.** The board now serves a `resubmission` verdict on every task
(`Task::Resubmission`), rendered as a card bar plus a task-page banner, and carried in
the API record — so `bin/task show <slug> --json | jq .resubmission` answers it with no
new command to learn:

| `state` | Meaning |
|---------|---------|
| `fresh` | No send-back on the ledger — an ordinary build |
| `unaddressed` | Sent back, and the PR head has **not moved** since. Reviewing this re-reads the tree that was already bounced |
| `addressed` | Sent back, and the head moved after the bounce |
| `unknown` | Sent back, but no ingested CI run resolves the head on one side. **Never read this as `addressed`** |

It counts a send-back exactly as `bin/task bounces` does (both read
`BounceLedger::COUNTABLE_KINDS`, so they cannot drift), and carries
`breaker_tripped` + `bounce_count` so the circuit-breaker state is visible where a
reader already is. A `resolves_feedback` handoff deliberately does **not** override an
unmoved head — that claim is precisely what lied in the measured case.
`addressed` says the head MOVED, not that the finding was fixed: merging the base
in moves it too. Before re-reviewing, compare the blobs of the files the bounce
named (`git rev-parse <old-head>:<file>` against the new head).

**A stage is a value, not a lock.** Another session can move an `archived` task
back out and build it. Re-read at wrap every task you moved, and tell Alex McRitchie that
archiving parks work rather than deleting it.

Do not skip `assembled` for user-facing app changes. Do not move a task to
`shipped` for production work until production has actually deployed and the
post-deploy check has passed.

## Timeline Inspection Views

Two read-only Postgres views project the task + release lifecycle in **logical
stage order** — the order the pipeline PROGRESSES through — so `psql` / a DB
browser reads a lifecycle left-to-right instead of hunting alphabetized columns.
(The physical column order is alphabetical, a past rebuild, and Postgres can't
reorder in place; hence a view.)

**Logical, NOT chronological.** `release_timeline` mirrors `Release::STAGES` — the
same canonical order the /devops tracker uses. Release stamps deliberately
land OUT of wall-clock order: `assembling_started_at` is stamped back at MERGE time
(`Conductor.sweep!`) and `qa_deploy_started_at` before the QA deploy, so both land
BEFORE `qa_green!` stamps `tested_at`. That is by design — it is precisely why
`Release#current_stage` is documented MONOTONIC over these stamps. Do **not** "fix"
the views by re-ordering them to chronology: logical progress order is the product.

- **`task_timeline`** — a **status header** (`slug, title, stage` + the block set
  `blocked_at, blocked_from, blocked_by, block_kind` — when / from where / who /
  why), then the lifecycle chain: `created_at, updated_at →
  started_at → g1_testing_started_at, g1_testing_finished_at,
  g1_failed_at (frozen: nothing writes them since the local cert retired) → submitted_at, reviewed_at, assembled_at, completed_at,
  archived_at`, then the cache stamps `gates_cached_at, testing_phases_cached_at`.
  The block set is a HEADER, **not** the first link of the chain:
  `Task#clear_block_on_forward_move` NULLs all four the moment a task leaves
  `building`, so they carry values only while it is CURRENTLY blocked.
- **`release_timeline`** — `slug, state → created_at, updated_at →
  testing_started_at, tested_at → assembling_started_at, assembled_at →
  qa_deploy_started_at, qa_deployed_at → confirming_started_at, confirmed_at →
  prod_deploy_started_at, shipped_at → abandoned_at,
  duration_metrics_cached_at`.

**Always NULL today** (kept so the declared lifecycle stays complete — deliberate,
not oversight): `releases.testing_started_at` (no producer; tracker node 1 greens
off `assembling`).

Created by a plain `execute "CREATE VIEW …"` migration — DROP+CREATE, so `up` is
re-runnable; never `CREATE OR REPLACE` (Postgres cannot reorder an existing view's
columns, and order is the whole point). **Caveat:** with the `:ruby` schema format a
raw `CREATE VIEW` does NOT dump to `schema.rb`, so a fresh `db:schema:load` (test/CI
databases) will NOT have them — they are operator-inspection-only; don't back a
model or suite assertion on their existence in every environment.

### Operator footguns

1. **A schema-load rebuild loses them permanently.** `schema.rb` carries
   `assume_migrated_upto_version`, so a database REBUILT from the schema (e.g.
   `heroku pg:reset` + `db:schema:load`) marks the view migration ALREADY APPLIED —
   a later `db:migrate` SKIPS it and that database has no views, forever. After any
   schema-load rebuild, re-run the migration's `up` (it is idempotent) or execute
   the two `CREATE VIEW` statements directly.

2. **The views PIN every column they select — and the failure is CI-INVISIBLE.** A
   plain Postgres view hard-depends on each of the 36 columns it SELECTs (20 task +
   16 release). A future `DROP COLUMN` / `RENAME COLUMN` on any of them will ERROR
   unless the view is dropped first — and because the views do NOT exist in the
   test/CI database (the caveat above), such a migration **passes CI and fails on
   the production deploy**. Rule: if you drop or rename any column these views
   select, `DROP VIEW release_timeline, task_timeline` first and recreate them in
   the same migration (`db/migrate/20261009200000_drop_dead_columns.rb` is the
   pattern), and put the new SQL in `db/views/`.

## Task Metadata Contract

Tasks carry DevOps metadata in `tasks.metadata["devops"]`. The UI exposes these
fields, and agents may also write them through the JSON API with a top-level
`devops` object. Three names live OUTSIDE it, as top-level Task columns —
`release_slug` (the sweep's, read-only), `dependencies` (`--depends-on`) and
`epic_slug` (`--epic`) — and a `devops` write to any of them is a 422; each has
its own section below.

Four keys live in BOTH places: `pr_url`, `branch`, `approval_status` and
`session_id` (`Task::DEVOPS_MIRRORED_KEYS`) are devops keys AND indexed task
columns, because the board sorts on `approval_status` and the merged-PR webhook
finds a task by `pr_url` and `branch`. Write them exactly as before (`--pr-url`,
`--branch`, `--approval`, or a `devops` write): the key stays the write surface,
and every save copies it into its column (`Task#mirror_devops_columns`), so a
cleared key clears the column. Readers take the column and fall back to the key.
`approval_status` accepts only `waiting`, `approved`, `changes_requested` or
`none`; anything else is a 422. Rows saved before the columns existed are copied by
`bin/rails tasks:backfill_devops_columns` (idempotent; it fails while any row
still diverges). Retiring a key moves its name into `Task::DEVOPS_COLUMN_KEYS`,
which only happens once nothing writes the key.

Supported fields:

| Field | Meaning |
|---|---|
| `kind` | `feature`, `bug`, `chore`, `qa`, `release`, or `cleanup` |
| `worktree_slug` | Human-readable feature handle used for the worktree path, branch, terminal context, and task binding |
| `repositories` | Repos touched by this increment, such as `mcritchie-studio` or `turf-monster` |
| `branch` | The feature branch, opened as a PR into `accepted`. Every repo keeps persistent `accepted` and `release` branches (same names everywhere): review lands feature PRs on `accepted`; `release` is the QA candidate. |
| `pr_url` | GitHub PR URL |
| `local_url` | Worktree review URL, rendered as the `Local Demo` card button |
| `approval_status` | Operator validation state: `waiting`, `approved`, `changes_requested`, or `none`. `waiting` floats and pulses the card, and is legal wherever the local demo it points at can still be served: `designed`, `building` and `submitted`. **Asking for it at `reviewed` or later is REFUSED** — a 422 naming the stage and the value, so `bin/task update <task> --approval waiting` exits NON-ZERO there instead of reporting success for a write that reaches nothing. Ask before the work merges; a request set at `building` SURVIVES `bin/submit` and keeps pulsing through review (fixed 2026-09-09 — the seam used to sit at `submitted`, so the documented ship discarded it). A `waiting` request the task carries into `reviewed` never blocks the merge; it settles to `none` (never a fabricated `approved`) and the board posts a comment on the task addressed to whoever asked, saying the work merged with the request unanswered — a state-machine settle, not a request. `--approval approved` and `--approval changes_requested` stay legal at every stage, so a decision the operator gave in words is always recordable |
| `approval_requested_at` | Server-stamped ISO8601 timestamp when approval first enters `waiting` |
| `approval_request_dropped_at` | Server-stamped ISO8601 timestamp of the LAST time a pending `waiting` request was discarded by a save past the request stages. **Merging destroys a pending request**: a request that survives the handoff is settled to `none` when review moves the task to `reviewed`. That is deliberate (the work has merged and the desk serving the local demo is reclaimable, so the request points at a page nobody can open). `bin/task move` prints a loud warning naming the discarded request, and this stamp is the durable receipt it compares. The warning asks whether **THIS move** dropped it, never how OLD the stamp is, so a move **into** `designed`/`building`/`submitted` is silent and one drop is announced exactly once. The verdict is `bin/task#move_dropped_approval_request?`; the note above `bin/task#APPROVAL_REQUEST_STAGES` names the real drops it cannot see, and `test/lib/task_move_approval_drop_test.rb` drives each of them. After the move `approval_status` reads `none` either way, so a quiet move is weak evidence, never a receipt. **Get the operator's eyes BEFORE the work merges** |
| `approval_requested_by` | Server-stamped soul slug of whoever FIRST opened the request: the write's soul actor, else `built_by`, `persona`, or the assignee. Blank when none is a known soul, never a session id. A caller-supplied value wins, and a re-request keeps the first setter. The settle's note at `reviewed` is addressed to this soul |
| `approval_approved_at` | Server-stamped ISO8601 timestamp when approval first enters `approved`. Any lane may record the grant — the board UI, or an agent writing down an approval the operator gave in words (`bin/task update <task> --approval approved`) |
| `qa_url` | Stable QA URL or specific QA route |
| `production_url` | Production URL or specific production route |
| `requires_release_conductor` | `true` when production deploy, gem publish, provider config, or env change is involved |
| `risk_tags` | Short tags such as `auth`, `email`, `solana`, `payment`, `migration`, `ui`, `provider` |
| `acceptance` | Acceptance criteria, one item per line |
| `test_plan` | Checks the feature agent expects to run, one item per line |
| `checks_run` | Checks actually completed before the current handoff, one item per line |
| `post_deploy_cmd` | Command `bin/release` runs **verbatim against the deployed app** (QA on `prepare`, prod on `ship`) after migrations, so a seed/backfill isn't run by hand. Must be **narrow, prod-safe, and idempotent** — **never a bare `db:seed`** (see safety rule below). A migrations-only diff defaults it to `none` (the release phase runs migrations); a seed sets a command or `none`. Two members declaring the same work **on the same app** run **once**: the plan folds the interchangeable runner spellings (`bundle exec` / `bin/` / `./` / `rails` / `rake`) and stamps the `[post-deploy]` check on both. **That prefix is the only thing normalised** — everything after the runner is compared **verbatim**, case and whitespace included, so a command differing by one space inside a quoted argument does NOT fold and runs twice. The bias is deliberate: a false split repeats idempotent work (merely slow), while a false merge silently skips declared work and still stamps that member's check green. |

**The command's EXIT STATUS is its verdict — and the only thing that is.**
`bin/release` runs it under `heroku run --exit-code` and decides pass/fail on
that status alone. The output is **read but never judged**: the captured stdout
is echoed into the release log (`print(out)`), and `parse_test_counts` scans it
so the telemetry line can carry a `12 runs, 0 failures` summary — a read wrapped
in a `rescue` exactly so telemetry can never change a release's outcome. Nothing
the command PRINTS can pass or fail it. A command that prints its own failure
and exits 0 records the hook **GREEN** and the release ships past it. So a
command that can partially fail must compare what it did against what it should
have done and exit non-zero on the shortfall.
`tasks:backfill_testing_phases` and `releases:refresh_duration_metrics` are the
worked examples — and they pick DIFFERENT skip allowances on purpose. The
backfill walks every task, so it tolerates a few isolated poisoned rows
(`BACKFILL_MAX_SKIPPED`); the refresh walks a set bounded by `LIMIT`, where a
flat allowance would swallow the whole population, so it tolerates none by
default (`REFRESH_MAX_SKIPPED`). Size the allowance to the POPULATION, and
measure against what the command actually selected rather than against its
ceiling.

**`BACKFILL_MAX_SKIPPED` — the backfill's escape hatch, and the three things it
cannot do.** `tasks:backfill_testing_phases` tolerates **5** individually-skipped
tasks by default (`Task::TestingPhases::BACKFILL_SKIP_ALLOWANCE`) and aborts the
release past that. Raise it for a known-bad row by setting
`BACKFILL_MAX_SKIPPED=<n>` on the `heroku run`. Zero would be stricter and is the
wrong trade — this hook runs AFTER the code is live, so an abort leaves a
half-shipped release for a human to unwind, and one genuinely poisoned event
history must not wedge every future release. It stays an escape hatch, not a
switch, and it cannot be widened into one:

| It cannot… | Because |
|------------|---------|
| **…be disarmed by a garbled value** | Only a bare digit string is honoured (`/\A\d+\z/`). `lots`, `5x`, `-1`, and an empty string all fall back to the **default of 5** — never to "unbounded". A typo in a deploy env var must not be the thing that lets a broken backfill ship. |
| **…authorise skipping half the board** | The allowance in force is `min(requested, ceiling)` where `ceiling = max(5, attempted / 2)`. On a board of ten rows or more that ceiling **is** half, so no override gets past it — a run that skipped half is systematic by definition, which is the condition the guard exists to catch. The floor at the default means the ceiling can only ever LOWER an override, never tighten the un-overridden guard: a 6-row board still tolerates its 5 poisoned rows. When a value is cut down the abort says so (`BACKFILL_MAX_SKIPPED=999999 capped to 10`), so the number you read is one you can account for against the value you set. |
| **…rescue a total no-op** | `attempted > 0` with `refreshed == 0` aborts **before** the allowance is consulted at all (`BackfillResult#no_op?`). No value of this variable reaches that check. |

The last two exist because both failures actually shipped: `BACKFILL_MAX_SKIPPED=999999`
once let 19 of 20 tasks fail, exit 0, and stamp the `[post-deploy]` check GREEN
over a board that had almost entirely failed to rewrite; and before `no_op?`, a
run where every single refresh raised printed `0`, exited 0, and satisfied
`heroku run --exit-code` just the same.

**`post_deploy_cmd` safety rule.** Because `bin/release` runs the command
verbatim against PRODUCTION, the board **refuses** a bare full-suite seed on write
(`bin/rails db:seed`, `rails db:seed`, `bundle exec rails db:seed`,
`db:seed:replant`, `rake db:seed`): `db/seeds.rb` loads **every** `db/seeds/*.rb`,
so it would inject demo News/Content/Tasks into prod and abort the release on the
first non-idempotent seed file. Declare a **scoped single-file runner**
(`rails runner 'load Rails.root.join("db/seeds/NN_x.rb").to_s'`) or a **dedicated
idempotent rake task** (e.g. `bin/rails pokemon:seed`) instead. (Near-miss:
`merge-docs-reviewer-into-alex` shipped `post_deploy_cmd='bin/rails db:seed'`,
caught only when QA aborted because reviewers read the diff, not the metadata.)

Example API payload:

```json
{
  "title": "Fix QA wallet chooser",
  "description": "Clicking Solana auth on QA should open the wallet chooser modal.",
  "priority": 1,
  "agent_slug": "shannon",
  "devops": {
    "kind": "bug",
    "worktree_slug": "qa-wallet-chooser",
    "repositories": ["turf-monster"],
    "branch": "fix/qa-wallet-chooser",
    "local_url": "http://localhost:3102/contests",
    "qa_url": "https://qa.turfmonster.media/contests",
    "risk_tags": ["auth", "wallet", "qa"],
    "acceptance": [
      "Solana auth opens the wallet chooser modal on QA",
      "Email auth still opens the email flow",
      "Non-production banner remains visible"
    ],
    "test_plan": [
      "bin/rails test",
      "QA_BASE_URL=https://qa.turfmonster.media npx playwright test --grep @qa-readonly"
    ],
    "checks_run": [
      "bin/rails test test/controllers/auth_controller_test.rb",
      "local browser smoke on http://localhost:3102/contests"
    ]
  }
}
```

## Feature Agent Duties

Before implementation, the agent should record or confirm:

- task kind
- affected repo or repos
- acceptance criteria
- likely risk tags
- expected local proof URL
- expected tests/checks in `test_plan`

During handoff, the agent updates:

- worktree slug in `worktree_slug`
- branch
- PR URL
- local URL
- approval status, if the work needed operator validation
- checks actually run in `checks_run`
- any changed acceptance criteria
- release lane flag if the work needs production deploy, gem publish, provider
  config, env vars, or credential handling
- a `handoff` note on the task conversation summarizing what changed, what was
  verified, and what the reviewer should inspect first

## Fast Lane: `bin/task begin` and `bin/submit`

Two orchestration wrappers collapse the cycle's bookends into one command each.
**They are the default path for a single-repo task** — the entry docs
(`docs/agents/index.md`, `docs/agents/claude.md`) route feature agents here
first and keep the long form as the fallback.
They change **no gate semantics** — every gate (the build claim,
`bin/session-preflight`, `bin/fast-check`, `bin/dor-check`, the stage read-back
verify) still runs and still owns its verdict; the wrappers only sequence the
steps and skip the ones whose outcome is already durably recorded, so rerunning
after a partial failure **resumes** instead of duplicating. Resume `begin` **by
slug**: once the task exists it REFUSES create flags rather than dropping them,
so the whole `--title …` line is not the way back in.

Session start (create → `agent-worktree new` → `bind-task` → `move building` →
`session-preflight`, printing the worktree path, port, and task URL):

```bash
bin/task begin --title "Three To Five Words" --repo <app> --agent <soul> --shape <shape> \
  --risk <tag> --accept "criterion" --test "[unit] ..."
bin/task begin <task-slug>        # resume a partial begin
```

**`--repo` and `--risk` are REPEATABLE and take ONE value each — a comma in
either is REFUSED.** Two repos is `--repo a --repo b`; three risk tags is
`--risk a --risk b --risk c`. `--repo a,b` used to be accepted and stored the
single joined entry `"a,b"`, which renders exactly like the correct pair (`show`
prints `repos: a,b` either way) and resolves for nobody: the release conductor
reads it as a phantom repo and ABORTS the sweep — measured 2026-09-15 on
`/tasks/sweep-stale-signer-claims`, where nothing was promoted, recorded or
deployed. The same shape in `--risk` fails silently instead of loudly, and 1117
board tasks were carrying it: `ReviewerSelector::RISK_DOMAINS` matches EXACTLY,
so a joined tag misses it and the gate fails open (464 tasks lost a domain
reviewer light).

On `update`, `--repo` REPLACES the whole repository list. To change one entry,
use `--add-repo <repo>` or `--remove-repo <repo>`. `--remove-repo` also drops
that repo's `--pr-url-for` entry, because the release plans every repo with a
PR link. The two edit flags refuse to run beside `--repo`.

The prose flags — `--accept`, `--test`, `--checks` — are repeatable too but are
**not** guarded, because a comma is ordinary punctuation inside a criterion. That
asymmetry is deliberate and per-flag: splitting prose would shred an acceptance
bullet into fragments, which is a worse defect than the one the guard fixes.

The slug is derived from the title client-side and passed explicitly, so the
same `begin` rerun finds the task it created. A resume of an already-`building`
task runs the **same build-claim gate** as `bin/task move building`, before any
worktree step: another live session's desk with uncommitted changes refuses, with
the desk named; `bin/task begin <task-slug> --steal` claims over it, and on the
fresh path `--steal` is forwarded to the child move. Handoff (commit → `bin/fast-check`
→ push → **non-draft** PR into `accepted` whose body leads with the task URL →
record `pr_url` → `bin/dor-check` → `move submitted`):

Paste the `next:` line `bin/task begin` prints. It names the desk and the absolute
ship script, so no doc spells that path: `bin/lib/remedy.rb#handoff`
builds it, and `test/lib/remedy_handoff_test.rb` proves it resolves to an executable.
Add `-m "Commit message"` to override the default message, the task title.

**Both halves of that line are load-bearing.**
The PATH picks the script: every fast-lane script — `bin/task`, `bin/submit`,
`bin/fast-check`, `bin/dor-check` — lives in
mcritchie-studio/bin ALONE, so a bare `bin/submit` on a turf-monster desk
dies as `nohup: bin/submit: No such file or directory`. The CWD picks the TREE the
script acts on — and `bin/submit` does **not refuse** a foreign root. It roots at the
cwd's git toplevel and then **re-roots at the task's desk, loudly** (`re-rooting at
the task worktree … (you ran from …)`, `bin/submit`'s `--- rooting ---` block),
running every gate `chdir`'d there; it dies only when no desk resolves on disk.
Stand in the desk anyway, for the two reasons that are NOT a refusal by ship: a
re-root is a correction you have to notice and trust rather than the tree you
chose, and the pre-flight you run by hand afterwards — `bin/fast-check` —
refuses ANY foreign root outright (`this run roots at … which is not <slug>'s
tree — refusing to run against it`). `bin/submit` dies with that
same text when no desk resolves; it never refuses a root it can re-root from.
`bin/task begin` closes by printing the resolved `cd <desk> && <absolute
bin/submit> <task-slug>` line, ready to paste — a hub desk ships its own `bin/`, so
there it names the desk's script; a satellite desk has none, so there it names
the hub's.

**Both wrappers talk to GitHub, and that credential expires ~hourly BY DESIGN.**
`bin/submit` pushes, opens the PR, and polls `gh pr checks`; `begin`'s preflight
reads PR state. When one of those refuses — `Bad credentials`, a 401/403, an
unreadable CI, a `gh auth login` prompt — it is **yours to fix, and NOT an
escalation to Alex McRitchie**: run `eval "$(bin/gh-auth-refresh --export)"`, read
its **stderr** (`eval` reports the `export` builtin's status, so it hides the
command's exit code), then re-run the wrapper — **it resumes**, so a stale token
costs you the refresh and nothing else. Never fall back to `gh auth login`: `gh`
refuses to store a credential while `GH_TOKEN` is set, and `GH_TOKEN` outranks the
keyring it would write to, so the one step that looks like the fix is refused
outright and would repair the wrong store anyway. Architecture, the two lane
identities, and a symptom→fix table: [`source-control.md`](source-control.md).

Run `bin/submit` from the task worktree (elsewhere it re-roots at the worktree,
loudly). Before its first side effect it enforces the two handoff-seam guards
the child gates don't own: the task must be `building` (or `submitted` — a
resume; a `designed` task is sent back through `bin/task begin`), and the
task must not be bound to **another live session's desk with uncommitted
changes** — the build claim's one refusal ([the desk is the
claim](#the-build-claim-the-desk-is-the-claim)). The refusal names the desk;
`bin/task begin <task-slug> --steal` claims over it, then ship. Its
read-back pins the exact `pr_url` it recorded — a stale/foreign URL on the
board fails the verify. It repairs an existing PR in place — `gh pr ready` for
a draft, `gh pr edit --base accepted` for a mis-based one — and never
duplicates it. The long-form commands remain the canonical path for anything
the wrappers don't cover (multi-repo tasks, bespoke PR bodies).

**The CI settle wait (step 6/8, `gate-submit-on-green-ci`).** With the PR open and
`pr_url` recorded, ship HOLDS until the PR's CI reaches a real state, then runs
the DoR verdict — so `submitted` carries a settled **green** CI, and a red CI
arrives while the builder's worktree is still warm rather than bouncing into a
cold session.

Three properties keep it from becoming a gate of its own, and all three are the
point:

- **It decides nothing.** The wait classifies into exactly two buckets — keep
  waiting, or stop waiting — and hands the state to `bin/dor-check`, which owns
  the verdict exactly as before. A red CI stops the handoff because *dor-check
  refuses it*, recording its usual failed `dor` attempt with the failing checks
  named. Duplicating that allow-list in the wrapper is how the two copies drift.
- **It is bounded at BOTH ends, and names which end it hit.** `:pending` gets the
  full budget: the p90 of the repo's recent green PR CI plus 300s, never under 900s
  and never past release's structural ceiling (`bin/lib/ci_wait_budget.rb`; an
  explicit `SHIP_CI_WAIT_TIMEOUT` wins). A wait that runs out writes a
  `SUBMIT CI WAIT TIMED OUT` comment on the task. But `gh pr checks` reports
  `none` in the window between the push and GitHub creating the run, and
  `unverified` when the read ITSELF fails (a gh/network fault) — treat either as
  settled and the wait exits within a second of every push, silently doing nothing
  while the handoff still succeeds. So those get a **shorter** appearance budget
  (`SHIP_CI_WAIT_APPEARANCE`, default 120s). They WAIT alike and REPORT
  differently: `none` expires to `:absent` ("GitHub answered and reported no
  checks"), `unverified` to `:unread` ("could not read CI … whether this PR has CI
  is UNKNOWN"). "CI said no", "we stopped asking", and "we never got through" are
  three facts with three remedies, so they print as three sentences.
- **It reports the READ, never the repo.** A query that FAILED is not evidence
  about GitHub. Task `ship-waiter-misreports-ci` (2026-09-01) fixed a wait that
  printed "no CI run appeared within 2277s — treating this PR as having none"
  while `gh pr checks` showed 12/12 GREEN and dor-check said "GitHub CI green": it
  had rendered a network fault with `none`'s sentence. Elapsed figures are
  reconciled against the budget they were judged against, too — budgets are tested
  BETWEEN polls, so the elapsed CAN overrun one, and the summary says so instead of
  printing a number that cannot come from the configured timeout. **It reports the
  read's MEASURED duration and never infers it.** The first cut of that note charged
  the whole excess to the final read, reasoning that a nap is capped at the remaining
  budget — but the cap is on the nap the loop *computes*, `Kernel#sleep` is only
  lower-bounded, and the default clock counts host suspend on macOS, so an overrun
  can be 100% sleep and 0% read. `settle` times the probe; whatever the measured read
  does not account for is named as unbounded wall-clock rather than blamed on `gh`.
  A read the TOKEN was refused (`unreadable`, a 401/403) settles at once — waiting
  cannot mend a credential — and `bin/submit` points at `bin/gh-auth-refresh` for it,
  not only for the gh/network fault a re-run may clear on its own.
- **An unknown state settles.** `CiStatus`'s state list may grow; a state the wait
  has never heard of degrades to the behaviour that predates it, never to an
  unbounded wait on an unrecognised symbol.

`SHIP_CI_WAIT=off` disarms it. Note the wait lives in the **wrapper**: a hand-run
`bin/task move <slug> submitted` still does not wait, and `bin/dor-check`'s own
semantics are untouched. Owned by `bin/lib/ci_wait.rb`; the rule is proven in
`test/lib/ci_wait_test.rb` and its presence on the path in `test/lib/submit_test.rb`.

### Waiting for a backgrounded ship — `bin/submit-wait`

The CI wait makes a cold `bin/submit` a **~12-minute** command, so **run it in the
background — and wait for it with `bin/submit-wait`**. That sentence used to stop
one clause earlier, and the gap cost real time: five builders in one session each
filled it with the same watcher, and it cannot fire.

```bash
bin/submit-wait <task-slug> --launch -m "Commit message"   # start the ship, then block
bin/submit-wait <task-slug>                                # attach to one already running
bin/submit-wait <task-slug> --log <path> --pid <pid>       # attach to one you launched yourself
```

**Run the fixed-path copy, not the hub primary's.** The hub primary is a checkout
that OTHER PROCESSES MOVE: `git checkout` unlinks each file and recreates it, so a
tracked file is absent for ~0.4-0.7s of every checkout (measured 2026-09-13), and a
command starting in that window died with `cannot load such file` or exit 127 —
four measured failures on 2026-09-10 alone, and every satellite desk was exposed,
because only `mcritchie-studio` carries these scripts.

The cause is now removed rather than patched. `bin/install-agent-docs`, which the
production ship runs from the tree it just shipped, installs the fast-lane tooling
to `/Users/alex/projects/.agents/tooling/<sha>/` and atomically swaps the symlink
`/Users/alex/projects/.agents/bin` onto it. Nothing checks that directory out, and
the installed scripts still act on the desk you stand in. So name
`/Users/alex/projects/.agents/bin/submit-wait`, from any desk, hub or satellite. The
hub's absolute path stays a working fallback for one release. The desk-handoff
re-exec (`MCR_SKIP_DESK_HANDOFF`) and the hub-move diagnosis that used to paper over
the window are deleted.

**Exit codes: branch on them, never re-parse the log.** `bin/submit-wait --help`
prints the table from `bin/lib/ship_wait.rb#EXIT_CODES`; 0 alone means the ship
reached `submitted`.

**Four properties, and each one is a mistake somebody already made:**

- **It never matches itself.** There is no `pgrep`, `pkill` or `ps` scrape in
  `bin/submit-wait` or `bin/lib/ship_wait.rb`. Liveness is a PID captured at launch
  (`Process.kill(0, pid)`) or a sentinel line the launcher appends to the log.
  The reinvention — `while pgrep -f "bin/submit <slug>"; do sleep 30; done` — is
  immortal, and the mechanism is worth stating exactly, because the folk version
  is half wrong. On macOS `pgrep` excludes **itself and its ancestors** by
  default, so a LONE watcher does exit; the deadlock needs a **sibling** — a
  second watcher, or one orphan from an earlier attempt — whose argv carries the
  same pattern. Then both conditions are true forever with no ship running at
  all. Measured 2026-09-09: 30+ orphaned shells from one builder, and several
  agents waking repeatedly to report "still pending". Each wake-up costs a turn
  in the builder's session AND one in the orchestrator's.
- **The LOG holds the verdict — not the process table, and not the exit code.**
  `bin/submit` can exit 0 on a run that never reached the seam, so "the process is
  gone" answers WHEN to stop waiting and never WHAT happened. The authoritative
  fact is ship's own post-read-back line, `stage: submitted (read back
  verified)`, matched whole rather than as a substring.
- **Already-done returns AT ONCE.** The first read happens before the first
  sleep. This is the case the naive loop gets most wrong, and the case
  `test/lib/submit_wait_script_test.rb` pins with a wall-clock bound — because a
  test that only asserts "it waits" passes on a watcher that waits forever.
- **It is bounded** (`--timeout`, default 1800s; `--interval`, default 10s,
  floored at 1). A wait that can hang forever is the same defect in a new shape.

The log and pidfile land in **`tmp/ship-wait/`** under the desk you run from
(gitignored, namespaced per slug) — not under `<projects>/.agents`, which is a
guarded store. Attaching from a different checkout resolves a different root and
says so; pass `--dir` or `--log` for that.

`--launch` rotates any previous log to `ship-<slug>.log.prev` before starting.
It has to: a stale sentinel left in place would make the very first read
terminal, and the fast path would credit the OLD run's verdict to the new ship,
instantly and wrongly.

**It does not wait on CI, deliberately.** `bin/submit` already does, through
`bin/lib/ci_wait.rb`, which keys on `CiStatus`'s **named** states and knows that
an ABSENT check is not a PENDING one. A second CI wait here would be a second
copy of that allow-list, and the two would drift the first time either grew a
state. Waiting for the ship subsumes waiting for its CI.

Owned by `bin/lib/ship_wait.rb` (the decision rules) and `bin/submit-wait` (the
CLI); proven in `test/lib/ship_wait_test.rb` (unit) and
`test/lib/submit_wait_script_test.rb` (the real script, including a decoy sibling
process that a pattern-based watcher would hang on).

With the PR open, ship asks two questions of the sibling PRs in **one**
`gh pr list` — same-file overlap, which **advises**, and duplicate migration
installs, which **block**. The second is not a stricter flavour of the first: the
same-file check intersects FILENAMES, and two installs of one engine migration
have different filenames by construction, so it is blind to them by design. A
duplicate migration class raises on every `db:migrate` including the Heroku
release phase, and the cure is always the same — the task that OWNS the migration
keeps its copy, the other drops it. Ship refuses to move the task to `submitted`
until it is resolved. Both checks also run at `bin/session-preflight`, where the
migration one adds a local leg (the base ref) that needs no GitHub at all.

**Limits, stated plainly.** `bin/submit` stops at the `submitted` seam — it never
merges, never deploys, never touches `release`/`main`. It has **no `--steal` of
its own**; takeover is `bin/task begin <task-slug> --steal`, then ship — and
only against a **builder**, never against a live review. Neither
wrapper writes your tests. And `bin/submit` is **not** `bin/release ship`: despite
the name collision, `bin/release ship` is the **G4 production deploy**
(`release → main`, ship-authority only), while `bin/submit#BASE_BRANCH` pins
it to `accepted` and halts at `submitted`. The collision is fail-safe in
the dangerous direction — reaching for `bin/submit` when you meant production does
strictly less — but it has already caused one false alarm in a review brief, so
name the distinction rather than assume it.

`begin`'s step 5 invokes `bin/session-preflight` with `--root <worktree>` (the
script otherwise roots at its own file location — see `modules/worktrees.md`,
Fresh Worktree Checklist step 3), and the preflight self-defends that the
inspected root carries the task's branch, refusing a mismatched checkout. So
begin's preflight verdict describes the worktree it just created.

## Review, QA and Ship — who owns each step

Review is not Avi's. Each step has one owner and one SOP, and the SOP is where the
procedure lives:

| Step | Owner | SOP | What it does to the task |
|---|---|---|---|
| Review | Carl, one per PR, spun by a pr-review session | [`pr-review`](../agents/carl/sops/pr-review.md) (role SOPs: [primary](../agents/carl/sops/pr-review-primary.md), [light](../agents/carl/sops/pr-review-light.md)) | merge-ready: merges the feat PR into `accepted`, stamps `merged: accepted`, moves it to `reviewed`. request-changes: `bin/task block <slug> --kind rework --agent carl` back to the builder |
| QA release | Avi | [`qa-release`](../agents/avi/sops/qa-release.md) | promotes all of `accepted` onto `release` (a fast-forward per repo, or the batch PR when diverged), deploys QA, flips members to `assembled` only on QA-green |
| Production | Steffon | [`production-deploy`](../agents/steffon/sops/production-deploy.md) | fast-forwards `release → main`, stamps `merged: main`, moves members to `shipped`; a member whose own commit is not in that `main` keeps its stage with a comment naming the commit |

Production stays gated until Alex McRitchie explicitly approves release work.

**What review reads besides the diff.** `devops.post_deploy_cmd` runs verbatim
against production on ship: reject a bare `db:seed` and require a narrow, idempotent
command (the board refuses one on write, but read it yourself). `risk_tags` decide
whether an infra gate (Steffon) is needed.

**`bin/devops-cycle` is a read-only snapshot, not a review process.** It groups
active `submitted`, `reviewed`, and `assembled` tasks with their URLs, latest notes,
and qa-intake state. `--decisions` and `--scout-reports` feed `bin/pr-review`, and
`--record-scout-report` is the writer both review role SOPs use. Its packet flags
(`--scout-packets`, `--write-scout-packets`, `--scout-runs`, `--mark-scout-status`,
`--scout-coverage`, `--readiness`) still run, but no registered SOP runs them; read
their output as a view, never as a verdict. `bin/qa-intake` remains the raw local
worktree and GitHub PR view.

## Assignee vs Builder — two facts, two labels

`bin/task show <slug>` prints both, and they are **different questions**:

| Line | Reads | Means |
|------|-------|-------|
| `assignee:` | the top-level `agent_slug` column | who the task is assigned to; `unassigned` when blank |
| `builders:` | `metadata.devops.builders` + `built_by` | the AUTHOR SET `bin/reviewer-select` excludes; `NOT STAMPED` when blank |

**They disagree routinely, by design.** `bin/task move <slug> building --actor
<soul>` stamps the author (`Task#builder_to_stamp` rule 1) and sets no assignee
at all, so an actor-stamped task is correctly attributed while carrying no
`agent_slug`. Measured 2026-08-30 across four such tasks, three of them.

Until this split landed the summary printed ONE line, `agent: <agent_slug>`, and
those three read `agent: -`. Two agents checking the field the operating model
tells them is load-bearing reported a blank builder that was in fact stamped;
a third instance was avoided only because a conductor knew to read `--json`.
Neither empty prints `-` any more, because "nobody is assigned" is ordinary and
"nobody is recorded as having built it" makes review fail closed.

```bash
bin/task show <slug>              # assignee: unassigned  builders: carl
bin/task show <slug> --verbose    # built_by / builders, + where each lives
bin/task move <slug> building --actor <soul>   # stamp an author, in place, at any time
```

A value shown as `not a soul handle` is a session id or an email left on the
record by a claim that ran without `--actor`: visible on purpose, because it is
the tell for a stamp that never happened. The roster check itself lives in
`ReviewerSelector` (DB-backed), so this display reports what the record holds and
never predicts the selector's verdict.

**A REVIEWER IS NOT AN AUTHOR, and a bounce no longer says otherwise.** `bin/task
block <slug> --kind rework` lands the task back on `building`, and two readers
used to take that for a build claim by the blocking session:

| Reader | What it recorded | Now |
|--------|------------------|-----|
| the build-claim renewal (`bin/task heartbeat` from `bin/statusline`; the detached renewer on its own beat) | ADOPTED the free lease, so the reviewer held the desk | retired: the desk is the build claim, and nothing renews one |
| `ReviewerSelector#builders` | the blocking SOUL, from the block's `→ building` event | a block's transition carries `blocked: true` and is skipped |

Measured 2026-09-04: four bounced tasks in one review sitting, each needing a
hand-passed `--builder <soul>` before it could be reviewed again — and a hand-pass
is not a property, because a reviewer who passes it reflexively is exactly how a
REAL incomplete author set gets waved through. `--agent <soul>` on the block never
helped: the stamp was written by the throttled heartbeat that FOLLOWED the block,
which carries no actor at all.

The refusal itself is unchanged and still fails closed. A session that holds no
review claim and names no soul is an ordinary anonymous handoff, and selection
still refuses on it.

## Release Slug — read-only, attached by the sweep

`release_slug` is a **top-level Task column, not a field you set.** It is the
`belongs_to :release` FK, and only `Release#record_members` writes it — at the
sweep, when the task's PR actually lands on the `release` branch. It means "this
task rides release X", which is a fact about where the code is, not an intention
about where it should go.

So there is nothing to tag. Do not look for a `--release-slug` flag or a form
field; both were removed. A `devops` write to the name is refused with a 422
naming the column (`Task::DEVOPS_COLUMN_KEYS`), because it previously succeeded
against a shadow store that no release code read — the value showed on the task
page while `bin/conductor` reported no candidate.

Read it, never write it:

```bash
bin/task field <slug> release_slug      # the column, machine-readable
bin/task show <slug> --verbose          # "release_slug: rel-…" or "not on a release"
```

To order work that must ship in sequence, use `dependencies`; to flag work
needing an exclusive rollout lane, use `requires_release_conductor`. Each task
still owns its own PR, acceptance criteria, and URLs.

`dependencies` is the OTHER top-level column an agent reaches for, and it
answers the opposite way — **it is yours to write**, so do not generalise
"top-level column" into "hands off":

```bash
bin/task update <slug> --depends-on <other-task-slug>   # repeatable; REPLACES the list
bin/task update <slug> --depends-on none                # clear it
bin/task field <slug> dependencies                      # read back, one slug per line
```

`bin/task --help` prints the flag's whole rule (when to reach for it, that it
replaces the list, that an out-of-release dependency is tolerated and an unknown
slug refused); the flag is `bin/task#TOP_LIST_FLAGS`, and `Release::Ordering`
(`app/models/release/ordering.rb#producer_first`) is what reads the column. A
`devops` write to the name is routed to the column
(`app/models/task.rb#devops_column_writes`) and never stored under `devops`.

## Epic Slug — the epic a task belongs to

`epic_slug` is the THIRD top-level column an agent reaches for, and like
`dependencies` **it is yours to write.** It is the one field the board carries
for an epic (DevOps v3, `docs/agents/system/devops-v3-design.md` §3): an epic is
a plan the focus session holds, not a card, so there is no Epic record to create
first — the slug is simply the handle its tasks share. A card whose task has one
wears an **epic chip** beside its task-slug chip, and clicking the chip filters
the board to that epic (`/devops/tasks?epic=<slug>`; `/devops` honours the same
param). Same charset as a task slug, lowercased on the way in.

```bash
bin/task create --title "…" --epic <epic-slug>   # or on `begin --title …`
bin/task update <slug> --epic <epic-slug>         # set or re-point it
bin/task update <slug> --epic none                # clear it
bin/task field <slug> epic_slug                   # read back: the column, machine-readable
bin/task show <slug>                              # prints `epic: <slug>` when set, nothing otherwise
bin/task list --epic <epic-slug>                  # that epic's tasks (GET /api/v1/tasks?epic=)
```

Three rules, all of them the column-not-devops rule in different clothes:

- It is a **top-level column, not a `devops` key.** Post it beside `devops` on
  the API (`{"epic_slug": "devops-v3"}`), not inside it; a `devops` write to the
  name is routed to the column (`Task.devops_column_writes`), and any shadow a
  pre-wiring write parked there is shed on the next save.
- `null` or `"none"` clears it; a value that is not a slug is refused with a 422
  quoting the rule, so a handle the chip cannot print and the filter cannot match
  is never stored.
- A `begin` **resume** refuses `--epic` like every other create flag and names
the `update` remedy — set it on the existing task instead.

### The epic view

An epic has its own pages, reached from the **Epics** link above every board:

- **`/devops/epics`** lists every epic, newest activity first. Each row shows the task
  count by stage, a done bar, when the epic started and when it last moved.
  **Done** means the task reached production: `shipped`, or `archived` after it
  shipped. A task archived without shipping counts toward the total only.
- **`/devops/epics/<slug>`** shows that epic's tasks grouped by stage, on the board's own
  card. The header gives the counts, the done bar, and the span from the first
  task created to the last task shipped, with links to both boards filtered to the
  epic.
- **Release notes** group each app's tasks under their epic, loose tasks first.
  The Discord header lists the release's epics, and each task card names its
  epic in the footer. The release card on `/devops` shows the same epics as
  chips.

Both pages read `EpicSummary`, which folds one grouped query over `tasks`. There
is no epic table: an epic exists while a task carries its slug.

## Cleanup Tasks

Cleanup is part of the QA/release conductor cycle, not feature-agent scope.
After a task's PR has merged and the accepted release has deployed, the
conductor records or completes a cleanup task with:

- worktree path
- branch
- merged PR
- deployed SHA
- safe-delete condition
- `bin/agent-worktree remove <app> <task-slug> --yes` result

For routine batch cleanup after a wave of PRs land, the conductor can use
`bin/agent-worktree cleanup --reclaim` as the **scale-down-on-close normal
flow**: the dry run lists every worktree that is SAFE to auto-release (clean +
landed on the repo's integration base — `origin/accepted`, or `origin/release` /
`origin/main` only for a repo not on the ladder — + **unoccupied**, primary checkout
excluded) with its Redis DB, and `cleanup --reclaim --yes` runs the same full
teardown as `remove` for each one, then shrinks the Redis band toward the floor.
It never touches a dirty or unmerged worktree, and never one somebody is working
at — a fresh desk is git-identical to a merged one, so git eligibility alone once
destroyed a live builder's desk. See
[`worktrees.md`](worktrees.md) for the occupancy guard. Use targeted
`remove <app> <task-slug> --yes` when recording a single named cleanup task; use
`cleanup --reclaim` to reclaim all merged slots at once.

Feature agents keep worktrees and branches until review merges the PR into
`accepted` (the task reads `reviewed`) or the PR is intentionally abandoned.

## Test Suite Catalog

`bin/devops-tests` reads `config/devops_test_suites.yml` and shows the local,
QA, devnet, and production checks for each managed app, including lane, trigger,
whether each suite blocks PR merge, and whether it mutates data.

Add or update this catalog whenever a new app joins the managed stack, a test
genre changes, or a deploy smoke command changes.

## Parked Identities

Every managed app should define parked/core identities for known operators. At
minimum, `alex@mcritchie.studio` and `team@mcritchie.studio` must resolve to
admin-capable rows. Apps with wallet auth should also bind known wallets so a
first email, Google, or wallet login adopts the same seeded identity instead of
creating a fresh operator account.

New apps should ship:

- a `User::PARKED_IDENTITIES`-style constant or equivalent app-owned contract
- seeds that consume the same identity contract
- login hooks that claim a parked identity by verified email or wallet
- tests proving known email and wallet logins adopt the parked row

## Discord Deploy Notices

Production deploy conductors must use `POST /api/v1/release_notes` to send the
canonical Discord Release Notes message after a successful production deploy.
Do not hand-format the Discord post when the API is available.

Call the API with the accepted production task slugs, release metadata, URL, and
verification checks. The API groups linked task titles by application in the
standard ecosystem order, nests each group's tasks under their epic when they
carry one, and points every task link at the production task read
page on McRitchie Studio.

Run a dry-run first:

```bash
api POST /api/v1/release_notes '{
  "app": "mcritchie-studio",
  "environment": "production",
  "release": "v71",
  "sha": "ef693ab1",
  "url": "https://mcritchie.studio/",
  "release_slug": "rel-2026-06-18-devops-tooling",
  "task_slugs": ["task-abc123def456"],
  "checks": ["production /up 200", "/signin 200", "/tasks 200", "web + worker dynos running"],
  "dry_run": true
}'
```

After confirming the rendered `message`, repeat the same request without
`dry_run`. Production uses `DISCORD_RELEASE_NOTES_WEBHOOK_URL`, with
`DISCORD_DEPLOY_WEBHOOK_URL` retained as a fallback for older environments.
Never commit webhook URLs.

## The build claim: the desk is the claim

A task is claimed while a desk bound to it exists on this machine: a worktree
whose `.agent-context.json` names the task (`bin/agent-worktree holder <slug>`
lists them). There is no lease, no TTL and no renewer. `bin/task move <slug>
building`, `bin/task begin <slug>` and `bin/submit` refuse in exactly one case: a
**different live session's** desk is bound to the task **and** has uncommitted
changes. The refusal names that desk; `--steal` on `move` or `begin` claims over it
and leaves its files on disk. Every other case claims freely, and the focus session
arbitrates its own builders. The board records who made the last claim in
`devops.claimed_session` (server-stamped from the claim PATCH, cleared when the task
leaves `building`), which the author roll call reads. The 120s lease this replaced
(`claim_nonce`, `claim_expires_at`, the detached renewer, the status-line heartbeat)
is gone: headless agents never renewed it, and its refusals sent builders to
`--steal` on their own tasks. Code: `bin/lib/desk_claim.rb`.

### A silent claim: `silent 30m+`

A live review claim (`submitted`, a renewing `TaskReviewClaim`) or a build claim
(`building`, not blocked, `devops.claimed_session` set) whose holder has written no
activity (`bin/agent-activity`), task note or task event on the task for 30
minutes wears a **`silent 30m+`** marker on its board card, and `bin/task show`
prints a `silent 30m+:` line. The API serves it as `silent_claim` (kind, holder,
last write, seconds). A review lease's own renewer keeps it alive after the
reviewer stops, so a stalled review otherwise reads as a healthy one: two reviewer
subagents sat six hours that way on 2026-10-10/11 after ending their turns
"waiting for CI". The flag is computed at read time (`Task::SilentClaim`); nothing
is reclaimed or released. The session that spawned the holder reads it and
resumes or replaces its agent.

## The release owns the gem version — builders never write one

**Do not set a gem's version in a feature PR** — `lib/studio/version.rb`, or the
version line of a gemspec. `bin/dor-check` refuses a PR that does, and the refusal
names the remedy. This is not a style preference; it is arithmetic.

**`CHANGELOG.md` is NOT gated** — deliberately. The version is safe to
refuse because it has writers: `bin/release prepare`'s phase 0 allocates it and
commits it onto the gem's `origin/accepted` (below), and when that does not run, the
STRANDED GEM WORK row in `qa-release.md` is the manual path — a hand commit onto the
gem's `accepted` that the batch promote carries to `release`. Nothing assembles a changelog from a
release's members, so refusing changelog edits would leave the file un-editable with
no writer and no manual path.

**But the HEADING is release-owned, as of 2026-09-09.** In studio-engine, add a
`changelog.d/<slug>.<kind>.md` fragment instead of editing the file (its
`changelog.d/README.md`); prepare compiles the fragments into `## Unreleased` in the
version commit, before the roll. In a gem without `changelog.d/`, write your entries under
`## Unreleased`. **Never write a version heading yourself**. What prepare does
with the bucket depends on the gem's allocation outcome, in the shared **ALLOCATE /
SKIP / REFUSE** terms (`qa-release.md` step 4d):

- **ALLOCATE** — prepare renames `## Unreleased` to the version it allocates and
  opens a fresh empty bucket, in the same commit as the `version_file`
  (`Release::Changelog`, see `docs/agents/modules/deployment.md` step 2). A heading
  you wrote by hand sits AHEAD of the last published version, and here it is
  **REFUSED** — before anything is written or published.
- **SKIP** — nothing is allocated, nothing is rolled, and nothing is refused; your
  entries wait under `## Unreleased` for the next ALLOCATE.
- **REFUSE** — the sweep stops before anything is written: nothing is rolled and
  nothing is published.

The entries are yours; the heading is the release's, for the same arithmetic reason
the version is.

A version is a property of the **release**, not of any PR. N pull requests riding
one candidate publish exactly **one** version, so no individual PR can know the
right answer at the moment it is written. On 2026-08-10 four open `studio-engine`
PRs each chose independently — `0.33.0` (already published), `0.34.0`, `0.35.0`,
against an `accepted` at `0.33.0`. A PR carrying an already-published version leaves
`origin/release` ahead of the last tag without advancing past it, which is the
stranded-work guard's exact trigger — and that guard aborts the sweep for **every
repo**, not just the gem. The obvious remedy for the first PR collided with the
second, so the naive fix just moves the collision one PR to the right.

So the number is derived from the candidate's **membership** — the first moment it
is knowable — by `Release::GemVersion` (`app/models/release/gem_version.rb`, pure
and unit-tested), from metadata your task already carries:

| The candidate contains | Bump |
|---|---|
| any member risk-tagged `breaking` | major |
| any member with `kind: feature` | minor |
| otherwise (`bug`, `chore`) | patch |

`Release::GemVersion.allocation` asks two questions against two references:

- **Whether to allocate** is judged against the last `v*` **tag** alone (the highest
  live RubyGems version only when no tag exists) — the same reference the
  stranded-work guard uses. A `version_file` already past the tag is not allocated
  again; `qa-release.md` step 4d lists what reaches that state and how each resolves.
- **What to allocate** is `next = last published + max(bump across members)`, where
  **last published** is the higher of the tag and the highest version live on
  RubyGems — so a tag that lags a publish can never re-tread a spent number.

**`bin/release prepare` allocates it at step 4d — nobody sets it by hand**
(finding-d0621629719b, now closed). Prepare derives the number from the table above,
writes the `version_file` **with its `Gemfile.lock` and its rolled `CHANGELOG.md` in
the same commit** onto `origin/accepted`, promotes that onto `origin/release` with the
ordinary batch PR, and does it before the publish. The lockfile is not optional:
studio-engine bundles itself as a path gem, so its own lock names its own version,
and CI installs frozen — a version commit without its lock fails `bundle install`
before a single test runs.

The "mutate before validate" concern that descoped this originally is answered by
running allocation in two phases of its own: it DECIDES for every swept gem before
WRITING to any of them, so a refusal anywhere leaves every release branch untouched.
What it writes is a git commit (reversible); the irreversible `gem push` still
happens only after `validate_gems_for_qa` has preflighted every gem.

**It refuses rather than guesses.** An unreadable `--gem-bump`, an unparseable last
version, a `version_file` declaring its version twice, a `bundle lock` that did not
land the new number, or a version already live on RubyGems whose `v*` tag never
reached origin each abort the sweep with nothing published — a refusal costs a
re-run, a wrong allocation costs the RubyGems number forever. Allocation is
idempotent, so a re-run skips a version already past the last `v*` tag. The
stranded-work guard stays armed behind all of it as the backstop, but only for the
state it can see: work past the tag while the version did NOT advance. There it
aborts the sweep for **every** repo, loudly, with nothing published and nothing
deployed. A version that DID advance is invisible to it by construction, which is
why allocation itself refuses the one advanced state that strands work — a live
version whose tag push failed (/tasks/untagged-gem-publish-strands-work).

**The derived bump is a floor for routine work, not a judgment about public
surface.** The table reads a task's `kind`; it cannot know that a `bug` also
removed documented API. MEASURED, 2026-08-11: studio-engine 0.38.0 → 0.39.0 rode
a `kind: bug` member that dropped `--studio-bars-h`, a documented public
contract. The derived bump scores that a **patch** (0.38.1); the conductor
correctly called it a **minor**. When a change touches public surface, say so —
`--gem-bump minor`, or a `breaking` risk tag when it deserves a major.

**Your only lever, and you rarely need it:** when the derived bump is wrong — most
often a `chore` that is genuinely breaking, or a `bug` that removes public API —

```bash
bin/task update <task-slug> --gem-bump major   # patch | minor | major
```

It is an override, never a requirement. Leave it unset and the release derives the
bump from the task's `kind`.


## Remedy hints name a command you can actually run

**Every command a fast-lane script tells you to run is an absolute path.** When
`bin/submit`, `bin/fast-check` or `bin/dor-check` refuses
and hands you a next move, the line it prints is pasteable from wherever you are
standing — `/Users/…/mcritchie-studio/bin/submit <slug>`, never a bare
`bin/submit <slug>`.

**Why it has to be.** Every one of those scripts, plus `bin/task`, lives in
`mcritchie-studio/bin` **alone**. No satellite (`turf-monster`, `cyvasse`) and no
gem (`studio-engine`, `solana-studio`, `turf-vault`) carries any of them, so a
builder on one of those desks reached the script through its absolute path in the
first place — that is the only way they could have. A bare re-run hint handed
that reader `No such file or directory`, from the tool's own advice, at the exact
moment they were already stuck.

| Thing | Shape | Why |
|-------|-------|-----|
| a RE-RUN remedy (`Re-run <abs>/bin/fast-check <slug>`) | absolute script, **no `cd`** | you are already standing in the tree — the root guard proved it before the cert ran |
| a HANDOFF remedy (`cd <desk> && <abs>/bin/submit <slug>`) | absolute script **and** the desk | it points at a tree you are *not* in; the path picks the script, the cwd picks the tree it acts on |
| a script named as a SUBJECT (`bin/dor-check credits this receipt only alongside a green CI`) | stays bare | prose, not an instruction — nobody pastes a sentence's subject |
| a usage banner | `$PROGRAM_NAME` | it names the program the reader actually invoked — absolute when they reached it absolutely, bare when they typed it bare |
| a step transcript (`5/8 record — bin/task update …`), a board-recorded `"cmd"` field | stays bare | a transcript or a durable record — neither is addressed to a reader standing anywhere |
| an argv a script runs itself (`Open3.capture2e("bin/agent-worktree", …)`) | stays bare | it is executed, not handed over |

**Which copy you are sent to is decided by the disk, never by a repo's name.**
`Remedy.command` (`bin/lib/remedy.rb`) takes an ordered list of `bin`
directories and picks the first that actually holds an executable. A re-run passes
one directory — the speaking script's own `__dir__`, so it names the very script
that is talking. A handoff passes the desk's first and the hub's second. Resolving
by existence self-heals: onboard a repo, or give a satellite a shim, and the hints
follow the disk with no registry to remember.

**Writing a new refusal?** Build the command through `Remedy`, the one helper
every printed remedy goes through, never by hand:

```ruby
SELF_CMD = Remedy.command("fast-check", __dir__)
# …
abort "fast-check: the receipt did not land. Re-run #{SELF_CMD} #{slug}."
```

`Remedy.gh_auth_refresh` renders the `eval "$(… --export)"` line for a `gh` read,
`Remedy.token_export` the `export <VAR>="$(…/gh-token)"` line for a Ruby GitHub
read, and `Remedy.handoff` the `cd <desk> && …/submit <slug>` line. The helper
names only a script that is on disk: a hint for a renamed or retired script raises
`Remedy::UnknownScript` when it is built, so the drift fails the tests that load the
script instead of reaching a reader. `test/lib/remedy_test.rb` pins the helper and
`test/lib/remedy_hints_reach_the_reader_test.rb` runs a sample of the scripts.
