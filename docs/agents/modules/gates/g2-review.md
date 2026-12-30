# G2 Review — the two-lane senior review gate
<!-- kind: reference -->

G2 Review is the second branded testing gate: the **2-senior review** of a
submitted PR, recorded as **two task-grain lanes** — **G2a Primary** (GateRun
key `g2a_primary`, the deep review that owns the gates and drives the verdict)
and **G2b Light** (key `g2b_light`, the focused second read). **Carl** (the
`pr-review` owner — one Carl per PR) owns both lanes' open and close; the light
fills its own.

The gate flow order: [DoR](dor.md) → **G2 Review**
(this doc) → [G3 Candidate](g3-candidate.md) → [G4 Ship](g4-ship.md).

## What this gate verifies

- **The live GitHub CI** — G2 owns the **authoritative CI verdict**
  (`ci-gate-review-handoff`: builders submit without waiting for CI). The
  review session claims only green-CI PRs and Carl's gate-zero re-checks CI: red bounces the
  task back naming the failing checks (no reviewer tokens burned), a
  merge-conflicted PR (`mergeStateStatus DIRTY`) bounces back too with
  "merge the PR's base in and resolve" named (its CI is never coming — GitHub can't compute
  the merge commit), a **ci-less** PR (zero check-runs plus a *refuted* merge)
  bounces back with "merge the base in and resolve" named, pending defers to a
  later wave, green proceeds.
- **G2a Primary** — the deep review: diff vs. acceptance, the shape's DoR
  tiers + suite evidence + CI (the **gate-zero** re-run of dor-check, which
  keeps the strict red/pending-both-block semantics and records on the separate
  [`dor_review`](dor.md) gate), domain checklist, code standards, merge safety,
  docs. The primary drives the verdict.
- **G2b Light** — a focused second read through the light reviewer's domain
  lens. No gates, no verdict-drive: a defect reaches the primary as a scout
  report, and the primary — the review claim's holder — decides whether to spend
  the task's bounce. Any reviewer may RAISE a blocking finding (`bin/task note
  <slug> --comment` spends none).

Each lane's verdict comes from its reviewer's **scout report**:
`merge-ready` passes the lane; `request-changes`, `wait-for-ci`, and
`conductor-review` fail it (the outcome rides in the gate's metadata).

## Who runs it

- **Carl** (the review owner — `bin/pr-review` runs Carl's `pr-review` /
  `pr-review-slow` acts) opens both lanes as the pair launches and
  closes each lane from its own reviewer's scout report. There is no Avi
  supervisor.
- **Carl, the primary reviewer,** runs the gate-zero
  (`bin/dor-check <slug> --gate-role review`), which opens+closes the separate
  [`dor_review`](dor.md) gate.
- A **hand-run review** (a conductor reviewing one PR manually) posts the same
  markers itself with `bin/gate` — see "Manual path" below.

## Review-session path (the default)

```bash
cd /Users/alex/projects/mcritchie-studio
bin/pr-review --run --fast --max-idle-cycles 1 \
  --codex-workdir /Users/alex/projects/mcritchie-studio
