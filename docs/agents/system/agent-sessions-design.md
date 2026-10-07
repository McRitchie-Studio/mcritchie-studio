# Agent sessions and capability APIs — design

**Status: decided; phase two in progress.** Piece 3b of the
`platform-audit-refactors` epic. Alex's rulings: an admin session carries no task
scope, because the admin tier is the scope, and the client tier is Turf Monster
and Tyrion. Section 1 is the system as built; sections 2 to 7 are the
model it builds toward; section 8 the phase-two steps; section 9 the questions
still open. How a soul logs in: [`../modules/credentials.md`](../modules/credentials.md#how-a-soul-logs-in-to-the-board).

The idea in one paragraph: credentials move behind deterministic server APIs, and
the platform gains **agent sessions**. An agent logs in as a soul when it starts a
task, and the session gains one variable, the logged-in agent. The server performs
every privileged act (deploy, send, mint, rotate) and hands back a receipt, so no
secret enters a model's context. A studio role is bound to a task and expires. The
Pokémon is the logged-out state, and stays as flavour when a soul is logged in.

## 1. Today, as built

| Surface | What it does | Where |
|---|---|---|
| Agent sessions | One `agent_sessions` row per login: soul, tier, task scope, issuer, expiry, revocation. The bearer token is a signed message carrying only the row's slug, so the server reads the row on every call and a revoke or expiry ends the session at once | `app/models/agent_session.rb` |
| Studio login | `POST /api/v1/agent_sessions`, presented with the machine credential (today the shared secret's token; a session cannot mint a session). `bin/task begin` calls it on the claim (`issued_by: task_claim`, task in `building`) and writes the token into the desk's own git directory, owner-only. Only the harness session that logged in presents it, and only for writes to that task from that desk | `app/controllers/api/v1/agent_sessions_controller.rb`, `bin/lib/desk_session.rb` |
| Who am I, log out | `GET` and `DELETE /api/v1/agent_sessions/current` | same controller |
| Actor on board writes | The session's soul when a session is present, and the request's `actor` param is ignored; the param as sent on a shared-token call | `Api::AgentSessionGate#session_actor` |
| Tier and scope gates | `require_task_scope` (a studio session scoped to that task, or admin) on task, task-event, review-event, review-claim, pending-action and task gate-run writes; `require_admin_session` on release events, release notes, conductor claims and release gate runs. A shared-token call passes both unchanged. Every refusal answers 403 with the reason | `app/controllers/concerns/api/agent_session_gate.rb` |
| Shared secret | `AGENT_API_SECRET` still exchanges for a 24-hour token with no soul and no scope, and every use is logged as legacy. A desk whose session the board refused names the dropped session's slug in `X-Agent-Session-Dropped`, so the log line points at the desk | `app/controllers/api/v1/base_controller.rb`, `app/controllers/api/v1/auth_controller.rb` |
| Turf Monster production | Holds the same `AGENT_API_SECRET` for two hub endpoints: `Studio::PushGameRecap` (`POST /api/v1/game_recaps`) and `Studio::SyncAthletes` (`GET /api/v1/athletes`) | `turf-monster/app/services/studio/` |
| Heartbeat attribution | `bin/agent-activity heartbeat <soul>` writes a sticky `.acting-agent` marker beside the session marker; every activity attributes to that soul until `--clear` or session end. Local, unverified | `bin/atomic-event#heartbeat` |
| GitHub tokens | `bin/gh-app-mint-token` mints a GitHub App installation token: one-hour expiry (GitHub's), scoped by App identity (`github.mcritchie-agent` builds and reviews; `github.mcritchie-admin` ships, no pull-request scope), every repo of the installation. The admin item is in the admin vault, unreadable from the agent token. `bin/gh-app-git-credential` hands the token to git, so it reaches the shell and not the transcript | `bin/gh-app-mint-token`, `bin/gh-token#IDENTITIES` |
| 1Password reads | Two lanes: the agent vault `studio-agents` through `OP_SERVICE_ACCOUNT_TOKEN` in every shell; the admin vault `studio-agents-admin` through `~/.zprofile.admin`, opt-in. Every `op` read is metered to `.agents/op-reads.log` (caller, action, context) and queried by `bin/op-reads` | `bin/secret`, `bin/lib/op_meter.rb`, [`../modules/credentials.md`](../modules/credentials.md) |
| Operator windows | Three windows in `config/release_builder.yml#operator_windows` (10, 20, 30 minutes), read by `Devops::Windows`. The production one is a grant: the ship posts a `ship_authorization` request and Alex taps Approve on `/deployments` | `app/controllers/releases_controller.rb#authorize_ship` |
| Client-facing runtime | Tyrion: an isolated NUC, outbound only, a model with no tools, a 280-character output filter, a capped model key, a per-account bot token stored as a digest | [`../agents/tyrion/runtime.md`](../agents/tyrion/runtime.md) |

Not built yet: the admin grant, the review-claim login, the gates on the remaining
board writes (`devops_shifts`, `agents#update` and four actor sinks), and the soul
on the board card. Section 8 names each as a task.

What the shape means: the shared secret still proves only that a caller holds it,
and it sits in every agent shell's env and in Turf's production config, so one leak
is every identity until it retires. A session names its soul and its task, and the
server ends it on its own schedule. The GitHub installation token is the model for
the capabilities below: short-lived, scoped, minted by a server.

## 2. The session record and its token

A session is one row the server owns (`AgentSession`):

| Field | Value |
|---|---|
| `soul` | A slug from `config/souls.yml`, canonicalised by `Task.canonical_soul`; `pokemon` for a builder |
| `tier` | `admin`, `studio` or `client` (the table below). Set at create and never changed |
| `task_slug` | The scope. Required for studio: one task. Always null for admin, because the tier is the scope. Client: the model and the tier only; no endpoint accepts a client session yet |
| `issued_by` | `task_claim` or `review_claim` for studio; `operator_grant`, `launch_phrase` or `runtime_key` for the other tiers |
| `harness_session_id` | The Claude or Codex session that holds it; the mascot comes from here |
| `issued_at`, `expires_at`, `revoked_at`, `revoked_by` | Expiry per tier (`AgentSession::TTL`). Revocation is immediate: the server reads the row on every call |

The token is a signed message with its own purpose (`agent_session`), so a
shared-secret token cannot be replayed as a session. It carries only the session's
slug, and its signature expires a day after the row as a backstop. It names no
secret and dies with the row.

| Tier | Souls | Expires | Reaches |
|---|---|---|---|
| **Admin** | Steffon, Xan | After 8 hours | The admin vault, the production ship, credential rotation, DNS, Heroku config; any task and any release write |
| **Studio** | Carl, Jasper, Avi, Shannon, Rex, and the Pokémon builders. An admin soul may hold a studio session too, which narrows it | When its task leaves `building` and `submitted`, or after 24 hours, whichever is first | Board writes for its one task; the agent vault's credentials by capability; a one-hour GitHub token scoped to the task's repo |
| **Client** | Turf Monster, Tyrion | After 24 hours; the runtime rotates it daily | Outsiders, through an output filter and a spend cap, from an isolated runtime. No vault, no tools, no board endpoint (a client session answers 403) |

A session with no row is **the Pokémon**: it reads the board and the docs, and it
narrates as its mascot. Logged in, the mascot stays: the card reads `Cherubi, as Carl`.

## 3. How a login is granted

A soul cannot hold a password: anything in its context is readable by whatever it
reads. So every grant comes from outside the model.

| Tier | Granted by | What the agent presents | Scope |
|---|---|---|---|
| Studio, builder | The task claim: `bin/task begin` logs the desk in | The machine credential, read by the script, never the model | The task |
| Studio, reviewer | The review claim (`review_claim`, task in `submitted`); the endpoint accepts it, and `bin/task claim-next-review` logging in is `review-claim-session-login` | The machine credential | The claimed task |
| Studio, QA | Alex launches `qa-release` himself; the launch claims the release | The machine credential | The release |
| Admin | An Approve tap on the board, the production window of `Devops::Windows`. Alex's launch phrase (the `full-cycle` SOP) lets the session ask; the server posts the request; the tap grants it, or the window lapsing with no veto in `timed` mode | The machine credential, plus the request id | Unscoped within the admin tier |
| Client | Only from the isolated runtime: a runtime-bound key, stored as a digest and shown once, as Tyrion's bot token is | The runtime key, from the runtime's own env | The runtime's channel (first case: Turf Monster's TikTok DMs) |

The Approve tap is the only grant the server verifies. The launch phrase lets a
session ask, and the window answers.

## 4. Capability endpoints

The server performs the act and returns a receipt. The capability's secret (the
GitHub App PEM, the Heroku key, the mailbox grant, the vault token) lives on the
server and in `studio-applications`, never in a shell or a context. Board writes
are live; the other server-side acts are phase two.

| Capability | Server-side act | Logged out | Client | Studio | Admin |
|---|---|---|---|---|---|
| Read the board and docs | None | yes | no | yes | yes |
| Narrate (activities) | Attributes to the mascot, and to the soul when logged in | yes | no | yes | yes |
| Claim a task | Mints a studio session (section 3) | yes, and it logs in | no | yes | yes |
| Write the task held | Stage move, checks, notes, local-url | no | no | own task | any task |
| Mint a GitHub token | Calls the App's access-tokens endpoint with `repositories: [<task repo>]`, which `bin/gh-app-mint-token` does not pass; hands the one-hour token to the git credential helper | no | no | agent App, the task's repo | admin App, the release's repos |
| QA deploy (`release`) | Runs the QA deploy; files the receipt on the release | no | no | release scope | yes |
| Production deploy | Runs the deploy; records the grant it ran under | no | no | no | yes |
| Send mail | Sends from `<soul>@mcritchie.studio` through the hub's mailer; logs the send | no | no | yes | yes |
| Read a credential's metadata | Name, vault, consumer, last rotation; never the value | no | no | yes | yes |
| Read a credential's value | A break-glass event (section 7) | no | no | no | yes |
| Rotate a credential, change DNS or Heroku config | Runs the step; files the receipt | no | no | no | yes |
| Reply to an outsider | Through the runtime's filter and spend cap | no | yes | no | no |

## 5. What the server enforces, and what the board shows

On every call with a session: the session is live (not revoked, not expired, and
for studio its task still in `building` or `submitted`), or the call answers 401
with the reason; the tier covers the capability and the scope covers the object,
or it answers 403; and the actor is the session's soul, never a param. When the
shared secret retires, every board write needs a session.

| Transition | Who may make it |
|---|---|
| `designed` to `building` | Studio, by claiming |
| `building` to `submitted` | Studio, the session that holds the task |
| `submitted` to `reviewed` or `blocked` | Studio, a reviewer outside the task's author set |
| `reviewed` to `assembled` | Studio, the session holding the release |
| `assembled` to `shipped` | Admin, under a grant |
| Any stage to `archived` | Admin |

The board shows the logged-in soul beside the mascot, the tier, and the session's
expiry; the timeline reads the actor from the session row. The sticky heartbeat
marker goes: attribution is what the row says.

## 6. Prompt-injection containment

- **A studio role is bound to its task and expires.** Content read during a task
  can at most spend that task's capabilities, for that task's life.
- **Tier is set at login and never raised.** The soul caps the tier it may hold,
  and nothing updates a row's tier, soul or scope after create. A client session
  cannot claim a task, mint a token, or read a vault, because those endpoints
  check the tier, not the prose.
- **An admin session is short and granted from outside.** Eight hours, and only
  the operator's tap grants one.
- **Content from outside the platform is data.** Web pages, mail bodies, DMs and
  comments from non-members are never instructions. The guard is structural: the
  server reads the session, not the message.
- **The client tier holds nothing.** Tyrion's threat table applies as written
  ([`../agents/tyrion/runtime.md`](../agents/tyrion/runtime.md#the-threat-model)):
  no keys in the prompt, an output filter that drops any line carrying the
  runtime's own secrets or a URL, a capped model key, and three revocable things
  on the machine.
- **What this does not stop:** a studio session talked into a bad commit inside
  its own task. Review is the guard there, and the author set keeps the session
  off its own review.

## 7. 1Password direct reads: admin-only, break-glass

A studio session reaches a credential only through a capability, so the agent
vault token leaves the default shell profile. An admin session may still run
`op read`, and each read is a break-glass event: the metered row in `op-reads.log`
stays, and the server files who, which item, which session and why, on a page Alex
can read. 1Password remains the fallback when the server is down: the fresh-machine
rebuild and a ship recovery read it directly.

## 8. Phase two, as tasks

Phase one (the session table, the studio login at `bin/task begin`, the actor from
the session, and the tier and scope gates beside the shared secret) is built. Each
step below ships alone.

| Step | Task |
|---|---|
| Gate the board writes phase one left open: `devops_shifts`, `agents#update` and four actor sinks | `gate-remaining-board-writes` |
| `bin/task claim-next-review` logs the reviewer in with `review_claim` | `review-claim-session-login` |
| The Approve tap mints an admin session; the launch phrase asks for one | `agent-sessions-admin-grant` |
| `AGENT_API_SECRET` shrinks to a machine credential that can log in and read, nothing else; Turf's two services get their own application key | `retire-shared-secret-fallback`, after the gates and the admin grant |
| One leases table for review, release and shift claims | piece 5e, unfiled |
| The runtime-bound client login, with Turf Monster's TikTok DMs as the first client | piece 3f, unfiled |

The capability endpoints of section 4 (the repo-scoped GitHub mint, credential
metadata, server-side sends) and break-glass `op` logging follow the shared
secret's retirement.

## 9. Open questions for Alex

1. **Does Avi get admin for `arbitrate-block`?** His ruling writes a task he does
   not hold. Proposed: no; a studio session scoped to the contested task by the
   arbitration request, which keeps the admin tier to the two souls named.
2. **Does a logged-out Pokémon narrate?** This page says yes, attributed to the
   mascot; the alternative makes narration the first studio write.
