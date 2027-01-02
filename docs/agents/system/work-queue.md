# Shared work queue (any Mac takes the next job)
<!-- kind: reference -->

**What it is.** The hub holds a list of jobs that need a Mac. Every Mac running
`bin/dispatcher` takes the next one. One Mac holds a job at a time. If that Mac
dies or sleeps, another takes the job over. Solid Queue is a different thing: it
runs jobs on the hub's own dynos.

Two kinds are live, and no schedule:

| Kind | What it does | Queued by |
|---|---|---|
| `runner-check` | Proves the path. Touches nothing | an operator |
| `lead-note` | Reads one note on a Commercial Welding lead, proposes changes to it, and posts them back there. An admin saves them | Commercial Welding, 150 a day at most |

| Piece | Where |
|---|---|
| The kinds and schedules, a reviewed allow-list | `config/work_queue.yml`, read by `lib/work_queue_config.rb` |
| A job and its event trail | `WorkItem` (`work_items`), `WorkItemEvent` (`work_item_events`) |
| Schedule slots and housekeeping, every minute | `WorkQueueTickJob` → `WorkSchedules`, `WorkItem.sweep!` |
| The API | `Api::V1::WorkItemsController`, `Api::V1::AppWorkItemsController` |
| The Mac's side | `AgentMailbox::WorkLane` (`bin/lib/agent_work_lane.rb`), inside `bin/dispatcher` |
| A job's process | `bin/work-handler`, which loads `bin/lib/work_handlers/<handler>.rb` |
| The operator's side | `bin/rails work_items:list`, `check`, `requeue ID=`, `drop ID=` |

## One job's life

```text
queued ──claim──▶ claimed ──complete──▶ done
  ▲                 │  └─ lease lapses ──▶ the next claim takes it
  └────release──────┘  └─ third attempt fails or lapses ──▶ dead (one alert)
queued ── expires, or a newer slot of its schedule ──▶ skipped
```

- **One event, one item.** The hub builds the key from the app, the pointer and
  the revision. The same event sent twice answers the first item. The key is
  remembered for 90 days after the item finishes.
- **Claim.** `FOR UPDATE SKIP LOCKED`: highest priority first, then oldest. A claim
  holds a 10-minute lease, which the Mac renews every 3 minutes.
- **The claim token.** Each claim mints a new token, answers it once and stores its
  digest. Renew, complete and release check the token under the row lock. The
  worker's name proves nothing, because two processes can share one. A Mac that
  wakes after its job was taken over is refused (409 `NOT_HOLDER`).
- **Limit per kind.** `max_running` is the most items of a kind claimed at once, on all
  Macs together; without it there is no limit. The count and the claim happen under one
  lock. A lapsed claim still counts, and only its takeover is allowed. The sweep,
  research and validate kinds need 1.
- **Attempts.** Three. After a failure the item waits 1 minute, then 5. A usage
  limit, a signed-out Claude or a stopping dispatcher returns the attempt, three
  times at most.
- **Dead.** The floor alert posts `Work item dead: …` once (`work_item_dead`). It
  stays open until someone requeues or drops the item.

## No customer text

An item is a pointer, never a copy. No field takes a sentence:

| Field | Shape |
|---|---|
| `pointer` | `<type>:<id>`: a type the kind lists, and a number or a UUID |
| `revision` | a number, an ISO date or time, or a hex digest of 16 to 64 characters |
| `result` | only the names the kind declares, only numbers and true/false |
| release `code`, `error` | a code from `WorkItem::RELEASE_CODES`, an exception's class name |

A refusal never repeats what was sent, the hub's request log masks `pointer` and
`revision`, and the Mac's log carries ids, kinds and codes. A handler's other output is
dropped. A shape cannot tell a phone number from a record number, so send the record's own id.

## Who may call it

| Credential | Queue | Claim, renew, complete, release | Read |
|---|---|---|---|
| The shared agent token (`bin/dispatcher`) | yes | claim; the rest also need the claim token | yes |
| An admin session | yes | the same | yes |
| An app's `HEALTH_TOKEN_<SLUG>`, as a signature | its own kinds, about itself, up to the kind's `daily_cap` | no | no |
| A soul's own session, a harness key, a client key | no | no | no |

An app posts to `POST /api/v1/app_work_items` with the three headers it already
puts on an [error alert](error-alerts.md): `{kind, pointer, revision?, run_after?}`.
It answers 201 for a new item, 200 for a known one, and 422 with a code
(`DAILY_CAP`, `BAD_POINTER`, `NOT_ALLOWED`, …).

## On the Mac

- **How it hears.** The chat claim's long poll names the kinds this Mac could start
  now (`work_kinds`). The hub looks for one each second and ends the poll early with
  `meta.work_waiting`, so an idle Mac starts a job in about a second. A message always
  wins. A standby holds no long poll while a primary is live: it asks every 3 seconds.
  The minute ping says the same thing, as a backstop.
- **It cannot spin.** A Mac names no kinds while it is claiming, full, paused or holding
  for new code, and leaves out a kind that rests. After 3 claims in a row that found
  nothing, it names none for 30 seconds. The hub hints at no kind that is at its limit.
