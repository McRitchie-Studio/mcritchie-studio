# Email Delivery - Resend

> **SES is retired (2026-10-10).** Every SES identity and the SES IAM user were
> deleted, and studio-engine's `engine-drops-ses-transport` removed
> `Studio.ses_transport_ready?`, the `ses:*` Rake tasks and the SES configure
> path; `MAIL_TRANSPORT=ses` now only logs a warning. Mail goes through Resend
> only. Nothing below is a reason to set up SES again.

McRitchie Studio sends transactional email through ActionMailer. Magic-link
sign-in is currently the critical path. Delivery goes through
`Studio::Email.deliver`, which records a durable `Studio::EmailDelivery` row
before enqueueing the actual send.

Cross-app sender inventory, local inbox proof, and transport policy live in [`docs/agents/modules/email-operations.md`](agents/modules/email-operations.md).
Keep this file focused on McRitchie-specific wiring.

## Transport Contract

The active transport is chosen by `MAIL_TRANSPORT`:

| `MAIL_TRANSPORT` | Active transport | Notes |
|---|---|---|
| unset / `resend` | Resend | The only transport. |
| `ses` | Resend | Retired value: the engine logs a warning and sends through Resend. Unset it. |

Code:

- `config/initializers/studio_mail_transport.rb` calls `Studio::MailTransport.configure!`.
- `studio-engine` owns `Studio::MailTransport`, `Studio::Email.deliver`, the
  `Studio::EmailDelivery` outbox and the Resend dependency.

## Local Email Delivery

Primary local stacks send real email through the configured provider by default.
Keep `LOCAL_EMAIL_CAPTURE=0` in the primary `.env` when testing sign-in or
transactional flows locally. Resend sends from `McRitchie Studio <team@mcritchie.studio>`.

In non-production, `studio-engine` also exposes a local inbox:

```text
http://localhost:3000/_studio/local_emails
```

Worktree stacks launched through `bin/agent-worktree` still set
`LOCAL_EMAIL_CAPTURE=1` and blank provider mail credentials in
`.env.agent-stack`. In that mode
`Studio::Email.deliver` records `studio_email_deliveries` rows but does not
enqueue or send external mail. Agents should use the inbox URL as the proof
surface for magic-link/auth work instead of asking the user to check Gmail.

Set `LOCAL_EMAIL_CAPTURE=1` only when intentionally using local inbox capture.

## Durable Outbox

The shared table is `studio_email_deliveries`.

- `sent=false` means the intent was recorded but the mail has not succeeded yet.
- `error` stores the last delivery failure message.
- `provider_message_id` stores Resend's id for a sent row (studio-engine
  0.150.0 and later; NULL under SMTP, `:test` and capture mode).
- `bounced_at` (hub only) is stamped when Resend's `email.bounced` webhook
  names that id (`Webhooks::ResendEventsController`).
- `Studio::EmailDelivery.resend_unsent!` re-enqueues unsent rows after a
  provider or worker outage.

Production enqueues mail through Solid Queue. The queue tables live in the
primary Postgres database so Heroku release migrations create and migrate them
with the rest of the app. Keep one `worker` dyno scaled for normal delivery:

```bash
heroku ps:scale worker=1 --app mcritchie-studio
```

If a provider or worker outage interrupts sends, the durable row still prevents
the send intent from disappearing; operator recovery is the resend command
above.

## Credentials

Credential inventory entry:

- The row naming `RESEND_API_KEY` in [`credential-inventory.md`](agents/modules/credential-inventory.md). (`agent.aws.mcritchie-ses` is retired: its IAM user was deleted on 2026-10-10.)

Environment variables:

- `RESEND_API_KEY`
- `RESEND_MAILER_FROM`
- `RESEND_MARKETING_FROM` (optional) for newsletter/product-update mail
- `BROADCAST_HOST` only if broadcast unsubscribe/tracking links should use a
  host different from `MAILER_HOST`

Transactional mail sends as `Studio.mailer_from`, which the initializer sets from
`Studio.mailer_from_for_transport` (studio-engine 0.102.0): `RESEND_MAILER_FROM`,
else the engine default `McRitchie Studio <team@mcritchie.studio>`. Broadcast
mail uses `Studio.marketing_from_for_transport`: `RESEND_MARKETING_FROM`, then
`RESEND_MAILER_FROM`, then that same default. Either sender works only while its
domain is verified in the Resend account backing `RESEND_API_KEY`.

