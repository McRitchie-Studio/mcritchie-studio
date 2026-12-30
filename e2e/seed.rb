# Seed test database for Playwright smoke tests.
# Run with: RAILS_ENV=test bin/rails runner e2e/seed.rb
#
# Idempotent — clears and recreates all test data.

puts "Seeding test database for Playwright..."

# Clear the previous run. The slug columns carry foreign keys, and this list does
# not clear every child table, so a re-seed over a used database runs it with the
# checks off; CI seeds a freshly prepared database, where nothing dangles either way.
ActiveRecord::Base.connection.disable_referential_integrity do
  EmailImageBrief.delete_all # e2e/email_images.spec.js opens its brief through the form
  Artifact.where(kind: "email_header").delete_all # header candidates; no artifact_subjects rows
  EmailBrandReference.delete_all # e2e/email_brand_kits.spec.js uploads one through the kit page
  Content.delete_all # references News (source_news_slug) + Team — clear before both
  News.delete_all
  ActionGrade.delete_all # FK child of atomic_actions — clear before the parent
  AgentAction.delete_all
  AgentActivity.delete_all # narrated spans; actions nullify their FK on delete
  Activity.delete_all
  SkillAssignment.delete_all
  AgentSetup.delete_all # the Pending agents column (e2e/agents_pending_column.spec.js); steps cascade
  Task.delete_all
  Skill.delete_all
  Agent.delete_all
  Usage.delete_all
  ErrorLog.delete_all
  AppRequest.delete_all # /build requests reference their user — clear before it
  DreamApproval.delete_all # e2e/dream_approve.spec.js approves the fixture bank's proposed dream
  ContactSubmission.delete_all # /contact submissions; read-only rows, so delete_all (no callbacks)
  User.delete_all
  CoachRanking.delete_all
  Coach.delete_all
  Team.delete_all
  Person.delete_all
  GateRun.delete_all # slug-keyed, no FK — delete_all wipes above skip callbacks, so stale runs would otherwise survive reseeds and inflate attempt counts
  GithubWorkflowRun.delete_all # cached Actions runs for the /deployments panel — reseeded below
  CiCheckJob.delete_all # per-check LIVE CI progress rows (workflow_job) — reseeded below
  Release.delete_all
  SessionMascot.delete_all
  Pokemon.delete_all
  StackClient.delete_all
  CredentialRecord.delete_all # records restrict their vault's delete — clear before it
  CredentialVault.delete_all
  WorkspaceAccount.where(domain: "mcritchie.studio").delete_all
end

# Admin user
admin = User.create!(
  name: "Alex Test",
  email: "alex@test.com",
  role: "admin"
)

# Accounts that have never told us their name — the exact state the first-name
# onboarding step exists to resolve. Deliberately NOT the admin above: User
# derives first_name from name (set_name_parts), so every named account already
# has one and is never asked.
#
# ONE PER SPEC, and that is not redundancy. Answering the ask MUTATES the account
# (that is the whole point), and this seed runs once at webServer boot — so two
# specs sharing an account means whichever runs second finds a user who no longer
# owes a name and waits forever for a modal that will never open. Each spec that
# consumes the ask gets its own.
User.create!(email: "newcomer@test.com", role: "viewer")
User.create!(email: "newcomer-skip@test.com", role: "viewer")
User.create!(email: "newcomer-turbo@test.com", role: "viewer")
User.create!(email: "newcomer-back@test.com", role: "viewer")
User.create!(email: "newcomer-move@test.com", role: "viewer")

# Agents
alex = Agent.create!(
  name: "Alex",
  slug: "alex",
  status: "active",
  agent_type: "worker",
  title: "Head of Sales and Marketing",
  description: "The client-facing persona: faces clients on /build and launches their builds.",
  avatar: "/agents/alex-4485.webp"
)
# Mason holds the orchestrator seat (and the learning heartbeat's grader key) since
# 2026-10-25; the demo rows below that orchestrate are his.
Agent.create!(name: "Mason", slug: "mason", status: "active", agent_type: "orchestrator", title: "COO",
              description: "Coordinates all agents and manages task assignment.")

mack = Agent.create!(
  name: "Mack",
  slug: "mack",
  status: "active",
  agent_type: "worker",
  title: "CFO",
  description: "Keeps the books and runs the month close."
)

# Senior reviewers + the deploy-lane owners, so the consolidated timeline can
# resolve avatars for the review pair (Carl/Shannon), Steffon (QA → assembled),
# and Avi (ship → shipped).
Agent.create!(name: "Carl", slug: "carl", status: "active", agent_type: "specialist", title: "Backend Expert")
Agent.create!(name: "Shannon", slug: "shannon", status: "active", agent_type: "specialist", title: "UI Expert")
Agent.create!(name: "Steffon", slug: "steffon", status: "active", agent_type: "specialist", title: "Platform Engineer")
Agent.create!(name: "Avi", slug: "avi", status: "active", agent_type: "product", title: "Product Owner")

# One pending Discord bot card for the Pending agents column of /agents
# (e2e/agents_pending_column.spec.js). Public values only: fake 1Password ids
# in the real shape (the account id uppercase, vault and item lowercase),
# no token. The spec saves the Application ID and presses Done itself.
AgentSetup.open!(agent_slug: "mason", kind: "discord_bot", target: "mcritchie-studio", opened_by: "steffon",
                 details: { op_account_id: "A" * 26, op_vault_id: "b" * 26, op_item_id: "c" * 26, op_host: "my.1password.com" })

# Skills
scraping = Skill.create!(name: "Web Scraping", slug: "web-scraping", category: "data", description: "Extract data from websites")
rails_dev = Skill.create!(name: "Rails Development", slug: "rails-development", category: "development", description: "Build Rails applications")

SkillAssignment.create!(agent_slug: "alex", skill_slug: "rails-development")
SkillAssignment.create!(agent_slug: "mack", skill_slug: "web-scraping")

# Tasks in different workflow stages
Task.create!(title: "Review agent protocol", description: "Audit inter-agent messaging patterns.", stage: "designed", priority: 0, agent_slug: "mason")
Task.create!(title: "Scrape odds data", description: "Pull latest odds from sportsbooks.", stage: "building", priority: 1, agent_slug: "mack", started_at: 2.hours.ago)
Task.create!(title: "Deploy v2 release", description: "Deploy latest version to production.", stage: "submitted", priority: 2, agent_slug: "alex", started_at: 2.days.ago)
# A block is no longer a STAGE — it is an attribute of a `building` task (blocked_at
# + blocked_from + blocked_by + block_kind), per the blocked-as-building collapse.
# Seeding stage: "blocked" now fails validation and takes the whole e2e run down with
# it, which no CI lane catches because there is no Playwright job.
Task.create!(
  title: "Sidebar back-navigation production repro",
  slug: "task-ea8541e4b5b6",
  description: "Fixture for the production sidebar back-navigation regression.",
  stage: "building",
  priority: 1,
  agent_slug: "alex",
  started_at: 1.day.ago,
  blocked_at: 6.hours.ago,
  blocked_from: "submitted",
  blocked_by: "avi",
  block_kind: "rework"
)
# Its crew history, so the card's stage avatars draw the blocker's red ✕
# (status_tones.spec.js measures that badge's contrast in both themes).
TaskEvent.create!(task_slug: "task-ea8541e4b5b6", to_stage: "designed", occurred_at: 2.days.ago, actor: "carl")
TaskEvent.create!(task_slug: "task-ea8541e4b5b6", from_stage: "designed", to_stage: "building",
                  occurred_at: 1.day.ago, seconds_in_from: 3600, actor: "shannon")

# Session-resume fixture: a task claimed by a Claude session — drives the …<last4>
# badge + click-to-copy resume control on the /tasks board.
Task.create!(
  title: "Resume session demo task",
  slug: "session-resume-demo",
  description: "Fixture for the session-resume board widget (last-4 + resume copy).",
  stage: "building",
  priority: 0,
  agent_slug: "alex",
  metadata: { "devops" => {
    "kind" => "feature",
    "repositories" => ["mcritchie-studio"],
    "session_id" => "00000000-0000-0000-0000-00000012ab",
    "session_provider" => "claude"
  } }
)

# Activities
Activity.create!(agent_slug: "alex", activity_type: "task_assigned", description: "Assigned scrape task to Mack")
Activity.create!(agent_slug: "mack", activity_type: "task_started", description: "Started scraping odds data")

coach_person = Person.create!(
  first_name: "Sean",
  last_name: "McDermott",
  slug: "sean-mcdermott",
  coach: true
)

coach_team = Team.create!(
  name: "Buffalo Bills",
  short_name: "BUF",
  mascot: "Bills",
  slug: "buffalo-bills",
  location: "Buffalo",
  sport: "football",
  league: "nfl",
  conference: "AFC",
  division: "East"
)

Coach.create!(
  person_slug: coach_person.slug,
  team_slug: coach_team.slug,
  role: "head_coach",
  lean: "defense",
  sport: "football"
)

# The Bills depth chart — drives depth_chart_board.spec.js (the studio/board rebase:
# DG3 two-level side->position grid, DG2 sequential 1..N reorder, DG4 pinned starters).
# The QB starter is locked; the RB lane has no lock so the reorder spec can reverse it.
bills_depth_chart = DepthChart.create!(team_slug: coach_team.slug, slug: "#{coach_team.slug}-depth")
[
  { first: "Josh",  last: "Allen",     pos: "QB",   side: "offense", depth: 1, locked: true },
  { first: "Mitch", last: "Trubisky",  pos: "QB",   side: "offense", depth: 2 },
  { first: "Mike",  last: "White",     pos: "QB",   side: "offense", depth: 3 },
  { first: "James", last: "Cook",      pos: "RB",   side: "offense", depth: 1 },
  { first: "Ray",   last: "Davis",     pos: "RB",   side: "offense", depth: 2 },
  { first: "Greg",  last: "Rousseau",  pos: "EDGE", side: "defense", depth: 1 },
  { first: "AJ",    last: "Epenesa",   pos: "EDGE", side: "defense", depth: 2 }
].each do |row|
  person = Person.create!(first_name: row[:first], last_name: row[:last], slug: "#{row[:first]}-#{row[:last]}".downcase)
  DepthChartEntry.create!(
    depth_chart_slug: bills_depth_chart.slug, person_slug: person.slug,
    position: row[:pos], side: row[:side], depth: row[:depth], locked: row[:locked] || false
  )
end

# Magic Link demo: a task with a local demo URL, so the task page's Local URL tile
# shows its Magic Link (e2e/task_local_magic_link.spec.js). The port is a loopback
# one nothing listens on: the spec reads the hop's redirect, never follows it.
Task.create!(
  title: "Magic link demo",
  slug: "magic-link-demo",
  stage: "building",
  priority: 2,
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"],
                            "local_url" => "http://localhost:4504/client-logos/kie.svg" } }
)

# Stage-change timeline demo: one task walked through a full lifecycle, carrying
# the per-transition usage agents report. Drives the Stage Timeline section on
# the task show page — durations are measured server-side, model/tokens/cost are
# agent-reported (best-effort).
timeline_task = Task.create!(
  title: "Timeline walkthrough demo",
  slug: "timeline-demo",
  description: "Fixture for the task Stage Timeline — genesis, transitions, durations, and reported model cost.",
  stage: "reviewed",
  priority: 1,
  agent_slug: "alex",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
)
timeline_task.task_events.delete_all # replace the auto-genesis with a curated, time-spaced sequence
[
  { from: nil,         to: "designed",  at: 6.hours.ago,              secs: nil,  src: "web" },
  { from: "designed",  to: "building",  at: 5.hours.ago,              secs: 3600, src: "cli",
    model: "claude-opus-4-8", tin: 18_000,  tout: 42_000, cost: "0.61" },
  { from: "building",  to: "submitted", at: 2.5.hours.ago,           secs: 9000, src: "cli",
    model: "claude-opus-4-8", tin: 240_000, tout: 96_000, cost: "5.40" },
  { from: "submitted", to: "reviewed",  at: 40.minutes.ago,          secs: 6600, src: "web", actor: "avi" }
].each do |e|
  timeline_task.task_events.create!(
    from_stage: e[:from], to_stage: e[:to], occurred_at: e[:at], seconds_in_from: e[:secs],
    source: e[:src], actor: e[:actor], model: e[:model],
    tokens_in: e[:tin], tokens_out: e[:tout], cost: e[:cost]
  )
end

# Agentic-intent demo: a SUBMITTED task whose review has started — Avi picked the
# pair, recorded as an OPEN review intent — so the consolidated timeline shows a
# live in-progress block with both seniors ticking, before the →reviewed
# transition lands. Drives the intent/live-ticker assertions.
intent_task = Task.create!(
  title: "Agentic intent live review",
  slug: "intent-demo",
  description: "Fixture for the agentic-intent live block — the senior pair reviewing now.",
  stage: "submitted",
  priority: 1,
  agent_slug: "alex",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
)
intent_task.record_intent_event(
  to_stage: "reviewed",
  reviewers: [{ "slug" => "carl", "weight" => "heavy" }, { "slug" => "shannon", "weight" => "light" }],
  source: "cli"
)

# Live-updates demo: a submitted task that WALKED designed→building→submitted with
# an actor (so its deploy card renders a crew) but has NO intent yet — so its card
# starts WITHOUT a live ticker. The /deployments websockets e2e records a review
# intent against it after page load and asserts the ticker appears with no reload.
Current.task_event_actor = "carl"
live_task = Task.create!(
  title: "Live cable update demo",
  slug: "live-cable-demo",
  description: "Fixture for the /deployments live-update round-trip (record an intent → card updates live).",
  stage: "designed",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
)
live_task.update!(stage: "building")
live_task.update!(stage: "submitted")
Current.reset

# Re-review live-update demo: the task completed one review, got blocked for
# rework, rebuilt, and re-entered `submitted`. Its card starts with a historical
# static review duration; recording a fresh review intent must replace that with
# the current live review ticker.
rereview_task = Task.create!(
  title: "Live rereview demo card",
  slug: "live-rereview-demo",
  description: "Fixture for resubmitted PR review intent replacing an old review duration.",
  stage: "submitted",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "bug", "repositories" => ["mcritchie-studio"] } }
)
rereview_task.task_events.delete_all
[
  { from: nil,         to: "designed",  at: 6.hours.ago,      secs: nil,        actor: "carl" },
  { from: "designed",  to: "building",  at: 5.hours.ago,      secs: 3600,       actor: "shannon" },
  { from: "building",  to: "submitted", at: 4.hours.ago,      secs: 3600,       actor: "shannon" },
  { from: "submitted", to: "reviewed",  at: 3.hours.ago,      secs: 21.minutes,
    meta: { "reviewers" => [{ "slug" => "shannon", "weight" => "heavy" }, { "slug" => "carl", "weight" => "light" }] } },
  { from: "reviewed",  to: "blocked",   at: 2.hours.ago,      secs: 3600 },
  { from: "blocked",   to: "building",  at: 1.hour.ago,       secs: 3600,       actor: "carl" },
  { from: "building",  to: "submitted", at: 20.minutes.ago,   secs: 2400,       actor: "carl" }
].each do |e|
  rereview_task.task_events.create!(
    from_stage: e[:from], to_stage: e[:to], occurred_at: e[:at], seconds_in_from: e[:secs],
    source: "cli", actor: e[:actor], metadata: e[:meta] || {}
  )
end