- **What it costs.** An idle primary sends no extra request; its poll runs one more
  indexed query a second, about 63 a minute. A standby sends 20 short requests a minute.
  A job adds one claim, one report, and one renewal each 3 minutes. While only jobs
  run, the chat long poll shortens from 20 seconds to 5, so that a finished job is
  reported soon. Each request holds a database connection only while its query runs.
- **Chat first.** At most 2 jobs run beside the chats, inside the shared cap of 5,
  and a job starts only while a slot stays free for the next chat. So with 2 jobs
  running, 3 chats are answered at once and a fourth waits for a slot. Board calls for
  jobs run on their own thread, and each job is its own process. A fault in the
  lane switches the lane off and leaves chat as it was.
- **Pauses.** A handler that ran and failed, or ran out of time, rests its item alone
  (**Attempts**). The kind rests 5 minutes on that Mac when its handler will not load,
  raises `NotReady`, crashes or answers nonsense, and when two different items fail with
  no success between them; until one succeeds, each failure rests it again. A usage limit
  or a signed-out Claude pauses all jobs there. While chat is paused, no job is claimed.
- **New code.** The dispatcher waits up to 15 minutes for running jobs before it
  restarts, and answers chat meanwhile. Then it stops them.
- **A stop.** The jobs' processes end before any board call, and each job goes back with
  its attempt. If the hub does not answer, the lease lapses and the attempt is spent. A
  job also ends itself within about a second of its dispatcher's death.

## Two Macs, one queue

| | Chat messages | Jobs |
|---|---|---|
| The primary Mac | answers them all | takes the next one |
| A standby Mac | none while the primary pings; after that, only its registered domains | takes the next one |

To add a second Mac, follow [`agent-dispatcher`](../agents/steffon/sops/agent-dispatcher.md#standby-on-a-second-machine) and register it with `DOMAINS=none`, so that it takes jobs and never a chat. Two primaries would split the chats.

Check it: `heroku run -a mcritchie-studio --no-tty -- bin/rails work_items:check` queues
one harmless job, and `work_items:list` shows it `done` within seconds, with
the Mac that ran it. The log on each Mac says what happened:

| Log line | Means |
|---|---|
| `work #N given back (<code>)` | It failed here; either Mac may retry it |
| `work #N dropped: its claim is over (NOT_HOLDER)` | This Mac slept and lost the job; the other has it |
| `work kind <kind> rests 300s here (…)` | The kind, not one item, looks broken on this Mac; see **Pauses** |
| `work claim failed (HTTP …)` | The hub did not answer; it tries again within a minute |
| `work lane off after <Class>; chat goes on` | A bug in the lane. Jobs stop on this Mac until it restarts; file it |

## Schedules

A schedule is a row in `config/work_queue.yml`, in Denver time. The hub makes one
item per slot, and the slot is in the key, so two Macs cannot make it twice.

- `catch_up: once`: a missed slot runs when the hub or a Mac is back, up to 7 days
  late. Only the newest missed slot runs.
- `catch_up: skip`: a slot nobody took within `late_by` minutes never runs.

Choose an hour outside 1 to 3 AM. When the clocks go back, a slot in the repeated
hour comes twice.

## The lead-note kind

The whole path is in the Commercial Welding README ("The notes agent") and in `bin/lib/work_handlers/lead_note.rb`. An asking that Claude cannot answer is reported there as failed and the item is **done** (`failed: true`), so one bad note never rests the kind. The item fails only when Commercial Welding or the hub cannot be reached. To point the handler at a desk, set `LEAD_NOTES_BASE_URL` and `TOOL_SESSION_HUB_URL` in its own process.

## Adding a kind

1. Write `bin/lib/work_handlers/<handler>.rb`: a module under `WorkHandlers` with
   `call(item)`. It returns the result Hash. It raises `WorkHandler::UsageLimit` or
   `WorkHandler::SignedOut` for those two cases, `WorkHandler::NotReady` for a missing
   credential or bad config, and anything else to fail this item.
2. Read the record from its own app, under a tooling session
   ([`tool-root-key`](../agents/steffon/sops/tool-root-key.md)), and post the answer
   back there. Run Claude with `AgentMailbox.run_command`, which strips API keys and
   passes a stop on. Hand it only the tools in `item["tools"]`.
3. Add the kind to `config/work_queue.yml` in the same PR. A Mac asks only for the
   kinds its own checkout lists, so an older Mac never takes a job it cannot run.

## Limits, stated plainly

- **One result, not one run.** The lease and the token give one recorded result. A
  Mac can still die after an outside act and before its report, and the job then
  runs again. So a handler that touches anything outside must be safe to repeat:
  give the far end the item's `unique_key`, and let it refuse a second one.
- **`tools`, `side_effects` are declarations.** The queue passes `tools` on; the
  handler must obey it.
- **`max_running` counts claims, not processes.** It holds one kind to that many claims
  across all Macs. A Mac that slept through its lease can still be running the job it
  lost, until its next renewal is refused.
- **With every Mac off, work waits.** With the hub down, nothing is queued or
  claimed, and a finished job's report is retried for 8 minutes.

Tests: `test/integration/work_queue_two_workers_test.rb` (two processes) and
`test/integration/agent_dispatcher_work_lane_test.rb` (chat first, stops, rests).
