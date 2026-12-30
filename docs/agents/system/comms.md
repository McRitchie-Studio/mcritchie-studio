# Communication Protocol
<!-- kind: reference -->

## Agent-to-Studio Communication

All agents communicate with McRitchie Studio via the JSON API at `/api/v1/`.

### Claiming a Task
1. `GET /api/v1/tasks?stage=designed&agent_slug=AGENT` — Check for assigned designed tasks
2. `PATCH /api/v1/tasks/:slug` with `{ "stage": "building" }` — Claim and start the task
3. `POST /api/v1/tasks/:slug/intent` — Optionally record an intended next stage or reviewer assignment
4. Do the work
5. `PATCH /api/v1/tasks/:slug` with `{ "stage": "submitted" }` — Hand the task to review
6. OR `PATCH /api/v1/tasks/:slug/block` with `{ "kind": "rework|dependency|environment", "by": "<agent>" }` plus a `qa_feedback` activity — Report a blocker. A block is a `building` ATTRIBUTE (blocked_at/blocked_from/blocked_by/block_kind), not a stage: the task stays on `building` and glows red until resumed (`bin/task block` is the CLI shortcut).

### Logging Activity
After significant actions, agents should log activity:
```json
POST /api/v1/activities
{
  "agent_slug": "mack",
  "activity_type": "task_completed",
  "description": "Scraped 72 match odds from FiveThirtyEight",
  "task_slug": "task-abc123"
}
```

### Reporting Usage
At end of work sessions, agents report costs:
```json
POST /api/v1/usages
{
  "agent_slug": "mack",
  "period_date": "2026-03-23",
  "period_type": "daily",
  "model": "claude-opus-4-6",
  "tokens_in": 50000,
  "tokens_out": 12000,
  "api_calls": 15,
  "cost": 1.2500
}
```

### Updating Status
Agents can update their own status:
```json
PATCH /api/v1/agents/mack
{ "status": "paused" }
```

## Activity Types
- `task_started` / `task_completed` / `task_failed`
- `task_assigned`
- `deployment`
- `data_sync`
- `system_check`
- `error`

## Messages to agents (the mailbox)

Inbound chat for an agent (Discord today) lands in the agent mailbox: `GET/POST
/api/v1/agent_messages` (`claim`, `:id/complete`, `:id/release`, `:id/renew`),
worked by `bin/dispatcher` on Alex McRitchie's Mac (`bin/heartbeat <soul>` by hand) and read
with `bin/agent-inbox`. Steffon operates the dispatcher:
[`agent-dispatcher`](../agents/steffon/sops/agent-dispatcher.md). Design, setup and test
protocol: [`agent-message-loop.md`](agent-message-loop.md).
