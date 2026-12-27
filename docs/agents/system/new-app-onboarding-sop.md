# New App Onboarding SOP

How to bring a brand-new app into the McRitchie operating model. The cycle in
[`devops-cycle-design.md`](devops-cycle-design.md) implicitly assumes a **managed
satellite** (turf-monster, the mcritchie-studio hub). A second tier exists: a
**standalone / client app** that borrows the studio's *process* — the task board,
worktrees, DoR, the multi-agent merge discipline — but owns its own runtime and
eventual handoff to a client. A standalone app can later become
**release-managed standalone** for hosted QA/prod without becoming a Studio
Engine satellite. Rolio was the reference case until it was retired on 2026-12-20.

**Decide the tier first.** Almost everything downstream forks on it.

## Tier decision

| Dimension | Managed satellite | Standalone / client app |
|---|---|---|
| Examples | turf-monster, the mcritchie-studio hub | app-owned client demos |
| Repo | own repo, inside the managed ecosystem | own repo, outside shared automation |
| Registry | `config/satellites.yml` via `bin/register-satellite` | app-owned: unmanaged candidate; release-managed: `release_repos.yml` (+ `qa_environments.yml` only with a QA copy; the `standalone-heroku` profile has none); optional `status: reserved` row only |
| Runtime | `studio-engine` (auth, theme, `ErrorLog`, SSO) | owns auth/UI/infra; a **new** app still adopts `studio-engine` for the site footer (§7) |
| Branch model | three-rung ladder `accepted` → `release` → `main`; feature PRs target **`accepted`** | app-owned: PRs target **`main`**; release-managed: the same three-rung ladder |
| DoR | full `bin/dor-check` (shape-tiered) | app-owned: **lite** — task + tests + error-logging; release-managed: release conductor gates apply |
| Deploy owner | studio DevOps (Steffon); operator-gated ship | app-owned deploy or release-managed Heroku deploy |
| QA / handoff | Avi QA → RC → operator ship | app-owned handoff or QA Heroku → operator ship |

If you are unsure, default to **standalone**: it is the lighter contract, and an
unmanaged candidate can always be **promoted to a managed satellite** later (see
[`../modules/app-registry.md`](../modules/app-registry.md)). Promotion is a
deliberate decision, never a default.

## Phased checklist

### 1. Repo + versions
- Create the GitHub repo (`gh repo create McRitchie-Studio/<slug>`).
- **Match the studio's Ruby/Rails versions** even for a standalone app, so a
  later promotion — or a shared agent session — doesn't fight a toolchain gap.
  Read the hub's `.ruby-version` / `Gemfile` and pin the same majors.
- Keep the clone under `/Users/alex/projects/<slug>` so worktrees and the agent
  tooling resolve it as a sibling.
- **Add `.worktrees/` to the repo's `.gitignore`.** `bin/agent-worktree` creates
  `<repo>/.worktrees/` in every repo it manages *or discovers*, and discovery is
  automatic — so a repo nobody registered still gets desks. Untracked, that
  directory leaves the primary checkout permanently dirty from the moment the
  first desk exists, which violates this ecosystem's "every primary checkout
  must end clean" rule and blocks any ship that requires one. Measured
  2026-08-25: three repos had already drifted this way.

