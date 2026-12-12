# Routes & Controllers

> **When to read this:** Adding a route, writing a new controller, debugging a write-action error log, or understanding the URL surface.

## HTML Routes

Every HTML route needs an admin unless `AdminWall::PUBLIC` in
`app/controllers/concerns/admin_wall.rb` lists it, and
`test/integration/admin_wall_test.rb` walks the route table to prove it. A controller
never spells its own `skip_before_action :require_authentication`.

`AdminWall::PUBLIC` has two sources and no third:

- **A page** becomes public in the navigation registry, `config/navigation.yml`: set
  its entry to `audience: public`. An entry is keyed by its route name and names the
  `controller#action` it serves; `test/models/navigation_test.rb` holds the two equal.
  A page with no entry is admin-only.
- **A public action that is not a site page** (a form post, a probe, a tracking pixel,
  an auth door) goes in `AdminWall::PUBLIC_ACTIONS`.

Either edit also needs the action added to `EXPECTED_PUBLIC` in
`test/integration/admin_wall_public_set_test.rb`, which pins the whole public set and
fails until the three agree.

### Adding a page to a nav

The link sidebar, `/links`, `/admin/basement` and the section sub-navs all read
`config/navigation.yml` (`app/models/navigation.rb`):

1. Add the page under `pages`, keyed by its route name, with `page`, `audience`,
   `label` and, for the sidebar, `emoji`, `hover_emoji`, `desc` and `icon` (a line icon's
   name from studio-engine's `Studio::Icons`).
2. Place it: add the key to a `sidebar` section, or add an item to a `sub_navs` entry
   (`only`, `except` and `hide_when_current` decide where it shows). A link that the
   sidebar need not carry goes in a `group: basement` section: it shows on
   `/admin/basement`, and never in the sidebar.
3. A sidebar page also needs a path stub in `test/helpers/link_tree_helper_test.rb`.

A section entry is a page key, or `{ page:, label: }` to show a shorter word in that
section only. The page keeps its own label in the sub-navs: the Admin section says
Dashboard, DevOps and Design, and the board's sub-navs say Admin dashboard and Deployments.

A view draws a sub-nav with `render "components/sub_nav", nav: :board_sections,
current: :epics`, where `current` is the registry key of the page being shown; the
link to that page carries `aria-current="page"`. `components/_page_header` draws the
sub-nav above the page's one `h1`. An entry shows when its page is public or the
viewer is an admin.
Public today: the landing, legal, about, Marketing Kit, packages, `/build` funnel, `/contact`,
`/schedule`, `/links`, unsubscribe and email-tracking pages, sign-in, the NFL pages,
and `/tasks/:slug/local_review`.

- `/` — Landing page (hero with Denver bg, about, get in touch with a compact chat with Alex beside the Google booking frame, contact)
- `/contact` — Public contact form and SMS opt-in page (`ContactSubmissionsController`). GET renders the form, three unticked consent boxes and the carrier disclosure; POST stores a `ContactSubmission` and emails alex@mcritchie.studio through the engine outbox. Bounded by `rate_limit` (5 per minute per IP) and a honeypot field. The app sends no SMS; the phone provider does. This URL is registered with the carrier, so do not move it.
- `/privacy` — Combined Privacy Policy and Messaging Terms and Conditions. Carriers read it during SMS registration; its sending number and consent wording must agree with `ContactSubmission`. Section 15, Google User Data (`#google-user-data`), is what Google's OAuth verification reviews: what each Google permission reads, the Limited Use statement, and how to disconnect. Section 16, QuickBooks Online (`#quickbooks-data`), is what Intuit's app review reads: our own companies only, read only, admins only, tokens encrypted, and no AI training.
- `/dashboard` — Dashboard (agents, task pipeline, activity feed)
- `/chat` — The public chat with Alex and the way people reach us: the engine's agent chat only (`ChatController#index`, `HubAgentChatsController`), with one quiet link to the SMS sign-up at `/contact`. The sidebar's Chat link and the footer's Contact link open it. The legacy `POST /chat` (session-only `Chat::AlexResponder`) is admin-only with no caller in the app.
- `/schedule` — public booking page (`ScheduleController#index`): the engine's `studio_booking_frame` showing the Google Calendar appointment schedule in `Studio.booking_url` (`config/initializers/studio.rb`), under this app's own title and copy. The footer, the About page and the Enterprise Book a call link here; with scripts on those links open the booking popup instead. The Builder, Pro and Team cards open a chat with Alex instead (`/chat`, or the engine's talk-to-agent modal on the page). The engine's own `/schedule` route (`config.draw_booking_routes`) stays off so this page keeps its words
- `/docs` — Agent docs viewer (read-only, markdown rendered)
- `/docs/*path` — Individual doc viewer
- `/agents` — Agent grid
- `/agents/:slug` — Agent detail (tasks, skills, activity)
- `/tasks` — Filterable task list with stage tabs
- `/tasks/new` — Create task (auth required)
- `/tasks/:slug` — Task detail with transition buttons. Includes a Sealed-bid sizing summary card and an "Edit →" link to the sizing sub-page.
- `/review_events` — Review process hub. Linked from the Submitted column's `docs` link on the deployments board; shows heavy/light swimlanes, top role owners, canonical moment order, and recent submitted/reviewed/assembled/shipped task drilldowns.
- `/tasks/:slug/review_events` — Read-only task review event timeline. Linked from reviewed/live-review cards on the task stage timeline. Groups reviewer check-ins into heavy/light swimlanes recorded by `POST /api/v1/tasks/:slug/review_events`, with per-step durations derived from the review intent and checkpoint timestamps.
- `/tasks/:slug/sizing` — Sealed-bid sizing sub-page (admin only). Form for `pm_size` / `po_size` / `dev_size` / `actual_size` + `requires_migration` toggle. See `docs/agents/system/sizing-rubric.md` and `exclusive-lanes.md`.
- `/news` — News pipeline Kanban board (6 columns: new→reviewed→processed→refined→concluded→archived). SortableJS drag-and-drop. Inline `newsBoard()` Alpine function. Column focus: click header to expand single column full-width (hides others, click again to unfocus).
- `/news/new` — Create news article (admin required)
- `/news/:slug` — News detail (two-column: content + sidebar with timeline). Shows green/red dots next to slug fields indicating whether Person/Team records exist.
- `/news/:slug/edit` — Edit news article (admin required). Two-column layout: form (2/3) + People Search sidebar (1/3) with live search, aliases display, team badges.
- `/news/workflow` — News pipeline documentation page (read-only)
- `/news/reorder` — POST reorder within column
- `/news/:slug/archive` — POST archive news item
- `/news/:slug/review` — POST AI-review (new→reviewed, admin-only)
- `/news/:slug/process_step` — POST auto-generate slugs + create Person/Team/Contract records (reviewed→processed, admin-only)
- `/news/:slug/refine` — POST AI-generate summary/feeling (processed→refined, admin-only)
- `/news/:slug/conclude` — POST AI-generate opinion/callback (refined→concluded, admin-only)
- `/news/:slug/create_content` — POST create Content idea from concluded News (admin-only)
- `/contents` — Content pipeline Kanban board (7 columns: idea→hook→script→assets→assembly→posted→reviewed). SortableJS drag-and-drop. Column focus same as News.
- `/contents/new` — Create content idea (admin required)
- `/contents/:slug` — Content detail (two-column: content + sidebar with timeline/actions)
- `/contents/:slug/edit` — Edit content (admin required)
- `/contents/reorder` — POST reorder within column
- `/contents/:slug/{hook,script,assets,assemble,post,review}_step` — POST manual stage transition actions (admin-only)
- `/contents/:slug/{script_agent,assets_agent,assemble_agent,finalize,metadata}_step` — POST AI agent actions (admin-only)
- `/contents/starter_post_x` — POST creates a starter_post_x Content from `/nfl-rosters` button (admin-only). `team_slug` required.
- `/contents/:slug/generate_lineup_assets` — POST captures lineup graphic + uploads PNG/MP4 to S3 + advances to assets stage (admin-only, starter_post_x only)
- `/contents/:slug/post_to_x` — POST programmatically posts the video to X via API (admin-only, starter_post_x only, requires X_API_KEY/SECRET/ACCESS_TOKEN/ACCESS_TOKEN_SECRET)

### Content Pipeline — TikTok workflows

Parallel surface to the X workflow above; entry points create TikTok-flavored Content drafts that flow through the AI agent pipeline.

- `/contents/starter_post_tiktok_offense` — POST creates a TikTok offense-breakdown starter post Content for a team (admin-only). `team_slug` required.
- `/contents/starter_post_tiktok_defense` — POST creates a TikTok defense-breakdown starter post Content for a team (admin-only). `team_slug` required.
- `/contents/:slug/script_agent_step` — POST AI-generate script from hook (hook → script).
- `/contents/:slug/assets_agent_step` — POST AI-generate scene assets from script (script → assets).
- `/contents/:slug/assemble_agent_step` — POST AI-assemble final video from assets (assets → assembly).
- `/contents/:slug/finalize_step` — POST add watermark + finalize the video; stays in `assembly` stage but marks finalized. (FFmpeg watermark step — pending buildpack.)
- `/contents/:slug/metadata_step` — POST AI-generate captions, hashtags, and music suggestions; updates `caption_variants`.
- `/contents/:slug/use_caption_variant` — POST select one caption variant from the generated set; writes to the `captions` field.
- `/contents/:slug/prep_for_tiktok` — POST prepare content for posting (generate caption variants); moves assets → ready-to-post.
- `/contents/:slug/post_to_tiktok` — POST programmatically post the assembled video to TikTok via API (admin-only; requires TikTok OAuth credentials).
- `/contents/:slug/studio_upload_to_tiktok` — POST open TikTok Studio in a browser with the pre-filled video + caption for manual posting (operator-driven fallback).
- `/contents/:slug/mark_posted` — POST record post URL + ID and move Content to `posted` stage. Accepts optional `platform` + `post_url` + `post_id` overrides.
- `/teams/:slug/lineup-graphic` — Public 1200×1500 social-asset render. JS reveals one random photo every 200ms. Used as the screencap target.
- `/nfl` — NFL hub index
- `/nfl-rosters` — Per-team headshot grid: O (12 offense) / D (12 defense) / S (4 special teams: K, P, LS, top returner by `return_grade_pff`) / C (4 coaches: HC, OC, DC, STC). Hover to enlarge image (1.6× → 2.8× scale, with name label below) and swap `src` from 100w to 400w cached variant. Team header links to `/teams/:slug/depth-chart`. Eager-loads `image_caches` via `Roster#pick_starters`. Coaches load via `@coaches_by_team` preload (no headshots → initials circle). Each team header has 3 action buttons: **🆚 Week 1** (links to that team's week-1 game on `/games/:year/week/1/:slug`), **👀 Preview** (opens lineup graphic page in new tab), **🐦 New X Post** (creates a Starter Post X Content draft). Week 1 games are preloaded once in `NflController#rosters` as `@week1_games_by_team`.
- `/nfl-team-grades/:team_slug` — Per-team starting 12-O + 12-D list with proprietary Pass/Run letter-grade badges (A/B/C/D) per starter. Hero gradient from team colors. Bills linked from NFL hub as the example.
- `/teams/:slug/depth-chart` — Manage a team's full DepthChart. Positions grouped by side (offense/defense/special teams). Drag-handle reorders depth within a position via SortableJS; lock toggle (🔓/🔒) per entry — locked rows are skipped by seed re-rank and ESPN scraper. JS in `app/javascript/depth_chart.js` (importmap-pinned). Endpoints: `POST /teams/:slug/depth-chart/reorder` and `POST /depth_chart_entries/:id/toggle_lock`.
- `/nfl-quarterback-rankings`, `/nfl-offensive-line-rankings`, `/nfl-receiving-rankings`, `/nfl-rushing-rankings`, `/nfl-defense-rankings`, `/nfl-pass-rush-rankings`, `/nfl-coverage-rankings` — Position ranking pages (sortable, searchable)
- `/nfl-pass-first-rankings` — Coach pass-first/pass-heavy rankings
- `/nfl-team-rankings/:id` — Team unit rankings (offense + defense breakdown)
- `/nfl-player-impact/:player_id/to/:team_id` — Player impact simulator (lineup comparison + ranking deltas)
- `/nfl-player-impact/:player_id/to/:team_id/confirm` — POST confirm draft pick (admin-only). Creates/converts contract to `draft_pick`, expires college contracts, recomputes rankings, creates News at refined stage. Checkbox: bench_rookie skips ranking recompute.
- `/nfl-prospects` — Draft prospects (2025 draft_pick / 2026 mock_pick, sortable)
- `/nfl-coaches` — NFL coaches list (sortable, searchable)
- `/nfl-contracts` — Contract index
- `/people` — Card grid of all Person records with sport filter + JS search. Each card shows Athlete headshot (400w cached variant via `Athlete#headshot_url`) or initials fallback if no cached image. Eager-loads `athlete_profile: :image_caches`.
- `/people/search` — GET JSON people search (ILIKE on first_name, last_name, slug, aliases). Used by News edit sidebar.
- `/people/duplicates` — GET admin UI listing detected duplicate Person groups (Levenshtein distance scoring).
- `/people/merge` — GET render the person-merge form (pick keep/merge slugs). `POST /people/merge` → `PeopleController#merge_execute` consolidates contracts, roster spots, coaches, and athlete grades from source → keep person, then deletes source.
- `/usages` — Usage table
- `/admin/basement` — Admin-only page of links kept off the sidebar: the Site, Clients, Email, Ops, Directory, Data and Pipelines pages today (`group: basement` in `config/navigation.yml`).
- `/admin/links` — Redirects an admin to `/admin/basement`, so a bookmark still works. A non-admin is refused as on any admin page. Pages in no section (`/dashboard`, `/applications`, `/agents`, `/tasks`) are not in the Basement; the admin dashboard links the last three.
- `/admin/dashboard` — Admin dashboard with quick links, a users table, and a request-log table backed by `error_logs`.
- `/admin/upgrade_proposals` — Alex's upgrade proposals waiting for the owner (`Admin::UpgradeProposalsController`, `AgentProposals::Upgrade`). Approve sets the tier on an app the person owns, else records the yes; Decline drops it. Either way Alex says so in the visitor's chat thread. Nothing charges anyone. In the Basement's Ops section. Detail: `docs/agents/system/agent-message-loop.md`, "Packages and upgrade proposals".
- `/admin/ai_builder_multiple` — Admin dashboard for latest AI Builder Multiple index weeks, cohort coverage, the latest 9 Saturday-Friday UTC weekly commit cache ranges by tracked builder, builder weekly commit pace metrics, and CSV export paths. `/admin/ai_builder_multiple.json` returns the same latest index data and commit log ranges as JSON. Includes a caveat that this is public GitHub builder activity, not a true productivity measure.
- `/admin/ai_builder_multiple/commit_history` — Full five-year AI Builder Multiple commit cache table using the same builder/range table format as the dashboard commit log.
- `/admin/theme` — Engine route with no sidebar link. The theme editor's home is the Theme section of `/admin/style`.
- `/error_logs` — Error log index (search with ILIKE, Esc to clear, 500ms loading animation)
- `/error_logs/:slug` — Error log detail (backtrace, target/parent with copy-to-clipboard console commands, JSON)
- `/signin` — canonical create-or-login auth page
- `/login`, `/signup` — legacy GET redirects to `/signin`; engine keeps compatibility helpers and POST actions
- `/magic_link`, `/magic_link/:token` — request, confirm, and consume passwordless sign-in links
- `/logout` — End session

## JSON API (`/api/v1/`)

- `GET/POST /api/v1/tasks` — List/create tasks
- `GET/PATCH /api/v1/tasks/:slug` — Read/update task, including `stage`
- `POST /api/v1/tasks/:slug/intent` — Record an intended next stage or reviewer assignment
- `POST /api/v1/tasks/:slug/review_events` — Record an idempotent primary/light reviewer check-in checkpoint. The UI displays `primary` as the heavy swimlane. Canonical moments are primary: `started context diff tests risk findings completed failed`; light: `started context diff smoke handoff completed failed`.
- `POST /api/v1/release_notes` — Format and send canonical Discord Release Notes for deployed task slugs
- `POST /api/v1/agent_chat/messages` — A satellite app's visitor message to an agent (`soul`, `text`, `person`, `ip`); the app's own bearer credential (`AppCredential`), not an agent session. `429` at a cap (held rows count) stores nothing. See `docs/agents/system/agent-message-loop.md`, "Satellite chat"
- `GET /api/v1/agent_chat/turns` — The visitor's (person, soul) thread as turns (status `pending`, `typing`, `answered`, `held` or `failed`), `after` a message id, `limit` ≤ 50, and whether an answer is pending
- `GET/PATCH /api/v1/agents/:slug` — Read/update agent
- `GET/POST /api/v1/activities` — List/create activities
- `GET/POST /api/v1/usages` — List/create usage records

## New Controller Checklist

1. Identify write actions (create, update, destroy, state transitions)
2. Wrap each with `rescue_and_log(target:, parent:)` + bang methods inside
3. Add outer `rescue StandardError => e` for response control
4. Ensure model has `to_param` returning `slug` if it appears in URLs
5. Read-only actions are covered by Layer 1 automatically

## Error Handling

Every write action MUST use `rescue_and_log` with target/parent context.

- **Layer 1 (automatic)**: `rescue_from StandardError` via `Studio::ErrorHandling` concern (included in `ApplicationController`) and `Api::V1::BaseController`. Logs via `create_error_log(exception)` (no context). `RecordNotFound` → 404, no logging. Re-raises in dev/test.
- **Layer 2 (required for writes)**: `rescue_and_log(target:, parent:)` wraps write actions. Logs via `create_error_log`, attaches target/parent via ActiveRecord setters. Sets `@_error_logged` flag. Pair with outer `rescue StandardError => e`.
- **Central method**: `create_error_log(exception)` → `ErrorLog.capture!(exception)` → returns record for context attachment
- **Auth + error log controllers**: Provided by studio engine. Do not recreate locally.
- API: `RecordNotFound` → 404 (no log), `RecordInvalid` → 422 (logged via `create_error_log`), `StandardError` → 500 (logged)
- HTML NewsController: all write actions (create, update, destroy, archive, reorder, review, process_step, refine, conclude, create_content) wrapped with `target: @news`
- HTML ContentsController: all write actions (create, update, destroy, reorder, hook_step, script_step, assets_step, assemble_step, post_step, review_step) wrapped with `target: @content`
- HTML TasksController: all 8 write actions wrapped with `target: @task`
- HTML SizingsController: `update` wrapped with `target: @task` (nested under tasks at `/tasks/:slug/sizing`)
- API TasksController: all 8 write actions wrapped with `target: task`
- API AgentsController#update, ActivitiesController#create, UsagesController#create: all wrapped
- RankingsController#confirm_draft_pick: wrapped with `target: contract`
- RegistrationsController#create: wrapped with `target: @user`
- ChatController#create: uses `create_error_log(e)` directly (no ActiveRecord target — API-only action)