`MAILER_FROM` and `MARKETING_MAILER_FROM` are **dead on the hub**: no hub code
reads them. The engine reads `MAILER_FROM` only as a fallback when an app leaves
`Studio.mailer_from` unset (its `ApplicationMailer` default and
`Studio::EmailSmoke#sender`), and the hub always sets it. Nothing reads
`MARKETING_MAILER_FROM`. Any Heroku values for the two can be unset.
Broadcast unsubscribe, open-pixel, and click-tracking links use Action Mailer's
default URL options, so QA inherits `MAILER_HOST=qa.mcritchie.studio` and
worktrees inherit `APP_PORT`. Set `BROADCAST_HOST` only for an intentional
campaign-specific host override.
An app-level success response does not prove delivery; the provider smoke must
also show the durable email job completing without a Resend error.

## Verifying a List Before a Broadcast

An old list bounces. The Cyvasse relaunch's first batch hard-bounced far past
Resend's limit (the figure is recorded at
`app/models/broadcast.rb#VERIFIED_AUDIENCES`), which threatens the sending
domain's reputation, so
`cyvasse-legacy` is now a **verified-only audience**
(`Broadcast::VERIFIED_AUDIENCES`): `broadcasts:send_batch` and the editor's
send reach only contacts that ZeroBounce called `valid`. `catch-all`,
`unknown` and unchecked contacts wait. `ONLY_VERIFIED=0` turns the filter off
for one batch run; `ONLY_VERIFIED=1` turns it on for any audience.

`bin/rails "contacts:verify[limit,source_csv]"` (`Contacts::Verification`)
submits one bulk file to ZeroBounce, polls it, and stores each verdict on the
contact (`verification_status`, `verification_sub_status`, `verified_at`).
`invalid`, `spamtrap`, `abuse` and `do_not_mail` are unsubscribed with reason
`verification`, and `BroadcastSendJob` never mails such an address, even one
resubscribed since. A verified contact is never resubmitted, the balance is
checked before submitting, and `FILE_ID=<id>` resumes a submitted file without
spending again. `DRY_RUN=1` picks and reports only. The key is
`ZEROBOUNCE_API_KEY` (`zerobounce.studio.applications`).

Who goes first is the most recently active player.
`script/contacts/cyvasse_last_active.rb` runs read-only on the cyvasse app and
prints `email,last_active_at`, where the time is the later of `users.updated_at`
and the player's last match move. The legacy import kept the old app's
`updated_at`, which tracked its `last_active` stamp; the script's header has the
measurements. From the hub checkout:

```bash
# 1. Recency, read-only from cyvasse (about 18.8k rows).
heroku run -a cyvasse --no-tty -- bash -c 'cat > /tmp/a.rb; bin/rails runner /tmp/a.rb' \
  < script/contacts/cyvasse_last_active.rb | grep '^CYV,' | cut -c5- > tmp/cyvasse-last-active.csv

# 2. Dry run on production: the pick and the balance, nothing spent or written.
heroku run -a mcritchie-studio --no-tty -e DRY_RUN=1 -- \
  bash -c 'cat > /tmp/recency.csv; bin/rails "contacts:verify[10000,/tmp/recency.csv]"' < tmp/cyvasse-last-active.csv

# 3. The real run (about 10k credits; it waits for ZeroBounce, which can take an hour).
heroku run -a mcritchie-studio --no-tty -- \
  bash -c 'cat > /tmp/recency.csv; bin/rails "contacts:verify[10000,/tmp/recency.csv]"' < tmp/cyvasse-last-active.csv

# If the dyno dies after "submitted … as file <id>", resume without resubmitting.
# Detached survives a dropped session; read it with `heroku logs -a mcritchie-studio --tail`.
heroku run:detached -a mcritchie-studio -e FILE_ID=<id> -- bin/rails "contacts:verify[10000]"

# 4. Check what a batch would now take; only verified-valid contacts are picked.
heroku run -a mcritchie-studio -- bin/rails "broadcasts:batch_status[cyvasse-is-back]"
```

To watch a run land, open **`/contacts`** (admin; the Basement's Email section and
the admin dashboard link it). Its tiles and verification breakdown for one list
(default `cyvasse-legacy`, or all) reload every 10 seconds while the tab is
visible: total, subscribed, verified valid, undeliverable, not yet verified,
emailed, and when the last result was stored. They come from three grouped
queries (`Contacts::Dashboard`), about 17 ms on 18,745 contacts. Below them, the
contacts table (`Contacts::Directory`) searches by email and filters by list,
subscription, verification status, whether a broadcast was sent, and whether the
contact has Cyvasse games; a row expands into its deliveries and events.

