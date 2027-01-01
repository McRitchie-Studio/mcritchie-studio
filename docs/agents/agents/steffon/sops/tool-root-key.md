# Tool Root Key SOP (Steffon)
<!-- registry: create or rotate a soul's tooling-session root key, register a tool, answer a refusal code -->
<!-- kind: sop -->

**Tooling sessions** (Alex McRitchie, 2026-12-30): no app holds a static tool secret.
Each owning soul has one **root key** in 1Password, and it can only mint sessions. The
hub mints a one-hour session for one registered tool and scope, labelled
`<soul> · <tool> · <scope> · <ttl>`. The app the tool calls checks it at the hub on every
call. Each mint and check is logged; `/devops/sessions` lists them beside agent sessions.

**Who:** Steffon creates and rotates a key (both need an admin login); the owning soul asks for a rotation. Both need Alex McRitchie's yes in chat first: `--yes-alex-approved` records that yes, it does not replace it.

## The owner map

The registry is `config/tools.yml`; a soul's `tool_root_key` in `config/soul_secret_sets.yml` says where its key lives.

| Soul | Tool | Scope | App | Root key |
|---|---|---|---|---|
| Hank | `email-to-prospect` | `cw:prospect_intake` | `commercial-welding` | Commercial Welding account, `Dev` vault |
| Hank | `lead-validation-sweep` | `cw:prospecting` | `commercial-welding` | the same key |
| Hank | `lead-notes` | `cw:prospecting` | `commercial-welding` | the same key |

Planned, not registered: Hank `cw:qbo_read`, `cw:files_write`; Mack `books:read`, `books:close`; Alex `marketing:drafts`.

## Create a root key

1. Get Alex McRitchie's yes in chat, naming the soul.
2. Hold an admin login: `bin/agent-activity heartbeat steffon`, and its grant.
3. Read the plan. `bin/tool-root-key create <soul>` prints each step and does nothing.
4. Run `bin/tool-root-key create <soul> --yes-alex-approved`. It mints a random key,
   files it in the soul's silo (the value reaches `op` on stdin), records its SHA-256
   digest on the hub and reads the item back. The last line must say that 1Password
   and the hub hold the same key. The key is never printed.
5. Add the item's row to [`credential-inventory.md`](../../../modules/credential-inventory.md).
6. Prove it: `bin/tool-session run <soul> <tool> -- true`, then find the session on the page.

## Rotate a root key

Rotation is Steffon's act, at the owning soul's request: on exposure, when a person or machine that could
read the vault leaves, or when Alex McRitchie asks. Do steps 1 to 3 with `rotate`, then:

4. Run `bin/tool-root-key rotate <soul> --yes-alex-approved`. The hub revokes the old key and every live session it
   minted; each tool mints again on its next call. If a run stops after 1Password and before the hub, run `rotate` again.
5. `bin/tool-root-key check <soul>` compares the two digests at any time. It is read-only.

## Register a tool

1. Add the tool to `config/tools.yml` under its soul: one `scope`, one `app`, its
   `endpoints`, and a `ttl` of `1h` at most. A second scope is a second row. A tool
   absent from the registry cannot get a session, so ship the hub.
2. For a soul's first tool, add `tool_root_key` to its secret set, then create its key.
3. In the app, guard each endpoint with studio-engine's session verifier and that scope.
4. Run the tool as `bin/tool-session run <soul> <tool> [--caller NAME] -- <command>`:
   the command gets `TOOL_SESSION_TOKEN` in its own environment. A Ruby tool can
   instead require `bin/lib/tool_session.rb` and wrap each call in `ToolSession::Client#call`.

## Refusal codes

A refusal is JSON with a `code`; the contract is the header of `app/controllers/api/v1/tool_sessions_controller.rb`.

| Code | Meaning | What to do |
|---|---|---|
| `expired`, `revoked`, `unknown`, `missing` | The session ended, or none was sent | Nothing. The helper forgets it, mints again and retries once. If it repeats, run `check` |
| `wrong_scope` | The endpoint wants another scope | Call the tool's own endpoint, or correct its `scope` row |
| `wrong_app` | The session is for another app | Point the tool at its app, or correct its `app` row |
| `tool_not_registered` | The key's soul does not own the tool | Register the tool, then ship the hub |
| `bad_root_key` | The hub does not know the key | `check`, then rotate |
| `hub_unreachable` | The app could not ask the hub | Stop. Run it again when the hub answers |
| HTTP 429 | Over 20 mints or 600 checks a minute from one address. An app makes one check per guarded request and reads a 429 as `hub_unreachable` (it answers 503) | Wait for `Retry-After` |

**Known property.** A session carries the app slug, not an environment: a token minted for an app also checks from that app's QA, a desk or local dev, which all ask the production hub. The fix would be an environment field.
**Steffon:** keep any Cloudflare challenge off `/api/v1/tool_sessions` and `/api/v1/tool_sessions/verify`, or every app answers 503.