# Direct-block stale-intent demo: review started, but the reviewer blocked the PR
# directly from `submitted` before the reviewed transition landed. After rebuild
# and resubmit, the old intent must be closed; the e2e posts a fresh review intent
# and expects the live ticker to start only then.
direct_block_task = Task.create!(
  title: "Live direct block card",
  slug: "live-direct-block-demo",
  description: "Fixture for stale review intent invalidation after direct rework block.",
  stage: "submitted",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "bug", "repositories" => ["mcritchie-studio"] } }
)
direct_block_task.task_events.delete_all
reviewers = [{ "slug" => "shannon", "weight" => "primary" }, { "slug" => "carl", "weight" => "light" }]
[
  { kind: TaskEvent::TRANSITION, from: nil,         to: "designed",  at: 5.hours.ago,    secs: nil,  actor: "carl" },
  { kind: TaskEvent::TRANSITION, from: "designed",  to: "building",  at: 4.hours.ago,    secs: 3600, actor: "shannon" },
  { kind: TaskEvent::TRANSITION, from: "building",  to: "submitted", at: 3.hours.ago,    secs: 3600, actor: "shannon" },
  { kind: TaskEvent::INTENT,     from: "submitted", to: "reviewed",  at: 2.hours.ago,    secs: nil,  meta: { "reviewers" => reviewers } },
  { kind: TaskEvent::TRANSITION, from: "submitted", to: "blocked",   at: 90.minutes.ago, secs: 1800 },
  { kind: TaskEvent::TRANSITION, from: "blocked",   to: "building",  at: 1.hour.ago,     secs: 1800, actor: "carl" },
  { kind: TaskEvent::TRANSITION, from: "building",  to: "submitted", at: 20.minutes.ago, secs: 2400, actor: "carl" }
].each do |e|
  direct_block_task.task_events.create!(
    kind: e[:kind], from_stage: e[:from], to_stage: e[:to], occurred_at: e[:at],
    seconds_in_from: e[:secs], source: "cli", actor: e[:actor], metadata: e[:meta] || {}
  )
end

# Cleared-block re-review demo: a task that was QA-blocked (a qa_feedback Activity),
# had the block resolved (a resolves_feedback handoff), and is back in `submitted`
# awaiting a re-review — Task#block_state => :cleared, so the card wears the amber
# tone (the RE-REVIEW badge was dropped; the tone carries it), distinct from red
# UNRESOLVED and plain never-blocked.
cleared_block_task = Task.create!(
  title: "Cleared block re-review demo",
  slug: "e2e-cleared-block-demo",
  description: "A resolved QA block back in submitted, awaiting another review.",
  stage: "submitted",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "bug", "repositories" => ["mcritchie-studio"] } }
)

# Epic chip demo: a task that belongs to an epic (tasks.epic_slug) wears the violet
# epic chip beside its slug, and clicking the chip filters the board to that epic
# (/tasks?epic=devops-v3). Read-only against this fixture; every other seeded card
# belongs to no epic, which is what makes the filtered board provably NARROWER.
Task.create!(
  title: "Epic chip demo",
  slug: "e2e-epic-chip-demo",
  description: "A task stamped with an epic, so the board card carries the epic chip.",
  stage: "building",
  priority: 1,
  agent_slug: "mack",
  epic_slug: "devops-v3",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
)

# --- Per-application RELEASE INCLUSION markers (Avi's qa-release disposition) ----
# Two REVIEWED cards on the Deploy board: the default ships and carries NO marker
# (shipping every reviewed task is the default), while an app Avi held back for
# order-of-operations wears the amber HELD FROM RELEASE marker (included_in_release:
# false). Read-only against these fixtures on /deployments.
Task.create!(
  title: "Release inclusion IN demo",
  slug: "e2e-release-inclusion-in-demo",
  description: "A reviewed member riding the next candidate — the default disposition.",
  stage: "reviewed",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["turf-monster"],
                            "pr_url" => "https://github.com/McRitchie-Studio/turf-monster/pull/8501" } }
)
Task.create!(
  title: "Release inclusion HELD demo",
  slug: "e2e-release-inclusion-held-demo",
  description: "A reviewed member Avi held from the candidate for order-of-operations.",
  stage: "reviewed",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"],
                            "pr_url" => "https://github.com/McRitchie-Studio/mcritchie-studio/pull/8502",
                            "included_in_release" => "false" } }
)

# --- A board edit must PRESERVE the devops keys its form never renders --------
# The edit form posts only the fields it renders, and that post used to be written
# over metadata.devops WHOLESALE — so agent_context (often the only record of WHY a
# task exists), built_by, gem_bump and pr_urls were deleted by anyone editing a
# field in a browser, silently, with a 200. This fixture carries an agent_context
# the SHOW page renders and the EDIT form does not offer, so the spec can change a
# field the form does offer and watch the unrendered key survive.
Task.create!(
  title: "Devops key preservation demo",
  slug: "e2e-devops-key-preservation-demo",
  description: "A board edit must not delete the devops keys its form never renders.",
  stage: "designed",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => {
    "kind" => "bug",
    "repositories" => ["mcritchie-studio"],
    "branch" => "feat/before-the-edit",
    "agent_context" => "AGENT-CONTEXT-SURVIVES-THE-EDIT",
    "built_by" => "e2e-builder",
    "pr_urls" => { "turf-monster" => "https://github.com/McRitchie-Studio/turf-monster/pull/8503" }
  } }
)

# --- The claim chip: liveness and progress, never conflated -------------------
# Two BUILDING desks, both holding a LIVE claim (the builder's run is alive). They
# differ only in what they have PRODUCED, which is the whole point of the chip:
#
#   quiet    — heartbeating for hours with no durable artifact (the 2026-07-13 lie)
#   working  — a cert gate open right now (a healthy long build, never flagged)
#
# The lease expiry is seeded FAR in the future on purpose. A real lease carries a
# 120s TTL renewed by its detached renewer; a fixture has no renewer, so a real TTL
# would lapse between `seed` and the spec run and the chip would vanish (flake).
def e2e_claim(expires_at: 1.day.from_now)
  {
    "kind" => "feature", "repositories" => ["mcritchie-studio"],
    "claimed_session" => "e2e-session", "claim_nonce" => "e2e-instance",
    "claim_expires_at" => expires_at.utc.iso8601
  }
end

quiet_claim_task = Task.create!(
  title: "Quiet claim chip demo",
  slug: "e2e-quiet-claim-demo",
  description: "A live claim that has landed nothing in hours — held, but not progressing.",
  stage: "building", priority: 1, agent_slug: "carl",
  metadata: { "devops" => e2e_claim }
)
# An OLD-ROW lease (the build lease is retired: a save sheds its keys), seeded past
# the callbacks so the quiet chip's reader still has one to read.
quiet_claim_task.update_columns(metadata: { "devops" => e2e_claim })
# Its only durable artifact sits past the derived quiet threshold — stated relative
# to the threshold so the fixture keeps demonstrating quiet if the corpus is
# re-measured. to_stage carries the checkpoint's NAME, exactly as the app writes it.
quiet_silence = ClaimLease::PROGRESS_QUIET_SECONDS + 30.minutes
TaskEvent.where(task_slug: quiet_claim_task.slug).update_all(occurred_at: (quiet_silence + 1.hour).ago)
TaskEvent.create!(task_slug: quiet_claim_task.slug, kind: TaskEvent::CHECKPOINT,
                  from_stage: "building", to_stage: "cert", occurred_at: quiet_silence.ago,
                  metadata: { "status" => "started" })

working_claim_task = Task.create!(
  title: "Working claim chip demo",
  slug: "e2e-working-claim-demo",
  description: "A live claim mid-cert — a long build that must never be flagged.",
  stage: "building", priority: 1, agent_slug: "carl",
  metadata: { "devops" => e2e_claim }
)
# An OLD-ROW lease (the build lease is retired: a save sheds its keys), seeded past
# the callbacks so the quiet chip's reader still has one to read.
working_claim_task.update_columns(metadata: { "devops" => e2e_claim })
TaskEvent.where(task_slug: working_claim_task.slug).update_all(occurred_at: 6.hours.ago)
# An OPEN gate: a DoR attempt is running right now. This is the evidence that keeps a
# slow-but-healthy build off the quiet list, however long it stays silent.
GateRun.create!(subject_type: "task", subject_slug: working_claim_task.slug, key: "dor",
                attempt: 1, started_at: 3.minutes.ago,
                created_at: 3.minutes.ago, updated_at: 3.minutes.ago)

Activity.create!(task_slug: cleared_block_task.slug, activity_type: "qa_feedback",
                 description: "Blocked: please add a regression test.", created_at: 2.hours.ago)
Activity.create!(task_slug: cleared_block_task.slug, activity_type: "handoff",
                 description: "Added the regression test — ready for another review.",
                 metadata: { "resolves_feedback" => true }, created_at: 20.minutes.ago)

# Split-blocker demo: an OPEN QA block whose feedback is split into a short
# SUMMARY (metadata["summary"], 4-6 words — the task header headline) and the
# full DETAILS (description — the builder's fixing prose, shown in the expand).
# Drives the two-part-blocker e2e; the task page renders block_summary as the
# headline and the description in a <details> disclosure.
split_blocker_task = Task.create!(
  title: "Split blocker demo",
  slug: "e2e-split-blocker-demo",
  description: "A task with an OPEN QA block whose feedback is split into summary + details.",
  stage: "submitted",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "bug", "repositories" => ["mcritchie-studio"] } }
)
Activity.create!(
  task_slug: split_blocker_task.slug, activity_type: "qa_feedback", agent_slug: "avi",
  description: "The stage transition PATCH trusts the client-sent stage and bypasses the " \
               "server-side guard, so a caller can force a task straight to reviewed. Re-gate " \
               "it on the server, add a regression test at the request tier, and resubmit.",
  metadata: { "summary" => "Stage move skips server guard" },
  created_at: 30.minutes.ago
)

# A second submitted task for the live STAGE-CHANGE round-trip: the e2e moves it
# submitted→reviewed and asserts the card FLIPs columns AND the per-column count
# badges update (the regression guard for the updateCounts() call in applyLiveUpdate).
Current.task_event_actor = "carl"
move_task = Task.create!(
  title: "Live cable move demo",
  slug: "live-cable-move-demo",
  description: "Fixture for the /deployments live stage-change round-trip (move → card FLIPs + counts update).",
  stage: "designed",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
)
move_task.update!(stage: "building")
move_task.update!(stage: "submitted")
Current.reset

# A Building task for the blocked-card websocket regression. The e2e removes its
# stale DOM card before moving it building→blocked; the broadcast must still
# prepend the blocked card back into the visual Building dropzone.
Task.create!(
  title: "Live blocked demo card",
  slug: "live-blocked-demo",
  description: "Fixture for the /deployments live block transition round-trip.",
  stage: "building",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "bug", "repositories" => ["mcritchie-studio"] } }
)

# Same blocked transition, but with the card still visible in the Building
# dropzone. This guards the same-dropzone duplicate-id path: a delayed animated
# remove must not delete the freshly prepended blocked replacement card.
Task.create!(
  title: "Live blocked visible demo",
  slug: "live-blocked-visible-demo",
  description: "Fixture for the /deployments visible-card building→blocked round-trip.",
  stage: "building",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "bug", "repositories" => ["mcritchie-studio"] } }
)

# Same regression, but on the Build board. /tasks used to render the card on page
# load but never subscribed to the live stream, so a building→blocked move in
# another session left the open board stale.
Task.create!(
  title: "Tasks blocked demo card",
  slug: "tasks-live-blocked-demo",
  description: "Fixture for the /tasks live block transition round-trip.",
  stage: "building",
  priority: 1,
  agent_slug: "carl",
  metadata: { "devops" => { "kind" => "bug", "repositories" => ["mcritchie-studio"] } }
)

# Live deploy-crew demo: an ASSEMBLED task that walked the full build → review →
# assembled journey (with actors) but has NO ship intent yet — so its card renders the
# fixed four-lane crew with the fourth (deploy) slot RESERVED but EMPTY. The
# /deployments live-update e2e records a ship intent (Avi deploying) against it after
# page load and asserts the deploy slot fills with a live ticker, with no page reload.
deploy_crew_task = Task.create!(
  title: "Live deploy crew demo",
  slug: "live-deploy-crew-demo",
  description: "Fixture for the assembled-column deploy-crew live-update (record a ship intent → 4th slot fills live).",
  stage: "assembled",
  priority: 1,
  agent_slug: "shannon",
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
)
deploy_crew_task.task_events.delete_all # curated, time-spaced build → review → assembled spine
[
  { from: nil,         to: "designed",  at: 7.hours.ago,    secs: nil,  actor: "carl" },
  { from: "designed",  to: "building",  at: 6.hours.ago,    secs: 3600, actor: "shannon" },
  { from: "building",  to: "submitted", at: 5.hours.ago,    secs: 5400, actor: "shannon" },
  { from: "submitted", to: "reviewed",  at: 4.hours.ago,    secs: 3600,
    meta: { "reviewers" => [{ "slug" => "shannon", "weight" => "heavy" }, { "slug" => "carl", "weight" => "light" }] } },
  { from: "reviewed",  to: "assembled", at: 35.minutes.ago, secs: 1800, actor: "steffon" }
].each do |e|
  deploy_crew_task.task_events.create!(
    from_stage: e[:from], to_stage: e[:to], occurred_at: e[:at], seconds_in_from: e[:secs],
    source: "cli", actor: e[:actor], metadata: e[:meta] || {}
  )
end

# Overlapping-exit fixtures: two SHIPPED cards the exit-fx e2e archives back to back.
# Two, because the bug only exists between them — the first card's exit used to
# un-position the shared column while the second was still animating inside it.
%w[live-exit-hold-a live-exit-hold-b].each_with_index do |slug, index|
  Task.create!(
    title: "Live exit hold demo #{index + 1}",
    slug: slug,
    description: "Fixture for overlapping archive exits (the column stays positioned until the last card leaves).",
    stage: "shipped",
    priority: 1,
    agent_slug: "shannon",
    metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
  )
end

# Beat fixtures: three SHIPPED cards the exit-fx e2e archives one beat apart, to prove
# each card is GONE before the next starts leaving (an exit longer than the beat
# overlaps its neighbour).
%w[live-exit-beat-a live-exit-beat-b live-exit-beat-c].each_with_index do |slug, index|
  Task.create!(
    title: "Live exit beat demo #{index + 1}",
    slug: slug,
    description: "Fixture for the one-card-per-beat sweep (each exit finishes inside its own beat).",
    stage: "shipped",
    priority: 1,
    agent_slug: "shannon",
    metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
  )
end

# Move-exit FX fixtures: two ASSEMBLED cards the deployments_move_slide e2e ships to
# `shipped` — one to watch the outgoing card slide off to the right and fade (the
# ghost clone LiveBoardFx animates in the real node's place), one to prove that same
# move under prefers-reduced-motion just moves the card with no ghost at all. One task
# each, because a spec that moved a card another spec is watching would race it.
%w[live-ship-slide-demo live-ship-slide-calm-demo].each_with_index do |slug, index|
  Task.create!(
    title: "Live ship slide demo #{index + 1}",
    slug: slug,
    description: "Fixture for the assembled→shipped move exit (card slides off right and fades).",
    stage: "assembled",
    priority: 1,
    agent_slug: "shannon",
    metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } }
  )
end