```

What the review session records, per reviewed task:

0. **Claim-time + gate-zero CI check** — the session only claims green-CI PRs
   (`bin/task claim-next-review`), and Carl's gate-zero re-reads the PR's live CI
   mid-review (`bin/lib/ci_status.rb`):
   - **red** → `bin/task block <slug> --kind rework --agent carl` with the failing
     checks named, and the bounce recorded as a **failed `dor_review` (gate-zero)
     attempt** with a `ci` SOP (`--meta outcome=ci-red`, actor `carl`) — not a
     G2 review lane. No further reviewer tokens burned.
   - **conflicted** (`mergeStateStatus DIRTY`) → the same block-back shape
     (`--meta outcome=ci-conflicted`), with "merge the PR's base in and resolve"
     named as the fix. A conflicted PR gets **no CI at all** — GitHub cannot compute the
     merge commit — so deferring "until CI reports" would strand it in
     `submitted` forever (the PR-#509 stall, 2026-07-12).
   - **ci-less** (zero check-runs **and** a *refuted* merge) → the same
     block-back shape (`--meta outcome=ci-less`), with "merge `origin/<base>` in
     and resolve" named (merge, not rebase — a halted merge leaves the branch
     untouched). A base that drifted past GitHub's merge computation gets no CI
     either, and never reads `DIRTY`, so it presents exactly like a slow CI.
     **Only an affirmative negative counts** — GitHub reporting the merge is
     refused. It answers `UNKNOWN` while it is still computing mergeability, and
     a fresh head SHA has zero checks in that same window, so an **undetermined**
     merge is reported as a wait that names its uncertainty and is NEVER
     converted into a block: running out of patience is not evidence. A settled
     `mergeStateStatus` also outranks a lagging `mergeable`. Uncertainty falls
     toward wait; a wrong block would force-push a healthy branch.
   - **pending / no checks yet** → the task defers to a later wave (the
     defer machinery); no lane opens.

   All three gate-zero bounces are **MECHANICAL** — a red pipe, not a
   disagreement — so when the two-bounce circuit breaker refuses one on an
   already-bounced task (`bin/task block --kind rework` exits **10**), re-run it
   with `--breaker-ack "red CI, mechanical"`. Escalation is for review deadlocks;
   a broken build is not one, and the acknowledgment is recorded on the row.
   - **green** → proceed. (An unverified gh read, or a missing/closed PR,
     also proceeds — the primary's strict gate-zero is the backstop.)

   **Every repo the task has a PR in must be green.** The claim-time gate
   (`Ci::ReviewGate`) folds one verdict per recorded PR — `devops.pr_url` plus the
   per-repo `devops.pr_urls` register — and pops only when they **all** concluded
   green; a red or still-running second repo holds the task in `submitted`, and the
   pop's report names it. It reads the repos the task **has a PR in**, not the repos
   it **names**: a gem task naming its consumer repos owes a verdict for the gem's
   own PR only, exactly as it owes a cert for it only. Gate-zero's live `gh` read is
   still the **primary** PR's alone (the dor gate's known gap), so on a multi-repo
   task read the second PR's CI yourself.
1. **Open** — as the primary+light pair launches, it opens both lanes
   (attempt-aware; a still-open lane from a deferred wave is reused):
   `bin/gate open task <slug> g2a_primary --actor <primary-soul>` and
   `bin/gate open task <slug> g2b_light --actor <light-soul>`.
2. **Gate-zero** — Carl opens the `dor_review` gate as he proceeds
   past the CI check, and runs

   ```bash
   bin/dor-check <task-slug> --gate-role review
   ```

   which opens+closes the **`dor_review` gate** with its verdict (its OWN gate —
   see [`dor.md`](dor.md) — never touching the builder's `dor` gate or the G2 review
   lanes; that is exactly what the `--gate-role review` flag exists for).
3. **Close** — after both reviewers return, each lane closes from **its own
   reviewer's latest scout report**: `merge-ready` → `--success`; any other
   outcome → `--failed`, with a `scout-report` SOP and the outcome in
   metadata (`--meta outcome=<outcome>`). A reviewer with **no report leaves
   its lane in flight** — the next wave's open reuses the same attempt.

The task-level outcome is separate from the lanes: Carl's deep read + the light's
merge-ready report → **Carl merges the feat PR into `accepted`** (the
accepted-ladder's first rung), stamps `merged: "accepted"`, then moves the task
`reviewed` (invariant: `reviewed` ⟺ code-on-`accepted`; a merge failure leaves it
`submitted`); any `request-changes` → **Carl**, who holds the review claim, blocks the
task for rework (a `building` attribute — `bin/task block` stamps `blocked_at`/`block_kind` and lands it on
`building`, not a `blocked` stage); `wait-for-ci` / `conductor-review` / a missing
report → deferred and re-queried. A `request-changes` is spent only on a
**reachable regression** (correctness / security / data-loss / acceptance miss);
zap-scale findings are fixed forward, advisory findings ride as notes, and a
second rework block escalates to the operator as `--kind dependency` instead of
re-bouncing — the full rubric lives in the review SOPs.
See Carl's
[`pr-review.md`](../../agents/carl/sops/pr-review.md) for the full verdict
handling.

## Manual path (one PR by hand)

When you supervise a single review yourself (the
[`pr-review-sop.md`](../pr-review-sop.md) `review-one` primitive), post the
same markers:

```bash
# as the pair launches
bin/gate open task <task-slug> g2a_primary --actor <primary-soul>
bin/gate open task <task-slug> g2b_light --actor <light-soul>

# the primary's gate-zero (inside its review)
bin/dor-check <task-slug> --gate-role review

# close each lane from its reviewer's verdict
bin/gate close task <task-slug> g2a_primary --success --actor <primary-soul> \
  --sop-json '{"sop":"scout-report","result":"pass"}' --meta outcome=merge-ready
bin/gate close task <task-slug> g2b_light --failed --actor <light-soul> \
  --sop-json '{"sop":"scout-report","result":"fail"}' --meta outcome=request-changes
