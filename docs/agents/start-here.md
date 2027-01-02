# Start Here — the full index
<!-- kind: map -->

Every agent doc, by the need it answers. The entry map
([`index.md`](index.md), installed as `AGENTS.md`) links here instead of carrying
this table, so a session loads it only when it goes looking. Every SOP and
heartbeat has a row under [SOPs and heartbeats](#sops-and-heartbeats), generated
by `bin/sop-registry` from the SOP files, so each row names its invocation exactly.
`bin/sop <name>` resolves a name from the same files.

## Start Here

| Need | Read |
|------|------|
| Ecosystem map | `mcritchie-studio/docs/ECOSYSTEM.md` |
| Fresh-machine rebuild | `mcritchie-studio/docs/agents/agents/steffon/sops/burn-down.md` |
| DevOps v3 design (ratified 2026-09-24, landing in phases) | `mcritchie-studio/docs/agents/system/devops-v3-design.md` |
| Agent sessions and capability APIs design (decided; phase two in progress; tiers, grants, capability matrix) | `mcritchie-studio/docs/agents/system/agent-sessions-design.md` |
| Gem release flow (decided 2026-10-28: publish the final at prepare, no ship re-lock; the measured saving and the burned-version story) | `mcritchie-studio/docs/agents/system/gem-release-flow.md` |
| Guard catalog (decided, with deviations awaiting Alex McRitchie's call; every refusal with delete, by construction or keep, and a mark per row) | `mcritchie-studio/docs/agents/system/guard-catalog.md` |
| Knowledge layer design (proposed, awaiting Alex McRitchie's review; five tiers, the Drive shelf, the walker, who reads what) | `mcritchie-studio/docs/agents/system/knowledge-layer-design.md` |
| Context layers design (proposed; general, situational and specific context, when to re-pull, must-do is mechanical and judgment is a dream, SOP-step moment cards next) | `mcritchie-studio/docs/agents/system/context-layers-design.md` |
| Prospecting primitive design (decided 2026-12-05; CW builds first, engine extraction when a second app needs it; the hub news worker and its push API) | `mcritchie-studio/docs/agents/system/prospecting-primitive-design.md` |
| Ecosystem build script | `mcritchie-studio/docs/agents/system/ecosystem-build.md` |
| Agent culture | `mcritchie-studio/docs/agents/modules/culture.md` |
| Credentials and 1Password | `mcritchie-studio/docs/agents/modules/credentials.md` |
| Credential item names | `mcritchie-studio/docs/agents/modules/credential-inventory.md` |
| **Source control (GitHub): architecture, auth, usage** | `mcritchie-studio/docs/agents/modules/source-control.md` |
| Shared email operations | `mcritchie-studio/docs/agents/modules/email-operations.md` |
| Managed app registry | `mcritchie-studio/docs/agents/modules/app-registry.md` |
| New app onboarding (tiers + SOP) | `mcritchie-studio/docs/agents/system/new-app-onboarding-sop.md` |
| **App templates (base vs web3 bolt-on)** | `mcritchie-studio/docs/agents/system/app-templates.md` |
| Ports, servers, callbacks | `mcritchie-studio/docs/agents/modules/ports-and-processes.md` |
| Object storage (R2 buckets and tokens; legacy S3) | `mcritchie-studio/docs/agents/modules/object-storage.md` |
| The token database (an empty SQLite database for a new app, the upgrade to Postgres, how the tooling treats an app with no database) | `mcritchie-studio/docs/agents/modules/token-database.md` |
| Static apps on Cloudflare R2 (the `static_cloudflare` strategy, `bin/static-downgrade`, how the showcase apps move) | `mcritchie-studio/docs/agents/modules/static-cloudflare.md` |
| The Incubator design (one app for seeds of ideas; accepted 2026-11-28, not built) | `mcritchie-studio/docs/agents/system/incubator-design.md` |
| Asset library plan (storage tiers, Wave 2 cutover recipe, asset catalog, AWS exit) | `mcritchie-studio/docs/agents/system/asset-library-plan.md` |
| R2 cutover record: the hub and Turf Monster cutovers as run | `mcritchie-studio/docs/agents/system/r2-cutover-record.md` |
| Music video pipeline plan (four pipelines, pipeline 3 stages, data model, R2 tree) | `mcritchie-studio/docs/agents/system/music-video-pipeline-plan.md` |
| Business facts quick reference (when to pull from and add to `FACTS.md`) | `mcritchie-studio/docs/agents/modules/knowledge-capture.md` |
| Parallel DevOps and QA graduation | `mcritchie-studio/docs/agents/modules/parallel-agent-devops.md` |
| Agent presence (who is working, machine headroom) | `mcritchie-studio/docs/agents/system/agent-presence.md` |
| Agent mailbox (Discord messages to agents, bin/heartbeat, bin/agent-inbox) | `mcritchie-studio/docs/agents/system/agent-message-loop.md` |
| Shared work queue (jobs any Mac may take: kinds, schedules, the claim token, adding a kind) | `mcritchie-studio/docs/agents/system/work-queue.md` |
| Agent usage (run summaries, tiers, the CTO allowance and meter) | `mcritchie-studio/docs/agents/system/agent-usage.md` |
| Report destinations (deliver a report to a Discord channel Alex McRitchie picks: `ReportDestinations.deliver`) | `mcritchie-studio/docs/agents/system/report-destinations.md` |
| App owners (who owns which app; the owner's app page and CTO settings, 404 for everyone else) | `mcritchie-studio/docs/agents/system/app-owners.md` |
| Client CTOs (Build my app: App, owner, `AppCto`, task in one transaction; the one `client_cto` soul; theme colours; intake files to `apps/<sub>/intake/`) | `mcritchie-studio/docs/agents/system/client-cto.md` |
| Shared client-app host (`<sub>.mcritchie.app` serves an app's static bundle; no cookie, strict CSP; `bin/client-bundle publish`; `preview_ready` event) | `mcritchie-studio/docs/agents/system/client-app-host.md` |
| Client pipeline (an owner's sanitized view of their app's tasks by lane; building lanes per tier, enforced on the claim) | `mcritchie-studio/docs/agents/system/client-pipeline.md` |
| Client build launcher (every /build app's automatic first version: the Mac service, the sandboxed builder, the stage flow, install) | `mcritchie-studio/docs/agents/system/client-build-launcher.md` |
| Daily app report (the 07:00 Denver CTO summary of every app's health, in Discord; `HEALTH_TOKEN_<SLUG>`) | `mcritchie-studio/docs/agents/system/daily-app-report.md` |
| Error alerts (every app's errors in Discord, front-door failures first; the hourly front-door probe) | `mcritchie-studio/docs/agents/system/error-alerts.md` |
| Modular PR review SOP | `mcritchie-studio/docs/agents/modules/pr-review-sop.md` |
| Zap protocol (small mid-cycle fixes, no new task) | `mcritchie-studio/docs/agents/modules/zap-protocol.md` |
| Pokémon builder soul (the general builder every task is built by) | `mcritchie-studio/docs/agents/agents/pokemon/role.md` |
| Tywin, the Cyvasse admin soul (character, admin charter, playbook and five setups) | `mcritchie-studio/docs/agents/agents/tywin/soul.md` |
| Modal lifecycle (build in the app, graduate to a gem) | `mcritchie-studio/docs/agents/modules/modal-lifecycle.md` |
| Workflows (eight soul launchers) | `mcritchie-studio/docs/agents/modules/heartbeats.md` |
| Tyrion soul (Cyvasse's house player: character, game style, five setups, voice) | `mcritchie-studio/docs/agents/agents/tyrion/soul.md` |
| Tyrion runtime design (isolated runner, bot API, threat model; not built) | `mcritchie-studio/docs/agents/agents/tyrion/runtime.md` |
| Hank soul (Commercial Welding business agent; badger; not yet launched) | `mcritchie-studio/docs/agents/agents/hank/soul.md` |
| McRitchie soul (McRitchie Industries agent; Mad Lads #4374; the three Mad Lads; Ray's open seat; not yet launched) | `mcritchie-studio/docs/agents/agents/mcritchie/soul.md` |
| DevOps task-board handoff | `mcritchie-studio/docs/agents/modules/devops-task-board.md` |
| Fast lane (`bin/task begin` / `bin/submit`) | `mcritchie-studio/docs/agents/modules/devops-task-board.md` |
| Fast lane entry rules (where each command runs, author set, submit-wait, long form) | `mcritchie-studio/docs/agents/modules/fast-lane.md` |
| Task-board API (auth + contract) | `mcritchie-studio/docs/agents/modules/task-board-api.md` |
| Parallel agents and worktrees | `mcritchie-studio/docs/agents/modules/worktrees.md` |
| LLM adapter policy | `mcritchie-studio/docs/agents/modules/llm-adapters.md` |
| Island background animator | `mcritchie-studio/docs/agents/system/island-background-animator.md` |
| Codex runtime updates | `mcritchie-studio/docs/agents/modules/codex-updates.md` |
| Backend discipline | `mcritchie-studio/docs/agents/modules/backend-discipline.md` |
| Tests | `mcritchie-studio/docs/agents/modules/testing.md` |
| Pre-flight (the builder's optional local check) | `mcritchie-studio/docs/agents/modules/pre-flight.md` |
| DoR gate (the Definition-of-Ready verdict) | `mcritchie-studio/docs/agents/modules/gates/dor.md` |
| G2 Review gate (primary + light lanes) | `mcritchie-studio/docs/agents/modules/gates/g2-review.md` |
| G3 Candidate gate (pre-QA + QA deploy) | `mcritchie-studio/docs/agents/modules/gates/g3-candidate.md` |
| G4 Ship gate (frozen-SHA + prod deploy) | `mcritchie-studio/docs/agents/modules/gates/g4-ship.md` |
| Deploys | `mcritchie-studio/docs/agents/modules/deployment.md` |
| CDN rollout (edge + origin lockdown) | `mcritchie-studio/docs/agents/system/cdn-rollout.md` |
| Hub web memory: allocator choice and Metrics API measurement plan | `mcritchie-studio/docs/agents/system/web-memory-allocator.md` |
| Keeping docs clean | `mcritchie-studio/docs/agents/modules/docs-maintenance.md` |
| Memory maintenance | `mcritchie-studio/docs/agents/modules/memory-maintenance.md` |
| Result distillation (findings not raw ops) | `mcritchie-studio/docs/agents/modules/result-distillation.md` |
| Communication style (reporting to Alex McRitchie) | `mcritchie-studio/docs/agents/modules/communication-style.md` |
| Audit playbook (audits and retros live in private `.agents/epics/`, never in this public repo) | `mcritchie-studio/docs/agents/modules/audit-playbook.md` |
| Parking lot (kept, not on the board; holds the open removal items) | `mcritchie-studio/docs/agents/maintenance/parking-lot.md` |
| Dependency decisions (Dependabot backlog verdicts) | `mcritchie-studio/docs/agents/maintenance/dependency-decisions.md` |

## SOPs and heartbeats

<!-- BEGIN sop-registry: generated by bin/sop-registry from the SOP files; edit those, then run bin/sop-registry --write -->
| SOP or heartbeat | Read |
|------------------|------|
| `Alex Heartbeat` launcher | `mcritchie-studio/docs/agents/agents/alex/HEARTBEAT.md` |
| Alex `brand-kit-rollout` SOP (apply a saved brand kit to one or more apps and record it applied) | `mcritchie-studio/docs/agents/agents/alex/sops/brand-kit-rollout.md` |
| Alex `constraint-diagnosis` SOP (find the one thing limiting demand) | `mcritchie-studio/docs/agents/agents/alex/sops/constraint-diagnosis.md` |
| Alex `content-sprint` SOP (the weekly test-at-volume loop) | `mcritchie-studio/docs/agents/agents/alex/sops/content-sprint.md` |
| Alex `email-to-prospect` SOP (turn a team@commercialwelding.llc quote email into a Commercial Welding prospect, after the owner's go) | `mcritchie-studio/docs/agents/agents/alex/sops/email-to-prospect.md` |
| Alex `focus-session` SOP (hold an epic, file just-in-time, build wide, review your own PRs) | `mcritchie-studio/docs/agents/agents/alex/sops/focus-session.md` |
| Alex `launch-build-queue` SOP (work /build app requests: claim, build, point the subdomain, mark live) | `mcritchie-studio/docs/agents/agents/alex/sops/launch-build-queue.md` |
| Alex `launch-warmup` SOP (gated rollout of a new app, domain or email list) | `mcritchie-studio/docs/agents/agents/alex/sops/launch-warmup.md` |
| Alex `lead-sweep` SOP (weekly warm-lead research for Commercial Welding, posted to the CW Outreach bench) | `mcritchie-studio/docs/agents/agents/alex/sops/lead-sweep.md` |
| Alex `marketing-kit` SOP (build a brand's marketing kit (guidelines PDF, doc and slide templates, tracker) in Drive from one spec) | `mcritchie-studio/docs/agents/agents/alex/sops/marketing-kit.md` |
| Alex `research` SOP (find new Commercial Welding leads by buyer group and post them to CW Outreach, unvalidated) | `mcritchie-studio/docs/agents/agents/alex/sops/research.md` |
| Alex `validate` SOP (check each unvalidated Commercial Welding lead against its sources and post one verdict) | `mcritchie-studio/docs/agents/agents/alex/sops/validate.md` |
| `Avi Heartbeat` launcher | `mcritchie-studio/docs/agents/agents/avi/HEARTBEAT.md` |
| Avi `arbitrate-block` SOP (a builder contested a review block; Avi rules) | `mcritchie-studio/docs/agents/agents/avi/sops/arbitrate-block.md` |
| Avi `deploy-with-task` SOP | `mcritchie-studio/docs/agents/agents/avi/sops/deploy-with-task.md` |
| Avi `intent-scout` SOP (while a builder builds, Avi reads the task's intent and hands over one two-list brief before submit) | `mcritchie-studio/docs/agents/agents/avi/sops/intent-scout.md` |
| Avi `qa-release` SOP | `mcritchie-studio/docs/agents/agents/avi/sops/qa-release.md` |
| `Carl Heartbeat` launcher | `mcritchie-studio/docs/agents/agents/carl/HEARTBEAT.md` |
| Carl `pr-review-light` SOP (the light reviewer's own steps) | `mcritchie-studio/docs/agents/agents/carl/sops/pr-review-light.md` |
| Carl `pr-review-primary` SOP (the primary reviewer's own steps) | `mcritchie-studio/docs/agents/agents/carl/sops/pr-review-primary.md` |
| Carl `pr-review-slow` SOP (the slow variant of pr-review) | `mcritchie-studio/docs/agents/agents/carl/sops/pr-review-slow.md` |
| Carl `pr-review` SOP (the orchestrator) | `mcritchie-studio/docs/agents/agents/carl/sops/pr-review.md` |
| `Mack Heartbeat` launcher | `mcritchie-studio/docs/agents/agents/mack/HEARTBEAT.md` |
| Mack `card-hub-refresh` SOP (check or change McRitchie Studio Cards, the live total-credit hub over the MS, MI and personal card rosters) | `mcritchie-studio/docs/agents/agents/mack/sops/card-hub-refresh.md` |
| Mack `close-the-month` SOP (file last month's bank statements, answer the lines no rule could classify, write the close to Drive) | `mcritchie-studio/docs/agents/agents/mack/sops/close-the-month.md` |
| Mack `pay-benchmark-refresh` SOP (refresh the BLS wage percentiles behind /admin/pay, check them, and flag anyone below their role's target) | `mcritchie-studio/docs/agents/agents/mack/sops/pay-benchmark-refresh.md` |
| Mack `reconcile-the-books` SOP (tie every QuickBooks account to its bank statement, then look for duplicates, double payments and one-sided money between the companies) | `mcritchie-studio/docs/agents/agents/mack/sops/reconcile-the-books.md` |
| `Mason Heartbeat` launcher | `mcritchie-studio/docs/agents/agents/mason/HEARTBEAT.md` |
| Mason `clean-up` SOP (board → 0 + infra sweep) | `mcritchie-studio/docs/agents/agents/mason/sops/clean-up.md` |
| Mason `dream-swap` SOP (print the dream cards (adds, swaps, retires) for Alex McRitchie and record his answer with his words) | `mcritchie-studio/docs/agents/agents/mason/sops/dream-swap.md` |
| Mason `full-cycle` SOP | `mcritchie-studio/docs/agents/agents/mason/sops/full-cycle.md` |
| Mason `grade-events` SOP | `mcritchie-studio/docs/agents/agents/mason/sops/grade-events.md` |
| Mason `share-insights` SOP | `mcritchie-studio/docs/agents/agents/mason/sops/share-insights.md` |
| Mason `ship-clock` SOP (benchmark one easy task, prompt to production, from records) | `mcritchie-studio/docs/agents/agents/mason/sops/ship-clock.md` |
| Pokemon `build-a-sheet` SOP (build or change a branded Google Sheet (a roster, register or tracker) from a recipe with bin/sheet) | `mcritchie-studio/docs/agents/agents/pokemon/sops/build-a-sheet.md` |
| Pokemon `digest-video` SOP (download, store and record a music video; stage 1 of pipeline 3) | `mcritchie-studio/docs/agents/agents/pokemon/sops/digest-video.md` |
| Pokemon `download-instagram` SOP (yt-dlp download of an Instagram reel or post; cookie path unmeasured) | `mcritchie-studio/docs/agents/agents/pokemon/sops/download-instagram.md` |
| Pokemon `download-tiktok` SOP (yt-dlp download of a TikTok video; unmeasured) | `mcritchie-studio/docs/agents/agents/pokemon/sops/download-tiktok.md` |
| Pokemon `download-youtube` SOP (yt-dlp H.264 download of a YouTube video or section) | `mcritchie-studio/docs/agents/agents/pokemon/sops/download-youtube.md` |
| Pokemon `email-image` SOP (make an email header with Alex McRitchie in a Claude Code session: show base assets, generate, iterate, approve on his word, export) | `mcritchie-studio/docs/agents/agents/pokemon/sops/email-image.md` |
| Pokemon `flatten-document` SOP (burn annotations and masks into a PDF or image so the content under them cannot be read, and prove it) | `mcritchie-studio/docs/agents/agents/pokemon/sops/flatten-document.md` |
| Pokemon `print-order` SOP (send Google Docs to the FedEx Office store as print-ready PDFs from team@, on Alex McRitchie's ask) | `mcritchie-studio/docs/agents/agents/pokemon/sops/print-order.md` |
| Pokemon `wrap-it-up` SOP (hand a stuck session to a fresh one, then clear its board) | `mcritchie-studio/docs/agents/agents/pokemon/sops/wrap-it-up.md` |
| `Steffon Heartbeat` launcher | `mcritchie-studio/docs/agents/agents/steffon/HEARTBEAT.md` |
| Steffon `agent-dispatcher` SOP (the agent mailbox's always-on worker on Alex McRitchie's Mac: install, verify, alerts, unblock) | `mcritchie-studio/docs/agents/agents/steffon/sops/agent-dispatcher.md` |
| Steffon `agent-onboarding` SOP (open a pending agent's card, verify and install what Alex McRitchie made) | `mcritchie-studio/docs/agents/agents/steffon/sops/agent-onboarding.md` |
| Steffon `app-deploy-standard` SOP (single-use apps: profile, contract, `bin/register-app`) | `mcritchie-studio/docs/agents/agents/steffon/sops/app-deploy-standard.md` |
| Steffon `archive-shipped` SOP | `mcritchie-studio/docs/agents/agents/steffon/sops/archive-shipped.md` |
| Steffon `bucket-provision` SOP (per-app R2 pair + tokens) | `mcritchie-studio/docs/agents/agents/steffon/sops/bucket-provision.md` |
| Steffon `burn-down` SOP (rebuild a new or wiped Mac from a fresh clone of the hub; what "go" runs there) | `mcritchie-studio/docs/agents/agents/steffon/sops/burn-down.md` |
| Steffon `chrome-profiles` SOP (avatar-menu roster, fresh Mac) | `mcritchie-studio/docs/agents/agents/steffon/sops/chrome-profiles.md` |
| Steffon `clean-infra` SOP (worktrees, disk, "no space") | `mcritchie-studio/docs/agents/agents/steffon/sops/clean-infra.md` |
| Steffon `conductor-host` SOP (turn a new Mac mini into the always-on conductor: dispatcher, build launcher, harness key, power) | `mcritchie-studio/docs/agents/agents/steffon/sops/conductor-host.md` |
| Steffon `credential-filing` SOP (naming, logos, vault lanes) | `mcritchie-studio/docs/agents/agents/steffon/sops/credential-filing.md` |
| Steffon `credential-rotation` SOP (rotate one secret everywhere) | `mcritchie-studio/docs/agents/agents/steffon/sops/credential-rotation.md` |
| Steffon `db-restore-drill` SOP (nightly Postgres backups, the backup sweep, monthly restore drill) | `mcritchie-studio/docs/agents/agents/steffon/sops/db-restore-drill.md` |
| Steffon `discord-bot-setup` SOP (the agents' Discord bot, once, then each client's invite) | `mcritchie-studio/docs/agents/agents/steffon/sops/discord-bot-setup.md` |
| Steffon `domain-dns` SOP (verify, MX, SPF, DKIM, DMARC) | `mcritchie-studio/docs/agents/agents/steffon/sops/domain-dns.md` |
| Steffon `domain-purchase` SOP (buy on Cloudflare by API or on Squarespace, prove ownership) | `mcritchie-studio/docs/agents/agents/steffon/sops/domain-purchase.md` |
| Steffon `keep-awake` SOP (one shared hold that keeps Alex McRitchie's Mac awake while agents work past him: start, renew, stop, status, back off) | `mcritchie-studio/docs/agents/agents/steffon/sops/keep-awake.md` |
| Steffon `production-deploy` SOP | `mcritchie-studio/docs/agents/agents/steffon/sops/production-deploy.md` |
| Steffon `program-upgrade` SOP (on-chain program upgrade, devnet then mainnet, through Squads) | `mcritchie-studio/docs/agents/agents/steffon/sops/program-upgrade.md` |
| Steffon `r2-backup` SOP (backup bucket, nightly run, garbage collection, restore) | `mcritchie-studio/docs/agents/agents/steffon/sops/r2-backup.md` |
| Steffon `sheets-addon` SOP (change, test and redeploy the Studio Google Sheets editor add-on (addons/studio-sheets)) | `mcritchie-studio/docs/agents/agents/steffon/sops/sheets-addon.md` |
| Steffon `squad-vault-ops` SOP (mainnet Squad vault transfers and upgrades: agents queue and double-sign, Alex McRitchie approves) | `mcritchie-studio/docs/agents/agents/steffon/sops/squad-vault-ops.md` |
| Steffon `tool-root-key` SOP (create or rotate a soul's tooling-session root key, register a tool, answer a refusal code) | `mcritchie-studio/docs/agents/agents/steffon/sops/tool-root-key.md` |
| Steffon `website-launch` SOP (hosted site: Squarespace or our app) | `mcritchie-studio/docs/agents/agents/steffon/sops/website-launch.md` |
| Steffon `workspace-icon` SOP (badged software icons per client, /credentials matrix, 1Password vault icons) | `mcritchie-studio/docs/agents/agents/steffon/sops/workspace-icon.md` |
| Steffon `workspace-launch` SOP (new domain to first draft, walks the operator) | `mcritchie-studio/docs/agents/agents/steffon/sops/workspace-launch.md` |
| Steffon `workspace-provision` SOP (client Google Workspace read access) | `mcritchie-studio/docs/agents/agents/steffon/sops/workspace-provision.md` |
| Steffon `workspace-signup` SOP (Google Workspace, alex@ + team@) | `mcritchie-studio/docs/agents/agents/steffon/sops/workspace-signup.md` |
| `Turf Monster Heartbeat` launcher | `mcritchie-studio/docs/agents/agents/turf_monster/HEARTBEAT.md` |
| Turf Monster `collect-vault-revenue` SOP (sweep entry fees out, then Squads to a wallet) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/collect-vault-revenue.md` |
| Turf Monster `content-build` SOP (drain the idea queue, write the takes) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/content-build.md` |
| Turf Monster `contest-rehearsal` SOP (QA devnet lifecycle) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/contest-rehearsal.md` |
| Turf Monster `entry-forfeit` SOP (withdraw one entrant, forfeit fee) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/entry-forfeit.md` |
| Turf Monster `game-character-models` SOP (a starting QB as he looked in one game, plus the iced twin) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/game-character-models.md` |
| Turf Monster `live-score-watch` SOP | `mcritchie-studio/docs/agents/agents/turf_monster/sops/live-score-watch.md` |
| Turf Monster `market-refresh` SOP (rebuild a span's benchmarks from fresh lines) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/market-refresh.md` |
| Turf Monster `post-to-x` SOP (winning team + video in, drafted and approved post on @turfmonstershow out) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/post-to-x.md` |
| Turf Monster `roster-sync` SOP (refresh players/teams before a season) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/roster-sync.md` |
| Turf Monster `sleeper-auction-watch` SOP (live draft valuation) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/sleeper-auction-watch.md` |
| Turf Monster `tiktok-draft` SOP (clip slug in, a notification in Alex McRitchie's TikTok inbox and its code-written caption out) | `mcritchie-studio/docs/agents/agents/turf_monster/sops/tiktok-draft.md` |
| `address-blocker` (recontextualize, fix, resubmit) | `mcritchie-studio/docs/agents/modules/address-blocker.md` |
| `agent-communication` (what an agent may discuss with owner, team, client and public) | `mcritchie-studio/docs/agents/modules/agent-communication.md` |
| `building-sop` (feature-agent build flow + local-review decision) | `mcritchie-studio/docs/agents/modules/building-sop.md` |
| `contact-capture` (offer Alex McRitchie a create or update of an Apple Contacts card from a forwarded email's signature) | `mcritchie-studio/docs/agents/modules/contact-capture.md` |
| `credential-access` (read order, rotation, names-never-values, the vault permission map) | `mcritchie-studio/docs/agents/modules/credential-access.md` |
| `credential-issues` (log it privately, triage rotate-now vs weekly) | `mcritchie-studio/docs/agents/modules/credential-issues.md` |
| `dependency-update` (reactive gem and action bumps: advisory, bundler-audit red, builder need, drift at release) | `mcritchie-studio/docs/agents/modules/dependency-update.md` |
| `dream` (the bank of good answers, in a platform sequence, one per soul and step moment cards; capture and sign-off) | `mcritchie-studio/docs/agents/modules/dream.md` |
| `egnyte` (read, upload, change, move, copy, delete and organize files in welding.egnyte.com with bin/egnyte; the key, the sign-in, the limits and the rules) | `mcritchie-studio/docs/agents/modules/egnyte.md` |
| `form-fill` (complete an application from records, ask only what they cannot answer) | `mcritchie-studio/docs/agents/modules/form-fill.md` |
| `gmail-capture` (read-only mailbox pull into the desk queue) | `mcritchie-studio/docs/agents/modules/gmail-capture.md` |
| `knowledge-capture` (team@, intake protocol, sweep) | `mcritchie-studio/docs/agents/modules/knowledge-capture.md` |
| `outlook` (read amcritchie@ and accounting@commercialweldingusa.com with bin/outlook; the Entra app, consent, rotation and the mailbox scope) | `mcritchie-studio/docs/agents/modules/outlook.md` |
| `plain-technical-english` (STE-80: write every agent reply in plain technical English, about 80% of ASD-STE100) | `mcritchie-studio/docs/agents/modules/plain-technical-english.md` |
| `process-backlog` (groom designed, build four wide) | `mcritchie-studio/docs/agents/modules/process-backlog.md` |
| `quickbooks` (connect another QuickBooks company, the Intuit app and its questionnaire answers, the keys, the disclosure switch, and tested read and write recipes) | `mcritchie-studio/docs/agents/modules/quickbooks.md` |
| `saddle-evals` (the cold-start quiz and the dream-lift test; how to run them and read a red) | `mcritchie-studio/docs/agents/modules/saddle-evals.md` |
| `secret-cache` (read, refresh, forget and recover cached expiring credentials; 1Password is the fallback) | `mcritchie-studio/docs/agents/modules/secret-cache.md` |
| `slack-capture` (connect, read, categorize a channel) | `mcritchie-studio/docs/agents/modules/slack-capture.md` |
| `token-session` (GitHub token session broken: 401, `Bad credentials`, push refused) | `mcritchie-studio/docs/agents/modules/token-session.md` |
| `work-backlog` (your own tasks, two-three wide) | `mcritchie-studio/docs/agents/modules/work-backlog.md` |
<!-- END sop-registry -->
