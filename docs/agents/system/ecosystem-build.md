# bin/ecosystem-build
<!-- kind: reference -->

`mcritchie-studio/bin/ecosystem-build` is the one command that stands up — or
re-verifies — the entire McRitchie dev environment. The whole fresh-Mac
procedure around it (the owner's touches, the state restore, the run log) is the
[`burn-down`](../agents/steffon/sops/burn-down.md) SOP.

Run it from anywhere; the script locates itself relative to the
`mcritchie-studio` checkout.

```bash
cd ~/projects/mcritchie-studio
bin/ecosystem-build
```

## What it is

A single idempotent Bash script that, phase by phase, **detects current state →
installs/configures only what's missing → verifies**, then bounces the Rails
servers so you finish at a known-good steady state. On a healthy machine it just
walks a column of green checkmarks in well under a minute. There is no separate
"check" mode — re-running *is* the check.

It runs `set -uo pipefail` (no `-e`): each phase reports its own failures and the
script keeps going where it is safe to. When a phase genuinely blocks (e.g. no
1Password token), it prints exactly what to do and exits.

**The verdict is honest.** Every red line (`log_fail`) goes to a ledger. The
closing banner reads `Ecosystem build FAILED (n)` and lists the lines when the
ledger is not empty, and the script exits 1; `--phase services` exits the same
way. Until 2026-12-28 a red line changed neither the banner nor the exit code.
The ledger is a file because half the phases log from a subshell. Phase 2, 5b
and 7 used to print a check mark without asking whether the install worked; each
now asks the tool. Each phase's start, end and result go to
`~/Library/Logs/ecosystem-build-<stamp>.log`. Guarded by
`test/lib/ecosystem_build_verdict_test.rb`.

## When to run it

- **Fresh machine** — the full rebuild, in one pass. See the note below.
- **Reset to a clean dev state** — after pulling new commits, switching
  branches, or anytime you want to confirm "everything still works." It
  re-migrates, re-checks bundles, and **always** restarts both Rails servers
  (Phase 8) on their registered ports.
- **New satellite app** — add the app to `config/satellites.yml`; the script
  reads it via `load_satellites` and folds the new app into the bundle/DB/server
  phases with no edits to the script itself.

## It is idempotent

Every phase is safe to re-run. Detection precedes action, so already-installed
tools, satisfied bundles, and existing databases are left alone (migrations
still run; seeds only run on first DB creation). Re-running never duplicates
work — it reconciles the machine toward the known-good state and re-bounces the
servers.

`PROJECTS_DIR` overrides the default `~/projects` root
(`PROJECTS_DIR=~/code bin/ecosystem-build`). Opt-in NFL headshots:
`WITH_NFL_HEADSHOTS=1 bin/ecosystem-build` (adds the nflverse CSV + headshot
cache; needs the R2 dev pair Phase 4 writes into `.env.development`).

## One pass on a fresh machine

`bin/ecosystem-build --preflight` installs nothing. It checks what the build
needs (Xcode Command Line Tools, Homebrew, the `Brewfile`, network, the
1Password agent token and its vault) and prints, once and before anything is
installed, every step only the operator can take. It exits 1 while something
blocks the build and 0 when the build can run in one pass.

The build runs the same preflight first and **stops there, before the first
install**, when something blocks. So on a fresh machine: run the preflight,
install the token (`brew install --cask 1password-cli && bin/setup-1pass-token`),
then run the build once. Until 2026-12-28 the build installed the toolchain for
twenty minutes, stopped at Phase 4 for the token, and was run a second time.
`--skip-preflight` keeps that older shape for a machine that wants the toolchain
without the token. Guarded by `test/integration/ecosystem_build_preflight_test.rb`.

The other operator-only steps (the Claude Code claude.ai sign-in, Chrome's Google
accounts, the 1Password admin token) block nothing, so the build goes on and ends
with a numbered checklist, "What only you can do", naming each one with its exact
command. A step that waits on a sign-in ends with
`bin/ecosystem-build --phase services`, which re-runs only Phase 10 and the
checklist. The owner's touches, in order:
[`burn-down`, Step 1](../agents/steffon/sops/burn-down.md#step-1-owner-touches).

## Phases

| Phase | Responsibility |
|-------|----------------|
| Preflight | Checks the build's needs and installs nothing; a blocked preflight stops the build before Phase 1 (see [One pass on a fresh machine](#one-pass-on-a-fresh-machine)) |
| 1. System tools | Xcode Command Line Tools check, `brew bundle install --no-upgrade` on the hub's `Brewfile` (the one list of Homebrew packages; it never moves a version already installed), then a check of each package by name, Google Chrome (cask, unless already in `/Applications`), starts Postgres + Redis services, verifies the Ruby socket extension |
| 2. Languages | Node 22 + yarn (mise), Rust 1.89.0 (rustup), Solana CLI (Anza), Anchor 0.32.1 (cargo), local Solana devnet keypair |
| 3. Shell config | `~/.zshrc` PATH lines (brew Ruby, mise, Solana, Cargo), `~/.zprofile` chmod 600 |
| 4. Secrets | Verifies `OP_SERVICE_ACCOUNT_TOKEN` **and that the agent vault is visible to it** (see [The Phase 4 vault guard](#the-phase-4-vault-guard)); pulls Heroku key from 1Password; writes each active Rails app's local env files (see [What Phase 4 writes](#what-phase-4-writes)). With `--skip-preflight` and no token, the build stops here. |
| 5. Sibling repos | `gh repo clone` for `studio-engine`, `solana-studio`, `turf-vault`, and the active satellites (skips ones already present). Then every other repo `config/apps.yml` names, **clone only**: no bundle, database or server, and a failed clone is a red line that does not stop the build. With no `gh` login it first mints the agent App token from 1Password (`bin/gh-auth-refresh --export`) |
| 5b. Agent runtime | Runs `bin/agent-runtime install`, which installs **both** entrypoints to `$PROJECTS_DIR`: `AGENTS.md` (from `docs/agents/index.md`, read natively by Codex) and `CLAUDE.md` (from `docs/agents/claude.md`, the Claude Code adapter that `@import`s AGENTS.md). It mirrors the shared user-global agent skills `docs/agents/skills/*` → `~/.claude/skills/*` + `~/.codex/skills/*`, configures Codex marker hooks, and keeps `bin/install-agent-docs` as the lower-level copy/drift implementation. |
| 5c. Secrets replay | Re-runs Phase 4 now that sibling repos exist, so newly cloned satellites get their local env files before DB setup |
| 6. Bundles + DBs | `bundle install` (only when `bundle check` fails) + `db:migrate` (existing DB) or `db:create db:migrate db:seed` (first run) for each Rails app; bundle for `solana-studio` and `studio-engine` |
| 6b. NFL data | Always runs: live schedule + ESPN depth-chart scrape + current-week roster snapshot + preseason rankings (~3-5 min, network only), then a read of `PffStat`: with none, the build logs `DEGRADED` and closes `Ecosystem up, DEGRADED` instead of `Ecosystem at steady state`, still exit 0. Every task here can now report its own failure — see [How 6b and 6c decide they failed](#how-6b-and-6c-decide-they-failed) |
| 6c. NFL headshots | Opt-in via `WITH_NFL_HEADSHOTS=1`: nflverse master CSV + headshot cache (~10-15 min, needs the R2 dev pair in `.env.development`). It references production's copy of each headshot and uploads into the dev bucket only what production lacks: see [`object-storage.md`](../modules/object-storage.md#seed-assets). A credential failure is reported, not logged green — see [How 6b and 6c decide they failed](#how-6b-and-6c-decide-they-failed) |
| 7. Anchor + e2e | `yarn install` + `anchor build` for `turf-vault`; `npm install` + `npx playwright install chromium` for the Rails apps |
| 8. Servers | **Always** kills + restarts each active Rails app on its registered port, then curls each to verify HTTP 2xx/3xx |
| 9. Env snapshot | Writes `mcritchie-studio/tmp/env-snapshot-YYYY-MM-DD.json` (raw `.env` contents, gitignored, chmod 600): Phase 4 writes two lines into a new `.env`, so the snapshot is what keeps the operator's own additions |
| 10. Always-on services | The services in `config/local_services.yml` (the agent dispatcher and the client build launcher): prerequisites met and not running → install, then status again; unmet → skipped and put on the checklist. Also merges `config/claude_allow_rules.json` into the user `~/.claude/settings.json` (adds only), reads `claude auth status` (must be `claude.ai`; never logs in for you), and checks for the 1Password admin token and the Chrome profile launcher. A service that will not start is a warning and a checklist item; a crash of `bin/local-services` itself is a red line. Skips both services on a Mac holding the `conductor-elsewhere` marker ([conductor-host](../agents/steffon/sops/conductor-host.md)). Run alone with `bin/ecosystem-build --phase services` |
| 11. Doctor | `bin/agent-runtime doctor` (read-only); a red doctor is a red line |
| Verdict | `Ecosystem at steady state`, `Ecosystem up, DEGRADED` (both exit 0) or `Ecosystem build FAILED (n)` with each red line (exit 1) |
| Checklist | The last output, on a finished build and on a stopped one: every operator-only step found on the way, numbered in the order to do them |

## What Phase 4 writes

**Nothing in a local env file is read from a deployed app.** Until 2026-10-10
Phase 4 piped the production app's `heroku config` into each primary's `.env`
through a deny list (`bin/dev-secret-key filter`). A deny list keeps whatever
it has not been told about, so each config var added to production afterwards
reached a developer machine by default. Phase 4 now writes an allow list, and
only into a file that is missing or empty (an existing file is the operator's
and is never edited):

| File | Holds | Source |
|---|---|---|
| `<app>/.env` | `LOCAL_EMAIL_CAPTURE=1`, `SECRET_KEY_BASE` | written; the key is generated (`bin/dev-secret-key rewrite`) |
| `<app>/.env.development` | `ACTIVE_STORAGE_BACKEND=r2`, `STUDIO_S3_BACKEND=r2`, `R2_ENDPOINT`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_PUBLIC_URL` | 1Password `r2.<app>`, fields `endpoint`, `access-key-id-dev`, `secret-access-key-dev`; the public URL is the dev bucket's domain |

The storage file is written for `mcritchie-studio` and `turf-monster`, whose
variable names and dev domains are recorded
([`object-storage.md`](../modules/object-storage.md)). For any other app whose
config reads an R2 key, the script names the `r2.<app>` item and writes nothing,
because that app's `config/storage.yml` reads its own names; an app with no R2
storage gets no storage message at all. The three fields are read one at a
time, so the production pair in the same item never enters the process.

What it leaves out, it names on the terminal with the source:

| Variable | Why it is not written | Where it comes from |
|---|---|---|
| `RAILS_MASTER_KEY` | it is the same key the deployed app holds | the operator places it in `<app>/config/master.key` when a seed reads Rails credentials. Turf's default seed does not: its wallet backfill returns early under web3-only onboarding, the default, and needs the key only with `ENABLE_WEB3_ONLY_ONBOARDING=false` ([Gotchas](#gotchas-the-script-encodes)). `agent.rails_master_key` is listed in `studio-agents`, but the inventory does not say which app's key it holds |
| `AGENT_API_SECRET` | the board scripts read 1Password `Agent API Secret` themselves (`bin/lib/agent_api.rb`) | nothing to do |
| `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | optional: the magic link signs in without them | set the id from `google.studio.local`, then `bin/dev-google-client --write` |
| any feature's API key | not needed to boot | the row naming the variable in [`credential-inventory.md`](../modules/credential-inventory.md) |

The hub's CI runs the whole suite with no master key. Guarded by `test/lib/ecosystem_build_local_env_test.rb`, which runs the phase
against a synthetic `op` and a `heroku` that answers every `config` call with a
sentinel.

## How 6b and 6c decide they failed

**The short version: a lane is graded on a signal that CHANGES when the import
breaks.** That reads like a tautology and is not — four of these lanes were
graded on signals that could not change, at the same time, and each one logged a
green line through a total outage.

Every importer in these two phases rescues a per-item failure ON PURPOSE. One
unreachable ESPN team must not cost the other 31 their refresh; one dead
headshot URL must not cost the other thousand theirs; a dead nflverse feed must
not abort a deploy, because the app is fine and only the data is stale. Those
rescues are right. The cost is that the process exits 0 however much failed, and
for a while nothing above them turned "all of it failed" into a verdict.

Measured 2026-09-23, each in a desk against the real code:

| Lane | What a total failure used to look like | What it looks like now |
|------|----------------------------------------|------------------------|
| `espn:scrape_depth_charts` | `{:teams_failed=>32}` printed, exit 0, green entry count logged | refuses a run that applied NO teams; a partial run stays green and reports its per-bucket tally on stderr; every per-team failure ESPN RAISED on, and the refusal itself, file an `ErrorLog` row (`espn-services-error-logs`) |
| `nfl:upload_headshots` | every candidate raised `Aws::Errors::MissingCredentialsError`, `failed: 3 cached: 0`, exit 0 | refuses a run where more uploads failed than succeeded, and names the storage variables to check (since 2026-10-10 the R2 pair in `.env.development`; until then it named the AWS keys) |
| `nfl:rankings_compute` | wrote the SAME 448 rows a healthy run writes, every score `0.0`, exit 0 | refuses a ranking where every team scored zero, and names `GRADES_FROM` |
| `nfl:players_seed` | exit 0 through a rescued feed outage | graded on the exit code AND an `ImportRun` success pinned to THIS run's start |

`nfl:schedule_seed` was measured too and left alone: it raises on an empty
feed, so its exit code discriminates a dead feed.

`nfl:rosters_snapshot` was measured and left alone for a NARROWER reason, and
reading the two as one sentence is how a sixth lane gets certified by accident.
It aborts on its own PRECONDITIONS — a missing season or slate — and then ends
on `puts` over a tally `Rosters::SnapshotFromDepthChart` returns without ever
raising, so a ZERO-WORK snapshot still exits 0. That is a fifth instance of the
pattern above and this pass does NOT fix it. It is reachable as the direct
downstream of the failure phase 6b logs one line earlier: `Espn::ScrapeDepthCharts`
creates each `DepthChart` row BEFORE it fetches, so a team it cannot serve leaves an
EMPTY chart behind, the snapshot reports that team with 0 spots, and the lane logs a
green team-roster count underneath the ✗ it just printed. Known open, not measured
clean.

NARROWED, NOT CLOSED, by `revive-dead-depth-scraper` (2026-09-27). The 32-empty-charts
form of that trigger is gone: a teams index the service cannot read now raises before
any `scrape_team` runs, so a TOTAL ESPN outage creates no charts at all rather than 32
empty ones (asserted in `test/integration/espn_depth_chart_refresh_test.rb`). The
defect itself is untouched — one team ESPN cannot serve still leaves one empty chart
and still reports 0 spots through a green count.

**AN EXIT CODE IS A VERDICT, NOT AN EXPLANATION — and this phase throws the
explanation away.** Phase 6b runs `bundle exec rails espn:scrape_depth_charts
>/dev/null`, so stdout is discarded by intent, and the per-team `puts` naming the
exception for a team ESPN could not serve was the ONLY record that had ever carried a
cause. The tally on stderr survives and carries counts. MEASURED 2026-09-27 against
the ref itself, not a checkout — `git grep -cE "ErrorLog|rescue_and_log" origin/accepted
-- app/services/espn lib/tasks/espn.rake`, which exits 1 with no output: zero hits in
either path, while two sibling feed services
(`Nflverse::SeedPlayers`, `Appearances::ImageSearch::WikimediaCommons`) file rows.
`espn-services-error-logs` closed that: a tolerated per-team failure files one row
targeted at the `DepthChart`, the zero-applied refusal files one before it aborts, and
a raise out of the service files one and re-raises. Counting rules and grading rules
answer "did it work"; a row is the only thing that answers "why not" a week later, and
a lane that writes to a discarded stream has no answer at all.

WHAT DELIBERATELY FILES NOTHING, because half of this is knowing where NOT to write. A
partial run (the `warn` above) files no row of its own — the per-team rows already
carry each cause. A depth chart ESPN answers 404 for on both seasons files no row
either: `parse_response` turns a 404 into a nil rather than a raise, so a source with
nothing to give is never recorded as our failure — the distinction
`Athletes::DeadHeadshotSource` draws for the headshot lane, drawn here one layer lower
by status. That is why the row sits in `fetch_groups`' rescue and not in
`scrape_team`'s `unless groups`, which both cases reach.

### The same pattern in Phase 6, reached only through `db:seed`

`coach-link-lane-false-green` (2026-09-28) closed two more instances, and they are
listed here rather than in the table above because they are **not in 6b or 6c** —
they run inside Phase 6's `db:create db:migrate db:seed`, through `db/seeds.rb` and
`db/seeds/32_headshot_links.rb`.

| Lane | What a total failure used to look like | What it looks like now |
|------|----------------------------------------|------------------------|
| `nfl:link_coach_headshots` | two-team index, every per-team read raising `OpenURI::HTTPError 500`: `matched: 0, skipped (no team): 1, failed: 1`, exit 0 | refuses a run that linked NO team's head coach; a partial warns on stderr |
| `nfl:link_coach_headshots_from_team_sites` | two teams with a `coaches_url`, every candidate URL 404: `failed (team page): 2`, exit 0 | refuses a run that linked no coach, and a population with no `coaches_url` at all; a partial warns |

**A grep miss proves the string is absent, not that the code is unreached.** Both
lanes were once parked as report-line defects rather than false greens because
neither name appears anywhere in `bin/ecosystem-build`. They are reached through
three hops that never spell them, and Phase 6 runs `db:seed` with **both streams
sent to `/dev/null`**, `exit 1`ing the rebuild on a non-zero status. So the exit
code is the only signal that phase can read, and a louder report line would have
fixed nothing — which is why the causes now ride in the abort body on stderr.

**Graded on what LANDED, not on the failure count**, and that is the transferable
part. A count of failures is blind to the other ways a lane can do nothing: teams
ESPN names that we hold no row for, or pages that load and match nothing. In the
very run that demonstrated the first lane's defect, one of the two teams was lost
that way, so a rule spelled `failed == attempted` would have read a total no-op as a
partial and stayed green.

**One escape hatch was fabricated, and making a lane loud is what exposed it.**
`SKIP_NETWORK_SEEDS=1` had been documented as the way to skip the network seed
behind a firewall, and measured 2026-09-28 a repo-wide grep found it in one sentence
of prose and in no code. Inert and harmless while the lanes exited 0; a rebuild that
cannot finish once they abort. It is implemented now.

**Still ungraded: `nfl:upload_coach_headshots`**, which counts `failed` and prints
it exactly as these two did. It needs the dead-source split `nfl:upload_headshots`
carries, because a retired coach photo answering 404 is a fact about ESPN, and that
population has not been measured. Known open, not measured clean.

Three rules the next lane added here should copy.

- **The verdict lives in the rake task, never in the service.** `lib/tasks/espn.rake`
  grades the tally `Espn::ScrapeDepthCharts` already returns, rather than making
  the service raise. The service has other callers that need its tolerance; only
  the LANE needs an exit code. Same for `nfl:upload_headshots` and
  `nfl:rankings_compute` in `lib/tasks/nfl.rake`.

  THE RULE IS ABOUT DEGRADATION, AND THAT IS NOT THE SAME AS A BROKEN INVARIANT.
  `revive-dead-depth-scraper` made `Espn::ScrapeDepthCharts` raise for exactly two
  conditions, and neither is a tally: a teams index it could not read, and an
  abbreviation in its own `TEAM_ABBREV_TO_SLUG` that ESPN's index has no id for. A
  team ESPN cannot serve a depth chart for today is weather, heals by itself, and is
  still only counted. A map that disagrees with ESPN's index is a fault in this
  repository that will still be there next run, and tolerating it is how 31 of 32
  teams refresh behind a green lane. `Espn::PlayerProfile` draws the same line in the
  same directory — it raises rather than concluding a player is unrostered from an
  incomplete search. Grade tallies in the lane; raise on invariants in the service.
- **AND two signals; never swap one for the other.** Phase 6c grades
  `nfl:players_seed` on the exit code AND the `ImportRun` row, because each
  catches what the other cannot: the row sees a rescued outage the exit code
  cannot, and the exit code sees a crash the row cannot. A PR that replaced the
  exit code with the row traded one false green for another. Before replacing
  signal A with signal B, write out every cell where they disagree — in BOTH
  directions.
- **A count is a LEVEL, not a delta.** "4321 entries with ESPN formation_slot",
  "448 rank rows populated" and "1100 cached variants" all survive an outage
  untouched, because they count what is in the database, not what this run put
  there. None of them can be a verdict. Where a count is genuinely all there is,
  pin it to the run — which is what `ImportRun.fresh_success?(since:)` does, and
  why an unreadable boundary is refused rather than quietly widened.

The phase wiring is driven end-to-end by
`test/lib/ecosystem_build_nfl_data_verdict_test.rb` and
`test/lib/ecosystem_build_import_verdict_test.rb`, which source the script and
stub `bundle`; the tasks’ own verdicts are driven against the database by
`test/lib/tasks/rebuild_lane_verdict_test.rb`. Both halves are needed, and
either one alone reads as fixed.

## The Phase 4 vault guard

Phase 4 asks one question before it spends a credential: **is the agent vault
visible to this token?** The answer gates the whole rest of the run, so the
guard is a named function — `agent_vault_visible` at the top of
`bin/ecosystem-build` — rather than an inline pipeline, and
`test/lib/ecosystem_build_vault_guard_test.rb` drives it against a synthetic
`op`.

Three rules, and each one is there because its absence cost something:

- **The vault name comes from `MCR_OP_VAULT_AGENT`, defaulting to
  `studio-agents`** — mirroring `bin/lib/op_vaults.rb`, which is the single
  source. Only the guard binds that default to a variable; Phase 4's other vault
  reads expand it inline, and some of its hints name it outright. So a new
  default has to be set at every non-comment `studio-agents` in `phase_secrets`
  (skipping `studio-agents-admin`), not only at the guard. Neither this page nor
  the script gives a site count, deliberately: the count went from three to two
  to four between 2026-08-30 and 2026-09-15, as `SOLANA_ADMIN_KEY` left the
  agent vault and came back, and each stated number outlived its truth.
- **The name is matched EXACTLY.** The guard read `op vault list | grep -qw
  agents` until 2026-08-29 and passed against `studio-agents`, because `-w`
  treats a hyphen as a word boundary — so it reported the credential lane
  healthy for as long as the vault it guarded had been gone. The 1Password
  account holds four vaults whose names begin `agents` (`studio-agents`, `studio-agents-admin`,
  `industries-agents`, `family-agents`), so "contains the word
  agents" was never the question.
- **It fails closed.** Absent, empty, unparseable, or non-array output from `op`
  is not evidence a vault is reachable, so every one of them is a refusal.

Its three outcomes get three different messages, because two of them send the
reader to different places:

| Outcome | What it means | Where to look |
|---------|---------------|---------------|
| `✓ ... agent vault '<name>' visible` | matched by exact name in `op vault list` | — |
| `✗ OP token set but can't see the '<name>' agent vault` | op answered without naming the vault, or op itself failed | the token's vault grants, or set `MCR_OP_VAULT_AGENT` — but rule out an expired token and a dead network first |
| `✗ can't check the '<name>' agent vault — op and jq are not both installed` | the listing could never be read | Phase 1, which installs both |

The last row is a separate message on purpose. Sending an operator to audit
1Password grants when the real fault is an uninstalled binary is a confident,
specific, wrong diagnosis, and the remedy it prescribes is pure waste.

## Gotchas the script encodes

Each of these cost a run once. The script already handles it; this is the why.

- **Ruby is Homebrew's, never mise's.** mise builds Ruby without the `socket`
  extension on Apple Silicon, and every `bundle exec` then dies with
  `cannot load such file -- socket`. mise is for Node only.
- **macOS's own Ruby is 2.6** and cannot run the hub's scripts or `bundle`.
  Homebrew's `ruby@3.3` must come first on PATH (Phase 3 writes the lines).
- **Solana comes from `release.anza.xyz`**; `release.solana.com` answers with SSL
  errors. The installer writes its PATH line to `~/.profile`, which zsh does not
  read; Phase 3's `~/.zshrc` block is what works.
- **The public devnet RPC is rate-limited.** `SOLANA_RPC_URL` defaults to it and
  it answers 429 under load; use a paid provider for real work.
- **Sidekiq dies silently without Redis.** `bin/tm up` checks Redis first.
- **Turf's `db:seed` needs `RAILS_MASTER_KEY` only with web3-only onboarding off**
  (`ENABLE_WEB3_ONLY_ONBOARDING=false`). The default seed returns before it
  encrypts a wallet key. With the flag off and no key, the seed dies with
  `undefined method '[]' for nil:NilClass`.
- **Never pipe `bin/rails db:seed` into `tail`**: the pipe returns `tail`'s exit
  code and hides a failed seed.
- **Never paste a token into a shell command.** Smart quotes, line wrap and
  stray whitespace break it. `bin/setup-1pass-token` reads the clipboard, so the
  token never passes through shell parsing; for any other key use
  `KEY=$(pbpaste | tr -d '[:space:]')`.
- **Ask whether a deployed app holds a config var by name, never by printing it:**
  `heroku config --json --app <app> | jq '(.NAME // "") != ""'` answers `true`
  only when the name is present and non-empty. Without the `// ""` an absent
  name also answers `true`.
- **A hand push to Heroku is break-glass only**, and it skips the release gate.
  The hub's history holds retired LFS pointers that Heroku's remote cannot
  read, so such a push needs `--no-verify` and an explicit SHA
  ([How Production Deploys](../modules/deployment.md#how-production-deploys)).

## Reset semantics

"Reset" here means **re-converge to a clean running state**, not "wipe and
rebuild from scratch":

- **Servers are always reset** — Phase 8 kills whatever is on each registered
  port (by pidfile and by `lsof`), then starts a fresh detached `rails server`
  and verifies it responds. This is why a plain re-run is the canonical "get me
  back to a clean dev state" action.
- **Databases are preserved** — an existing development DB is migrated, not
  dropped; seeds only run when the DB is first created. The script never
  destroys data. For a true data reset, run `bin/rails db:reset` in the app
  yourself, then re-run `bin/ecosystem-build` to re-seed and re-boot.
- **Tools and bundles are reconciled, not reinstalled** — already-present tools
  and satisfied bundles are left untouched.

## Seeding QA/prod environments

`bin/ecosystem-build` runs the full `rails db:seed` only on **first local DB
creation** (Phase 6). **Do not run the full seed on a hosted environment** — it
loads demo data (`52_tasks.rb`, `53_activities.rb`) plus the sports fixtures,
which would pollute a QA/prod board.

For QA/prod (Heroku), seed only the **idempotent reference registries** (find-or-
create upserts — no duplicates, no demo rows), safe to re-run on any deploy:

- **Agent registry** — souls + avatars + review roles. This is what populates the
  **agent images** on the board crew (a fresh environment shows initials until it
  runs):

  ```bash
  heroku run -a <app> rails runner 'load Rails.root.join("db/seeds/02_agents.rb").to_s'
  ```

- **Pokémon mascot deck** — the per-session task mascots:

  ```bash
  heroku run -a <app> rake pokemon:seed
  ```

Re-run the agent registry on any deploy that changes a soul's metadata, avatar,
or review weight.

## Cross-references

- [`burn-down`](../agents/steffon/sops/burn-down.md) — the fresh-Mac SOP this
  script is the engine of: owner touches, state restore, the run log
- `Brewfile` (hub root) — the Homebrew toolchain Phase 1 installs
- `config/apps.yml` — every repo it names is cloned in Phase 5
- `bin/agent-runtime` — installs and checks the `AGENTS.md` + `CLAUDE.md`
  entrypoints, shared user-global agent skills (`docs/agents/skills/*` →
  `~/.claude/skills/*` + `~/.codex/skills/*`), and Codex marker hooks
- `bin/setup-1pass-token` — the Phase 4 token boundary (AGENT lane).
  `bin/setup-1pass-token --admin` installs the SHIP lane's token into
  `~/.zprofile.admin`, which is not auto-loaded — see
  `docs/agents/modules/credentials.md` for the two-vault map. Phase 4
  verifies only the AGENT token; a missing ADMIN token stays silent until
  a production deploy, so verify it explicitly with
  `bin/gh-token --identity deployer`.
- `config/satellites.yml` — the satellite registry the script reads