```

## Success, failure, and attempt semantics

- One GateRun row per lane per **attempt**. A resubmitted task's re-review
  opens **attempt n+1** on each lane — repeat review round-trips are visible
  signal.
- Lane success = that reviewer reported `merge-ready`. Lane failure = any
  other outcome; the specific outcome rides in `metadata.outcome`.
- An **uncleared attempt is still an attempt**: a lane closed `failed` stays
  on the record; the re-review opens the next attempt.
- A **gate-zero CI bounce** records as a failed `dor_review` (gate-zero) attempt
  (a `ci` SOP, `outcome=ci-red`, actor `carl`) — the round-trip is visible on the
  gates card even though no reviewer ran, and it lands on the gate-zero gate, not
  a G2 review lane. A pre-spawn **defer** (CI pending) records nothing; nothing
  started.
- **A CI with no verdict is not `ci:fail`.** Four `ci` SOP `result` values name
  their state exactly, and none of them is a failure. Read the record with
  `bin/gate show task <task-slug>`; the gates card paints all four `⚠`, never `✓`
  and never `✗`:

  | `result` | What actually happened | The move |
  |----------|------------------------|----------|
  | `unreadable` | GitHub **refused the read** — expired installation token, 403, rate limit. Nobody could look | `eval "$(bin/gh-auth-refresh --export)"`, then re-run the gate. The row carries `state` / `cause` / `reason` alongside |
  | `no_checks` | The PR **reported no checks yet**. CI has nothing to say | wait, then re-run the gate. Do NOT chase a credential |
  | `unverified` | **`gh` itself fell over** — network, a 404, a missing binary. Not an auth fault | re-read. Do NOT chase a credential |
  | `no_pr` | **`devops.pr_url` is blank** — there is no PR, so no CI ever ran. Submit-side this is the ORDINARY state (`bin/dor-check` runs before the PR exists) | push and open the PR, then re-run. Nothing is wrong with CI or the credential |

  Auditing a bounce, these four mean "no verdict was seen" — but do NOT read
  `ci:fail` as the mirror image. It stays the COLLAPSED bucket for every state that
  settled NEGATIVE: red, pending in the review role, `conflicted`, `ci_less` (CI
  never ran at all), closed/merged, a refused review on a GREEN CI, and a state the
  allow-list does not classify. Three of those `bin/pr-review` writes as a bare
  `ci:fail` of its own, never through `CiGate.gate_row`. So read `state` and
  `metadata.outcome` beside a `fail` before calling it a red CI.

  **Adding a fifth is THREE edits, not one.** A new no-verdict value needs, in the
  same change:

  1. `CiGate::GATE_ROW_<NAME>` **and its `when` arm** in `CiGate.gate_row` — without
     the arm the state rides the producer's `else` and collapses onto
     `fail`/`unverified`, which is the defect this list exists to prevent;
  2. its entry in `CiGate::GATE_ROW_NO_VERDICT` — the producer-side set;
  3. its entry in `GateRun::NO_VERDICT_RESULTS` — the set the CARD reads.

  Steps 2 and 3 exist separately because `bin/lib/ci_gate.rb` is a `bin/` lib and
  cannot load a Rails model; `test/integration/gates_card_no_verdict_ci_test.rb` is the
  one test that loads both halves and pins them equal.

- **A CI that is still RUNNING is not a verdict either — and it is the more dangerous
  direction.** `pending` is a fifth non-verdict `result`, but it is NOT in the
  no-verdict family: those four mean the answer was never **given**, while `pending`
  means the answer is **coming**. It joins `running` (a cert lane that started) in
  `GateRun::IN_FLIGHT_RESULTS`, which the card paints `◌`.

  | `result` | What actually happened | The move |
  |----------|------------------------|----------|
  | `pending` | CI checks exist and **have not settled**. Builder-side only — review's gate-zero grades an unsettled CI `fail`, because "may this merge NOW" has a legitimate no | wait for CI, then re-run the gate |
  | `running` | A **cert lane started** and has not reported. Re-emitted as a heartbeat while the lane runs | wait; if the beat stops, the lane was killed |

  **The card's fall-through renders `?`, and `pass` is an explicit arm.** A value with
  no arm is a VISIBLE gap rather than a false pass; it is still a defect, and the
  three edits above are still owed.

  **The producer's `else` did NOT move, deliberately.** `CiGate.gate_row` still answers
  `fail`/`unverified` for a state it cannot classify. That is a GATE — an allow-list
  defaults to REFUSE, and the loud refusal is what gets an arm added. The card is a
  RENDERER: it refuses nothing, so its conservative direction is not "fail", it is "I
  do not know". Do not carry the argument for one default across to the other.

  **`no_pr` also showed the two lists are not one list.** `CI_NO_VERDICT_STATES` (the
  family a FULL local cert may stand in for) and `GATE_ROW_NO_VERDICT` (the values the
  card paints `⚠`) were 1:1 only because the first three states belonged to both.
  `no_pr` records an amber row — there was no CI to have a verdict — while staying OUT
  of the cert-waiver family, because a cert can stand in for missing *evidence about* a
  PR but never for a *missing PR*. Decide a new state's two memberships separately.
- A **reportless lane stays in flight** (no verdict yet) and is reused by the
  next wave rather than double-opened — `GateRun.open!` converges racing
  openers onto one row.
- All gate writes are **fire-and-forget** (`bin/pr-review` discards `bin/gate`
  failures): a board blip never breaks the review loop. Dry-run
  (`bin/pr-review` without `--run`) prints the would-run gate writes without
  posting them.

## Reading CI, bounces and claims by hand

Gate-zero reads CI for you. When you read it yourself:

- **Green on the PR is not green on the merge.** If the base moved, build the merge
  preview (`git merge-tree --write-tree`) after a fetch and run the suites that can
  reach the change, `test/docs` above all. `MERGEABLE` speaks about text only.
- **Check whose run is red** (`gh run view <id> --json headSha` against the head
  from `gh pr view <n> --json headRefOid`, never from a handoff; key a watcher on that
  SHA). A red spec the diff cannot reach that fails on other PRs is a shared defect:
  name its cause and find or file its `ci-cause-*` card.
- **Parse `gh` as JSON; a running check has `conclusion: ""`.** On a red, read the
  failed job's log and name the cause (infra, harness, test or product). Never re-run
  a red to get a green (`gh run rerun` also overwrites the logs that hold the cause):
  the builder fixes forward with a push, or the cause gets its card.
- **An Actions outage reads as red CI** (a `startup_failure`, jobs failed while
  queued): check githubstatus.com first. Only `status: COMPLETED` is settled.
- **Run `bin/task bounces <slug>` yourself**; a relayed breaker state is stale.
- **A renewing review lease proves a session, not a reviewer.** Corroborate with the
  head, a scout report or a recent update; run `bin/task review-claim status <slug>`
  before spawning a reviewer, and never steal a review.
- **A pop that refuses while CI is green** is first an author pop
  (`bin/reviewer-select <slug> --dry`), then an ingestion gap; never force the lease.
- **A force-push does not retract.** The old SHA stays fetchable on a public repo;
  only a GitHub Support purge removes published PII or a secret.

## UI surfaces

- **Task gates card** — the "Testing gates" card on
  `https://mcritchie.studio/devops/tasks/<slug>` renders the G2a Primary and G2b
  Light chips beside the two DoR chips: latest attempt (`×n` badge),
  status, and the expandable `scout-report` SOP list (the gate-zero dor-check
  now records on the separate `dor_review` chip, not on G2a).