**Never rerun a real run to recover one that failed; that spends the credits
twice.** A submit that errors (a timeout, say) may still have landed, and a
dropped session can lose the id. Before any rerun, open the ZeroBounce
dashboard's bulk file list: if the file is there, resume it with `FILE_ID`.

Delete `tmp/cyvasse-last-active.csv` afterwards: it holds every player's email.
Delete the uploaded file in the ZeroBounce dashboard too, once its results are
applied: ZeroBounce keeps the roughly 10k addresses otherwise.

## Cyvasse Traits on Contacts

Personalized Cyvasse emails ("veyjin, your 27 Cyvasse games are still here")
read what the cyvasse app knows about a player from `contacts.traits`, a jsonb
column namespaced by source (task contact-traits-from-cyvasse). The reader is
`Contact#cyvasse`; the schema is `Contact::CYVASSE_TRAITS`:

| Key | Meaning |
|-----|---------|
| `username` | the public username |
| `games` | matches the player actually played: at least one move made (`matches.last_move` set), against a person or a computer, legacy or new. An unanswered challenge, a match accepted but never started, and one that expired before play are not games. A legacy match the import closed as `abandoned` counts only if it had a move |
| `finished_games` | the part of `games` that ended with a result: king, resigned, forfeit or draw. A forfeit or resignation before the first move is in neither count |
| `wins`, `losses` | the account's all-time record (`users.wins`/`users.losses`) |
| `joined_on` | the account's creation date (legacy dates carried over) |
| `last_active_on` | the later of `users.updated_at` and the last move of a game the player played |
| `all_time_rank` | place on `/leaderboard?board=all-time`: wins, then fewest losses, then oldest account; blank with no win |
| `synced_at` | when the cyvasse app was read |

Guests, merged accounts and the computer players (`User::COMPUTER_LEGACY_IDS`)
are left out. The "Your games" audience is `Contact.with_cyvasse_games` (at least
one game), which `/contacts` offers as the **Cyvasse: Has games** filter
beside a Cyvasse column (username · games · wins, rank on hover).

To refresh, stream the traits from cyvasse straight into the hub. Nothing lands
on the laptop and no player row is printed: the cyvasse script prints only
`CYVT,`-prefixed CSV lines into the pipe, and the import prints counts.

```bash
cd /Users/alex/projects/mcritchie-studio
heroku run -a cyvasse --no-tty -- bash -c 'cat > /tmp/a.rb; bin/rails runner /tmp/a.rb' \
    < script/contacts/cyvasse_traits.rb \
  | grep '^CYVT,' | cut -c6- | tr -d '\r' \
  | heroku run -a mcritchie-studio --no-tty -- \
    bash -c 'cat > /tmp/cyvasse-traits.csv; bin/rails "contacts:import_cyvasse_traits[/tmp/cyvasse-traits.csv]"'
```

`contacts:import_cyvasse_traits` (`Contacts::CyvasseTraitsImport`) matches rows
to contacts by lowercased email, never creates a contact, and writes only
`traits["cyvasse"]` (with `jsonb_set`), so other sources' traits and every other
column stay as they are. It is idempotent: a contact whose traits already equal
the row is not written, and a row older than the stored `synced_at` is skipped as
stale. It prints one summary line (rows, invalid, duplicate emails, matched,
unknown, updated, unchanged, stale) and the size of the has-games audience. Rerun
it whenever the numbers should be fresh; the dyno's `/tmp` copy dies with the
one-off dyno.

## New-Stack Players and the First-Game Email

The "How was your first game" email (`cyvasse_first_game`, task
first-game-feedback-survey) goes to the players who have played on the rebuilt
Cyvasse, tagged `cyvasse-new-stack-player`. Its one button is the tracked link
`l=survey` to Cyvasse's own survey, `https://cyvasse.mcritchie.studio/surveys/first-game`
(served by studio-engine's survey primitive, a separate task; the email host's redirect carries
the query across to cyvasse.xyz). The click tracker adds the reader's token as
`?ref=` (`EmailEvents::Results.with_ref`), Cyvasse's `EmailReferral` credits the
answer to them, and the app beacons the `survey_completed` goal
(`EmailEvent::GOALS`) back to `/e/g/<token>`, where the analytics count it as
"Answered a survey".

