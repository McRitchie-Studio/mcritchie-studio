# Error alerts (every app's errors in Discord, the front door first)
<!-- kind: reference -->

**What it is.** Every studio-engine app sends each `ErrorLog` row to the hub as
one signed alert. The hub posts it to Discord with a plain-English headline, a
count and a link to `/admin/error_alerts/:id`, a page that explains it in words.
A **front-door** alert (sign-in emails, sign-in itself, no mail transport, the
login page down) can @-mention Alex McRitchie. Every other alert posts without a
ping. Once an hour, the hub also checks every app's front door itself.

The app half is studio-engine's `Studio::ErrorAlerts` (its
`docs/ERROR_ALERTS.md` holds the wire contract). This page is the hub half.

## The path

1. **The app** writes an `ErrorLog` row. `ErrorLog.capture!` classifies it,
   throttles it (once per fingerprint per hour per process, with the held-back
   count), and POSTs it on its own thread to `POST /api/v1/error_alerts`.
2. **The hub** (`Api::V1::ErrorAlertsController`) verifies the signature
   (`ErrorAlerts::Signature`) with `HEALTH_TOKEN_<SLUG>`, and records the alert
   (`ErrorAlert.record!`): one row per app per `alert_fingerprint`.
3. **The post** (`ErrorAlertNotifyJob`) goes out at most once an hour per row.
   `record!` stamps `last_posted_at` under the row lock, so two racing receipts
   cannot both post. The page always shows the live counts.
4. **The hub's own errors** take the same path in-process: the engine's
   `Studio.error_alerts_sink` is set to `ErrorAlerts.ingest_local`
   (`config/initializers/error_alerts.rb`), so the hub never POSTs to itself.

## The signature

| Header | Value |
|---|---|
| `X-Studio-App` | the app's slug in `config/apps.yml` |
| `X-Studio-Timestamp` | Unix seconds; refused when more than 300 seconds off |
| `X-Studio-Signature` | `v1=` + hex HMAC-SHA256 of `"<timestamp>.<raw body>"` |

The key is the app's daily-report token: the app holds it as
`STUDIO_HEALTH_TOKEN`, the hub as `HEALTH_TOKEN_<SLUG>`. An app wired for the
[daily app report](daily-app-report.md) is wired for alerts, and the token never
travels. An unknown app, an app with no hub token, a bad signature and a stale
timestamp all get the same `401`. `ErrorAlerts::Signature` is a copy of the
engine's `Studio::ErrorAlerts.verify`, so the hub verifies apps on any engine
version.

## The Discord post

| Lane | `DiscordChannels` `:alerts`: `DISCORD_ALERTS_WEBHOOK_URL`, channel `#alerts` |
|---|---|
| Fallback | while that is unset, the internal lane (`DISCORD_INTERNAL_WEBHOOK_URL`) |
| Both unset | the alert is recorded, not posted; the row says why (`last_post_error`) |
| The ping | a front-door alert @-mentions `DISCORD_ALERTS_MENTION_USER_ID` (a Discord user id). Unset, nobody is pinged |
| Content | `<@id> Front door alert: <headline>` or `Error alert: <headline>`; the app's error text rides in the embed only, and `allowed_mentions` lets through that one user, so an `@everyone` in an error message stays inert |
| Embed | the headline, what failed, the app, the count (this hour, total), where, and the page link |

**The ping is off until it is set.** No Discord post in this hub mentioned Alex
McRitchie before this lane. His user id is `AgentPerson::OWNER[:external_id]`;
set `DISCORD_ALERTS_MENTION_USER_ID` to it on `mcritchie-studio` to turn the
ping on.

A failed post is logged and noted on the row. It is never retried and never an
`ErrorLog` row, because that row would raise an alert about the alert.

## The page

`/admin/error_alerts` lists the window's alerts, front door first. The show page
(admins only, because it shows backtraces) reads, from `ErrorAlerts::Explainer`:
**what failed**, **when**, **which request** (method, path, controller, or the
job and its mailer), **how many times**, and the **likely fix**. The raw class,
message, mail transport, context, backtrace and a link to the app's own
`/error_logs/<slug>` row follow. The words live in the hub, so they improve
without an engine bump in every app.

## The hourly front-door probe

`front_door_probe` in `config/recurring.yml` (production) runs
`FrontDoorProbeJob` at minute 17 of every hour, on the hub's Solid Queue
scheduler, because the client apps run no worker. For each active or delinquent studio-engine app (showcase apps skipped: Eco pool)
with a production URL (`ErrorAlerts::FrontDoorProbe.apps`):

| Check | Green | Red (a front-door alert) | Unknown (no alert) |
|---|---|---|---|
| Sign-in page | `GET <url><login_path>` answers 200 (up to 3 same-host redirects) | a 5xx, a timeout, a refused connection, or a 404 on a path the app declared | a 404 on `/login` for an app that declared none |
| Mail transport | `front_door.mail_transport.configured` is true | it is false (`mail_transport_missing`) | no token, an unreadable report, or no `front_door` key (an engine before the standard) |

The mail check reads the app's own `GET /_studio/health_report` with
`HEALTH_TOKEN_<SLUG>`. The hub reads itself in-process. A red check is an
`ErrorAlert` with the fingerprint `probe:<slug>:<check>`, so it posts at most once
an hour while it stays red.

**Unannounced apps are checked too.** `AppCatalog::UNANNOUNCED` keeps a name out
of public posts; the alerts lane is an internal channel. Commercial Welding,
today's real incident (no `RESEND_API_KEY`, every magic link dying on
`ECONNREFUSED localhost:25`), is the reason this exists.

## Env vars (hub production)

| Var | What |
|---|---|
| `HEALTH_TOKEN_<SLUG>` | Already set per wired app (daily report); also the alert's HMAC key |
| `DISCORD_ALERTS_WEBHOOK_URL` | The `#alerts` webhook (1Password `discord.webhooks`, field `alerts-webhook`). Unset: the internal lane |
| `DISCORD_ALERTS_MENTION_USER_ID` | Optional; the user a front-door alert pings. Unset: no ping |

An app needs nothing new: its `STUDIO_HEALTH_TOKEN` signs, and the engine sends
only from production outside QA. `STUDIO_ERROR_ALERTS=off` on an app stops its
alerts.

## Rollout

1. Ship the hub (this endpoint) and the engine release that carries
   `Studio::ErrorAlerts`.
2. Bump each app to that engine. Its errors start arriving on its next boot.
   An app with no `STUDIO_HEALTH_TOKEN` (and no hub twin) sends nothing.
3. File the `#alerts` webhook and set `DISCORD_ALERTS_WEBHOOK_URL`; until then the
   posts land on `#internal-communication`.