# /deployments release cards: each release wears the conductor SESSION's Pokémon
# mascot + a timing line. Drives the release_mascot e2e — an ACTIVE Next Release
# (in progress) and a SHIPPED Last Release (took ~18m), each with a stamped mascot.
# A 1x1 transparent GIF data URI so the browser renders the avatar with NO network
# fetch — a real http(s) sprite would log an ERR_NAME_NOT_RESOLVED console error
# that the strict deployments_live pageErrors assertion would (rightly) catch.
sprite = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
Pokemon.create!(dex: 143, name: "Snorlax", slug: "snorlax", types: ["normal"], generation: 1,
                sprite_url: sprite)
Pokemon.create!(dex: 149, name: "Dragonite", slug: "dragonite", types: ["dragon", "flying"], generation: 1,
                sprite_url: sprite)

# Shiny mascot demo: a building card whose session draw came up SHINY — drives
# the shiny_mascot e2e (the board crew circle must paint the shiny sprite, a
# GOLD 1x1 data URI distinct from the transparent normal one). Stamped directly
# (update_columns) so the fixture is deterministic, not a 1-in-2 roll.
shiny_sprite = "data:image/gif;base64,R0lGODlhAQABAPAAAP/XAAAAACH5BAAAAAAALAAAAAABAAEAAAICRAEAOw=="
Pokemon.create!(dex: 25, name: "Pikachu", slug: "pikachu", types: ["electric"], generation: 1,
                sprite_url: sprite, shiny_sprite_url: shiny_sprite)
shiny_task = Task.create!(title: "Shiny mascot demo card", slug: "shiny-mascot-demo",
                          stage: "building", priority: 1, started_at: 21.minutes.ago)
shiny_task.update_columns(metadata: shiny_task.metadata.deep_merge(
  "devops" => { "mascot" => "pikachu", "mascot_shiny" => true, "mascot_session" => "sess-shiny" }
))

def release_member!(release, slug:, title:, repo: "mcritchie-studio")
  task = Task.create!(
    title: title,
    slug: slug,
    stage: "reviewed",
    priority: 1,
    metadata: { "devops" => { "kind" => "feature", "repositories" => [repo] } }
  )
  release.add(task)
end

def stamp_tracker_stage_history!(release, shipped_at:, assembling_seconds: 10.minutes)
  testing_seconds = 1.minute
  qa_seconds = 3.minutes
  confirming_seconds = 2.minutes
  prod_seconds = 2.minutes
  total_seconds = testing_seconds + assembling_seconds + qa_seconds + confirming_seconds + prod_seconds
  testing_started_at = shipped_at - total_seconds
  assembling_started_at = testing_started_at + testing_seconds
  assembled_at = assembling_started_at + assembling_seconds
  qa_deploy_started_at = assembled_at
  qa_deployed_at = qa_deploy_started_at + qa_seconds
  confirming_started_at = qa_deployed_at
  confirmed_at = confirming_started_at + confirming_seconds
  prod_deploy_started_at = confirmed_at

  release.update_columns( # rubocop:disable Rails/SkipsModelValidations
    created_at: testing_started_at,
    updated_at: shipped_at,
    testing_started_at: testing_started_at,
    assembling_started_at: assembling_started_at,
    assembled_at: assembled_at,
    qa_deploy_started_at: qa_deploy_started_at,
    qa_deployed_at: qa_deployed_at,
    confirming_started_at: confirming_started_at,
    confirmed_at: confirmed_at,
    prod_deploy_started_at: prod_deploy_started_at,
    shipped_at: shipped_at
  )
end

# Shipped first (terminal) so the active release below satisfies the singleton.
2.times do |index|
  history = Release.create!(slug: "rel-e2e-countdown-#{index + 1}", branch: "release", state: "shipped")
  stamp_tracker_stage_history!(history, shipped_at: (3 - index).hours.ago)
end

shipped_release = Release.open!
shipped_release.update!(metadata: { "devops" => { "mascot" => "dragonite", "mascot_session" => "sess-ship" } })
[
  ["release-stack-last-a", "Release Autonomy Cleanup"],
  ["release-stack-last-b", "Release Progress Tracker"],
  ["release-stack-last-c", "Auto-record deploy lane intents"]
].each { |slug, title| release_member!(shipped_release, slug: slug, title: title) }
shipped_release.ship!
# Shipped 2 minutes ago, NOT Time.current: the seeded Last Release must sit
# outside ANY fresh-deploy glow window (even the widened e2e one — playwright.
# config.js's FRESH_DEPLOY_WINDOW_MS), so no spec ever loads a board where
# Dragonite is still glowing. Only recency moves; every duration the tracker
# and average assertions read is computed relative to this stamp.
stamp_tracker_stage_history!(shipped_release, shipped_at: 2.minutes.ago)
# A 🟢 post-ship production smoke seal on the Last Release, so the deployments e2e
# can assert the seal badge renders (the @qa-readonly suite passed against prod).
shipped_release.record_smoke_seal!(
  Release::SmokeSeal.from_result(passed: true, summary: "@qa-readonly green vs https://app.mcritchie.studio")
)

# Release-grain testing gates on the Last Release, so /deployments/all renders
# the gate-backed G3/G4 columns: a G3 Candidate that failed attempt 1 (a QA app
# never booted) and passed attempt 2 — exercising the ×2 retry badge — and a
# passed G4 Ship carrying the prod-smoke seal as its closing SOP + metadata.
# Windows sit inside the tracker stamps above (assembling → shipped ≈ the last
# 31 minutes). Idempotent: GateRun.delete_all at the top clears prior seeds
# (delete_all wipes skip dependent callbacks — the Task A round-1 lesson).
gate_now = Time.current
GateRun.close!(subject_type: "release", subject_slug: shipped_release.slug, key: "g3_candidate",
               success: false, source: "seed", actor: "steffon",
               metadata: { "reason" => "1 app(s) never returned /up 200" },
               sops: [{ "sop" => "pre_qa_gate", "cmd" => "GitHub CI GREEN @ e2edemo — the SHA's own run, polled to a settled conclusion (bin/rails test ran in CI, not here)", "result" => "pass", "duration_ms" => 412_000 },
                      { "sop" => "qa_up_smoke", "cmd" => "curl /up", "result" => "fail", "duration_ms" => 120_000 }],
               now: gate_now - 27.minutes)
GateRun.open!(subject_type: "release", subject_slug: shipped_release.slug, key: "g3_candidate",
              source: "seed", actor: "steffon", now: gate_now - 26.minutes)
GateRun.close!(subject_type: "release", subject_slug: shipped_release.slug, key: "g3_candidate",
               success: true, source: "seed", actor: "steffon",
               sops: [{ "sop" => "pre_qa_gate", "cmd" => "GitHub CI GREEN @ e2edemo — the SHA's own run, polled to a settled conclusion (bin/rails test ran in CI, not here)", "result" => "pass", "duration_ms" => 405_000 },
                      { "sop" => "qa_up_smoke", "cmd" => "curl /up", "result" => "pass", "duration_ms" => 8_000 },
                      { "sop" => "qa_post_deploy", "cmd" => "bin/rails db:seed:pokemon", "result" => "pass", "duration_ms" => 14_000 }],
               now: gate_now - 9.minutes)
GateRun.open!(subject_type: "release", subject_slug: shipped_release.slug, key: "g4_ship",
              source: "seed", actor: "avi", now: gate_now - 4.minutes)
GateRun.close!(subject_type: "release", subject_slug: shipped_release.slug, key: "g4_ship",
               success: true, source: "seed", actor: "avi",
               metadata: { "seal" => "green" },
               sops: [{ "sop" => "ship_test_gate", "cmd" => "GitHub CI GREEN @ e2edemo — credited — tree-identical promote — accepted head e2edemo concluded green and shares tree e2etree with release e2edemo (bin/rails test ran in CI, not here)", "result" => "pass" },
                      { "sop" => "deploy:mcritchie-studio", "cmd" => "git push heroku main", "result" => "pass", "duration_ms" => 95_000 },
                      { "sop" => "prod_up_smoke", "cmd" => "curl https://mcritchie.studio/up", "result" => "pass", "duration_ms" => 900 },
                      { "sop" => "prod_smoke_seal", "cmd" => "bin/prod-smoke mcritchie-studio", "result" => "pass", "duration_ms" => 41_000 }],
               now: gate_now)

