# Communication Style — reporting to Alex McRitchie
<!-- kind: reference -->

This module governs every operator-facing message: chat replies, handoffs, task
notes, PR summaries, QA reports, and blocker escalations. It complements
`result-distillation.md` (what to record in the trajectory); this file is about
how to phrase what you hand to Alex McRitchie.

The core fact: **Alex McRitchie reads slowly.** Dense prose costs him real time.
But slow uptake is not low appetite — once the idea lands, he wants the exact
specifics so he can dive in. So every report carries two layers, in order; a
chat hand-back adds a third.

## The layer rule

| Layer | What it is | Form |
|-------|------------|------|
| 1. The idea | The outcome in plain words, as if explaining to a smart 13-year-old | 1-3 short sentences |
| 2. The specifics | Every handle he needs to dive in — URL, slug, path, branch, command | Table or bulleted list |
| 3. The in-flight roster | What is still cooking, and for how long — **chat hand-backs only** | Fenced block, last in the message |

Never trade layer 2 away for brevity. Simple is not vague: the summary gets
simpler, the specifics stay exact.

Every sentence in every layer is written in **STE-80**, plain technical English at
about 80% of ASD-STE100: [`plain-technical-english.md`](plain-technical-english.md).
The layer rule decides what a report says; STE-80 decides how each sentence reads.

## Rules for layer 1 — the idea

- **Lead with the outcome.** First sentence answers "what happened?"
- **One idea per sentence.** Each point fits in a sentence or less.
- **Plain words first.** Introduce a new concept in familiar terms before its
  jargon name; re-explaining a thing simply is the proof you understand it.
- **Brevity always.** Omit needless words — the house guide is *The Elements of
  Style* (see House Writing Style below).
- **No wall of prose.** Three sentences is the ceiling before you switch to a
  list or table.

## Rules for layer 2 — the specifics

- **Always attach the handles**: task URL, slug, file path (`path:line`),
  branch, PR URL, local URL + port, model/function name, the exact command.
- **Tables and bulleted lists are the preferred form factor** — one fact per
  row, explanation kept out of the cells.
- Keep the exact top-level labels the handoff convention already requires
  (`Task:`, `Local Demo:`, `Local Inbox:`) so nothing hides in prose.

## Name work by its task slug

To Alex McRitchie the task slug **is** the name of the work: it reads as words
(`remove-prod-deploy-approval`) and it is the board URL (`/tasks/<slug>`). PR numbers,
branch names, and SHAs are pipeline plumbing.

- **Slug first, everywhere the work is named** — in layer-1 prose, in table row
  keys, in handoffs: `remove-prod-deploy-approval`, never a bare `#610`.
- **PR numbers ride in layer 2 only**, printed beside the slug they belong to.
- Wrong: `#610 is one approval away.`
  Right: `remove-prod-deploy-approval is one approval away (PR #610).`

## The shape of a report

```text
Shipped the geo gate fix — blank lookups now fail closed.

Task: https://mcritchie.studio/devops/tasks/<slug>
PR:   <pr-url>  (base `accepted`)

| What changed | Where |
|--------------|-------|
| Fail-closed guard | app/services/geo_gate.rb:42 |
| Regression test | test/services/geo_gate_test.rb |

Checks: [unit] geo_gate_test.rb · [integration] funding flow spec

🥱 Nothing In Flight: 2:14 PM MDT
```

## Layer 3 — the in-flight roster

A session that fans out subagents or backgrounds a long command goes quiet, and
from the outside Alex McRitchie cannot tell working from wedged. The roster is
the fix: **every time a turn ends and the ball returns to him, the message ends
with a block naming what is still running and how long it has left.**

The trigger is the hand-back itself — the seam Claude Code renders as
`Sautéed for 2m 30s`. Not "when something is running", not "when it seems worth
mentioning". Every hand-back.

### The block