The list has two sources, both written by `contacts:tag_new_stack_players`
(`Contacts::NewStackPlayerTagger`), which tags the contact and merges
`first_new_game_on` (and, from cyvasse, `new_games`) into `traits["cyvasse"]`
with `jsonb_set`; the traits import above keeps both keys:

1. **Cyvasse accounts.** `script/contacts/cyvasse_new_stack_players.rb`, run
   read-only on cyvasse, prints the non-guest, non-computer accounts with a
   match created on or after 2026-09-28 (not a legacy import) that had a move.
2. **Email-driven guests.** Contacts with a `played_match` converted email
   event, dated by the event; this needs no cyvasse read.

Alex McRitchie's own addresses (amcritchie@gmail.com, anything @mcritchie.studio) are
skipped. Both commands print counts only:

```bash
cd /Users/alex/projects/mcritchie-studio
heroku run -a cyvasse --no-tty -- bash -c 'cat > /tmp/a.rb; bin/rails runner /tmp/a.rb' \
    < script/contacts/cyvasse_new_stack_players.rb \
  | grep '^CYVN,' | cut -c6- | tr -d '\r' \
  | heroku run -a mcritchie-studio --no-tty -- \
    bash -c 'cat > /tmp/cyvasse-new-stack.csv; bin/rails "contacts:tag_new_stack_players[/tmp/cyvasse-new-stack.csv]"'

# The email-driven guests alone, without reading cyvasse:
heroku run -a mcritchie-studio -- bin/rails contacts:tag_new_stack_players
```