active_release = Release.open!
active_release.update!(metadata: { "devops" => { "mascot" => "snorlax", "mascot_session" => "sess-active" } })
# One member per REPO, so the Next Release card draws three lanes whose Assembling
# meters land in three DIFFERENT states (done / running / failed — CI rows seeded
# below). The meter draws its marks on top of a state-coloured fill, and a tone that
# never renders is a tone nothing measures: e2e/release_meter_fit.spec.js checks every
# meter's contrast, so each state has to be on screen somewhere. Member COUNT stays 3 —
# deployments_live.spec.js pins the pill count, and the condensed summary switches
# shape above three members.
[
  ["release-stack-current-a", "Current release readiness review", "mcritchie-studio"],
  ["release-stack-current-b", "Current release QA verification", "turf-monster"],
  ["release-stack-current-c", "Current release deploy confirmation", "mcritchie-industries"]
].each { |slug, title, repo| release_member!(active_release, slug: slug, title: title, repo: repo) }
# Mid-assembly stage stamps (the tracker's time-and-boolean inputs): Tested ✓,
# Assembling live — so the deployments e2e sees an active node with its ticking
# countdown against the last-three-release average.
active_release.update_columns(created_at: 10.minutes.ago, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
active_release.stamp_stage!("testing", at: 9.minutes.ago)
active_release.stamp_stage!("assembling", at: 8.minutes.ago)

# /deployments/all pagination fixture: 26 ancient shipped releases push the table
# past one page — with the 4 releases above, page 1 fills its 25 release rows + the
# 2 pinned running-average rows, and page 2 holds the 5 oldest (rel-e2e-page-01
# among them). Seeded HERE, not inside release_duration_dashboard.spec.js: that
# spec used to boot `bin/rails runner` synchronously inside its own 30s test clock
# (17-26s of it — the shard's top flake, run 29707557195). Dated 2020, far outside
# the recent window, so they never enter Release::DurationCache's recent-3 average
# (refreshed below) or the /deployments duration-card numbers other specs assert.
pagination_base_time = Time.zone.parse("2020-01-01 12:00:00")
26.times do |index|
  page_release = Release.create!(slug: "rel-e2e-page-#{format('%02d', index + 1)}", branch: "release", state: "shipped")
  page_release.update_columns( # rubocop:disable Rails/SkipsModelValidations
    created_at: pagination_base_time + index.minutes,
    shipped_at: pagination_base_time + index.minutes,
    updated_at: pagination_base_time + index.minutes
  )
end

# /intelligence demo: two SHIPPED tasks that each walked the full lifecycle with
# priced/sized transitions and an actual_size at ship — so the dashboard's cycle
# time, estimate-vs-actual, tokens, cost and model-mix charts all have signal in
# the e2e env (timeline-demo alone never ships, so cycle/estimate would be empty).
[
  { slug: "intel-shipped-a", title: "Intelligence demo shipped a",
    po: "medium", dev: "large", actual: "xl",
    created: 12.days.ago, shipped: 9.days.ago,
    events: [
      { from: "designed",  to: "building",  secs: 3_600,  tin: 20_000,  tout: 30_000,  cost: "0.80", model: "claude-opus-4-8" },
      { from: "building",  to: "submitted", secs: 86_400, tin: 180_000, tout: 90_000,  cost: "6.20", model: "claude-opus-4-8" },
      { from: "submitted", to: "reviewed",  secs: 7_200,  tin: 12_000,  tout: 6_000,   cost: "0.40", model: "claude-haiku-4" },
      { from: "reviewed",  to: "assembled", secs: 3_600,  tin: 4_000,   tout: 2_000,   cost: "0.15", model: "claude-haiku-4" },
      { from: "assembled", to: "shipped",   secs: 1_800,  tin: nil,     tout: nil,     cost: nil,    model: nil }
    ] },
  { slug: "intel-shipped-b", title: "Intelligence demo shipped b",
    po: "small", dev: "medium", actual: "small",
    created: 6.days.ago, shipped: 4.days.ago,
    events: [
      { from: "designed",  to: "building",  secs: 1_800,  tin: 8_000,   tout: 12_000,  cost: "0.35", model: "claude-sonnet-4-5" },
      { from: "building",  to: "submitted", secs: 28_800, tin: 60_000,  tout: 40_000,  cost: "2.10", model: "claude-sonnet-4-5" },
      { from: "submitted", to: "reviewed",  secs: 5_400,  tin: 6_000,   tout: 3_000,   cost: "0.20", model: "claude-haiku-4" },
      { from: "reviewed",  to: "assembled", secs: 2_400,  tin: 3_000,   tout: 1_500,   cost: "0.10", model: "claude-haiku-4" },
      { from: "assembled", to: "shipped",   secs: 1_200,  tin: nil,     tout: nil,     cost: nil,    model: nil }
    ] }
].each do |spec|
  t = Task.create!(title: spec[:title], slug: spec[:slug], stage: "shipped", priority: 1,
                   po_size: spec[:po], dev_size: spec[:dev], actual_size: spec[:actual],
                   metadata: { "devops" => { "kind" => "feature", "shape" => "ui+db", "repositories" => ["mcritchie-studio"] } })
  t.task_events.delete_all
  at = spec[:created]
  spec[:events].each do |e|
    at += e[:secs].seconds
    t.task_events.create!(from_stage: e[:from], to_stage: e[:to], occurred_at: at,
                          seconds_in_from: e[:secs], tokens_in: e[:tin], tokens_out: e[:tout],
                          cost: e[:cost], model: e[:model], source: "cli", actor: "shannon")
  end
  t.update_columns(created_at: spec[:created], completed_at: spec[:shipped], updated_at: at)
end

Release::DurationCache.refresh_recent!(limit: 3)

# Testing-phases demo: one task that walked the full testing-phase lifecycle with
# durable cert checkpoints, CI test-scope evidence and a G2 review gate run, so
# /tasks/testing-phases-demo renders each of the four v2 phase chips (Build →
# Local Certification → CI → Review) with a measured duration, and the
# /intelligence "Testing phase speed" chart has signal beyond the two shipped
# demos. The operator-approval stamps stay on the task (they are real devops
# data) but no longer project as a phase — v2 dropped Operator Acceptance.
tp_anchor = 3.hours.ago
tp = Task.create!(
  title: "Testing phases demo", slug: "testing-phases-demo", stage: "reviewed", priority: 1,
  metadata: { "devops" => {
    "kind" => "feature", "shape" => "ui+db", "repositories" => ["mcritchie-studio"],
    "approval_requested_at" => (tp_anchor + 40.minutes).iso8601,
    "approval_approved_at" => (tp_anchor + 70.minutes).iso8601
  } }
)
tp.task_events.delete_all
[
  { kind: TaskEvent::TRANSITION, from: "designed",  to: "building",  at: tp_anchor,              meta: {} },
  { kind: TaskEvent::CHECKPOINT, from: "building",  to: "cert",      at: tp_anchor + 10.minutes, meta: { "status" => "started" } },
  { kind: TaskEvent::CHECKPOINT, from: "building",  to: "cert",      at: tp_anchor + 15.minutes, meta: { "status" => "completed" } },
  { kind: TaskEvent::TRANSITION, from: "building",  to: "submitted", at: tp_anchor + 20.minutes, meta: {} },
  { kind: TaskEvent::TRANSITION, from: "submitted", to: "reviewed",  at: tp_anchor + 35.minutes, meta: {} }
].each do |e|
  tp.task_events.create!(kind: e[:kind], from_stage: e[:from], to_stage: e[:to],
                         occurred_at: e[:at], seconds_in_from: nil, source: "system", metadata: e[:meta])
end

# CI evidence for the v2 CI phase (submitted handoff → checks settle): two
# test-scope AgentActions like bin/ci-scope-capture ingests, so the demo's CI
# window closes at +24m (a 4-minute handoff after the +20m submission). The
# global AgentAction.delete_all wipe above keeps this reseed idempotent.
AgentAction.create!(session_id: "sess-tp-ci", kind: "test_scope", event_slug: "ci_lint",
                    result_slug: "pass", task_slug: tp.slug, occurred_at: tp_anchor + 23.minutes,
                    duration_ms: 90_000,
                    summary: "test scope ci_lint COMPLETED · ci · pass · bin/rubocop -f github · 1.5m")
AgentAction.create!(session_id: "sess-tp-ci", kind: "test_scope", event_slug: "ci_test",
                    result_slug: "pass", task_slug: tp.slug, occurred_at: tp_anchor + 24.minutes,
                    duration_ms: 300_000,
                    summary: "test scope ci_test COMPLETED · ci · pass · bin/rails test test:system · 5m")

# Testing-gates demo, on the same task: attempt-aware GATE verdicts so
# /tasks/testing-phases-demo also renders the "Testing gates" card — a DoR (builder) gate
# that failed once and passed on attempt 2 (exercising the retry count), a
# passed primary review lane, and a light lane still in flight.
# Idempotent reseed: gate runs are slug-keyed and Task.delete_all skips destroy
# callbacks, so prior runs survive a wipe and would inflate the attempt numbers
# below (the spec hard-asserts "attempt 2") — clear them first, mirroring the
# task_events.delete_all above.
tp.gate_runs.delete_all
GateRun.close!(subject_type: "task", subject_slug: tp.slug, key: "dor", success: false,
               sops: [{ "sop" => "full-suite", "cmd" => "bin/rails test", "result" => "fail", "duration_ms" => 412_000 }],
               now: tp_anchor + 8.minutes)
GateRun.open!(subject_type: "task", subject_slug: tp.slug, key: "dor", now: tp_anchor + 10.minutes)
GateRun.close!(subject_type: "task", subject_slug: tp.slug, key: "dor", success: true,
               sops: [{ "sop" => "full-suite", "cmd" => "bin/rails test", "result" => "pass", "duration_ms" => 405_000 },
                      { "sop" => "rubocop", "cmd" => "bin/rubocop", "result" => "pass", "duration_ms" => 21_000 },
                      { "sop" => "dor-check", "cmd" => "bin/dor-check #{tp.slug}", "result" => "pass" },
                      { "sop" => "ci", "result" => "pass" }],
               now: tp_anchor + 15.minutes)
GateRun.open!(subject_type: "task", subject_slug: tp.slug, key: "g2a_primary", actor: "carl",
              now: tp_anchor + 22.minutes)
GateRun.close!(subject_type: "task", subject_slug: tp.slug, key: "g2a_primary", success: true, actor: "carl",
               sops: [{ "sop" => "scout-report", "result" => "pass" }], now: tp_anchor + 33.minutes)
GateRun.open!(subject_type: "task", subject_slug: tp.slug, key: "g2b_light", actor: "shannon",
              now: tp_anchor + 22.minutes)

# Materialize every task's testing-phase projection (intel-shipped demos yield
# Build + legacy-fallback Review windows; the demo above yields all four v2
# phases). AFTER the gate runs + CI actions above — the v2 review phase anchors
# to the first G2 gate run and the CI phase settles on the captured CI actions,
# so materializing earlier would cache pre-evidence windows.
Task::TestingPhases.backfill!

# /mason/heartbeat demo: a representative agent-narrated EVENT trajectory so the
# learning heartbeat renders spans in the e2e env (capture is forward-only, so it
# is otherwise empty). Trimmed mirror of lib/tasks/atomic.rake's demo — a couple of
# closed spans, a final OPEN span (renders "…in progress"), and one pre-narration
# boot action captured with no span open (the read-only "Unlabeled" group). Mascot
# "snorlax" matches a seeded Pokémon above so the mascot resolves a real name.
hb_session = "e2e-heartbeat-0001"
hb_task = "atomic-action-capture"
# task_events.task_slug carries a foreign key, so the task the trajectory names is on
# file. Archived and inserted past the callbacks, so it adds no card to any board.
Task.insert_all([{ slug: hb_task, title: "Atomic Action Capture", stage: "archived",
                   created_at: Time.current, updated_at: Time.current }], unique_by: :slug)
hb_price = ->(tin, tout, model) { model ? (((tin * 5.0) + (tout * 25.0)) / 1_000_000.0).round(4) : 0 }
hb_base = 30.minutes.ago
hb_i = -1
hb_capture = lambda do |row|
  hb_i += 1
  AgentAction.capture(
    session_id: hb_session, task_slug: row[:task], mascot: (row.key?(:mascot) ? row[:mascot] : "snorlax"),
    kind: row[:kind], event_slug: row[:ev], result_slug: row[:rs], input: row[:in], outcome: row[:outcome] || "ok",
    summary: row[:sm], key_method: row[:km], key_method_lang: row[:kl],
    actor: row[:actor], model: row[:model], tokens_in: row[:ti].to_i, tokens_out: row[:to].to_i,
    cost: hb_price.call(row[:ti].to_i, row[:to].to_i, row[:model]), stage: row[:stage],
    occurred_at: hb_base + (hb_i * 30).seconds
  )
end

# Pre-narration boot (no span open yet) -> Unlabeled group.
hb_capture.call(kind: "boot", actor: "harness", stage: nil, mascot: nil, in: "spin up the session runtime",
                ev: "Spin up fresh session runtime", rs: "Session identity and model resolved")

hb_spans = [
  { category: "Explore", reason: "find the capture seam", outcome: "located the model and schema seam", stage: "building",
    km: "AgentAction.capture(session_id:, kind:, input:)", kl: "ruby",
    rows: [
      { kind: "explore", actor: "agent", task: hb_task, model: "claude-opus-4-8", ti: 9400, to: 360, in: "grep -rn AtomicEvent app/models", ev: "Explore the model and schema seam", rs: "Found the capture seam quickly", sm: "find the capture model seam", km: "grep -rn AtomicEvent app/models", kl: "bash" },
      { kind: "edit",    actor: "agent", task: hb_task, model: "claude-opus-4-8", ti: 6800, to: 2400, in: "app/views/heartbeat/_event_table.html.erb", ev: "Implement the event trajectory view", rs: "Controller view and helper written" }
    ] },
  { category: "Verify", reason: "run the unit suite", outcome: "green after a fix", stage: "building",
    rows: [
      { kind: "run-test", actor: "board", task: hb_task, outcome: "error", in: "bin/rails test test/views/heartbeat_event_table_test.rb", ev: "Run the unit test suite", rs: "One spec fails on null outcome" }
    ] },
  { category: "Workflow", reason: "certify and open the PR", outcome: nil, stage: "submitted",
    rows: [
      { kind: "open-pr",     actor: "agent", task: hb_task, model: "claude-opus-4-8", ti: 1800, to: 540, in: "gh pr create --base release", ev: "Open a pull request into release", rs: "PR opened task URL leading" },
      { kind: "review-wait", actor: "board", task: hb_task, outcome: "pending", in: "await senior QA verdict", ev: "Await senior QA review verdict", rs: "Submitted PR now in the queue" }
    ] }
]

hb_spans.each do |span|
  AgentActivity.open_event!(session_id: hb_session, category: span[:category], reason_slug: span[:reason],
                            task_slug: span[:rows].first[:task], mascot: "snorlax", stage: span[:stage],
                            opened_at: hb_base + ((hb_i + 1) * 30).seconds)
  span[:rows].each { |row| hb_capture.call(row) }
  next if span[:outcome].nil? # leave the final span open -> "…in progress"

  AgentActivity.close_event!(session_id: hb_session, outcome_slug: span[:outcome],
                             key_method: span[:km], key_method_lang: span[:kl],
                             closed_at: hb_base + (hb_i * 30).seconds + 5.seconds)
end

# Over-cap drilldown fixture: ONE AgentActivity holding 55 actions, 5 past the
# FEED_ACTIONS_PER_ACTIVITY cap — the drilldown e2e asserts the feed shows the
# 50 newest plus a "5 more actions omitted" tail row with the true count.
# (/agents/activities reads AgentActivity/AgentAction, NOT the legacy span aliases.)
cap_activity = AgentActivity.create!(
  session_id: "e2e-drilldown-cap-0001", category: "Verify",
  reason_slug: "sweep the full suite", opened_at: 20.minutes.ago, seq: 0
)
55.times do |i|
  AgentAction.create!(
    session_id: "e2e-drilldown-cap-0001", agent_activity_id: cap_activity.id,
    kind: "run-test", outcome: "ok", actor: "agent", seq: i + 1,
    event_slug: "Run suite slice #{i + 1}", result_slug: "Slice #{i + 1} green",
    input: "bin/rails test slice #{i + 1}", occurred_at: 20.minutes.ago + (i * 5).seconds
  )
end

# Stage-change status badge: one kind:"transition" TaskEvent inside the Explore span's
# window (that span opened at hb_base+30s, closed at +65s) so the heartbeat status
# column badges that span with the stage its task moved TO — the "building" board pill
# + color — instead of the generic "done". The Verify span (window +90..+95s) and the
# still-open Workflow span (window +120s.. ) see no in-window transition, so they keep
# their plain done / open badges — proving the fallback path too. Backfilled so it
# never spams the /deployments board during the e2e seed.
TaskEvent.create!(task_slug: hb_task, from_stage: "designed", to_stage: "building",
                  kind: "transition", occurred_at: hb_base + 45.seconds,
                  metadata: { "backfilled" => true })

# Mascot-evolution demo: a task whose Pokémon evolves at the two pipeline gates
# (submitted → Croconaw, reviewed → Feraligatr). The task-page e2e asserts the
# timeline shows the line progressing while historical cards keep their form.
# The Totodile line deliberately avoids slugs the unit suites create! ad hoc
# (Charmander, Snorlax, Chikorita…), so leftover e2e rows can't collide there.
[[158, "totodile", ["croconaw"]],
 [159, "croconaw", ["feraligatr"]],
 [160, "feraligatr", []]].each do |dex, slug, evolution|
  Pokemon.create!(dex: dex, name: slug.capitalize, slug: slug, generation: 2,
                  base: "totodile", evolution: evolution, baby: [],
                  sprite_url: "https://assets.mcritchie.studio/pokemon/#{dex}-#{slug}-sprite.png",
                  avatar_url: "https://assets.mcritchie.studio/pokemon/#{dex}-#{slug}-cropped.png")
end
SessionMascot.create!(session_id: "sess-evolution-demo", mascot_slug: "totodile")
evolution_task = Task.create!(
  title: "Mascot evolution demo",
  slug: "mascot-evolution-demo",
  description: "Fixture for the mascot-evolution timeline e2e — Totodile submits as itself, reviews as Croconaw, assembles as Feraligatr.",
  stage: "designed",
  priority: 1,
  metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"],
                            "session_id" => "sess-evolution-demo" } }
)
evolution_task.build!
evolution_task.submit!
evolution_task.review!
evolution_task.assemble!

# ── Distillation pipeline · Test runs band + a gradeable test-run insight ──────
# A couple of release test-scope VERDICTS (kind:test_scope with a pass|fail
# result_slug) so the pipeline's "Test runs" band renders, plus a banked Mason
# grade on the passing one so it also surfaces as a Column-2 insight carrying an
# ACTION Confirm button (the confirm-of-action path). The scope keys resolve to
# phase/tier/host via config/devops_test_suites.yml at render.
test_run_pass = AgentAction.create!(
  session_id: "sess-test-runs", kind: "test_scope", event_slug: "ship_test_gate",
  result_slug: "pass", task_slug: hb_task, occurred_at: Time.current, duration_ms: 12_300,
  summary: "test scope ship_test_gate COMPLETED · mcritchie-studio · pass · " \
           "141 runs, 320 assertions, 0 failures, 0 errors · 12.3s · bin/rails test"
)
AgentAction.create!(
  session_id: "sess-test-runs", kind: "test_scope", event_slug: "qa_up_smoke",
  result_slug: "fail", occurred_at: Time.current, duration_ms: 4_200,
  summary: "test scope qa_up_smoke FAILED · qa · fail · http 503 · 4.2s · /up poll"
)
ActionGrade.create!(agent_action: test_run_pass, grader: "mason", disposition: "good",
                    slug: "ship gate stayed green").bank!

# Model-pricing demo: two REAL production sessions replayed verbatim (a pokedex
# feature run on claude-opus-4-8, a testing-gates run on claude-fable-5) so
# /admin/model_pricing shows a genuine last-session summary + activity feed per
# model, and the rate sliders move real, non-zero totals. Rows captured from prod
# agent_activities (model + tokens + cache + cost); opened_at re-anchored to now
# so each is the most recent session for its model. AgentActivity is cleared by
# AgentActivity.delete_all above, so this reseeds cleanly.
require "csv"
model_pricing_bases = {
  "4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c" => 90.minutes.ago, # opus-4-8 · pokedex feature
  "ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca" => 40.minutes.ago  # fable-5 · testing gates
}
model_pricing_rows = <<~CSV
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,0,Explore,scope newest-unique pokedex feature,claude-opus-4-8,276425,61573,2478225,4.4769
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,1,Workflow,create task + worktree for pokedex feature,claude-opus-4-8,12077,6277,1065869,0.7653
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,2,Edit,implement newest first-seen read model,claude-opus-4-8,111512,99085,5437665,5.8910
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,3,Verify,run focused pokedex tests,claude-opus-4-8,54601,46034,8006367,5.4942
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,4,Clarify,await operator visual approval,claude-opus-4-8,8751,3603,1036550,0.6630
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,5,Version,"commit, certify, dor-check, PR",claude-opus-4-8,541668,67639,6219598,8.1855
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,6,Verify,re-cert in clean env,claude-opus-4-8,4098,673,606215,0.3425
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,7,Version,push branch + open PR into release,claude-opus-4-8,47282,37387,6743170,4.6007
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,8,Explore,map token/cost capture pipeline for accuracy fix,claude-opus-4-8,56359,90638,5597535,5.4169
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,9,Plan,align fix scope with operator,claude-opus-4-8,92169,51313,7013146,5.3649
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,10,Edit,build UsagePricing module + delegate both paths,claude-opus-4-8,250613,194509,43323316,28.0886
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,11,Version,"commit, cert, dor-check, PR",claude-opus-4-8,76005,64122,30216226,17.1849
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,12,Explore,enumerate all devops testing stages from config,claude-opus-4-8,74769,26227,5882463,4.0640
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,14,Edit,cap parallel test workers in full-suite-check,claude-opus-4-8,305786,298467,77261117,49.1313
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,15,Explore,diagnose pg fork-crash blocking all local certs,claude-opus-4-8,62361,60450,7706496,5.9861
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,16,Workflow,pivot to Task B observability off clean release,claude-opus-4-8,24009,22614,10524504,6.0663
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,17,Explore,map projection + TaskEvent + approval + timeline for phase observability,claude-opus-4-8,2419915,542652,126943108,100.8621
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,18,Workflow,deploy-with-task: ship Task B to prod,claude-opus-4-8,6957,8172,683925,0.6158
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,19,Explore,orient on PR #457 diff,claude-opus-4-8,12976,13952,921168,0.9391
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,20,Verify,verify fix commit 977c77d5,claude-opus-4-8,21426,8554,2308808,1.5824
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,21,Workflow,sweep Task B onto release + QA,claude-opus-4-8,8595,7773,889500,0.7231
  4c4fb1ab-70e1-4c6b-8e58-e691e1e9cd5c,22,Explore,Read qa-release SOP before sweep,claude-opus-4-8,6124,840,598468,0.3815
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,0,Plan,orient: testing gates redesign,claude-fable-5,418195,104127,2347180,15.6379
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,1,Workflow,create gate-runs production task,claude-fable-5,44876,17460,2240863,4.0053
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,2,Explore,read producer + model idioms,claude-fable-5,124652,36217,2991705,7.2901
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,3,Edit,gate_runs migration + GateRun model,claude-fable-5,33764,24141,3886264,5.7656
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,4,Edit,wire G1 producers into cert + dor scripts,claude-fable-5,115525,75949,24898710,30.9782
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,5,Verify,rubocop + record checks + cert,claude-fable-5,36046,28538,13077242,15.2177
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,6,Workflow,"full-cycle: read SOP, run cycle",claude-fable-5,40695,16131,4898077,6.4374
  ebb5f0a0-76ce-484c-b8c7-443b9b8bd9ca,7,Explore,orient: read pr-review SOP,claude-fable-5,1740,267,294534,0.3427