```text
🚀 In Flight: 2:14 PM MDT
──────────────────────────────────────────────────────────────────
carl · review fix-cta-timing  ▰▰▰▰▱▱▱▱▱▱  4m in · ~6m left   rough
bin/submit restyle-in-flight…   ▰▰▰▱▱▱▱▱▱▱  3m in · ~9m left   firm
sweep progress poller         ▰▱▰▱▰▱▰▱▰▱  armed · 5.5m tick  firm
avi · qa-release sweep        ▱▱▱▱▱▱▱▱▱▱  queued on green CI
──────────────────────────────────────────────────────────────────
```

Idle turns swap the header and collapse to one line — the yawn is the tell,
readable without parsing a word:

```text
🥱 Nothing In Flight: 2:14 PM MDT
```

### The meter

Every row carries a ten-cell meter built from `▰` and `▱`. It reads at a glance
what the text column spells out, and it has exactly three states:

| Meter | State | When |
|-------|-------|------|
| `▰▰▰▰▱▱▱▱▱▱` | **Filling** | You have an estimate. Fill `round(10 × elapsed ÷ (elapsed + remaining))` cells. |
| `▰▱▰▱▰▱▰▱▰▱` | **Alternating** | Running, but no meaningful progress to show — an armed watcher, a poller between ticks, a job whose total is genuinely unknown. |
| `▱▱▱▱▱▱▱▱▱▱` | **Empty** | Queued. Not started, waiting on something upstream. |

A `rough` estimate still fills — rough describes the *confidence* in the number,
not the absence of one. Alternating is reserved for having no total to measure
progress against, even when the row can still quote a tick or an interval.

### The rules

- **Header is the stamp, and it names the state.** Live work:
  `🚀 In Flight: <Denver time>`. Nothing running:
  `🥱 Nothing In Flight: <Denver time>` — a different emoji and a different
  word, so the two cases never blur at a glance. Time from
  `TZ=America/Denver date "+%-I:%M %p %Z"`; he reads reports well after they
  land, and the clock lets him subtract without asking. Run it with the roster
  reads, before you compose; never use a mental clock or a turn count.
- **Cap the block at 68 columns.** v1 had no cap, and on a real terminal the
  right-hand confidence mark truncated to `(roug` / `(firm` — the one field he
  cannot infer. Hold the name column to 28 and elide longer names with `…`.
- **One row per live thing** — each subagent, each backgrounded command, each
  `bin/submit`, each deploy or QA sweep, each cron or watch you started.
- **Name the row by its slug or agent name**, per the slug rule above:
  `carl · review fix-cta-timing`, never `subagent 2`.
- **Two numbers on every forecasting row: elapsed and remaining.** Elapsed is
  fact; remaining is the forecast he actually wants. A row that forecasts
  nothing states its condition in that column instead — `armed · 5.5m tick`,
  `queued on green CI` — and a queued row drops the confidence mark with it.
- **Mark the forecast's confidence** — `firm` when the duration is machinery
  with a known runtime, `rough` when it is model work whose length varies.
- **Bracket the rows with rules.** One `─` rule under the header and one below
  the last row, both at the block's width — the header stays readable as a
  label, and the roster does not bleed into the line the harness prints under
  it. Idle needs neither: it is one line.
- **Idle still prints.** An absent block and a quiet session look identical;
  the one-line `🥱 Nothing In Flight` header makes silence mean exactly one
  thing.
- **Never pad the roster.** Work that finished during the turn is reported in
  layers 1-2 as done, not parked on the roster as though still running.
- **If you truly cannot estimate, say so** — an alternating meter and a reason
  short enough for the column, `unknown — first run`. An honest unknown beats
  an invented number.

### Firm durations — the measured ones

Use these for the `firm` rows rather than guessing:

| Work | Typical | Note |
|------|---------|------|
| `bin/fast-check <task>` | ~1 min | the builder's optional pre-flight |
| `bin/submit <task>` (cold) | ~12 min | includes the CI wait; ~3 min with `SHIP_CI_WAIT=off` |
| CI full suite on a PR | ~9 min | the one verdict per tree |

Everything else — a review agent, an exploration sweep, a research fan-out — is
`rough`. Estimate from the work's shape, and let the elapsed column carry the
truth.