- **Deployments tracker note** — the review wave does NOT touch the release
  timeline: the next candidate doesn't exist until qa-release starts assembling,
  so the wave no longer posts `testing/start` (it would 404 / mint an empty
  ghost). Pizza-tracker **node 1 (Testing)** greens on its own once qa-release's
  first sweep stamps `assembling`. Node 1 ≈ the G2 wave conceptually; the gate
  chips record the verdicts, the tracker stamps record the stages — two surfaces,
  never merged.
- **CLI read:** `bin/gate show task <task-slug>`.

## Related

- [`../../agents/carl/sops/pr-review.md`](../../agents/carl/sops/pr-review.md) —
  Carl's review SOP whose waves produce this gate's records.
- [`../../agents/carl/sops/pr-review-primary.md`](../../agents/carl/sops/pr-review-primary.md)
  / [`pr-review-light.md`](../../agents/carl/sops/pr-review-light.md) — the two
  lane role SOPs.
- [`../pr-review-sop.md`](../pr-review-sop.md) — the `review-one` primitive
  (the manual path above is its gate-record half).
- [`dor.md`](dor.md) — the DoR gate; its `dor_review` half is this gate's
  gate-zero (`bin/dor-check --gate-role review`), opened by Carl as he
  proceeds past CI.
- [`../pre-flight.md`](../pre-flight.md) — the builder's optional local pre-flight before DoR.
- [`../task-board-api.md`](../task-board-api.md) — the `/api/v1/gates` write
  surface.