CSV
CSV.parse(model_pricing_rows.strip, headers: false).each do |session_id, seq, category, reason, model, tin, tout, cread, cost|
  opened = model_pricing_bases.fetch(session_id) + (seq.to_i * 30).seconds
  AgentActivity.create!(
    session_id: session_id, seq: seq.to_i, category: category, reason_slug: reason, model: model,
    tokens_in: tin.to_i, tokens_out: tout.to_i, cache_read_tokens: cread.to_i, cost: cost.to_d,
    opened_at: opened, closed_at: opened + 20.seconds
  )
end

# GitHub Actions panel on /deployments: a passed CI run so the panel renders a
# normal status-pilled row on the board.
GithubWorkflowRun.create!(
  repo: "mcritchie/mcritchie-studio", run_id: 5_000_001, status: "completed", conclusion: "success",
  workflow_name: "CI", head_sha: "9f2c1b7ad4e5c60f1e2d3a4b5c6d7e8f90123456", head_branch: "release",
  html_url: "https://github.com/mcritchie/mcritchie-studio/actions/runs/5000001", run_started_at: 20.minutes.ago
)

# CI progress bars (feature: visual-ci-progress-bars): a submitted task whose PR has
# a live GitHub CI run, plus a CI run on the release-branch tip, so the board e2e can
# assert the task-card "X / Y checks" meter and the Next Release G3 bar. Ci::ProgressReader
# resolves the SHA from these rows (owner McRitchie-Studio, the reader's DEFAULT_OWNER — the
# panel rows above use a legacy owner and are repo-scoped away), then folds the counts
# from CI_PROGRESS_FIXTURES (playwright webServer env) keyed by these SHAs — no network.
# run_started_at is OLDER than the panel runs above so latest_per_workflow (global, one
# row per workflow_name) still shows those on the /deployments Actions panel.
Task.create!(
  slug: "e2e-ci-progress-demo", title: "E2E CI progress demo", stage: "submitted", priority: 1,
  agent_slug: "shannon",
  metadata: { "devops" => {
    "branch" => "feat/ci-progress-e2e",
    "repositories" => ["mcritchie-studio"],
    "pr_url" => "https://github.com/McRitchie-Studio/mcritchie-studio/pull/900"
  } }
)
GithubWorkflowRun.create!(
  repo: "McRitchie-Studio/mcritchie-studio", run_id: 5_000_101, status: "in_progress",
  workflow_name: "CI", head_sha: "e2e-task-sha", head_branch: "feat/ci-progress-e2e",
  html_url: "https://github.com/McRitchie-Studio/mcritchie-studio/actions/runs/5000101", run_started_at: 30.minutes.ago
)
GithubWorkflowRun.create!(
  repo: "McRitchie-Studio/mcritchie-studio", run_id: 5_000_102, status: "completed", conclusion: "success",
  workflow_name: "CI", head_sha: "e2e-rel-sha", head_branch: "release",
  html_url: "https://github.com/McRitchie-Studio/mcritchie-studio/actions/runs/5000102", run_started_at: 30.minutes.ago
)

# The other two release lanes' G3 CI, as LIVE CiCheckJob rows (no fixture entry needed):
# turf-monster still RUNNING (amber) and mcritchie-industries FAILED (red). Those two states colour the
# marks the Assembling meter draws, and e2e/release_meter_fit.spec.js measures the contrast
# of whatever is on screen — so without these, two of the four tones ship unmeasured. That
# is not hypothetical: the red pair was reverted to a failing shade during review and every
# spec stayed green, because no red meter was ever rendered.
[
  ["turf-monster", "e2e-rel-tm-sha", 5_000_104, 5, 3, nil],
  ["mcritchie-industries", "e2e-rel-mci-sha", 5_000_105, 6, 0, "failure"]
].each do |repo, sha, run_id, passed, pending, failure|
  GithubWorkflowRun.create!(
    repo: "McRitchie-Studio/#{repo}", run_id: run_id, status: (pending.positive? ? "in_progress" : "completed"),
    conclusion: (pending.positive? ? nil : "failure"),
    workflow_name: "CI", head_sha: sha, head_branch: "release",
    html_url: "https://github.com/McRitchie-Studio/#{repo}/actions/runs/#{run_id}", run_started_at: 30.minutes.ago
  )
  job_id = run_id * 10
  passed.times do |i|
    CiCheckJob.create!(repo: "McRitchie-Studio/#{repo}", job_id: job_id + i, run_id: run_id, head_sha: sha,
                       head_branch: "release", workflow_name: "CI", name: "pass-#{i}",
                       status: "completed", conclusion: "success")
  end
  pending.times do |i|
    CiCheckJob.create!(repo: "McRitchie-Studio/#{repo}", job_id: job_id + 50 + i, run_id: run_id, head_sha: sha,
                       head_branch: "release", workflow_name: "CI", name: "run-#{i}",
                       status: "in_progress", conclusion: nil)
  end
  next if failure.blank?

  CiCheckJob.create!(repo: "McRitchie-Studio/#{repo}", job_id: job_id + 90, run_id: run_id, head_sha: sha,
                     head_branch: "release", workflow_name: "CI", name: "zz-failing-check",
                     status: "completed", conclusion: failure)
end

# LIVE CI progress (feature: live-ci-progress-updates): a submitted task whose PR
# CI is recorded per-check as CiCheckJob rows — the workflow_job webhook path, NOT
# CI_PROGRESS_FIXTURES. Its SHA is deliberately ABSENT from the playwright fixture
# map, so a bar here can come ONLY from these live rows (5 of 8 passed) — the board
# e2e proves Ci::ProgressReader folds ingested jobs, and the stable #ci-progress
# slot is present so a real workflow_job push can morph just this bar with no reload.
Task.create!(
  slug: "e2e-live-ci-progress-demo", title: "E2E live CI progress demo", stage: "submitted", priority: 1,
  agent_slug: "shannon",
  metadata: { "devops" => {
    "branch" => "feat/ci-progress-live-e2e",
    "repositories" => ["mcritchie-studio"],
    "pr_url" => "https://github.com/McRitchie-Studio/mcritchie-studio/pull/901"
  } }
)
GithubWorkflowRun.create!(
  repo: "McRitchie-Studio/mcritchie-studio", run_id: 5_000_103, status: "in_progress",
  workflow_name: "CI", head_sha: "e2e-live-task-sha", head_branch: "feat/ci-progress-live-e2e",
  html_url: "https://github.com/McRitchie-Studio/mcritchie-studio/actions/runs/5000103", run_started_at: 25.minutes.ago
)
e2e_live_job_id = 5_100_000
5.times do |i|
  CiCheckJob.create!(repo: "McRitchie-Studio/mcritchie-studio", job_id: e2e_live_job_id + i, run_id: 5_000_103,
                     head_sha: "e2e-live-task-sha", head_branch: "feat/ci-progress-live-e2e",
                     workflow_name: "CI", name: "check-#{i}", status: "completed", conclusion: "success")
end
3.times do |i|
  CiCheckJob.create!(repo: "McRitchie-Studio/mcritchie-studio", job_id: e2e_live_job_id + 5 + i, run_id: 5_000_103,
                     head_sha: "e2e-live-task-sha", head_branch: "feat/ci-progress-live-e2e",
                     workflow_name: "CI", name: "pending-#{i}", status: "in_progress")
end

# News + Content pipeline boards (rebased onto the studio/board primitive). A few cards
# per stage so the board e2e specs can assert the card/dropzone contract and drive a real
# reorder (two-plus cards in one column). set_initial_position 100-spaces them per stage.
3.times { |i| News.create!(title: "E2E News New #{i + 1}", stage: "new", author: "Wire") }
News.create!(title: "E2E News Reviewed", stage: "reviewed")
News.create!(title: "E2E News Archived", stage: "archived")

3.times { |i| Content.create!(title: "E2E Content Idea #{i + 1}", stage: "idea", workflow: "video") }
Content.create!(title: "E2E Content Hook", stage: "hook", workflow: "video")

# The rapper-replace inspection gate, on the Person-anchored model. Seeded so
# the pair and QB slots read REUSE and the skill slot reads GENERATE — the mix
# the gate exists to show, and the empty slot the operator spec fills.
#
# Chase deliberately gets NO character sheet in any colorway: one in another
# jersey would decide `reskin` rather than `generate`, and the spec's
# attach-then-approve walk needs a slot with nothing on file.
#
# ArtifactSubject is cleared EXPLICITLY. `Artifact.delete_all` skips callbacks,
# so `dependent:` never fires and the join rows outlive their artifact — on a
# reused test database those orphans are read by Artifact.matching through the
# association and decide slots that no longer have an image.
ArtifactSubject.delete_all
Artifact.delete_all
# Same reason as ArtifactSubject above, one table over: `Appearance.delete_all`
# skips callbacks, so `dependent: :destroy` never fires and the candidate
# photographs outlive the look they were judged for.
AppearanceReferencePhoto.delete_all
Appearance.delete_all
Person.where(last_name: %w[Burrow Chase]).destroy_all

burrow = Person.create!(first_name: "Joe", last_name: "Burrow", athlete: true)
chase  = Person.create!(first_name: "JaMarr", last_name: "Chase", athlete: true)
bw = Appearance.create!(person_slug: burrow.slug, descriptor: "Bengals white", colorway: "white")
Appearance.create!(person_slug: burrow.slug, descriptor: "Navy suit",
                   generation_notes: "Tailored navy suit, press-conference lighting.")
cw = Appearance.create!(person_slug: chase.slug, descriptor: "Bengals white", colorway: "white")

e2e_gate = Content.create!(
  title: "E2E Burrow And Chase", workflow: "rapper_replace", stage: "idea",
  qb_player_slug: burrow.slug, skill_player_slug: chase.slug,
  game_facts: { "winner_slug" => "cincinnati-bengals",
                "away_team_slug" => "cincinnati-bengals",
                "home_team_slug" => "jacksonville-jaguars" }
)

sheet = Artifact.create!(kind: "character_sheet", image_url: "/icon.png", source: "chatgpt",
                         approved_at: Time.current)
sheet.subjects.create!(person_slug: burrow.slug, appearance_slug: bw.slug, role: "qb", ordinal: 1)

pair = Artifact.create!(kind: "pair", image_url: "/icon.png", source: "chatgpt",
                        approved_at: Time.current)
pair.subjects.create!(person_slug: burrow.slug, appearance_slug: bw.slug, role: "qb", ordinal: 1)
pair.subjects.create!(person_slug: chase.slug,  appearance_slug: cw.slug, role: "skill", ordinal: 2)

puts "  e2e gate content: #{e2e_gate.slug} (burrow=#{burrow.slug} chase=#{chase.slug})"

# THE CHARACTER-MODEL PAGE — /people/<person>/models/<look>. Drives
# character_model_page.spec.js: the input half, the output half, and the arrow
# between them.
#
# A DEDICATED PERSON, not Burrow above, because this fixture needs a look carrying
# reference photographs AND a minted identity, and the artifact-gate specs read
# Burrow's looks for a different question. Sharing one would make either spec's
# failure ambiguous.
#
# THE IDENTITY IS A FIXTURE. Nothing here calls Higgsfield: a real mint costs money
# and a real poll needs a credential, so the id and the `completed` status are
# written straight onto the row. That is the whole point of the seam — the page
# reads columns, so it can be driven to any state the vendor can put us in without
# paying the vendor.
#
# THE PHOTO URLs ARE REAL AND EXTERNAL, and they are never fetched during the run:
# a signed-in spec installs `blockThirdPartyRequests`, which aborts cross-origin
# subresources. They are absolute https URLs rather than local asset paths because
# Appearances::FetchableUrl refuses a relative one, so a local path would be
# filtered out of the identity's list and the "built from N photos" count would
# quietly disagree with the gallery.
Person.where(last_name: "Lockfixture").destroy_all
model_person = Person.create!(first_name: "Drew", last_name: "Lockfixture", athlete: true)
e2e_look = Appearance.create!(
  person_slug: model_person.slug, descriptor: "Seahawks home", colorway: "navy",
  reference_url: "https://upload.wikimedia.org/wikipedia/commons/thumb/5/50/Drew_Lock.JPG/500px-Drew_Lock.JPG",
  higgsfield_reference_id: "1af15765-4e2c-4f91-9c3a-0b6d7e8f9a01",
  higgsfield_reference_status: "completed",
  higgsfield_reference_synced_at: 20.minutes.ago
)

# THREE CHOSEN SEARCH HITS AND THREE REJECTED, one per rejection reason, because the
# reject half is the half a reviewer has to be able to see working. With the
# operator's own `reference_url` as the floor that is FOUR photographs in the
# identity, which is the number the output half prints.
# THE FACE SCORES ARE FIXTURES, not classifier output: nothing in the e2e run
# calls Anthropic. They carry the ORDER the ranking produces, because that order is
# what the spec asserts — a bare-faced photograph ahead of every helmet, and a
# scanned book page rejected outright.
#
# Note the provider's own `position` deliberately DISAGREES with the face order:
# the helmet is hit 1 and the bare face is hit 2. A spec that passed with the two
# in agreement would not be able to tell the new ranking from the old one.
[
  { url: "https://upload.wikimedia.org/wikipedia/commons/thumb/3/30/Drew_Lock_12_18_2023.jpg/500px-Drew_Lock_12_18_2023.jpg",
    title: "Drew Lock, 18 December 2023 (helmet)", host: "https://commons.wikimedia.org/wiki/File:Drew_Lock_12_18_2023.jpg",
    position: 1, chosen: true, w: 686, h: 930, face: 0.15, mime: "image/jpeg" },
  { url: "https://upload.wikimedia.org/wikipedia/commons/thumb/1/10/Drew_Lock_10_22_2023.jpg/500px-Drew_Lock_10_22_2023.jpg",
    title: "Drew Lock, 22 October 2023 (bare face)", host: "https://commons.wikimedia.org/wiki/File:Drew_Lock_10_22_2023.jpg",
    position: 2, chosen: true, w: 556, h: 780, face: 0.92, mime: "image/jpeg" },
  { url: "https://upload.wikimedia.org/wikipedia/commons/thumb/5/59/WFT_vs._Broncos_%2851651272550%29.jpg/500px-WFT_vs._Broncos_%2851651272550%29.jpg",
    title: "WFT vs. Broncos", host: "https://commons.wikimedia.org/wiki/File:WFT_vs._Broncos_(51651272550).jpg",
    position: 3, chosen: true, w: 3207, h: 2135, face: 0.15, mime: "image/jpeg" },
  { url: "https://upload.wikimedia.org/wikipedia/commons/thumb/7/7a/1976_Penn_State_Nittany_Lions_media_guide.pdf/page1-500px-1976_Penn_State_Nittany_Lions_media_guide.pdf.jpg",
    title: "1976 Penn State Nittany Lions media guide", host: "https://commons.wikimedia.org/wiki/File:1976_Penn_State_Nittany_Lions_media_guide.pdf",
    position: 4, chosen: false, face: 0.0, mime: "application/pdf",
    reason: AppearanceReferencePhoto::REJECTED_NOT_A_PHOTO },
  { url: "http://127.0.0.1:9999/internal-probe.png",
    title: "A URL no remote fetcher should follow", host: nil,
    position: 5, chosen: false, reason: AppearanceReferencePhoto::REJECTED_UNFETCHABLE },
  { url: "https://commons.wikimedia.org/wiki/Special:FilePath/Drew_Lock.JPG?width=500",
    title: "The same photograph, served from the file page",
    host: "https://commons.wikimedia.org/wiki/File:Drew_Lock.JPG",
    position: 6, chosen: false, reason: AppearanceReferencePhoto::REJECTED_DUPLICATE }
].each do |row|
  AppearanceReferencePhoto.create!(
    appearance_slug: e2e_look.slug, image_url: row[:url], page_url: row[:host],
    title: row[:title], source: AppearanceReferencePhoto::SOURCE_SEARCH,
    query: "Drew Lockfixture Seattle Seahawks", position: row[:position],
    width: row[:w], height: row[:h], chosen: row[:chosen], face_score: row[:face],
    mime_type: row[:mime], rejection_reason: row[:reason], found_at: 30.minutes.ago
  )