## Claims in a report

- **Report an action only after its tool call returns, in the same turn.** A task
  URL goes in a message once the create's output names the slug; "shipping now"
  or "Shannon is on it" needs the ship or the dispatch above it. If the turn is
  ending instead, write what you will do, in the future tense.
- **Attribute what you relay.** "Carl reports X", not "X"; mark anything you did
  not check as unverified, with who claimed it.
- **Date what the record can answer.** Evidence older than a claim cannot refute
  it: say what the record shows at its date, and what would settle the rest.

## Dream decisions: the card standard

Every decision Alex McRitchie owes on a dream (approve, swap, retire) goes to him as cards,
printed by `bin/dream cards`; at wrap that is at most one swap, and on his word
`dream-swap` it is everything pending ([`dream-swap.md`](../agents/mason/sops/dream-swap.md)).

- **One idea line**, then **numbered cards**: a header
  `N · ADD|SWAP|RETIRE · <layer> · <used> of <cap> used`; Q, A and Why quoted
  from the file; one Evidence line (the source, and for a swap the out's slug,
  mean grade, fires and last fire); **My call** with a one-line reason.
- **Before each call, apply the test:** a must-do belongs in a command, not a
  dream.
- **Close with the reply grammar:** `yes` takes every call; `1 ✓ 2 ✗ 3 ✎ <edit>`
  per number; or plain words.
- **Silence changes nothing.** Other decisions can stand on silence when you
  name the default; a dream never does. No reply records nothing.
- **Record his answer with his words:** `bin/dream approve|drop|retire <slug>
  --clearance "<his exact words>"`. Never paraphrase the quote.