Then create a `cyvasse_first_game` broadcast with the plain subject ("How was
your first game on the new Cyvasse?"; the resolver adds the username) and
target list `cyvasse-new-stack-player`, and stage it as in the next section.

**Hold the send until Cyvasse serves the survey.** The button's target is dead
until Cyvasse adopts the engine survey and defines `first-game`. Do not execute
the send until `https://cyvasse.mcritchie.studio/surveys/first-game?ref=test`
loads on production Cyvasse with `ref` intact. This is the same gate the
`cyvasse_night` send waits on for its Night page.

## The Play-Times Email

The play-times email (`cyvasse_play_times`, task cyvasse-play-times-email) asks
legacy players how their game on the new Cyvasse went, then when they can
play, so Alex McRitchie can pick a standing biweekly Cyvasse Night. The subject comes from
`Broadcasts::CyvassePlayTimes` ("%{username}, how was your game on the new
Cyvasse?", or the plain line without a username). It has one button and one
plain link, both the tracked `l=survey` link to
`https://cyvasse.mcritchie.studio/surveys/play-times`, which the click tracker
carries across with `?ref=<token>`, as the first-game email does. The engine
survey cannot pre-fill an answer from the URL, so the email offers no
per-answer links.

`bin/rails broadcasts:draft_cyvasse_play_times` (the task's post-deploy) creates
the `cyvasse-play-times` draft on `cyvasse-legacy`. It is idempotent and never
stages or sends. **Hold the send until Cyvasse serves the survey**: the same
gate as the first-game email, checked against
`https://cyvasse.mcritchie.studio/surveys/play-times?ref=test`.

## The Cyvasse Return Emails

Three return emails (task cyvasse-three-return-emails) pitch the same legacy
players three ways, sent to equal slices to learn which brings the most of them
back to play. `Broadcasts::CyvasseReturn` holds all three subject resolvers.

| Template | Pitch | Subject (username / none) |
|----------|-------|---------------------------|
| `cyvasse_record` | the reader's own games, wins and rank (5+ games), else their account waiting | "%{username}, your %{games_count} of Cyvasse are still here" (5+ games) or "%{username}, your Cyvasse account is still here" / "Your Cyvasse account is still here" |
| `cyvasse_challenge` | short and game-forward: "Your move." | "%{username}, your move on Cyvasse" / "Your move on Cyvasse" |
| `cyvasse_founder_note` | a plain letter from Alex, no hero image or button, asking for a reply | "%{username}, I rebuilt Cyvasse" / "I rebuilt Cyvasse" |

Each has one tracked `l=play` link to `https://cyvasse.mcritchie.studio/`, which
the click tracker carries across with `?ref=<token>`, so a game played is
credited to the style that sent the reader. None requires a merge field, so all
three stage the same readers; store the plain subject on each.

`bin/rails broadcasts:draft_cyvasse_return_styles` (the task's post-deploy)
creates the `cyvasse-return-record`, `cyvasse-return-challenge` and
`cyvasse-return-founder` drafts on `cyvasse-legacy`. It is idempotent and never
stages or sends.

## The Cyvasse Four-Prong Test

Four designed emails (task cyvasse-four-prong-emails) test four appeals on equal
slices of the legacy players who have never had an email. They render in
`layouts/broadcast_email_bare`, without the McRitchie Studio bands, from the
blocks in `app/views/broadcasts/blocks/`; another app reuses those with its own
colours and images. `Broadcast::FULL_BLEED_TEMPLATES` names the templates that
use this layout. `Broadcasts::CyvasseFour` holds the styles and the split.

| Template | Appeal | Subject (username / none) |
|----------|--------|---------------------------|
| `cyvasse_poster` | the game itself | "%{username}, your move on Cyvasse" / "Your move on Cyvasse" |
| `cyvasse_pick` | a question; each answer is its own tracked link | "%{username}, one question" / "One Cyvasse question" |
| `cyvasse_wrapped` | the reader's own numbers | "%{username}, your Cyvasse years" / "Your Cyvasse years" |
| `cyvasse_dragon` | a feeling, on a patterned colour fade | "%{username}, the dragon is awake" / "The dragon is awake" |

No template requires a merge field. `bin/rails broadcasts:publish_assets
broadcasts:draft_cyvasse_four_styles` (the post-deploy) publishes the images and
creates the `cyvasse-four-<style>` drafts. `/broadcasts/analytics/cyvasse-four`
compares the four, ranked by people who started a game from the email, and says
when a lead is too early to call (`Broadcasts::CyvasseFourScoreboard`). These four
print a postal address only when `MAILER_ADDRESS` is set; by Alex McRitchie's
decision of 2026-10-31 it is unset. CAN-SPAM requires one on commercial mail, and
a staged row keeps its rendered footer, so set it before staging. `LIMIT=500 bin/rails
broadcasts:stage_cyvasse_four` then holds the top `LIMIT` never-emailed verified
players, most games first, dealing each run of four across the styles so every
style gets the same mix. It never approves or sends; review and approve from the
queue as usual. A reader gets one style: every staging path skips anyone already
mailed, held in a queue, or cancelled from one of the four, and a cancel on an
older broadcast does not count.

Running a send of the four. Nothing schedules it: someone runs each step by hand
in the window, on production, and only on Alex McRitchie's go.

```bash
H() { heroku run -a mcritchie-studio --no-tty -x -- "$@"; }
H env LIMIT=500 bin/rails broadcasts:stage_cyvasse_four
# preview each style in /broadcasts/<slug>/queue, then for each cyvasse-four-<style>:
H bin/rails "broadcasts:approve[cyvasse-four-poster,all]"
H bin/rails "broadcasts:execute[cyvasse-four-poster,125]"
H bin/rails "broadcasts:queue_status[cyvasse-four-poster]"
```

- **Address first.** No staging until `MAILER_ADDRESS` is set, or Alex McRitchie has
  ruled to send without it for this send: ask him, because the 2026-10-31 decision
  that left it unset is not that go. `broadcasts:restage` reaches staged rows, never
  approved ones, so a late change misses them.
- **`LIMIT` adds readers, it does not top up.** A second run holds `LIMIT` more, so
  set it to the target minus what is already held. Run one staging at a time: the
  unique index is per broadcast, so two overlapping runs can put one reader on
  two styles.
  `heroku run` output can vanish while the command ran, so read the counts in
  `queue_status` before you repeat a stage or an execute.
- **Split the cap evenly.** `DAILY_CAP` (500) is a rolling 24 hours across every
  broadcast, and an execute takes what is left, so one big execute starves the
  rest. Read what the gate has left on the queue page and pass the same limit per
  style: 125 each fits only with nothing else sent in 24 hours. On `gate: PAUSED`
  stop and tell Alex McRitchie; that execute queued nothing.
- **Let one style finish before the next.** `BATCH_SPACING` paces each execute alone,
  so four at once outrun Resend. 125 takes about 75 seconds.
- **Check after each style.** `queue_status` is done at queued 0 with every row sent
  or skipped. A row whose retries ran out stays approved and queued, and holds cap for
  24 hours; another execute does not recover it, so stop and report it.
- **Leave a cancelled row cancelled.** The Restage button can revive it, past the
  one-style guard.
- **Window and stop rules** are in
  [`launch-warmup`](agents/agents/alex/sops/launch-warmup.md): the placement test,
  the send window, the gate read and the rollback. An open `SendGate` covers bounces,
  complaints and the cap only, so it is not a green warm-up gate.
- **Reading the result.** The scoreboard calls a lead only once every style has 100
  delivered, and 125 leaves 25 of margin. Started a game fires at game setup, not at
  a finished game. Rates run high until Resend reports deliveries. Later batches come
  from lower in the most-games-first list, so compare styles within one run.

## Staged Sends: Review Before Execute

A personalized broadcast (a subject with `%{field}`s, or a template listed in
`Broadcast::TEMPLATE_MERGE_FIELDS`) goes out only through its queue at
`/broadcasts/<slug>/queue`; the editor's send and `broadcasts:send_batch` refuse
it. Each reader's email is rendered once and held as a `StagedEmail`: recipient,
subject, HTML and the merge fields used. What is previewed and approved is what
the send job delivers, byte for byte (`BroadcastMailer#staged`).

```bash
bin/rails "broadcasts:stage[<slug>,<audience>,<limit>]"   # render and hold; sends nothing
bin/rails "broadcasts:restage[<slug>]"                    # re-render every staged row with today's copy
bin/rails "broadcasts:approve[<slug>,<count|all>]"        # approve the longest held
bin/rails "broadcasts:execute[<slug>,<limit>]"            # send approved, within the gate
bin/rails "broadcasts:queue_status[<slug>]"
```

- Staging takes the same readers a batch would (subscribed, verified-only for a
  verified audience, never one already sent) and stages each contact once. A
  reader missing a required field is `skipped` with the field named.
- Merge fields come from `Broadcasts::MergeFields`: the contact's email and first
  name, plus Cyvasse stats from `contacts.traits["cyvasse"]` when present.
- A template can pick its subject per reader: `Broadcast::SUBJECT_RESOLVERS`
  names a module whose `subject_template(fields, default:)` returns the
  `%{field}` line, `default` being the stored subject. Subjects may also use a
  pluralized `%{games_count}`, `%{wins_count}` or `%{losses_count}` ("1 game",
  "7 games"; `Broadcasts::MergeFields.with_counts`). `cyvasse_your_games` tiers by
  games (`Broadcasts::CyvasseYourGames`): 20+ sends the stored subject; 5-19
  sends "your 7 games and 3 wins", or the stored subject with no wins; 1-4 sends
  "your Cyvasse account is still here". Its body follows the same tier.
  `cyvasse_night` (`Broadcasts::CyvasseNight`) sends "<username>, Cyvasse Night
  is Tuesday at 7 PM Mountain" to a reader with a username and the plain line
  to one without; it requires no merge fields, so store the plain subject. Its
  links (`night`, `play`, `calendar` for `/night.ics`, `build`) are all tracked.
  The three return emails' resolvers live in `Broadcasts::CyvasseReturn`
  (`Record`, `Challenge`, `FounderNote`); see "The Cyvasse Return Emails".
- After a copy change, `broadcasts:restage` re-renders every `staged` row with
  the current subject and template, keeping each row's tracking token. Approved,
  sent, cancelled and skipped rows are never touched, a row approved mid-run
  keeps its approval, and nothing is sent.
- Execute is held by `Broadcasts::SendGate`, over the last 24 hours across every
  broadcast: at most 500 sent or queued, and a pause when bounces pass 2% or
  complaints pass 0.05% of sends. The page shows the gate before its confirm.

## Current Production Status

Last checked: 2026-06-15.

- SES: retired 2026-10-10 (identities and IAM user deleted).
- Resend domain: `mcritchie.studio` verified in the active Resend account.
- Persistent production transport: Resend.
- Production app adoption: `studio-engine 0.6.0` is adopted. McRitchie Studio
  records durable `Studio::EmailDelivery` rows and uses Solid Queue for
  production job durability.

## Smoke Test

```bash
bin/rails "email:smoke[alex@mcritchie.studio]"
```

Then smoke a full magic-link sign-in to `alex@mcritchie.studio` and confirm
Gmail shows DKIM/SPF/DMARC pass. The SES cutover checklist and the Resend
rollback section were removed on 2026-10-10 with SES; Resend is not a rollback
path any more but the transport.

## Engine Ownership

McRitchie Studio currently uses `studio-engine 0.6.0`, so transport selection,
durable delivery primitives, the local agent inbox, and provider smoke testing
live in the engine. Keep future shared email changes in `studio-engine` unless
they are truly app-specific.