end

# ONE GENERATED IMAGE pinned to that identity, so the output half has something in
# it. A LOCAL asset path on purpose: this one is rendered as an artifact rather than
# read as a reference, so it never meets FetchableUrl, and a local path keeps the
# output half painting with the network blocked.
model_shot = Artifact.create!(kind: "character_sheet", image_url: "/icon.png",
                              source: "higgsfield", approved_at: Time.current)
model_shot.subjects.create!(person_slug: model_person.slug, appearance_slug: e2e_look.slug,
                            role: "qb", ordinal: 1)

puts "  e2e character model: /people/#{model_person.slug}/models/#{e2e_look.slug} " \
     "(#{AppearanceReferencePhoto.where(appearance_slug: e2e_look.slug).count} candidates)"

# --- /model_pipeline — ONE LOOK IN EVERY LANE ---------------------------------
#
# The swim-lane board derives a look's lane from what the look HAS
# (Appearances::LookReading), so the only way to seed a lane is to give a look the
# evidence for it. Every lane needs a card or e2e/model_pipeline_board.spec.js is
# asserting against an empty column, which proves nothing.
#
# A DEDICATED SURNAME, and every row local. These people exist only for this board, so
# no other spec's counts move when a lane is added here; and nothing below reaches a
# network — the cached headshot is an ImageCache row (ImageCache#url is pure string
# building) and the delivered image is a local asset path.
Person.where(last_name: "Lanefixture").find_each do |stale|
  Athlete.where(person_slug: stale.slug).destroy_all
  stale.destroy
end

# `jersey_number` fills per athlete on demand (Athletes::AcquireOrValidate), never by a
# backfill, so BOTH states are ordinary on a real board and the spec asserts both: the
# Designed athlete below carries a number, everyone else is left without one.
lane_athlete = lambda do |first_name, team_slug, jersey_number: nil|
  person = Person.create!(first_name: first_name, last_name: "Lanefixture", athlete: true)
  Athlete.create!(person_slug: person.slug, sport: "football", position: "QB",
                  team_slug: team_slug, jersey_number: jersey_number,
                  height_inches: 76, weight_lbs: 225)
end

lane_headshot = lambda do |athlete|
  ImageCache.create!(owner: athlete, purpose: "headshot", variant: "400",
                     s3_key: "headshots/nfl/#{athlete.team_slug}/#{athlete.person_slug}/400.png",
                     content_type: "image/png", bytes: 48_000)
end

lane_candidates = lambda do |look, count, chosen|
  count.times do |i|
    AppearanceReferencePhoto.create!(
      appearance_slug: look.slug, image_url: "https://example.com/#{look.slug}/c#{i}.jpg",
      source: AppearanceReferencePhoto::SOURCE_SEARCH, chosen: i < chosen,
      position: i + 1, width: 600, height: 800, face_score: 0.8
    )
  end
end

# DESIGNED — names no uniform at all, so nothing can be told what to generate.
Appearance.create!(person_slug: lane_athlete.call("Designed", "seattle-seahawks",
                                                  jersey_number: 12).person_slug,
                   descriptor: "Unnamed look")

# DEFINED — a uniform named and no photograph anywhere.
Appearance.create!(person_slug: lane_athlete.call("Defined", "seattle-seahawks").person_slug,
                   descriptor: "Seahawks home", colorway: "seahawks home")

# SOURCE — our cached headshot and nothing else. Nobody has judged it, so no selection
# has been made and the lane is honest about that.
source_athlete = lane_athlete.call("Sourced", "seattle-seahawks")
lane_headshot.call(source_athlete)
Appearance.create!(person_slug: source_athlete.person_slug,
                   descriptor: "Seahawks white", colorway: "seahawks white")

# MODEL — a chosen reference set, nothing generated.
lane_candidates.call(
  Appearance.create!(person_slug: lane_athlete.call("Modelled", "seattle-seahawks").person_slug,
                     descriptor: "Seahawks navy", colorway: "seahawks navy"), 12, 5
)

# GENERATION — a delivered image, carrying the generator that made it as DATA.
delivered_athlete = lane_athlete.call("Delivered", "seattle-seahawks")
lane_headshot.call(delivered_athlete)
delivered_look = Appearance.create!(person_slug: delivered_athlete.person_slug,
                                    descriptor: "Seahawks game", colorway: "seahawks game")
lane_candidates.call(delivered_look, 10, 4)
Artifact.create!(kind: "character_sheet", image_url: "/icon.png", source: "a-generator")
        .subjects.create!(person_slug: delivered_look.person_slug,
                          appearance_slug: delivered_look.slug, ordinal: 1)

# GENERATION, a SECOND card — the reorder spec needs two in one lane to reverse.
second_delivered = lane_athlete.call("Redelivered", "seattle-seahawks")
lane_headshot.call(second_delivered)
second_look = Appearance.create!(person_slug: second_delivered.person_slug,
                                 descriptor: "Seahawks throwback", colorway: "seahawks throwback")
lane_candidates.call(second_look, 10, 4)
Artifact.create!(kind: "character_sheet", image_url: "/icon.png", source: "another-generator")
        .subjects.create!(person_slug: second_look.person_slug,
                          appearance_slug: second_look.slug, ordinal: 1)

# TRADED — the freshness case. The look captured a team the athlete has since left, so it
# comes BACK to Defined from wherever its work reached, and its hand placement is set aside.
traded_athlete = lane_athlete.call("Traded", "denver-broncos")
lane_headshot.call(traded_athlete)
traded_look = Appearance.create!(person_slug: traded_athlete.person_slug,
                                 descriptor: "Previous team game", colorway: "previous team game",
                                 # A look may only name a team on file, and this seed files one
                                 # (the Bills): still not the athlete's Broncos, so still traded.
                                 team_slug: coach_team.slug, stage: "generation")
lane_candidates.call(traded_look, 9, 4)
Artifact.create!(kind: "character_sheet", image_url: "/icon.png", source: "a-generator")
        .subjects.create!(person_slug: traded_look.person_slug,
                          appearance_slug: traded_look.slug, ordinal: 1)

lane_board = Appearances::Pipeline.build
puts "  e2e model pipeline: " + lane_board[:lanes].map { |l| "#{l.key} #{l.total}" }.join(", ")

# Triage inbox: one open finding for the promote flow (triage_promote.spec.js
# promotes it — a MUTATING spec, so it must never carry @qa-readonly).
TriageFinding.delete_all
TriageFinding.create!(title: "E2E Promotable Finding", body: "A follow-up worth a task.",
                      source: "e2e-seed", repo: "mcritchie-studio")

# The /deployments DESK PANEL. The desk ledger moved off a markdown file
# and onto the board (a teardown row written from the primary checkout lands on `main` and can
# never be committed — 98 rows were stranded that way), so the panel needs desks to show:
# live ones with a safety account each, a finished one with the reason it was safe to take,
# and one open record the newest snapshot did not see — the "left without a teardown record"
# case, which is the defect detector and must be visible in a browser.
DeskRecord.delete_all
DeskSnapshot.delete_all

e2e_desk = lambda do |slug, **overrides|
  {
    "label" => "mcritchie-studio/#{slug}", "app" => "mcritchie-studio", "task" => slug,
    "worktree" => "/Users/alex/projects/mcritchie-studio/.worktrees/#{slug}",
    "branch" => "feat/#{slug}", "head" => "e2e#{slug.length}beef", "dirty" => false,
    "health" => "down", "app_port" => 3050, "redis_db" => 30,
    "cleanup_candidate" => false, "withheld_reason" => "a builder is live-claiming it",
    "cleanup_rationale" => nil
  }.merge(overrides)
end

DeskRecord.file!(
  worktree_path: "/Users/alex/projects/mcritchie-studio/.worktrees/e2e-desk-finished",
  label: "mcritchie-studio/e2e-desk-finished", app_slug: "mcritchie-studio",
  status: "removed", resolved_on: Date.new(2026, 8, 18), source: "remove", safety: "merged",
  reason: "Hidden worktree; branch `feat/e2e-desk-finished` is clean and HEAD e2ebeef1 is contained in origin/accepted."
)

DeskRecord.sync!(
  "generated_at" => Time.current.utc.iso8601,
  "projects_dir" => "/Users/alex/projects",
  "capacity" => { "floor" => 20, "step" => 10, "current" => 55, "used" => 25, "free" => 30, "physical_max" => 64 },
  "summary" => { "worktrees" => 3, "dirty_worktrees" => 1, "withheld" => 2, "cleanup_candidates" => 1 },
  "worktrees" => [
    e2e_desk.call("e2e-desk-held"),
    e2e_desk.call("e2e-desk-dirty", "dirty" => true),
    e2e_desk.call("e2e-desk-free", "cleanup_candidate" => true, "withheld_reason" => nil,
                  "cleanup_rationale" => "merged into origin/accepted, tree clean, no live claim")
  ]
)

DeskRecord.file!(
  worktree_path: "/Users/alex/projects/mcritchie-studio/.worktrees/e2e-desk-vanished",
  label: "mcritchie-studio/e2e-desk-vanished", app_slug: "mcritchie-studio",
  status: "live", last_seen_at: 1.day.ago
)

# --- /communications ---------------------------------------------------------
# Four rows that make the page's two claims checkable in a browser: that asks
# sort above the raw stream, and that each filter narrows to what it names.
# Synthetic entities and addresses only — this repo is PUBLIC.
Communication.delete_all

Communication.create!(
  kind: "general", channel: "fathom", entity: "e2e-entity", external_id: "e2e-f-1",
  occurred_at: 9.days.ago, subject: "E2E kickoff call transcript",
  participants: [ { "name" => "E2E Person", "email" => "person@example.test", "role" => "advisor", "side" => "theirs" } ]
)
Communication.create!(
  kind: "general", channel: "sms", entity: "e2e-other-entity", external_id: "e2e-s-1",
  occurred_at: 2.hours.ago, subject: "E2E quick confirmation"
)
Communication.create!(
  kind: "ask", channel: "email", entity: "e2e-entity", external_id: "e2e-e-1",
  occurred_at: 1.hour.ago, status: "open",
  ask_text: "E2E: draft a reply about the revised schedule.",
  key_points: [ "E2E point: the date moved", "E2E point: the figure did not" ]
)
Communication.create!(
  kind: "ask", channel: "email", entity: "e2e-entity", external_id: "e2e-e-2",
  occurred_at: 3.days.ago, status: "delivered",
  ask_text: "E2E: ask for the appraisal summary.",
  deliverable_url: "https://mail.google.com/mail/u/0/#drafts?compose=e2edraft"
)
# Labelled on the page, body never rendered.
Communication.create!(
  kind: "general", channel: "call", entity: "e2e-entity", external_id: "e2e-p-1",
  occurred_at: 1.day.ago, subject: "E2E counsel call",
  body_text: "e2e-privileged-body-marker", privileged: true
)

puts "Seeded: #{User.count} users, #{Agent.count} agents, #{Task.count} tasks, #{Activity.count} activities, #{Coach.count} coaches, #{Release.count} releases, #{AgentAction.count} agent actions, #{AgentActivity.count} agent activities, #{GithubWorkflowRun.count} github runs, #{News.count} news, #{Content.count} content, #{Communication.count} communications"

# /credentials — the credential census (records only, no secret values) and an
# ACTIVE Studio workspace, so e2e/credentials_matrix.spec.js has a proven Google
# grant to read. The census seed is the same file development loads.
load Rails.root.join("db/seeds/59_credentials.rb")
WorkspaceAccount.create!(domain: "mcritchie.studio", entity: "mcritchie-studio", status: "active")

# /stack — the client roster (tier, domain, Resend); software is derived from it
# and the census above. e2e/stack_page.spec.js reads it.
load Rails.root.join("db/seeds/60_stack_clients.rb")

# /build gallery — three LIVE showcase apps from the admin, so the "Built with
# McRitchie Studio" row has enough cards to scroll (e2e/build_gallery.spec.js).
gallery_admin = User.find_by!(email: "alex@test.com")
# Names NO spec claims: e2e/build_funnel.spec.js claims league-hub, coin-toss
# and chess-club, and a live seed row holding one of those makes its claim fail
# as taken. (The real showcase apps, prisoners-dilemma and the rest, are
# reserved by their config/satellites.yml rows, so no spec can claim them.)
AppRequest.create!(prompt: "A trivia night scoreboard: teams, rounds and a live leaderboard.", user: gallery_admin)
  .queue!("trivia-night").update!(status: "live")
# Two real showcase apps, so the spec sees the `lead` order of
# config/build_examples.yml (Cyvasse, Turf Monster, Prisoners Dilemma, Rantly) and real
# screenshots. Their names are reserved, so queue! refuses them: queue a
# placeholder, then give it the real subdomain, as production holds it.
{ "prisoners-dilemma" => "A prisoner's dilemma tournament: pick or write a strategy and see the leaderboard.",
  "rantly" => "Rantly: a Twitter rival for people who need more room to rant." }.each do |sub, prompt|
  AppRequest.create!(prompt: prompt, user: gallery_admin).queue!("zz-seed-#{sub}")
    .update_columns(subdomain: sub, status: "live")
end

# /unsubscribe — one reader with fixed tokens, reached from one broadcast, so
# e2e/unsubscribe.spec.js can walk unsubscribe then resubscribe.
StagedEmail.delete_all # holds FKs to deliveries, broadcasts and contacts
EmailEvent.delete_all
BroadcastDelivery.delete_all
Broadcast.delete_all
Contact.delete_all
unsubscribe_reader = Contact.create!(email: "reader@example.com", unsubscribe_token: "e2e-unsubscribe-token")
Broadcast.create!(slug: "e2e-cyvasse-is-back", subject: "Cyvasse is back", template_key: "cyvasse_is_back")
  .deliveries.create!(contact: unsubscribe_reader, token: "e2e-delivery-token", sent_at: Time.current)

