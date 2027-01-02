<!-- kind: design -->
<!-- Task prospecting-primitive-design (2026-12-05). Drafted by a Plan agent; the hub and engine cites were spot-checked (daily_app_report fetcher, recurring.yml, HealthReportsController). Line numbers are left out on purpose: they shift. -->

# Prospecting primitive: engine CRM, hub news worker, Commercial Welding migration

Owner: Alex McRitchie. Agreed shape: the hub processes news, the engine owns the CRM records and their admin pages, and each app owns its segments, statuses and pitch fields. We build in commercial-welding (CW) first. We extract to studio-engine when a second app needs it (likely colorado-commercial-cooling).

The page has two parts, in Alex's words: **Clients** ("Company or Company + Person") and **News** ("a better medium for seeing new updates / events").

---

## 1. What exists today

### Commercial Welding (PR #76, task `outreach-clients-and-news-tabs`; migration `20261206020000`)

- **`outreach_leads`** (`db/migrate/20261205120000_create_outreach_leads.rb`) has these columns: company (unique), segment, location, person_name, person_title, phone, email, hook, angle, opener, sources, rank, status (default `to_call`), next_step, next_step_on. A YAML file seeds 19 leads (`db/data/outreach_leads_2026-12-04.yml`).
- **`outreach_notes`** (same migration file) holds body and author. The model never edits a note, so the notes are the call log (`app/models/outreach_note.rb`).
- **`outreach_news_items`** (`db/migrate/20261205180000_create_outreach_news_items.rb`) holds published_on, headline, url, source and summary, with an index on (outreach_lead_id, published_on). Its header says the fields "match the planned engine primitive."
- **`outreach_contacts`** (`db/migrate/20261206020000_create_outreach_contacts.rb`) holds name, title, phone, email, link and note, with many people per company. The migration copied each lead's person_name, person_title and email into a first contact. Those three columns are now listed in `ignored_columns` in `app/models/outreach_lead.rb`, which says they get "dropped in a later release."
- **`OutreachLead`** (`app/models/outreach_lead.rb`) holds `STATUSES` (to_call, voicemail, follow_up, meeting, bid_list, not_a_fit), `STATUS_TONES` and `FIELDS`. The `call_order` scope puts ranked leads first and the unranked "bench" after them. It also has phone helpers (`dial_digits`).
- **Routes** (`config/routes.rb`): `GET /admin/outreach/news`, plus `resources :outreach_leads, path: "outreach"` with nested notes, people (contacts) and news. The URLs use numeric ids.
- **Controllers:** `Admin::OutreachLeadsController` (index, show, new, create, edit, update) and `Admin::OutreachNewsController#index` (one feed of every lead's news, newest first). Notes, contacts and news items each have a small create or destroy controller.
- **Views:** `app/views/admin/outreach_leads/_tabs.html.erb` draws the Clients and News tabs. The index uses `studio/page_header` and `Studio::BadgeComponent`.
- **Other CW records:**
  - `Lead` (`app/models/lead.rb`) is a proposal request from the public form. It opens a Prospect `Project` (`Shop::Prospect`, `project_slug`).
  - `Client` (`app/models/client.rb`) is a QuickBooks Time jobcode. A `prospect` boolean marks a provisional client (`db/migrate/20261204010200_add_prospect_to_clients.rb`).
  - `ClientContact` holds a client's key people (name, title, email, phone, address, notes, primary, billing, position).
  - Outreach comes before all three: it covers a company we call before it asks for anything.
- **Engine version:** CW pins `studio-engine "~> 0.130"` (`Gemfile`) and runs 0.146.0.

### Hub (`/Users/alex/projects/mcritchie-studio`)

- **`News`** (`app/models/news.rb`, `db/schema.rb`) is a sports pipeline. Its stages run new → reviewed → processed → refined → concluded → archived. It has foreign keys from person and team slugs to `people` and `teams`.
  - `News::Intake` pulls one X account (AdamSchefter) with `X_BEARER_TOKEN`.
  - `News::ReviewAgent`, `RefineAgent` and `ConcludeAgent` call `claude-haiku-4-5-20251001` with sports prompts.
  - No job schedules them, and they use no RSS.
  - **Do not reuse this table.** Its columns, stages and foreign keys are all sports-specific.
- **`Person`** (`app/models/person.rb`) is the hub's athlete and celebrity graph. **`Fact`** (`app/models/fact.rb`) holds encrypted facts about a person, company or app. Neither is a CRM contact, so prospects stay in the apps.
- **Other hub models:** `Contact` is a mailing-list subscriber and `StackClient` is a McRitchie Studio customer's stack. Neither is relevant here.
- **How the hub talks to apps today.** The pattern is pull, not push:
  - `DailyAppReport::Fetcher` (`app/services/daily_app_report/fetcher.rb`) sends `GET <production_url>/_studio/health_report` with `Authorization: Bearer <token>`. Short reasons cover failures ("HTTP 401 token mismatch", "timeout").
  - The token lives in `ENV["HEALTH_TOKEN_<SLUG>"]` (`app/services/daily_app_report.rb`).
  - The job is scheduled in `config/recurring.yml` at 07:00 America/Denver.
  - The hub has no push API to apps today. This design adds the first one, and it copies the pull's auth shape.
- **App registry:** `config/apps.yml` (commercial-welding, production_url `https://commercialwelding.llc`) and its colorado-commercial-cooling entry (production_url `https://cocommercialcooling.com`, with a QA copy).

### studio-engine 0.146.0 (repo `studio-engine`; the version CW runs)

- **Server-to-server endpoint pattern:** `Studio::HealthReportsController < ActionController::API` (`app/controllers/studio/health_reports_controller.rb`).
  - It is off by default: with no token it answers 404.
  - A wrong bearer token gets 401, checked in constant time.
  - It runs none of the host's before_actions.
  - The route is drawn in `lib/studio.rb`.
- **Opt-in admin surfaces:** `Studio.draw_admin_survey_routes`, `draw_knowledge_routes` and similar flags (`lib/studio.rb`). Each defaults to off "so no app grows an admin page it never asked for."
- **Configuration:** host config comes through `Studio.configure` (`lib/studio.rb`) using `mattr_accessor`. CW's file is `config/initializers/studio.rb`.
- **Models:** engine models are `Studio::*` with an explicit `self.table_name = "studio_*"` (e.g. `app/models/studio/survey_response.rb`). `Studio::Enumeral` is a shared DB-backed list of labelled values. `Studio::ModelPage` is a registry the host opts into.
- **Migrations:** they ship in `db/migrate` and the host copies them with `bin/rails studio_engine:install:migrations` (CW files end `.studio_engine.rb`). The engine already has "ensure" migrations (`20261006120001_ensure_error_logs_table.rb`) that create a table only when it is missing. That pattern lets CW create the tables first and the engine adopt them later.
- **Slugs:** engine tables carry a filled, unique slug (`20261108160000_require_slugs_on_engine_tables.rb`).
- **Shared UI:** `studio/_page_header` (tabs, crumbs, meta), `Studio::TableComponent`, `BadgeComponent`, `EmptyStateComponent`, `ButtonComponent`.

### Rules

- `docs/agents/modules/testing.md` applies: a model or migration test for every copy step, and a Playwright check for each touched admin page.
- A deprecated alias, local, partial, column or table has no minimum life. Remove it when no caller is left in any consuming app's `accepted` branch and CI is green, with no waiting period; the ledger row's `expires_on` is the deadline that forces the cleanup (Alex McRitchie's ruling, 2027-01-02, replacing the 14-day / 2-release minimum of 2026-11-06; the rule is written in `config/deprecations.yml`). This design first applied the old 14-day / 2-release window to columns and tables; that window is no longer required. Decision 11 records the change.

---

## 2. The engine CRM models

**Namespace.** The engine classes are `Studio::Prospecting::*` and the tables are `studio_prospect_*`. CW names its classes `Prospecting::*` but creates the final table names now, so extraction moves code and no data (section 5).

**How a client is modelled ("Company or Company + Person").**
- A client is always an **organization**.
- "Company + Person" means the organization has one or more **people**. The first person by position is "who to ask for."
- A one-person business is still an organization, named after the business.
- Interactions and news items belong to the organization. They may also name a person (`person_id`, optional).

### `studio_prospect_organizations` (`Studio::Prospecting::Organization`)

| Field | Type | Notes |
|---|---|---|
| id | bigint | |
| slug | string, not null, unique | From the name; a clash takes `-<id>` (engine slug standard) |
| name | string(160), not null | Unique, case-insensitive (was `company`) |
| website | string | Used for news matching (domain) |
| domain | string, indexed | Taken from the website and normalized; the hub matches on it |
| phone | string | The main line |
| location | string | |
| segment | string, indexed | **App-owned.** Checked against `prospecting_segments` when the app sets them |
| status | string, not null, indexed | **App-owned.** Checked against the `prospecting_statuses` keys |
| rank | integer, null = bench | Orders the call list |
| next_step | string | |
| next_step_on | date | |
| pitch | jsonb, not null, default `{}` | **App-owned.** Keys come from `prospecting_pitch_fields`. CW uses hook, angle and opener |
| sources | text | One URL per line, as today |
| client_ref | string | **App-owned link.** The host's client key once the company wins work (CW: `Client#slug`) |
| converted_at | datetime | When it became a client |
| created_at, updated_at | datetime | |

Associations:
- `has_many :people` (by position), `has_many :interactions` (newest first) and `has_many :news_items` (newest first).
- Deleting an organization deletes its people, interactions and news items.

Scopes: `call_order`, `with_status`.

### `studio_prospect_people` (`Studio::Prospecting::Person`)

| Field | Type | Notes |
|---|---|---|
| id, slug | bigint; string unique | slug is `<org-slug>-<name>` |
| organization_id | bigint, not null, FK, on_delete cascade | |
| name | string(120), not null | |
| title | string(240) | |
| phone | string | Direct line |
| email | string | Downcased; must be an email address |
| link | string | A web address (LinkedIn) |
| note | string(240) | How we know them |
| position | integer, not null, default 0 | The first one is who to ask for |
| timestamps | | |

### `studio_prospect_interactions` (`Studio::Prospecting::Interaction`)

This is the call log, and an interaction is never edited (same rule as `OutreachNote`).

| Field | Type | Notes |
|---|---|---|
| id, slug | | `interaction-<hex>` |
| organization_id | bigint, not null, FK cascade | |
| person_id | bigint, FK nullify | Optional: who we talked to |
| kind | string, not null, default `note` | **App-owned list**, defaulting to note, call, voicemail, email, meeting |
| body | text(5000), not null | |
| author | string | Display name, as today |
| author_user_id | bigint | Optional; set when signed in |
| occurred_at | datetime, not null | Defaults to created_at; can be backdated |
| timestamps | | |

### `studio_prospect_news_items` (`Studio::Prospecting::NewsItem`)

| Field | Type | Notes |
|---|---|---|
| id, slug | | `news-<hex>` |
| organization_id | bigint, FK cascade, **nullable** | Null means unmatched news. It shows on the News tab with an "Add as client" action |
| person_id | bigint, FK nullify | Optional |
| published_on | date, not null | CW name |
| headline | string(300), not null | CW name |
| url | string | CW name; re-checked when shown (`link`) |
| source | string(300) | CW name (publication) |
| summary | text | CW name |
| origin | string, not null, default `manual` | `manual` or `hub` |
| external_id | string, unique (partial, not null) | Hub provenance and the idempotency key |
| score | integer 0-100 | The hub's fit-to-ideal-customer score |
| score_reason | string(300) | One line on why |
| subject_name | string | The company name as the hub saw it (for matching) |
| subject_domain | string | |
| fetched_at | datetime | When the hub fetched it |
| dismissed_at | datetime | An admin hid it from the feed |
| timestamps | | |

Indexes: (organization_id, published_on), (published_on), (score) and unique external_id.

### App-owned extension points (summary)

| What | Where it is stored | Who defines it |
|---|---|---|
| Statuses (key, label, tone) | `organizations.status` | Host config |
| Segments | `organizations.segment` | Host config. With no list, it is free text |
| Pitch fields | `organizations.pitch` jsonb | Host config |
| Interaction kinds | `interactions.kind` | Host config |
| Link to the app's client | `client_ref` | A host callback |

---

## 3. Engine pages and host configuration

**Routes.** The routes are opt-in, like surveys and knowledge, and the path is configurable. CW keeps `/admin/outreach`, so its URLs do not change.

| Route | Page |
|---|---|
| `GET  <path>` | Clients tab: the list in call order, status filter badges, columns Rank, Company, Person, Status, Recent news, Last note |
| `GET  <path>/news` (drawn before `/:slug`; `news` and `new` are reserved slugs) | News tab: every item newest first, with company badge, score badge and source. Filters: matched, unmatched, dismissed, min score |
| `GET  <path>/new`, `POST <path>`, `GET <path>/:slug/edit`, `PATCH <path>/:slug` | Organization form |
| `GET  <path>/:slug` | Organization page: status card, people, call log, news, pitch fields |
| `POST <path>/:slug/interactions` | Add a call-log entry |
| `POST/DELETE <path>/:slug/people[/:id]` | Add or remove a person |
| `POST/DELETE <path>/:slug/news[/:id]` | Add or remove a news item by hand |
| `PATCH <path>/news/:id` | Dismiss, or attach to an organization |
| `POST <path>/:slug/convert` | "Make client". Drawn only when `prospecting_convert` is set |
| `POST /_studio/prospect_news` | The hub push (section 4) |
| `GET  /_studio/prospect_profile` | The app's ideal customer profile for the hub (section 4) |

**Controllers and views.**
- The admin controllers inherit the host `ApplicationController` and call `require_admin`, as `AdminSurveysController` does.
- The two `_studio/` controllers inherit `ActionController::API`, as `HealthReportsController` does.
- The views use `studio/page_header` (tabs: Clients (n), News (n)), `Studio::TableComponent`, `BadgeComponent` (status tone, score tone) and `EmptyStateComponent`.
- The host can override any view with a file at the same path in its own `app/views/studio/prospecting/`.

**Host configuration (CW's file):**

```ruby
Studio.configure do |config|
  config.draw_prospecting_routes = true
  config.prospecting_path        = "admin/outreach"
  config.prospecting_title       = "Outreach"
  config.prospecting_statuses = {
    "to_call"   => { label: "To call",        tone: nil },
    "voicemail" => { label: "Left voicemail", tone: "warning" },
    "follow_up" => { label: "Follow up",      tone: "primary" },
    "meeting"   => { label: "Meeting set",    tone: "success" },
    "bid_list"  => { label: "On bid list",    tone: "success" },
    "not_a_fit" => { label: "Not a fit",      tone: "muted" }
  }                                        # the first key is the default
  config.prospecting_segments     = nil    # nil = free text; or an array
  config.prospecting_pitch_fields = [
    { key: "hook",   label: "Why now",      type: :text },
    { key: "angle",  label: "Pipe work",    type: :text },
    { key: "opener", label: "Opening line", type: :text }
  ]
  config.prospecting_interaction_kinds = %w[note call voicemail email meeting]
  config.prospecting_icp     = Rails.root.join("config/prospecting_icp.md")  # sent to the hub
  config.prospecting_convert = ->(org, user) { Outreach::Convert.call(org, user) }  # returns a URL
end
```

**Statuses live in config, not in `Studio::Enumeral`.** They gate validation and tones, so they belong in reviewed code. Enumeral stays an option if Alex later wants to edit them in the UI.

---

## 4. The hub news worker

**Where it lives.** It lives in the hub as a new `ProspectNews` module. It does not touch `News` (the sports pipeline).

### Hub tables (hub only, not the engine)

- **`prospect_feed_items`** holds one row per unique article: slug, url, url_key (sha256 of the canonical URL, unique), headline, source, published_at, excerpt, summary, summarized_at and fetched_at.
- **`prospect_feed_deliveries`** holds one row per (item, app): app_slug, score, score_reason, segment, subject_name, subject_domain, state (`scored`, `skipped`, `pushed`, `failed`), attempts, pushed_at and last_error. It is unique on (prospect_feed_item_id, app_slug).
- Both tables are pruned after 60 days.

### Sources per app (`config/prospect_news.yml`)

```yaml
commercial-welding:
  enabled: true
  min_score: 60          # push threshold
  daily_llm_calls: 150   # cost guard, per app
  feeds:                 # RSS / Atom
    - name: BizWest
      url: https://bizwest.com/feed/
  queries:               # Google News RSS search, region US:en
    - '"Colorado" brewery expansion'
    - '"Denver" manufacturing plant construction'
  watch_list: profile    # also query each organization name from the app's profile
```

**The split.** The hub owns sources, because fetching is its job. The app owns who it wants: the hub reads `GET /_studio/prospect_profile` (same tooling session), which returns:
- `icp` (markdown text),
- `segments`,
- and `organizations: [{slug, name, domain}]` for matching and watch-list queries.

### Pipeline (jobs)

1. **`ProspectNews::FetchJob`** runs from recurring.yml at `30 5,12 * * * America/Denver`.
   - For each enabled app it reads the profile, fetches feeds and queries, and takes items from the last 7 days.
   - It canonicalizes the URL: lowercase host, strip `utm_*`/`fbclid`/fragment, follow one Google News redirect.
   - It upserts `prospect_feed_items` on url_key.
   - Then it enqueues ProcessJob.
   - A feed timeout or a bad feed rescues into `ErrorLog` (the error alerts fire) and the run goes on to the next feed.
2. **Dedupe** happens in two steps:
   - first by url_key;
   - then by headline: a normalized headline (lowercase, no punctuation, stop words dropped) that matches 0.8 or more by Jaccard against an item from the past 72 hours folds into it. That catches syndicated copies.
   - It never re-scores an item the app already has.
3. **`ProspectNews::ProcessJob`** does three things:
   - **Prefilter, no model call.** It keeps an item that names a watch-list organization or domain, or that matches a query or segment keyword. Everything else gets a `skipped` delivery.
   - **Summarize** once per item with the current Haiku (`claude-haiku-5-5`). Card 5 adds its pricing row to `lib/usage_pricing.rb`, which prices only `claude-haiku-4-5` today: an unpriced model id meters as $0. That gives 1-2 sentences, which go in `summary`.
   - **Score** once per (item, app) with Haiku. The input is the app's ICP plus the summary. The output is JSON `{score, reason, segment, subject_name, subject_domain}`.
   - **Matching** happens in code: domain first, then a case-insensitive name match against the profile's organizations.
   - A model error, a bad JSON answer or a cost-cap stop rescues into `ErrorLog` with the item and app, and leaves the delivery `unscored` for the next run.
4. **`ProspectNews::PushJob`** runs per app after processing.
   - It takes every `scored` delivery with score ≥ min_score and sends batches of up to 50.
   - On a failure it retries 3 times with backoff (`retry_on`).
   - After that it marks the deliveries `failed` and writes an `ErrorLog`.

**Cost guard.**
- Each app has a `daily_llm_calls` limit, counted from deliveries and summaries created today.
- A global `PROSPECT_NEWS_DAILY_LLM_CALLS` (default 300) caps all apps together.
- When a limit is hit, the job stops calling the model, leaves the rest `unscored` for the next run, and logs once.
- The prefilter keeps most items away from the model.
- One run per app per day posts a count line to the hub log: fetched, deduped, scored, pushed.

### The push API

`POST <app production_url>/_studio/prospect_news`

**Auth.**
- The caller sends a tooling session, not a static token; the app checks it with studio-engine's `Studio::RequiresToolSession`. The rule and the refusal codes: [`tool-root-key`](../agents/steffon/sops/tool-root-key.md).
- Register the tool and its scope in `config/tools.yml` first.

**Headers:** `Content-Type: application/json` and `Idempotency-Key: <batch_id>`.

**Payload:**

```json
{
  "batch_id": "pn-commercial-welding-2026-12-06T05:30-01",
  "app": "commercial-welding",
  "items": [
    {
      "external_id": "hub:pfi-3f9a2c1b7e",
      "published_on": "2026-12-04",
      "headline": "Odell Brewing breaks ground on Fort Collins cellar expansion",
      "url": "https://bizwest.com/2026/12/04/odell-expansion/",
      "source": "BizWest",
      "summary": "Odell adds a 40,000 sq ft cellar with new glycol lines, opening Q3 2027.",
      "score": 82,
      "score_reason": "New process piping in a Colorado brewery, our top segment.",
      "segment": "Brewery",
      "subject_name": "Odell Brewing Company",
      "subject_domain": "odellbrewing.com",
      "organization_slug": "odell-brewing",
      "fetched_at": "2026-12-06T12:31:04Z"
    }
  ]
}
```

**Idempotency.**
- `external_id` is the key. It is `hub:<item slug>`, stable per article and the same for every app.
- The app inserts only. If a row with that external_id exists, it reports `duplicate` and changes nothing, so admin edits and dismissals survive a re-push.
- `Idempotency-Key` is for logs only. Safety comes from the unique index.

**Response (200):**

```json
{ "accepted": ["hub:pfi-3f9a2c1b7e"], "duplicate": [], "rejected": [{"external_id": "...", "error": "headline can't be blank"}] }
```

The hub marks accepted and duplicate items `pushed` and rejected items `failed`, with the reason.

**What the app does on receipt.**
1. It checks the session, then caps the batch at 100 items (larger gives 413).
2. For each item it finds the organization by `organization_slug`, then by `subject_domain`, then by name. No match leaves `organization_id` null.
3. It creates a `NewsItem` with `origin: "hub"`, touching the organization so the list's Recent news column updates.
4. It does not change status, rank or pitch. The hub only informs; a person decides.
5. The News tab then shows the item. An unmatched item has "Add as client", which pre-fills the form from subject_name and subject_domain.

---

## 5. CW migration path (outreach_* → studio_prospect_*)

Each step is one card, done in order. Each ships through the normal release flow.

**Step 1. Drop the ignored lead columns.**
- Do this only after `20261206020000` is in production and verified.
- A migration removes `person_name`, `person_title` and `email` from `outreach_leads`, and the line in `ignored_columns` goes away.
- Before the drop, check in production that every non-null person_name has a matching contact.
- The ignore has served as the deprecation. The 14-day / 2-release wait is no longer required (decision 11). The card still waits for the release after the contacts release: a column stays in `ignored_columns` for one release before the drop, for deploy safety (`docs/agents/system/coding-standards.md`).

**Step 2. Create the final tables and copy the data, in one migration.**
- Create the four `studio_prospect_*` tables exactly as in section 2.
- Copy with migration-local record classes (the pattern the existing outreach migrations use):
  - `outreach_leads` → organizations, **keeping the ids**. Name comes from company; slug is built from the name; hook, angle and opener move into `pitch`. Then reset the id sequence.
  - `outreach_contacts` → people, with position set from created_at order.
  - `outreach_notes` → interactions (`kind: "note"`, `occurred_at: created_at`).
  - `outreach_news_items` → news_items (`origin: "manual"`).
- The migration ends with a count check per table and raises when the counts do not match.
- Down drops the new tables, and the old tables are untouched.
- A test runs the copy against fixtures.

**Step 3. Add the `Prospecting::*` models and move the pages to the new tables.**
- Add CW models with `table_name` set, the config shape from section 3 as CW constants, and the controllers and views rewritten against them.
- The paths stay `/admin/outreach`, but member URLs change from id to slug.
- **Redirects:** `GET /admin/outreach/:id` with an all-digits id gives a 301 to `/admin/outreach/<slug>`. That works because the ids were kept.
- Old tables become read-only. The old models stay, marked `readonly?` true. Nothing writes them.

**Step 4. Dual-read window.** The 14-day / 2-release minimum that first set its length is no longer required (decision 11). The window stays as this design's backup; keep it short, as the rollback note below says.
- Every write goes to the new tables. The old tables stay as a backup.
- A daily check compares counts and lists organizations created in the new tables, so drift is visible.
- If Alex finds a problem in the window, rolling back means redeploying the release before Step 3. The old tables still hold the data from before the switch. Anything written during the window has to be copied back by hand, so keep the window short.

**Step 5. Add the hub push endpoint and profile endpoint to CW.**
- Add `/_studio/prospect_news` and `/_studio/prospect_profile` to CW (section 4), each guarded by a tooling session.

**Step 6. Drop the old tables and models.**
- Wait until the window from Step 4 ends.
- Drop `outreach_news_items`, `outreach_contacts`, `outreach_notes` and `outreach_leads`, and delete the old models and seed-only YAML references.
- Keep the id → slug redirect permanently. It is one route and costs nothing.

**Step 7 (later, when the second app needs it). Extract to the engine.**
- Move the CW `Prospecting::*` code into the engine as `Studio::Prospecting::*`, with the routes behind `draw_prospecting_routes`.
- The engine ships `ensure_studio_prospect_tables`, which creates each table only when it is missing (the `ensure_error_logs_table` pattern). CW installs it as a no-op.
- In the same PR, CW deletes its own classes, routes and views and moves its constants into `Studio.configure`.

**Linking outreach to Lead, Client and Project.**
- An organization that wins work gets "Make client". In CW, `Outreach::Convert`:
  - creates or finds a `Client` (with `prospect: true` until a project reaches Pursuing, matching `Shop::Prospect`),
  - copies the organization's people into `ClientContact`,
  - and sets `client_ref` and `converted_at`.
- A public `Lead` whose company or email domain matches an organization shows as a link on the organization page. That match is CW-only; the engine needs nothing for it.

---

## 6. Task breakdown and open questions

### Cards

| # | Title | Repo | Shape |
|---|---|---|---|
| 1 | `outreach-drop-person-columns` | commercial-welding | One migration plus a model line. Waits for the contacts release in production |
| 2 | `prospect-tables-and-copy` | commercial-welding | Create the 4 tables and copy the data with a count check and a test |
| 3 | `prospect-models-and-pages` | commercial-welding | Models, controllers and views on the new tables, slug URLs, 301 from ids, old models read-only, Playwright for both tabs |
| 4 | `prospect-push-endpoint` | commercial-welding | `/_studio/prospect_news` and `/_studio/prospect_profile`, tooling-session guard, insert-only on external_id, request tests (refusal codes, duplicate, unmatched) |
| 5 | `prospect-news-worker` | mcritchie-studio | Hub tables, `config/prospect_news.yml`, Fetch, Process and Push jobs, recurring.yml entry, cost guard, the tool's row in `config/tools.yml` |
| 6 | `prospect-news-unmatched-flow` | commercial-welding | News tab filters, dismiss, attach, and "Add as client" from an item |
| 7 | `outreach-convert-to-client` | commercial-welding | "Make client" → `Client` (prospect) plus contacts, `client_ref` |
| 8 | `outreach-drop-old-tables` | commercial-welding | After the Step 4 window: drop the outreach_* tables and models |
| 9 | `prospecting-engine-extraction` | studio-engine, then CW | Move the code to `Studio::Prospecting`, add the ensure migration and `draw_prospecting_routes`, release, and swap in CW. Starts when colorado-commercial-cooling asks |
| 10 | `cooling-prospecting-adopt` | colorado-commercial-cooling | Install migrations, config, ICP file, hub yml entry. Needs a production URL first |

Card 5 can run in parallel with cards 2-4. Card 4 must be in production before the hub's first push.

### Decisions (Alex McRitchie, 2026-12-05)

He read the four main questions and the recommended defaults in chat and did not change them, so they stand:

1. **Unmatched news shows on the News tab**, filtered by default to "matched, score 60+". An unmatched item carries **Add as client**.
2. **News never changes a status.** News informs; a person decides.
3. **First CW sources:** BizWest and Google News searches for Colorado breweries, food plants, data centers and hospital expansions, plus each organization on the list. No paid feeds in v1.
4. **Cost cap:** 150 model calls a day for CW, 300 across all apps, with the prefilter in front of every call.

The remaining defaults stand until he says otherwise:

5. "Prospecting" in code; CW's page title stays "Outreach".
6. Push at 05:30 and 12:30 Denver, threshold 60.
7. A tooling session guards the write endpoint (ruled 2026-12-30), not a static token.
8. Slug URLs, with a permanent 301 from the old ids.
9. "Make client" makes a provisional `Client` only, never a project.
10. Statuses stay in code config; revisit `Studio::Enumeral` when a second app wants its own.
11. **The deprecation window for columns and tables** has no minimum life (Alex McRitchie's ruling, 2027-01-02, replacing the 14 days or 2 releases of 2026-11-06 that this design first extended from aliases and partials to data). A column or table goes when nothing reads it in CW's `accepted` branch and CI is green; the ledger row's `expires_on` forces the cleanup. A column still keeps its one-release `ignored_columns` wait for deploy safety (`docs/agents/system/coding-standards.md`), which this ruling does not change. It gates section 5 steps 1, 4 and 6.

**Build order.** Card 1 (`outreach-drop-person-columns`) is first, after the Clients/News release is live. The others are cut one at a time as each lands, so the board holds only the next card.

### Critical Files for Implementation
- `commercial-welding/app/models/outreach_lead.rb`
- `commercial-welding/db/migrate/20261206020000_create_outreach_contacts.rb` (PR #76)
- `commercial-welding/config/routes.rb`
- `mcritchie-studio/app/services/daily_app_report/fetcher.rb`
- `studio-engine/app/controllers/studio/health_reports_controller.rb`