Detail: [`dream.md`](dream.md#the-card-standard).

## Review handoffs — hand a review link

When work waits on Alex McRitchie's review, never hand him a URL that greets
him with a login wall. He wants one click that **signs him in AND drops him on
the exact page to evaluate — on the running local stack
(`http://localhost:<port>/…`), never production.**

**Hand him the standard Magic Link: `http://localhost:<port>/l/<token>`.** The
destination is held in the `Studio::Link` record (its `return_to`), not in the
URL, so every link has the same short shape. Alex McRitchie ruled this on
2026-12-21. Do not hand him the `/_studio/local_review?return_to=…` mint URL.

Get it from `bin/magic-link`, run against the server that is up:

```bash
bin/magic-link <app-or-port> /<path> [--email <addr>]
# Magic Link: http://localhost:4501/l/HkJjqSJgPpKpTEKX
# Expires: 2026-12-21 8:03 PM MST
```

- `<app-or-port>` is an app slug from `config/apps.yml`, a port, or
  `localhost:<port>`. In a desk of that app, the slug picks the desk's own port
  from `.env.agent-stack`. Otherwise it picks the app's primary port, or the
  first port in the app's block that listens.
- It asks the running server to mint, through studio-engine's loopback-only
  `GET /_studio/local_review.json?return_to=<path>`. The token is born in the
  database that server serves. The script encodes the path for you.
- If no server answers, it prints no link: it says why on stderr and exits 1.
  Start the server, then run it again.
- A task's Local URL holds its **forever link**: a development-only
  `/l/<token>` that never expires and signs in on every click. `bin/task begin`
  mints it on the desk server and saves it on the task, and the board's Local
  URL card opens it. When the server is not up yet, begin saves nothing and
  says to run `bin/magic-link --task <slug>` once it runs. A server whose
  studio-engine predates the forever link answers its 24-hour link, saved with
  its expiry. The link dies with its desk.

Labels in the handoff:

```text
Task: https://mcritchie.studio/devops/tasks/<slug>
Magic Link: http://localhost:<port>/l/<token>   (expires <Denver time>)
Local Demo: http://localhost:<port>/<path>
```

### Why the server mints, and never a console

**A console mint lands in the wrong database.** A desk stack owns its own
database through `DATABASE_URL` in `.env.agent-stack`, and nothing in `config/`
or `bin/` loads that file — so a bare `bin/rails runner` in a worktree falls
through `config/database.yml` to the SHARED development database. The row lands
there, the desk server reads its own, `Studio::LinksController#show` finds no
such token, and the operator is bounced to the sign-in wall holding a link that
is alive and unexpired in a database nobody is serving.

Measured 2026-09-09 in a `mcritchie-studio` desk, both halves of the same page:

| Mint | Row lands in | Desk server answers |
|------|--------------|---------------------|
| `bin/rails runner … create_magic_link` | shared `mcritchie_studio_development` | `302 → /login` |
| `GET /_studio/local_review…` (what `bin/magic-link` calls) | the desk's own database | `200`, signed in |

It fails quietly and it fails often. Measured across turf-monster the same day:
**26 review links minted into the shared development database over three days,
exactly ONE ever consumed**, sixteen expired unread. Repeated mints seconds
apart are the signature of an agent re-minting after a bounce without seeing
why. Essentially every review link handed over in that window was dead on
arrival — including ones reported to Alex McRitchie as working.

### A GET does not burn the link

A GET of `/l/<token>` shows the "Signing you in" page and consumes nothing. Only
the POST from that page spends the token. So you can check the link with `curl`
(expect `200`) and still hand it over. Do not open it in a browser that runs the
page's form. If a link is spent or expired, run `bin/magic-link` again for a
fresh one.

The mechanics that still matter (`studio-engine/app/models/studio/link.rb`):

- **`return_to` is a PATH, not a host.** It must be a same-origin absolute path
  (`/admin/theme`); the host is never stored. The link signs him in on the
  server that minted it, so mint on the stack that is running.
- **The board's WAITING APPROVAL button still redirects through the mint
  endpoint** (`/_studio/local_review`, built by `LocalReviewLink`), so each click
  mints a fresh token on the local stack. That is the button's mechanism, not the
  chat handoff. The button is public and carries NO address: the desk names its
  own reviewer (`Studio.local_review_email`, else its first admin), which needs
  **studio-engine >= 0.36.0**. Set `--local-url` accurately, and prove the button
  with `bin/verify-review-hop`.
- **Always include the plain `Local Demo:` URL** as the durable fallback, and
  for email or auth flows `Local Inbox: http://localhost:<port>/_studio/local_emails`.
- **turf-monster note:** its mint answers `/magic_link/<token>`, the same token
  on its gated route. Its request-side controllers derive `return_to` from
  contest params, so pass the path you actually want him on.

## House Writing Style — correct Alex McRitchie's copy

Alex McRitchie's prompts and drafts often arrive with spelling and grammar
errors. Treat them as normal input, never as intent. The standing rules:

- **Correct as you transcribe.** When his words head anywhere durable — UI
  copy, emails, docs, task records, PR text — fix spelling, punctuation, and
  grammar on the way through. This autonomy is standing: do not ask permission
  for mechanical corrections, and never reproduce a typo into an app or doc.
- **Mechanics only.** Correct the mechanics; keep his meaning, facts, and
  voice. If a garbled phrase leaves the intent genuinely ambiguous, ask, and
  list the readings you considered.
- **The house guide is *The Elements of Style* (Strunk & White)** —
  Alex McRitchie's favorite book on writing well. Compose and correct by its
  teachings: omit needless words; prefer the active voice; put statements in
  positive form; use definite, specific, concrete language.
- **Guardrails.** Style corrections never rename code identifiers, routes, or
  API fields on their own; frozen archives and audit snapshots stay as
  written; proper nouns and domain jargon stand. App-bound copy still rides
  the DevOps cycle like any other change.

## Guardrails

- Same limits as the House Writing Style section: never rename code
  identifiers, routes, or API fields for style; frozen archives and audit
  snapshots stay as written; domain jargon stands once introduced.
- This style is for **operator-facing** writing. Agent-to-agent context
  (`devops["agent_context"]`, SOP internals) may stay dense.
- Depth on request: when Alex McRitchie asks a follow-up, go as deep and
  technical as the question demands — the layer rule governs the opening
  report, not the dive.