# /contacts — six contacts on the default list (cyvasse-legacy), one per state the
# stat tiles count, and one of them emailed with an open and a click
# (e2e/contacts_page.spec.js). The unsubscribe reader above carries no tag, so the
# unsubscribe spec's walk never moves these counts.
contacts_broadcast = Broadcast.find_by!(slug: "e2e-cyvasse-is-back")
{ "valid@example.com" => "valid", "catchall@example.com" => "catch-all", "unknown@example.com" => "unknown",
  "undeliverable@example.com" => "invalid", "fresh-one@example.com" => nil, "fresh-two@example.com" => nil }.each do |email, status|
  contact = Contact.create!(email: email, first_name: email.split("@").first.capitalize, source: "cyvasse", tags: ["cyvasse-legacy"])
  contact.record_verification!(status: status, sub_status: ("mailbox_not_found" if status == "invalid"), at: 1.hour.ago) if status
end
# One Cyvasse player among them, for the "has Cyvasse games" filter
# (task contact-traits-from-cyvasse).
Contact.find_by!(email: "catchall@example.com").update!(traits: { "cyvasse" => {
  "username" => "e2e_veyjin", "games" => 27, "finished_games" => 25, "wins" => 20, "losses" => 7,
  "joined_on" => "2014-03-02", "last_active_on" => "2026-09-01", "all_time_rank" => 12, "synced_at" => "2026-09-30T12:00:00Z" } })
Contact.find_by!(email: "valid@example.com").then do |contact|
  delivery = contacts_broadcast.deliveries.create!(contact: contact, sent_at: 50.minutes.ago)
  delivery.record_open!(at: 40.minutes.ago)
  delivery.record_click!(link_key: "play", at: 30.minutes.ago)
end

# /broadcasts/e2e-queue/queue — the staged email queue (e2e/broadcast_queue.spec.js).
# Three readers on their own list (queue-e2e, so the /contacts tiles never move):
# two staged with their first names in the subject, one skipped for want of one.
# Staging sends nothing.
queue_broadcast = Broadcast.create!(slug: "e2e-queue", subject: "%{first_name}, Cyvasse is back",
                                    template_key: "cyvasse_is_back", target_list: "queue-e2e")
{ "queue-ann@example.com" => "Ann", "queue-bob@example.com" => "Bob", "queue-anon@example.com" => nil }.each do |email, name|
  Contact.create!(email: email, first_name: name, source: "cyvasse", tags: ["queue-e2e"])
end
queue_broadcast.stage!

# /videos/steve-aoki-night-call — the cast panel with its seven unlabelled
# people (e2e/video_cast.spec.js). Its labels are synthetic: the spec finds
# Test Artist A by its alias Test Alias A, and creates Test Artist E itself.
Appearance.where.not(video_slug: nil).destroy_all
VideoClip.delete_all
VideoPerformer.delete_all
VideoArtist.delete_all
Video.delete_all
Artist.where(name: ["Steve Aoki", "Test Artist E"]).destroy_all
require Rails.root.join("db/seeds/data/night_call_cast.rb").to_s
NightCallCast.seed!
test_artist_a = Artist.find_or_create_by!(name: "Test Artist A") do |a|
  a.assign_attributes(slug: Artist.available_slug("Test Artist A"), kind: "person")
end
ArtistAlias.find_or_create_by!(artist_slug: test_artist_a.slug, name: "Test Alias A", locale: "en")
# /videos/steve-aoki-night-call-clips — a confirmed cast and two clips
# (e2e/video_clips.spec.js).
require Rails.root.join("db/seeds/data/night_call_clips.rb").to_s
NightCallClips.seed!
# /videos/test-artist-a-tiled-demo — a synthetic cinematic video tiled into
# four chunks beside one clip candidate (e2e/video_chunks.spec.js).
require Rails.root.join("db/seeds/data/tiled_video.rb").to_s
TiledVideo.seed!
# /videos/test-artist-a-stitch-demo — a second synthetic tiled video, two
# chunks, one take short of ready to stitch (e2e/video_full_video.spec.js).
require Rails.root.join("db/seeds/data/stitch_ready_video.rb").to_s
StitchReadyVideo.seed!
# /videos/test-artist-a-tiktok-demo — a third synthetic tiled video whose alt
# video 1 swaps Person 1 into a synthetic athlete in a Buffalo Bills look, clip 1
# holding a version and no draft attempts (e2e/video_tiktok_draft.spec.js).
require Rails.root.join("db/seeds/data/tiktok_draft_video.rb").to_s
TiktokDraft.delete_all
TiktokDraftVideo.seed!
# /videos/test-cinematic-recast-demo — a synthetic cinematic video, both
# people kept as is, tiled into four chunks, and a synthetic athlete with two
# looks (e2e/video_recast.spec.js).
require Rails.root.join("db/seeds/data/recast_video.rb").to_s
RecastVideo.seed!
# The synthetic athlete is also a (synthetic) artist, so a card can be NAMED
# after him and offered "Swap with Test Athlete Alpha?" (video_recast.spec.js).
Artist.find_or_create_by!(slug: "test-athlete-alpha-artist") do |artist|
  artist.name = "Test Athlete Alpha"
  artist.kind = "person"
  artist.person_slug = RecastVideo.athlete!.slug
end
# /videos/test-cinematic-search-rows-demo — one open card, and a synthetic
# athlete with a team and no look yet (e2e/video_search_rows.spec.js).
require Rails.root.join("db/seeds/data/search_rows_video.rb").to_s
SearchRowsVideo.seed!
# A non-sports person for the naming search ("Who is this on screen?"), which
# leaves athletes to the swap search (e2e/video_search_rows.spec.js).
Person.find_by(first_name: "Test", last_name: "Actor Delta") ||
  Person.create!(first_name: "Test", last_name: "Actor Delta", primary_vocation: "actor", vocations: ["actor"],
                 avatar_url: SearchRowsVideo::AVATAR)
# /videos/test-cinematic-look-picker-demo — two open cards and one recast, a
# synthetic athlete with three looks (a sheet, none, one building) and a rookie
# with none (e2e/video_look_picker.spec.js).
require Rails.root.join("db/seeds/data/look_picker_video.rb").to_s
LookPickerVideo.seed!
# /videos/test-artist-b-lettered-demo — three synthetic people, two swapped in
# alt video 1 into looks with jersey numbers, chunk 3 lettered
# (e2e/video_lettered_references.spec.js).
require Rails.root.join("db/seeds/data/lettered_video.rb").to_s
LetteredVideo.seed!
# /videos/steve-aoki-night-call-looks — a confirmed cast with two labelled
# test artists and their stills, no looks yet (e2e/video_looks.spec.js).
require Rails.root.join("db/seeds/data/night_call_looks.rb").to_s
NightCallLooks.seed!
# /people/novice-icefixture — a synthetic athlete with one look made before iced
# twins existed and no jewelry (e2e/person_iced_twin.spec.js). Destroyed first,
# so a retry starts from no twin and no rings.
Person.where(last_name: "Icefixture").destroy_all
ice_person = Person.create!(first_name: "Novice", last_name: "Icefixture", slug: "novice-icefixture", athlete: true)
Appearance.create!(person_slug: ice_person.slug, descriptor: "Comets white")
# /characters/turf-monster — the first character, seeded through the same
# idempotent service as production (e2e/characters.spec.js). Destroyed first so
# a reseed starts clean; the store answers the public paths, so no bucket.
Character.destroy_all
kit_paths = { "image/webp" => "/agents/turf-monster.webp", "image/jpeg" => "/email_brand/turf-monster-style-anchor.jpg" }
Characters::SeedTurfMonster.call(store: ->(_bytes, type) { kit_paths.fetch(type) })
# /people/quill-uniformfixture/models/look-uniformfixture — a synthetic QB whose
# look has four uniform-photo candidates, none chosen, and the three body
# archetypes with no images (e2e/player_sheet_inputs.spec.js). The archetype rows
# are what the migration inserts in production; schema:load does not run it. The
# photo URLs are external and never fetched (blockThirdPartyRequests).
[["nfl-qb-skill", "Quarterback / skill position", "a tall NFL quarterback's athletic build", %w[QB RB FB TE LB K P LS], 1],
 ["nfl-receiver-db", "Receiver / defensive back", "a long, lean NFL receiver or defensive back", %w[WR CB S FS SS DB], 2],
 ["nfl-lineman", "Lineman", "a very large NFL lineman", %w[OT OG T G C OL DT DE DL NT EDGE], 3]].each do |slug, name, description, hints, position|
  BodyArchetype.find_or_initialize_by(slug: slug)
               .update!(name: name, description: description, position_hints: hints, position: position,
                        image_url: nil, generation_state: nil, generation_started_at: nil)
end
Person.where(last_name: "Uniformfixture").destroy_all
uniform_person = Person.create!(first_name: "Quill", last_name: "Uniformfixture", slug: "quill-uniformfixture", athlete: true)
Athlete.find_or_create_by!(person_slug: uniform_person.slug) { |a| a.sport = "football"; a.position = "QB" }
uniform_look = Appearance.create!(person_slug: uniform_person.slug, slug: "look-uniformfixture",
                                  descriptor: "Comets home", colorway: "teal", jersey_number: 16)
# Each already carries `hosted_url`, the state a pick leaves after
# Appearances::MirrorUniformPhoto copies it: the e2e server cannot fetch a remote
# image, and a photo with a copy is not fetched again. The copy path itself is
# pinned by test/services/appearances/mirror_uniform_photo_test.rb.
4.times do |i|
  uniform_look.uniform_photos.create!(image_url: "https://upload.wikimedia.org/uniformfixture/#{i}.jpg",
                                      hosted_url: "https://assets.example.test/uniform-photos/uniformfixture/#{i}.jpg",
                                      title: "Comets at Rockets, week #{i + 1}", position: i, provider: "fixture")
end

# The agent mailbox (e2e/agent_messages_admin.spec.js): one message per status
# the page filters on, for two souls, and one with a full timeline and a posted
# reply. Ids are fake snowflakes; nothing here talks to Discord.
AgentMessage.delete_all # its events cascade
AgentPerson.delete_all # its identities and notes cascade
AgentMessageCursor.delete_all
# The authors are Alex McRitchie (his seeded person, the owner role), so the owner-only guard
# (config/agent_answerers.yml) lets the claim below take the answered message.
AgentPerson.seed_owner!
mailbox_guild = "910000000000000001"
mailbox_channel = "910000000000000002"
mailbox = lambda do |ext, soul:, status:, content:, **attrs|
  AgentMessage.create!({ channel: "discord", external_id: ext, guild_id: mailbox_guild, channel_ref: mailbox_channel,
                         thread_key: "discord:#{mailbox_channel}:#{ext}", author_ref: AgentPerson::OWNER[:external_id], author_name: "Alex",
                         content: content, soul_slug: soul, routed_by: soul ? "role" : "none", status: status,
                         sent_at: 10.minutes.ago }.merge(attrs))
end
answered = mailbox.call("e2e-mail-1", soul: "avi", status: "received", content: "@Avi is the e2e release green?")
answered.record!("received", actor: "discord-poll")
answered.record!("routed", actor: "router", detail: { "soul" => "avi", "routed_by" => "role" })
AgentMessage.claim!(soul: "avi", worker: "e2e-laptop-101-abc123")
answered.reload.update!(status: "completed", completed_at: Time.current, lease_expires_at: nil,
                        response_text: "rel-e2e is green and waiting on QA.", action_summary: "ran `bin/task list` (exit 0)",
                        reply_nonce: "agentmsg-e2e", reply_external_id: "910000000000000099", reply_posted_at: Time.current,
                        reply_status: "posted")
answered.record!("completed", actor: "avi", detail: { "worker" => "e2e-laptop-101-abc123" })
answered.record!("reply_posted", actor: "discord-bot", detail: { "reply_id" => "910000000000000099", "url" => answered.reply_url })
mailbox.call("e2e-mail-2", soul: "avi", status: "claimed", content: "@Avi what shipped yesterday?",
             claimed_by: "e2e-laptop-202-def456", claimed_at: Time.current, lease_expires_at: 8.minutes.from_now, attempts: 1)
mailbox.call("e2e-mail-3", soul: "alex", status: "received", content: "@Alex what is building on the board?")
mailbox.call("e2e-mail-4", soul: nil, status: "unrouted", content: "just thinking out loud in the e2e channel")
puts "Seeded: #{AgentMessage.count} agent messages"

# The report destinations page (e2e/report_destinations_admin.spec.js): a small
# channel directory, as DiscordChannelSyncJob would leave it, and no destination
# chosen yet. Ids are fake snowflakes; nothing here talks to Discord.
ReportDelivery.delete_all
ReportDestination.delete_all
DiscordChannel.delete_all
directory_guild = "930000000000000001"
[
  { external_id: "930000000000000010", name: "Ops", kind: "category", postable: false, position: 0 },
  { external_id: "930000000000000020", name: "cto-reports", kind: "text", postable: true, category_name: "Ops", position: 0 },
  { external_id: "930000000000000021", name: "announcements", kind: "announcement", postable: true, category_name: "Ops", position: 1 },
  { external_id: "930000000000000022", name: "read-only", kind: "text", postable: false, category_name: "Ops", position: 2 },
  { external_id: "930000000000000023", name: "old-reports", kind: "text", postable: true, category_name: "Ops", position: 3, archived_at: 1.day.ago },
  { external_id: "930000000000000024", name: "general", kind: "text", postable: true, position: 0 }
].each { |attrs| DiscordChannel.create!(attrs.merge(guild_external_id: directory_guild, synced_at: 5.minutes.ago)) }
puts "Seeded: #{DiscordChannel.count} discord channels"

# App owners (e2e/app_owner_settings.spec.js): Turf Monster, its CTO's Agent row,
# and its owner, a plain viewer whose membership is the only thing that lets them
# in. The directory above is what the owner's channel picker offers (no
# DISCORD_BOT_TOKEN_TURF_MONSTER here, so the shared bot's channels).
AppMembership.delete_all
turf_app = App.find_or_create_by!(slug: "turf-monster") { |app| app.assign_attributes(name: "Turf Monster", emoji: "🐊", color: "#22C55E", position: 1) }
App.find_or_create_by!(slug: "cyvasse") { |app| app.assign_attributes(name: "Cyvasse", emoji: "🐉", color: "#DC2626", position: 5) }
Agent.find_or_create_by!(slug: "turf-monster") { |agent| agent.assign_attributes(name: "Turf Monster", status: "active", agent_type: "specialist", title: "Sports Domain Specialist") }
turf_owner = User.find_or_create_by!(email: "owner@turf.test") { |user| user.assign_attributes(name: "Turf Owner", role: "viewer") }
AppMembership.create!(app: turf_app, user: turf_owner)
# Cyvasse's owner, for the chat specs that SEND as an app owner
# (e2e/cto_web_chat.spec.js, e2e/agent_chat_component.spec.js): the app-owner
# rule answers them, so their rows are claimable by tyrion, a soul no spec claims,
# and never sit ahead of the admin's turf_monster turns.
cyvasse_owner = User.find_or_create_by!(email: "owner@cyvasse.test") { |user| user.assign_attributes(name: "Cyvasse Owner", role: "viewer") }
AppMembership.find_or_create_by!(app_slug: "cyvasse", user_slug: cyvasse_owner.slug) { |m| m.role = "owner" }
puts "Seeded: #{AppMembership.count} app owner(s)"