### 2. Registry decision
- **Managed satellite** → run `bin/register-satellite` (dry-run first), land it in
  `config/satellites.yml` at `status: planned`, then follow
  `studio-engine/docs/NEW_APP_SETUP.md` for the engine wiring.
  A new `config/apps.yml` record reaches the hub's `App` table only through a declared
  hook, so set `--post-deploy-cmd 'bin/rails apps:seed'` on the registering task
  ([`app-registry.md`](../modules/app-registry.md#adding-an-app)).
- **Standalone / client app** → do **not** mark it `planned` or `active`. It may
  have a `status: reserved` row to protect a future port block, but remains an
  *unmanaged candidate*: app-specific docs live in its own repo, and it is
  excluded from `bin/ecosystem-build` and the hub navbar. If the studio owns
  QA/prod hosting, register it as a **release-managed standalone** app. A
  single-use app on its own Heroku app with no QA copy follows Steffon's
  [`app-deploy-standard`](../agents/steffon/sops/app-deploy-standard.md):
  `bin/register-app` checks the contract and generates its
  `config/release_repos.yml` entry on the `standalone-heroku` profile; push
  `accepted` and `release` off `main` **before** running it, because it refuses
  a repo without them. That profile has no QA copy, so no
  `config/qa_environments.yml` entry. Anything else gets a hand-written entry with
  a `ladder:` declaration (and a `config/qa_environments.yml` entry if it has QA);
  run `bin/release init` for it (see section 4). Record
  the decision in
  [`../modules/app-registry.md`](../modules/app-registry.md) so the next agent
  doesn't re-litigate it.

### 3. Runtime decisions

**A second, orthogonal axis: which TEMPLATE.** The tier above decides how an app
is *governed*; the template decides what it is *built from*. The **BASE**
template (`studio-engine` + `mcritchie-studio`) applies to every app, web2 and
web3 alike. The **WEB3 ADD** (`solana-studio` + `turf-monster`) bolts on **only**
for a Solana application — do not stand up web3 infrastructure for an app that
will never sign a transaction. Most apps are web2. See
[`app-templates.md`](app-templates.md).

| Decision | Managed satellite | Standalone / client app |
|---|---|---|
| Engine | consume `studio-engine` from RubyGems | `studio-engine` for the site footer (§7); vendor anything else you need |
| Auth | engine passwordless + hub SSO | own auth (the app's call) |
| DB | Postgres | **The token database by default**: an empty SQLite file, no add-on, so desks and the pre-flight work from day one ([`token-database.md`](../modules/token-database.md)); Postgres the day it must keep data, or take the engine's sign-in or the local-review hop |
| External adapters (AI, payments, …) | mock-first behind a swappable adapter | same — mock-first behind a swappable adapter |
| Object storage | **prompt Alex McRitchie: provision buckets, y/n?** | same prompt — a silly little app says no |

On a **yes**, run Steffon's
[`bucket-provision`](../agents/steffon/sops/bucket-provision.md) (as a subagent
or in-session): it creates the private `<app>-dev`/`<app>-production` pair on
Cloudflare R2 in McRitchie Studio's account, mints the two bucket-scoped
tokens, and files them as `r2.<app>`. Its §5 then enables `<app>-backup` with
the `r2-backup` drill before the first production upload: R2 has no
versioning, so the backup is production's only undo. On a **no**, record the opt-out in the app's README and move on —
storage can be provisioned later by the same SOP. Conventions:
[`object-storage.md`](../modules/object-storage.md).

### 4. Branch model — a managed app is BORN laddered

The pipeline walks three rungs — **`accepted` → `release` → `main`**. A repo
missing either persistent branch cannot ride it: feature PRs land on
`accepted`, the sweep promotes `accepted` onto `release`, and the ship
fast-forwards `release` onto `main`. **Create both rungs as part of onboarding,
not later.** An app that skips this reopens the question of where its PR should
go on every single change — moms-app was created with `main` alone and did
exactly that for months.

- **Managed satellite / release-managed standalone** → add the app to
  `config/release_repos.yml` **with a `ladder:` declaration** (below), then run
  `bin/release init`, which creates **both** `accepted` and `release` off
  `main`. A single-use app on the `standalone-heroku` profile goes the other way
  round: push both rungs first, then `bin/register-app` writes the entry
  ([`app-deploy-standard`](../agents/steffon/sops/app-deploy-standard.md)). Feature PRs target **`accepted`**. QA deploys via `bin/release
  prepare`; production ships through the operator-gated `bin/release ship`.
- **App-owned standalone** → **no ladder.** Feature PRs target **`main`** and
  the app team merges its own. (`bin/agent-worktree` falls back to
  `origin/main` as the base for any repo without the branches.) Such an app is
  not in `release_repos.yml` at all, so nothing sweeps it.

Every entry in `config/release_repos.yml` declares its shape, and the
declaration is CHECKED against the real repos by
`test/models/release/repos_test.rb` — an omitted or stale one fails the suite
rather than sitting quietly:

| `ladder:` | Meaning | What the guard asserts |
|---|---|---|
| `three-rung` | the normal state | `origin/accepted` and `origin/release` both exist |
| `planned` | the repo does not exist yet | there is still **no checkout** — so the exemption expires the day one appears |
| `dormant` | registered for history, deliberately not shipped | excluded from the sweep |
| `blocked` | exists and wanted, but automation cannot reach it (not org-owned, or the App is not installed) | excluded from the sweep; **this is unfinished work, not a decision** |

Only `three-rung` repos are swept. That exclusion is the point — reaching for a
repo the conductor cannot fetch is how a stray failure lands in the middle of an
unrelated `bin/release status`.

### 5. Seed the task board
- Even a standalone app uses the studio task board. Create a **foundation task**
  (`kind: chore`, e.g. "scaffold <app>") plus a small **backlog** of the first
  features. The slug is the genesis: it seeds the worktree, the `feat/<slug>`
  branch, and the task URL.
- App-owned standalone tasks carry `repo: <slug>` and no `release_slug`.
  Release-managed standalone tasks carry `repo: <slug>` and join
  the normal release record after review/merge.

### 6. DoR tier
- Managed → full `bin/dor-check <task>` (the shape's required tiers must be green).
- Standalone → **lite DoR**: the task exists, tests are written as you go, and the
  error-logging discipline below is present. There is no release-slug gate, but
  the *evergreen* conventions are non-negotiable.

### 7. Build conventions

**Evergreen — ALL apps, both tiers, no exemption:**
- **Task before code.** The production task is the genesis (see `CLAUDE.md` /
  `AGENTS.md`). No size exemption.
- **Write the tests as you go**, unit-first.
- **Robust error / API-failure logging.** This is the `rescue_and_log`
  *principle*, and it is **NOT optional for standalone apps.** Managed apps use
  `studio-engine`'s `rescue_and_log` / `ErrorLog` (queryable by `target`/`parent`,
  outlives Heroku log retention). **Standalone apps implement the same discipline
  with plain `Rails.logger` and/or their own error tracker (e.g. Sentry).** They
  skip the *helper*, never the *logging* — every backend failure must leave a
  durable, attributable record.
- **External integrations are mock-first behind a swappable adapter.** The retired Rolio's
  `Llm` adapter was the pattern: a mock implementation by default, the real
  provider behind an env key. The app boots, tests, and demos with zero external
  credentials; flipping one env var swaps in the real provider.

**Every new app — the site footer and its legal pages, from day one:**

Decided by Alex McRitchie, 2026-10-03: *"new apps have this built right in."* Every new
app, either tier, adopts `studio-engine` and ships the engine's site footer in
its first build, not in a later cleanup task. This is the source of truth for the
rule; the launch SOPs point here. Detail: `studio-engine/docs/SITE_FOOTER.md`.

- **The helper line in the layout is the one required step.**
  `<%= studio_site_footer %>` at the end of `<body>` in
  `app/views/layouts/application.html.erb`; never a hand-written footer partial.
  The engine never injects it, so an app without that line has no footer on any
  engine version.
- **The engine version decides what that line renders with nothing configured.**
  Read `Gemfile.lock` for what resolved (`grep -m1 'studio-engine (' Gemfile.lock`):
  - **An engine with the default footer** (`studio-engine` task
    `site-footer-on-by-default`; not in 0.86.0, and in review and unpublished
    when this was written, so it has no version number yet): an unset `config.site_footer`
    renders the **default footer**, with no config. It shows the app's name, its
    logo if one is configured, the © line, and a Privacy Policy and a Terms of
    Service link for each of the routes named `privacy` and `terms` the app has.
    It has no address, map, phone, email, tagline, social row or link columns.
    The engine's `CHANGELOG.md` entry "The site footer is on by default" names
    the version once it publishes; a release without that entry does not have it.
  - **An engine without it (0.86.0 and everything earlier)**: unset (`nil`)
    renders nothing, so the line alone ships no footer. Declare `config.site_footer`
    (below), or adopt an engine with the default footer first. The footer itself needs >= 0.84.0 (it landed in 0.83.0;
    0.84.0 made the booking crop a per-app measurement instead of one
    hard-coded window).
  - **An app with no database** (no ActiveRecord) needs >= 0.86.0 on either
    path: that release is the first to support one without workarounds.
- **Add the app's own content by declaring facts.** `config.site_footer` in
  `config/initializers/studio.rb`, a Hash or a callable that receives the view
  so it can use route helpers: a one-line tagline, the app's own link columns, a
  contact `email`, and `social` only when the app has handles. Turf Monster's
  (`turf-monster` `config/initializers/studio.rb`) is the worked example. Declared
  facts replace the default footer; they render the same on every engine version
  with the footer.
- **Legal links only with legal pages.** The default footer links Privacy and
  Terms only when the app has routes named `privacy` and `terms`, so name the
  routes that way (`get "privacy", to: "legal#privacy", as: :privacy`). An app
  declaring its own facts adds a Legal column and the `legal:` line when, and
  only when, it has those pages (below).
- **No address, map or phone unless the operator asks.** The default footer has
  none, and an app's own facts leave `address:` out by default. When the
  operator does choose a location, on an engine with the default footer it is the one
  setting `config.site_footer_address = { street:, city_line:, lat:, lng: }`,
  which draws the Location band, and the map when both coordinates are given,
  on the default footer or on facts that carry no address; on an engine without
  it, it is the `address:` key of the app's own facts. McRitchie Studio and
  McRitchie Industries show 3000 Lawrence St with a map by explicit choice, not
  as the template.
- **`config.site_footer = false` is the opt-out, and a new app does not use
  it.** It turns the footer off on every page (an engine with the default footer). The
  rule above is that every new app ships the footer.
- **Visibility is one setting: `config.site_footer_visible`.** The default shows
  the footer on every page to a visitor, and to a signed-in viewer only on the
  controllers in `config.site_footer_controllers` (the public pages). Keep that
  default unless the app is a public site whose legitimacy links must show
  everywhere: Turf Monster sets `config.site_footer_visible = ->(_view) { true }`
  for its underwriters.

**Legal pages — when the app needs them, and how they are written:**

- **Needed when the app has accounts or collects personal data**: emails, phone
  numbers, form submissions. A pure showcase with none of those needs neither.
- **Establish the operating entity per app first.** A client's app names the
  client's entity, never ours by default. Ours are in `business-data/FACTS.md`
  (the private `mcritchie-industries` repo; see
  [`knowledge-capture.md`](../modules/knowledge-capture.md)).
- **Write them from what the code does.** Read the models, forms, mailers,
  cookies and third-party calls, then describe those, not a generic policy.
- **True of what the site SHOWS as well as what it stores.** Industries'
  `/signup` asked for a password its policy said did not exist; the review
  caught it, and the page now asks for an email alone.
- **List every statement you could not verify** (retention period, processors,
  jurisdiction, contact address) in the PR body for the operator to confirm
  before review.
- **Worked examples:** `mcritchie-industries` `app/views/legal/privacy.html.erb`
  and `terms.html.erb`, and the hub's
  `app/views/landing/privacy.html.erb` (with `terms.html.erb` beside it).

**Booking scheduler — optional, when the app wants one:**

- **Set `config.booking_url`** to the Google appointment schedule's public
  `https` address; a footer link to the booking page then opens the popup.
- **Crop it from a measurement, not a guess.** From a `studio-engine` checkout,
  run `bin/booking-crop-measure <booking_url>` and paste the
  `config.booking_crop = { top:, bottom:, frame_height: }` line it prints.
- **Allow it in the content security policy.** `frame-src
  https://calendar.google.com`; an app that shows a map (`address:` in its
  facts, or `config.site_footer_address` with coordinates) also needs
  `img-src https://tile.openstreetmap.org` for the map tiles.
- Detail: `studio-engine/docs/BOOKING.md` (setup in Google, the crop, the
  popup, the `/schedule` page, CSP).

**The launch's DONE line** — tick it before the launch is called done:

```text
[ ] Site footer renders on / (footer[data-site-footer]); Legal links present if legal pages exist; no address, map or phone unless the operator chose them
```

Check it with
`curl -fsS https://<host>/ | grep -c 'data-site-footer'` (expect `1` or more)
and read the rendered footer once in a browser. A `0` on an app whose layout has
the helper line most often means the engine predates the default footer with `config.site_footer`
unset, or the app set it to `false`. A `/build` card carries the same check as
its second acceptance bullet (`AppRequest#footer_criterion`).

**Managed-satellite-specific — the engine standards, from day one:**

A satellite consumes the engine's *runtime*, and two pieces of that runtime are
easy to skip and fail quietly when you do. Both belong in the scaffold, not in a
later cleanup task.

- **Install the engine migrations.** `bin/rails studio_engine:install:migrations`
  (note `studio_engine:`, not `studio:`), and **re-run it after every engine
  upgrade**. It copies the migrations of the **resolved** gem in as
  `*.studio_engine.rb` with a provenance comment — the email outbox,
  `Studio::Link`, `Studio::Enumeral`, an `image_caches` relaxation, and since
  0.46 the standard `users` profile columns.

  **Resolve before you copy.** The task copies from the gem bundler RESOLVED,
  never from the version you meant. On a branch whose `Gemfile.lock` still pins
  the older version, `bundle install` HONOURS that lock, `install:migrations`
  copies nothing, and the suite goes green having adopted nothing. Move the one
  gem with `bundle update --conservative studio-engine`, then read the lockfile
  diff and confirm no other gem moved.

  **Install all of them, then `bin/rails db:migrate`.** Every engine migration is
  safe on every app. The ones that create tables add a table you may not use yet.
  The two that ALTER app-owned tables guard themselves:
  `allow_null_image_cache_owner` no-ops when `image_caches` is absent
  (studio-engine >= 0.30.1), and `add_standard_user_profile_columns` returns
  early without a `users` table and adds every column `if_not_exists`, so an app
  that already spells one of them keeps its own. Do **not** delete copies you
  think you don't need: `install:migrations` builds its skip-list from the files
  present, so a deleted copy returns with a fresh timestamp on the next upgrade.

  Verify rather than assume:
  `bin/rails runner 'puts Studio::EmailDelivery.available?'` must print `true`,
  and carry a test that diffs the RESOLVED gem's migrations against `db/migrate`
  by bare name. A version floor cannot see a migration you never copied: this app
  ran 0.46 against a 0.45 `users` table with a green suite, because its contract
  test asserted a hand-written column list instead (2026-08-13).

  Skipping it is **silent**. `Studio::Email.deliver` records a row only when
  `studio_email_deliveries` exists and otherwise falls through to a plain async
  `deliver_later` — no error, no record. The app drops every captured email and
  `/_studio/local_emails` is always empty. mcritchie-industries shipped with
  exactly this hole (fixed 2026-08-08).

- **Render the shared bar stack, don't write your own banner.**

  ```erb
  <body ...>
    <%= render "studio/banners/stack" %>
    <%= render "layouts/navbar" %>
  ```

  One call, no conditional around it (studio-engine >= 0.39, published). It renders
  whichever bars apply — the environment banner, impersonation, whatever comes
  next — in one block.

  Two rules, and they are the whole layout contract:

  | Rule | Why |
  |---|---|
  | The stack goes **before** the navbar, as a **sibling** — never nested inside it | Bars compose. There is already a second one, and nesting meant every new bar edited the navbar. |
  | The bars sit in **normal flow**; the navbar is the only pinned chrome (`sticky top-0`) | The bars reserve their space by taking it, so the navbar has no offset to compute and a new bar never edits it. |

  An app with a hand-written navbar follows the same two rules: `sticky top-0`, a
  **static** value, never one read from a custom property. Give either element an
  offset published at runtime and the header moves after first paint — that was the
  `--studio-bars-h` jump introduced in 0.33 and removed in 0.39. Two pinned siblings
  of unknown height cannot stack in CSS alone; one has to measure the other, and
  that measurement *is* the defect. An already-adopted navbar still spelling
  `top:var(--studio-bars-h, 0px)` needs no edit — the property is gone, so it
  resolves to its `0px` fallback, which is where the new layout wants it.

  The bars therefore scroll away with the page, and only the navbar stays. An
  overlay that must clear the chrome positions off `--nav-bottom` (published by
  `layouts/studio/head`), which reports the header's live bottom edge.

  Name `studio/banners/environment` directly and you get that one bar, mounted
  where you put it, and a second bar later has nowhere to go — the seam
  mcritchie-studio retired on 2026-08-10. The environment bar itself still decides
  whether to appear (every environment except real production; a QA app is
  Rails-production but a review target, so `QA_ENV=true` re-opens it), what to say,
  and whether the Local Inbox is linkable — it links the inbox only where the
  viewer actually resolves and degrades to an inert status chip otherwise, so it
  can never advertise a dead link.

  Do **not** hand-roll a yellow `<div>`. Earlier versions of
  `studio-engine/docs/NEW_APP_SETUP.md` § 9 pasted one to copy, and every app that
  copied it drifted — different show rules, different labels, no inbox link.

  The inbox is a **developer-desk** tool: it 404s on QA and in production, and
  `LOCAL_EMAIL_CAPTURE=1` on a QA dyno does nothing. Both gates hard-close under
  `Rails.env.production?` on purpose. See
  [`../modules/email-operations.md`](../modules/email-operations.md).

**Standalone-specific:**
- No hub SSO — the app owns its auth, UI, and infra. It still adopts
  `studio-engine` for the site footer (above); apps that predate 2026-10-03
  are not retrofitted by this rule.
- App-owned feature PRs target **`main`**; release-managed standalone PRs target
  **`accepted`** (the ladder's first rung).
- Match the studio's Ruby/Rails versions. App-owned standalone apps own their
  Heroku app / pipeline / env vars; release-managed standalone apps declare
  those targets in `config/release_repos.yml`, plus `config/qa_environments.yml`
  only when they have a QA copy (the `standalone-heroku` profile has none).
- **SQLite is fine for a demo**; move to Postgres when persistence matters.

### 8. Handoff
- Managed → standard PR-into-`accepted` → review merges → Avi's sweep promotes
  `accepted` onto `release` → QA → operator ship.
- App-owned standalone → PR-into-`main`; the **app team / client owns merge +
  deploy.** Release-managed standalone → PR-into-`accepted`, QA Heroku via
  `bin/release prepare`, and operator-gated `bin/release ship`. When the
  engagement ends, **hand the repo off to the client** with its own README, env
  contract, and deploy runbook — it must stand alone without the studio.

## Multi-agent build

A new app is often scaffolded by **several agents in parallel** (the retired Rolio's first cut
was 4 gap features by 4 agents merged into one branch). The worktree-isolation and
merge-safety patterns for that run — manual `git worktree add` per agent,
new-files-first, additive shared-view/route edits, one migration owner, the CSS
end-of-file seam, sequential merges with a green suite between — live in
[`../modules/worktrees.md`](../modules/worktrees.md) → **Multi-Agent Safety &
Merge Patterns**. Read that before fanning out agents.

## Related

- `studio-engine/docs/SITE_FOOTER.md` and `studio-engine/docs/BOOKING.md` — the
  footer and booking primitives every new app adopts (§7).
- [`app-templates.md`](app-templates.md) — the **base vs web3 bolt-on** template
  decision, orthogonal to the tier decision above: a new app picks a tier here
  and a template there.
- [`../modules/app-registry.md`](../modules/app-registry.md) — the registry
  contract plus the **unmanaged candidate → managed satellite** promotion
  lifecycle and its readiness checklist.
- `studio-engine/docs/NEW_APP_SETUP.md` — the managed-satellite engine wiring.
- [`new-app-scaffolder-spec.md`](new-app-scaffolder-spec.md) — the spec for
  **`bin/new-app`**, the future automation that will generate a managed satellite
  end to end (repo, Heroku, 1Password, docs). It targets the **managed** tier;
  standalone apps stay hand-scaffolded for now.