# The CTO usage meter (e2e/app_usage_meter.spec.js; docs/agents/system/agent-usage.md):
# Turf on the Builder tier, and one answered client message this month with its
# run summary. Builder's shipped allowance is blank (only Vibe's is set), so the meter reads unlimited.
turf_app.update!(package_tier: "builder", cto_cap_lifted_at: nil, cto_cap_lifted_by: nil)
usage_client = AgentPerson.find_or_create_by!(display_name: "E2E Turf Client") { |p| p.assign_attributes(role: "client", client_domain: "turf_monster") }
AgentMessage.where(external_id: "e2e-usage-1").destroy_all
AgentMessage.create!(channel: "discord", external_id: "e2e-usage-1", channel_ref: "e2e", thread_key: "discord:e2e:usage",
                     soul_slug: "turf_monster", status: "completed", completed_at: Time.current, content: "how are signups?",
                     person: usage_client, response_text: "Steady.",
                     run_meta: { "input_tokens" => 1_200, "cache_read_tokens" => 18_000, "cache_creation_tokens" => 0,
                                 "output_tokens" => 300, "total_cost_usd" => 0.05, "duration_ms" => 4_000, "audience" => "client" })
puts "Seeded: one metered Turf answer"

# The CTO web chat (e2e/cto_web_chat.spec.js; docs/agents/system/agent-message-loop.md,
# "Web chat"): the admin's hub user is linked to an owner-role person, as Alex McRitchie's
# alex@mcritchie.studio is in production (AgentPerson.seed_owner!), so the agents
# answer his chat. App owners keep no person until their first message; the
# app-owner rule then answers them on their own app's chat only.
AgentMessage.where(channel: "web").destroy_all
AgentPersonIdentity.where(platform: "web").delete_all
AgentPerson.find_or_create_by!(user: admin) { |p| p.assign_attributes(display_name: "E2E Chat Owner", role: "owner") }
puts "Seeded: the web chat's owner person"

# A refused Build My App (e2e/build_launch_refusal.spec.js): a finished draft
# whose address another app took after the visitor tapped it. Build My App is
# refused ("That name is taken."), and the refusal must land ON the summary
# card. The draft's token is fixed so the spec can open it.
refused_palette = { "name" => "Pitch",
                    "light" => { "primary" => "#15803d", "accent" => "#f59e0b", "surface" => "#ffffff", "text" => "#111827" },
                    "dark" => { "primary" => "#4ade80", "accent" => "#fbbf24", "surface" => "#0b1220", "text" => "#f1f5f9" } }
refused_owner = User.find_or_create_by!(email: "refused-launch@test.com") { |user| user.assign_attributes(name: "Pat Planner", role: "viewer") }
refused_draft = AppRequest.create!(prompt: "A star checkers game", user: refused_owner, token: "e2e-refused-launch-draft",
                                   answers: { "idea" => "Star checkers", "title" => "Star Checkers", "features" => [ "Play a friend" ] },
                                   cto_name: "Hop", cto_avatar: "meadow", palette: refused_palette, subdomain: "taken-meanwhile")
App.find_or_create_by!(slug: "taken-meanwhile") { |app| app.assign_attributes(name: "Taken Meanwhile", emoji: "🧩", color: "#22C55E") }
AgentMessage.create!(channel: "web", external_id: "build:#{refused_draft.token}:1", channel_ref: "build",
                     thread_key: BuildIntake.thread_key(refused_draft.token), soul_slug: BuildIntake.soul, content: "Let's use taken-meanwhile.",
                     status: "completed", completed_at: Time.current, response_text: "Here's your app. Ready when you are.",
                     intake_card: { "card" => "summary" })
puts "Seeded: a finished draft whose address was taken meanwhile"

# An app owner's word on a proposal (e2e/cto_web_chat.spec.js; Alex McRitchie, 2026-10-18;
# AgentMessages::ProposalConfirm#owner_verdict): Turf's owner, a plain viewer with
# no agent role, has an answered question on their own Turf chat and a pending
# change proposal under it, so the spec can say `go` and see the designed task.
# Answered 40 days ago, so this month's usage (e2e/app_usage_meter.spec.js: "1
# answer") is unchanged; the proposal's own clock is expires_at.
AgentProposal.where(channel: "web").delete_all
owner_person = AgentMessages::WebIngest.person_for(turf_owner)
owner_ask = AgentMessage.create!(channel: "web", external_id: "e2e-owner-ask", channel_ref: "turf-monster",
                                 thread_key: AgentMessages::WebChat.thread_key("turf-monster", turf_owner.id),
                                 soul_slug: "turf_monster", routed_by: "chat", person: owner_person, author_ref: turf_owner.id.to_s,
                                 author_name: turf_owner.display_name, content: "Can the slate show kickoff times?",
                                 status: "completed", completed_at: 40.days.ago, reply_status: "posted", reply_posted_at: 40.days.ago,
                                 reply_nonce: "agentmsg-e2e-owner-ask", sent_at: 40.days.ago)
owner_proposal = AgentProposal.create!(thread_key: owner_ask.thread_key, channel: "web", channel_ref: "turf-monster",
                                       soul_slug: "turf_monster", person: owner_person, source_message: owner_ask, kind: "change",
                                       capability: "task", summary: "Open a task to show kickoff times on the slate",
                                       params: { "title" => "E2E owner kickoff times", "kind" => "feature", "shape" => "backend",
                                                 "accept" => [ "Each game row shows its kickoff time" ],
                                                 "test" => [ "[unit] kickoff time renders" ], "risk" => [] },
                                       expires_at: 1.day.from_now)
owner_ask.update!(response_text: "I can open a task for that.\n\n#{owner_proposal.confirm_text}")
puts "Seeded: Turf's owner with a pending change proposal"

# The live pill countdown (e2e/devops_countdown.spec.js; task live-build-countdown):
# a client app whose first version the launcher is building, with one earlier
# launcher run that built a preview in six minutes, so the Building pill counts
# down from the run's start by the launcher's own time (AppDevopsStages::Eta,
# CLIENT BUILDS). The spec drives the browser clock from the pill's deadline, so
# when this seed ran does not matter.
countdown_palette = { "light" => { "primary" => "#0F766E", "accent" => "#F59E0B", "surface" => "#FFFFFF", "text" => "#111827" },
                      "dark" => { "primary" => "#2DD4BF", "accent" => "#FBBF24", "surface" => "#0F172A", "text" => "#F8FAFC" } }
countdown_app = App.find_or_create_by!(slug: "countdown-probe") do |app|
  app.assign_attributes(name: "Countdown Probe", emoji: "⏱", color: "#0F766E", package_tier: "vibe", theme_colors: countdown_palette)
end
AppCto.find_or_create_by!(app_slug: countdown_app.slug) do |cto|
  cto.assign_attributes(name: "Tick", portrait: "harbor", palette: countdown_palette, plan: "A countdown probe.", facts: {})
end
countdown_run = ->(state, started, finished = nil) { { ClientBuilds::KEY => { "state" => state, "started_at" => started.iso8601, "finished_at" => finished&.iso8601 }.compact } }
earlier_build = Task.create!(title: "Build Launch App countdown-earlier", stage: "designed", priority: 1)
earlier_build.update_columns(stage: "shipped", completed_at: 1.day.ago, metadata: { "devops" => countdown_run.("preview_ready", 1.day.ago - 6.minutes, 1.day.ago) })
countdown_started = 1.minute.ago
countdown_build = Task.create!(title: "Build Launch App countdown-probe", stage: "designed", priority: 1)
countdown_build.update_columns(stage: "building", started_at: countdown_started, metadata: { "devops" => countdown_run.("building", countdown_started).merge("repositories" => [ "countdown-probe" ]) })
puts "Seeded: a client app whose first version is building (the live pill countdown)"

# The launch panel at its own address (e2e/page_transitions.spec.js): an app with its owner's
# first visit still to come, so /applications/launch-panel-probe/chat plays build/_launch and
# then visits itself. One shot: the visit spends the flag, and a reseed arms it again.
launch_probe_palette = countdown_palette
launch_probe = App.find_or_create_by!(slug: "launch-panel-probe") do |app|
  app.assign_attributes(name: "Launch Panel Probe", emoji: "🚀", color: "#0F766E", package_tier: "vibe", theme_colors: launch_probe_palette)
end
AppCto.find_or_initialize_by(app_slug: launch_probe.slug).tap do |cto|
  cto.assign_attributes(name: "Blast", portrait: "harbor", palette: launch_probe_palette, plan: "A launch panel probe.", facts: {}, launch_animation_pending: true)
  cto.save!
end
launch_probe_owner = User.find_or_create_by!(email: "owner@launch-panel.test") { |user| user.assign_attributes(name: "Launch Owner", role: "viewer") }
AppMembership.find_or_create_by!(app_slug: launch_probe.slug, user_slug: launch_probe_owner.slug) { |m| m.role = "owner" }
puts "Seeded: an app whose owner has not seen its launch panel"

# A client app on the Studio template (e2e/client_app_studio_kit.spec.js; docs/agents/
# system/client-app-host.md, "The Studio template"): kit-demo holds a /build request
# and a live bundle whose page carries only its content, so the shared host wraps it
# in the Studio navbar, theme and footer at http://kit-demo.localhost:<port>/.
kit_palette = {
  "light" => { "primary" => "#9F1239", "accent" => "#D97706", "surface" => "#FFFBF5", "text" => "#1C1917" },
  "dark" => { "primary" => "#FB7185", "accent" => "#FBBF24", "surface" => "#1C1917", "text" => "#FAFAF9" }
}
# Idempotent: a reseed starts kit-demo over (its CTO and published versions with it).
ActiveRecord::Base.connection.disable_referential_integrity do
  if (old = App.find_by(slug: "kit-demo"))
    AppPreviewVersion.where(app_slug: old.slug).delete_all
    AppCto.where(app_slug: old.slug).delete_all
    old.delete
  end
end
# The request first: it holds the name (an App row would make the name read as taken).
# Created bare, with no board task, so no board or gallery spec sees a new row.
AppRequest.create!(prompt: "A table-booking page for one restaurant", subdomain: "kit-demo", status: "queued")
kit_app = App.find_or_create_by!(slug: "kit-demo") do |app|
  app.assign_attributes(name: "Table Ready", emoji: "🍽", color: kit_palette["light"]["primary"], theme_colors: kit_palette)
end
AppCto.find_or_create_by!(app: kit_app) do |cto|
  cto.assign_attributes(name: "Nova", portrait: "harbor", palette: kit_palette, plan: "A table-booking page for one restaurant.",
                        facts: { "owner" => "Pat" })
end
kit_page = <<~HTML
  <!doctype html>
  <html lang="en">
  <head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Table Ready</title><link rel="stylesheet" href="styles.css"></head>
  <body>
    <main data-studio-content>
      <h1>Book a table tonight</h1>
      <div class="card demo-card"><p>Pick a time and we will hold your table for fifteen minutes.</p>
        <button type="button" class="btn btn-primary">Reserve</button></div>
    </main>
    <script src="app.js"></script>
  </body>
  </html>
HTML
kit_files = { "index.html" => kit_page, "app.js" => "// Table Ready\n",
              "styles.css" => "[data-studio-content] { max-width: 720px; margin: 0 auto; padding: 24px 16px; }\n" \
                              ".demo-card { padding: 20px; margin-top: 16px; }\n" \
                              "body { background: var(--surface); color: var(--text); }\n" }
ClientApps::Publish.new(app: kit_app, files: kit_files, by: "e2e-seed", source: "seed").call
puts "Seeded: kit-demo, a client app on the Studio template"

# e2e/marketing_kit_on_logos.spec.js (task marketing-kit-on-logos): turf's Google marketing kit, Up to date (no spec
# saves turf's logos, so its kit is never newer than this publish); every other brand reads No Google kit.
BrandMarketingKit.delete_all
BrandMarketingKit.create!(brand: "turf", drive_url: "https://drive.google.com/drive/folders/e2e-turf-kit",
                          owner: "team@mcritchie.studio", published_at: Time.utc(2026, 10, 28), published_by: "e2e-seed")
puts "Seeded: turf's Google marketing kit"

# e2e/books_review.spec.js (task mack-finance-seat): synthetic Industries lines for
# the /books review page: one wire waiting for an answer, one answered already.
# The account is the configured checking (last four only); nothing here is real.
BookEntry.delete_all
BookStatement.delete_all
books_statement = BookStatement.create!(entity: "industries", account_key: "checking", period_start: Date.new(2026, 9, 1),
                                        period_end: Date.new(2026, 9, 30), opening_cents: 50_000_00, credits_cents: 0,
                                        debits_cents: 8_000_00, closing_cents: 42_000_00, source_sha256: "e2e-books-#{SecureRandom.hex(8)}")
books_statement.entries.create!(entity: "industries", account_key: "checking", position: 0, posted_on: Date.new(2026, 9, 10),
                                amount_cents: -3_000_00, section: "debit", description: "US BANK NA PAYMENT BILL PAY ACCT 99887766554433",
                                category: "professional_fees", classified_by: "e2e-seed", classified_at: Time.utc(2026, 10, 28, 18),
                                note: "Seeded: a broker payment, capitalize at close")
books_statement.entries.create!(entity: "industries", account_key: "checking", position: 1, posted_on: Date.new(2026, 9, 24),
                                amount_cents: -5_000_00, section: "debit", description: "OUTGOING FEDWIRETRANSFER",
                                note: "rule wire-needs-answer: needs an answer")
puts "Seeded: books review lines (industries)"

# --- Session roster (/devops/sessions) ---------------------------------------
# One session /wrap sealed and one that never wrapped and still holds an open
# task, so the roster's Not wrapped filter provably drops a row.
AgentActivity.create!(session_id: "e2e-roster-wrapped", category: "Explore", reason_slug: "roster wrapped session",
                      opened_at: 3.days.ago, closed_at: 3.days.ago + 1.hour, outcome_slug: "session wrapped",
                      transcript_path: "/Users/alex/.claude/projects/-Users-alex-projects/e2e-roster-wrapped.jsonl")
AgentActivity.create!(session_id: "e2e-roster-chase", category: "Explore", reason_slug: "roster unwrapped session",
                      opened_at: 4.days.ago, closed_at: 4.days.ago + 1.hour, outcome_slug: "session ended")
Task.create!(title: "Roster chase demo", slug: "e2e-roster-chase-demo", stage: "designed", priority: 1,
             agent_slug: "mack", session_id: "e2e-roster-chase",
             metadata: { "devops" => { "kind" => "feature", "repositories" => ["mcritchie-studio"] } })
puts "Seeded: session roster (one wrapped, one to chase)"

# --- Tooling sessions on the roster (/devops/sessions) ------------------------
# One root key for hank (the digest only, of a value nothing else holds) and two
# sessions it minted: one live and checked twice, one revoked and never used.
tool_key = ToolRootKey.register!(soul: "hank", digest: Digest::SHA256.hexdigest("e2e-tool-root-key"))
tool_live = AgentSession.mint_tool!(root_key: tool_key, tool: "email-to-prospect", caller: "e2e intake run")
2.times { ToolSessionUse.create!(agent_session: tool_live, app: "commercial-welding", endpoint: "POST /_studio/prospects", outcome: "active") }
AgentSession.mint_tool!(root_key: tool_key, tool: "lead-validation-sweep", caller: "e2e sweep run").revoke!(by: "e2e")
puts "Seeded: tooling sessions (one live with two checks, one revoked)"
