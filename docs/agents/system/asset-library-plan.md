# Asset Library Plan — files, documents and assets across the fleet
<!-- kind: design -->

## Status: Completed (2026-10-11)

**The S3 → R2 move is complete as of 2026-10-11 09:20 MDT.** What it ended as:

- **Storage.** All four production apps (`mcritchie-studio`,
  `turf-monster-mainnet`, `mcritchie-industries`, `moms-app`) and all three QA
  apps run R2 only. The S3 and mirror stages were removed from code on
  2026-10-10 (tasks `hub-storage-runs-r2-only`, `turf-storage-runs-r2-only`,
  `industries-storage-runs-r2-only`, `moms-app-storage-runs-r2-only`).
- **Undo.** Every app's R2 services are the engine's `StudioTrashS3`: a deleted
  or replaced file is copied to `trash/` and the bucket rule `expire-trash-3d`
  removes it. Proven live on hub production 2026-10-10 (a purge left one object
  in `trash/`). Behind that, nightly `r2-backup` covers `mcritchie-studio`,
  `turf-monster`, `mcritchie-industries`, `moms-app` and
  `mcritchie-studio-desk`; all five rows succeeded on 2026-10-11 15:56 UTC.
- **Seed assets.** Hub and Turf headshots outside production reference
  production's copy (studio-engine 0.103.0 `ImageCache.stored_in` and
  `reference_or_cache!`; tasks `engine-seed-assets-reference-production`,
  `hub-headshots-reference-production`, `turf-headshots-reference-production`,
  shipped 2026-10-11). Pokémon seeds pin the production host
  (`seeds-reference-production-assets`).
- **AWS exit (Wave 7)**, done 2026-10-10, with what was kept on purpose: see
  [Wave 7 — the AWS exit record](#wave-7--the-aws-exit-record).

Waves 3, 4 and 6 (the catalog, loading it, large media) and Commercial
Welding's document tier were never part of the move and stay proposals; they
are listed under **Open decisions** below. Tables dated before 2026-10-11 are
snapshots of the day they name, kept as measured.

Alex McRitchie set the direction on 2026-09-26: leave AWS for a simpler operator
experience (not for cost), keep business documents where people already work,
and give every app, agent and person one place to find an asset. This page is
the plan and its decisions. The procedures it relies on live in their own SOPs
and are linked, not restated.

## The idea: bytes in a dumb store, meaning in our own system

Every file has two halves. The **bytes** are big and dumb, and belong in the
cheapest reliable store that fits how they are used. **What the file is** —
owner, app, provenance, rights, status, where it is used — is small and
valuable, and belongs in our database. Keep the meaning in our system and the
store becomes replaceable: the next move is one adapter, not a migration.

## Three tiers

| Tier | Holds | Used by | Home |
|---|---|---|---|
| **1. App objects** | uploads, OG images, generated lineups and broadcasts, anything a URL serves | code | **Cloudflare R2**, McRitchie Studio's account, a `<app>-dev` / `<app>-production` pair per app ([`../modules/object-storage.md`](../modules/object-storage.md)) |
| **2. Business documents** | legal, finance, people, brand originals, partner exchanges | people, agents read | **Google Shared Drives** per company |
| **3. Asset library** | logos, people, athletes and teams, content, everyday data | code, agents, people | **bytes in R2, catalog in the hub** (Wave 3) |

Agent knowledge (SOPs, runbooks, insights) stays in git and `KnowledgeDoc`.

**Rules that keep it clean.**

1. One system of record per asset class. Never two editable masters; a copy
   flows one way and records where it came from.
2. Code never reads tier 2 at request time. Drives are for people.
3. Object keys carry no meaning (a UUID or content hash); meaning lives in the
   catalog.
   *Amended 2026-09-29 (Alex McRitchie):* music video and artist content uses
   human-readable snake_case keys; see
   [`music-video-pipeline-plan.md`](music-video-pipeline-plan.md#r2-storage).
4. Dev/production split everywhere, enforced by keys, not discipline.

## Decisions (Alex McRitchie, 2026-09-26)

| Decision | Choice |
|---|---|
| Object storage | Cloudflare R2; every app inherits McRitchie Studio's account |
| Business documents for McRitchie Studio | Google Shared Drives. Egnyte declined: the Platform Business plan's 10-seat minimum ($2,640 a year) buys governance McRitchie Studio does not need yet |
| Commercial Welding | **open.** An `Egnyte` login already sits in the `Commercial Welding` vault; decide after learning whether CW carries CMMC or ITAR obligations. The proposed shelf, and where Egnyte slots in: [`knowledge-layer-design.md`](knowledge-layer-design.md) |
| Public URLs | `assets.<domain>` per app, on the production bucket |
| Backups | yes: Steffon's `r2-backup` SOP (`docs/agents/agents/steffon/sops/r2-backup.md`) (R2 has no versioning) |
| Wave 2 order | `moms-app` → `commercial-welding` → `mcritchie-industries` → `mcritchie-studio` → `turf-monster` |

**McRitchie Studio's Shared Drives** (created 2026-09-26, no prefix because each
company is its own Workspace): `Admin`, `People`, `Brand`, `Content`,
`Turf Monster`, `External`. Alex McRitchie created them from a proposed set; the
membership rules are the proposal he applied, not a separate decision. Only
`External` admits people outside the company, one folder per partner, shared by
folder and never by drive. `People` admits members only. Agents reach Drive
through the hub's domain-wide delegation key, whose Drive scopes are
`drive.readonly` and `drive.file` (it can read, and create or edit files it
made); it cannot create shared drives or manage membership.

**Proposed, not decided.** The Decisions table and the Shared Drives above are
decided; the Waves states, the writer checklist, the DNS measurements and the
Wave 7 record describe what exists. These are proposals until Alex McRitchie says
otherwise: the catalog's shape and where it lives, the Wave 4 order, and
Cloudflare Stream for video and CAD in the business-document tier. The Wave 2
recipe and `DeskCapture`'s private R2 bucket were proposals too; both have run.

## Waves

| Wave | Goal | State |
|---|---|---|
| 0 | credentials | **done**: `cloudflare.studio.provision` filed and verified |
| 1 | R2 foundation | **done**: five pairs provisioned and probed (`r2-bucket-provision-lane`); `Studio::S3` speaks R2 (`studio-s3-r2-endpoint`, released in `studio-engine` 0.77); backup SOP [`r2-backup`](../agents/steffon/sops/r2-backup.md), run nightly for `moms-app`, `mcritchie-industries`, `mcritchie-studio`, `turf-monster`, (since 2026-10-10) `mcritchie-studio-desk` and (since 2026-12-27) `commercial-welding` |
| 2 | per-app S3 → R2 cutover | **done**: `moms-app`, `mcritchie-industries`, `mcritchie-studio` and `turf-monster` serve from R2 alone since 2026-10-03 (moms v25, industries v54, hub v543, turf v305), each backed up nightly, and their code has run R2 only since 2026-10-10; `commercial-welding` had nothing to migrate (empty S3 pair, deleted 2026-10-10) and has served from R2 since 2026-12-27; record in [`r2-cutover-record.md`](r2-cutover-record.md) |
| 3 | asset catalog | proposal below |
| 4 | load the collections | after 3 |
| 5 | business documents | **done for McRitchie Studio** (Shared Drives); Commercial Welding open |
| 6 | large media | proposed: video on Cloudflare Stream, CAD in the business-document tier, when the first one arrives |
| 7 | leave AWS | **done 2026-10-10**; record and what was kept below |

The readiness review of 2026-09-28 (object counts, stored S3 URLs, a verdict per app) was
cut on 2026-12-31, after every row in it finished. Read it with
`git show d4415d685414:docs/agents/system/asset-library-plan.md`.

## Wave 2 — the per-app cutover recipe

*Done.* Every app has run steps 1–11; the recipe is kept as the record of how
the move ran and as the pattern for a future store move.

The hub and Turf Monster cutovers of 2026-09-30, as run and measured: [`r2-cutover-record.md`](r2-cutover-record.md).

One task per app. An app has **two kinds of writer**, and they move by
different mechanisms:

- **Active Storage** has a built-in `Mirror` service, so its move is reversible
  by config until S3 is dropped from the mirror.
- **`Studio::S3`** (`ImageCache`, `KnowledgeDoc`, email banners and logos, and
  the hub's broadcasts, lineups and reference images) has **no mirror**. It
  writes to exactly one store, so it moves in **one deploy** that switches its
  writes and its public URLs together, followed at once by a catch-up copy.

The recipe:

1. **Adopt the engine.** Bump the app to the `studio-engine` release that
   carries `s3_endpoint` (task `studio-s3-r2-endpoint`).
2. **Config, inert.** Add `R2_ENDPOINT`, `R2_ACCESS_KEY_ID`,
   `R2_SECRET_ACCESS_KEY` (from `r2.<app>`: the prod pair on production, the dev
   pair on QA and locally). In `config/initializers/studio.rb`, set every R2
   `Studio::S3` setting (`s3_endpoint`, `s3_region`, both keys,
   `s3_public_url`) **only when one switch is on**, e.g.
   `ENV["STUDIO_S3_BACKEND"] == "r2"`, and leave it off. Do not add
   `R2_PUBLIC_URL` yet (an app with public services is the exception: see
   step 3). Keep the `AWS_*` variables.
3. **Mirror Active Storage, keeping the service names.** Every blob row
   records its service by name (`amazon`, and turf-monster's `amazon_public`),
   so rename, do not add: move the existing S3 definition to `amazon_s3`, add
   `r2`, and redefine `amazon` as `service: Mirror, primary: amazon_s3,
   mirrors: [r2]`. Existing rows resolve to the mirror unchanged. Do the same
   for `amazon_public`, but its R2 half is **not** a stock `S3` service with
   `public: true`: Rails builds a public URL from the client endpoint, so on R2
   it names `<account>.r2.cloudflarestorage.com`, which answers no anonymous
   read. It needs a small custom service, an `S3Service` subclass whose
   `public_url` is `R2_PUBLIC_URL` plus the key (turf-monster's
   `R2PublicService`). The `public-read` ACL `public: true` sends is harmless:
   R2 accepts the header and ignores it (measured 2026-09-29). Because the
   mirror serves URLs from S3 only until step 8, it is tempting to defer the
   domain, but **an app with a public service needs `R2_PUBLIC_URL`, and so
   the step 6 domain, before this step**: turf-monster's storage config
   refuses to boot any non-`s3` stage without it. In the apps built so far this
   step is the config var `ACTIVE_STORAGE_BACKEND` walking `s3` →
   `mirror_to_r2` → `mirror_to_s3` → `r2` (steps 3, 8 and 9 here), not a rewrite of
   `storage.yml` per step. From here every new upload
   lands in both stores (the mirror copy is an `ActiveStorage::MirrorJob`, so
   the app's job queue must be running).
4. **Bulk copy.** `rclone copy` the S3 production bucket into the R2 production
   bucket (and dev into dev), with the S3 key and the R2 prod key as two
   remotes.
5. **Verify.** Every `ActiveStorage::Blob` key and every `Studio::S3` key the
   database knows (`ImageCache#s3_key`, `KnowledgeDoc#s3_key`) exists in R2
   with the same size (Active Storage's `checksum` is the base64 MD5; R2's
   ETag is the hex MD5 for a single-part upload, so compare after converting,
   and fall back to size for multipart objects). Active Storage misses must be
   zero. `Studio::S3` objects written after step 4 are expected to be missing
   here; step 7 catches them up. **Also compare whole buckets**, because a
   database-key check cannot see objects no row names (about a third of the
   hub's production bucket, measured 2026-09-28): `rclone check --one-way` S3 →
   R2 may miss only `Studio::S3` keys written after step 4, and `rclone size`
   on each bucket must show R2's count and bytes at or above S3's. At step 7's
   re-run the one-way check must miss nothing.
6. **Public domain** (apps that serve public objects; needs the domain's DNS
   on Cloudflare first, see **Blocker for step 6** below). Attach
   `assets.<domain>` to the R2 production bucket (by API with
   `cloudflare.studio.provision`, see [`object-storage.md`](../modules/object-storage.md))
   and fetch one copied object through it.
   Still no `R2_PUBLIC_URL`. An app with a public Active Storage service
   (turf-monster) runs this step **before step 3**, fetches a test object
   instead, and sets `R2_PUBLIC_URL` here: its storage config needs it on
   every non-`s3` stage, while `Studio::S3` still reads it only once step 7
   turns the switch on.
7. **Flip `Studio::S3` — one deploy.** Set `R2_PUBLIC_URL` (already set on an
   app with a public service, see step 6) and turn the switch
   on in the same config change, so writes and URLs move together. A
   private-object app has no `assets.` domain and sets no `R2_PUBLIC_URL`; it
   must first confirm nothing calls `Studio::S3.url`, which raises on R2
   without one (`moms-app`, first in the order, is such an app). Then at once
   re-run the step 4 copy **with `--update`** (it copies only what S3 gained
   since, and skips a key R2 already holds newer: several `Studio::S3` keys are
   fixed, such as `email/<file>` and a lineup's `starter_posts/…`, so a plain
   copy would overwrite a post-flip write with the stale S3 object) and re-run
   step 5 including the `Studio::S3` keys: every miss must now be zero. Between
   the deploy and the end of that copy, an object written to S3 in the last
   minutes before the flip can 404 through `assets.`; do this in a quiet hour.
8. **Flip Active Storage.** Redefine `amazon` as `Mirror, primary: r2,
   mirrors: [amazon_s3]`.
9. **Soak** a week, then drop S3: `amazon` becomes the `r2` service alone,
   keeping the name.
10. **Backup.** Enable [`r2-backup`](../agents/steffon/sops/r2-backup.md) for
    the app and run its drill.
11. **Record** the app's row in the R2 census as serving.

**Rollback, honestly.**

| After step | Active Storage | `Studio::S3` |
|---|---|---|
| 2–6 | config only (the mirror writes both) | nothing to undo: still on S3 |
| 7 | config only | **config plus a reverse copy**: turn the switch off and `rclone copy --update` R2 → S3 to carry back what `Studio::S3` wrote to R2 since the flip |
| 8 | config only (S3 is still a mirror) | as above |
| 9 | **a reverse copy**: S3 stopped receiving writes | as above |

### Cutover checklist — every S3 writer we know of

A grep proves a binding, not completeness; re-grep each app for `Aws::S3`,
`Studio::S3` and `has_*_attached` at the start of its task.

| App | Writer | Note |
|---|---|---|
| all | Active Storage (`has_one_attached` / `has_many_attached`) | steps 3, 8 and 9 |
| all engine apps | `Studio::S3` (`ImageCache`, `KnowledgeDoc`, email banners and logos) | step 7; `url` raises on R2 without `s3_public_url`, which is why the switch sets both |
| `mcritchie-studio` | `Broadcasts::Assets.publish` | expects `upload` to return a URL; on R2 it needs `s3_public_url`, which step 7 sets in the same deploy |
| `mcritchie-studio` | `Content::GenerateLineupAssets`, `Appearances::ReferenceImages` | via `Studio::S3` |
| `mcritchie-studio` | `lib/tasks/pokemon.rake` | ported to `Studio::S3` (client and URL base); the `pokemons` URL columns it wrote before the port still need the rewrite above |
| `mcritchie-studio` | `Appearances::StoreGeneratedImage` | uploads via `Studio::S3` and **stores the returned URL** |
| `mcritchie-studio` | `Athletes::DescribeFromHeadshot` | downloads via `Studio::S3` |
| `mcritchie-studio` | `Athletes::RekeyHeadshots` | copies then deletes keys via `Studio::S3`; do not run it between step 4 and step 7 |
| `mcritchie-studio` | board history | `task_events.metadata.mascot` snapshots sprite URLs; rewrite with the `pokemons` columns |
| `mcritchie-studio` | `DeskCapture` | its own **private** bucket, `mcritchie-studio-desk` (`DESK_CAPTURE_BUCKET`, region `DESK_CAPTURE_REGION`, default `us-east-1`), deliberately not `Studio::S3`'s. The main inbound path is already Resend: `DeskCaptureResendIngestJob` stores the raw mail there with the app's AWS keys. SES inbound is only the manual fallback (`DeskCapturePollJob`). Its move is a private R2 bucket of its own plus retiring the SES fallback. Since 2026-09-29 that bucket exists on R2 (`mcritchie-studio-desk`, one bucket, not a pair; keys `r2.mcritchie-studio-desk`) and the code switches on `DESK_CAPTURE_BACKEND=r2`; the copy and flip are an ops step. **Done:** on R2 since 2026-10-01, and since 2026-10-10 R2 is the only backend (the S3 half, `DESK_CAPTURE_REGION` and `DeskCapturePollJob` are deleted) |
| `turf-monster` | `OgImageAttachable` (`amazon_public` service) and contest, landing-page, site-setting attachments | public; needs `assets.` |
| `mcritchie-industries` | `Slack::ChannelIngest` (storage defaults to `Studio::S3`) | private |
| `moms-app` | Active Storage only: `Book.cover`, `Book.audio`, `User.avatar`; the bucket comes from `S3_BUCKET` in `config/storage.yml` | no `Studio::S3`; one multipart audio object, so verify by size |
| `commercial-welding` | none: no app on Heroku, and both S3 buckets were empty on 2026-09-28 | nothing to cut over; retire the S3 pair in Wave 7 | |

**Blocker for step 6** (and so for turf-monster's step 3, above), **cleared
2026-09-30.** R2 custom domains need the domain's DNS on Cloudflare in the same
account. On 2026-09-26 `mcritchie.studio` was served by Google's nameservers
and `turfmonster.media` by Squarespace's; since 2026-09-30 both zones are
Active on Cloudflare with every app record DNS only, and both `assets.` domains
serve their production buckets. `turfmonster.media` is the domain Turf
Monster serves from: it is the production `smoke_url` in
`config/release_repos.yml` (app `turf-monster-mainnet`). Moving each domain's DNS to Cloudflare is the CDN rollout
([`cdn-rollout.md`](cdn-rollout.md)) and Steffon's `domain-dns` SOP; it must
carry the Google Workspace mail records across. The three private-object apps
do not need it; `mcritchie-studio` and `turf-monster` go last partly for this
reason. The provisioning token attached both `assets.` domains itself by API
(2026-09-30), so no dashboard step remains.

**The move cost Turf Monster about an hour of outage (2026-09-29 23:17 →
2026-09-30 00:23 MDT), and the lesson binds the next domain.**
`turfmonster.media` had DNSSEC published at the `.media` registry. Squarespace's
"disable DNSSEC to change nameservers" dialog stops signing at once, while the
registry keeps the DS record (TTL 3600) until the registrar pushes its removal,
about 15 minutes here. Every validating resolver (1.1.1.1, 8.8.8.8, 9.9.9.9)
failed the domain in between and for up to an hour after, from cache. The same
dialog also saved the wrong nameserver pair; Squarespace pushes each save about
15 minutes later, in order. Splitting the steps does not remove the outage:
where the registrar stops signing before the registry drops the DS (Squarespace
does), the domain is dark from that save until the DS is gone plus its TTL. So
for any domain with a DS record (`dig DS <domain>` at the TLD server), schedule
that window with Alex McRitchie, disable DNSSEC as its own save, confirm the TLD no
longer returns a DS, wait one DS TTL, then change nameservers; confirm the
domain name on the page before every save. `mcritchie.industries` has a DS
today (measured 2026-09-30).

## Wave 3 — the asset catalog

**Model.** One `Studio::Asset` in studio-engine so every app shares it:

| Field | Meaning |
|---|---|
| `key` | object key in the app's R2 bucket (meaningless: UUID or content hash) |
| `checksum`, `byte_size`, `content_type`, `width`, `height` | what the bytes are |
| `category` | `brand` · `person` · `athlete` · `team` · `content` · `everyday` · `document_ref` |
| `subject_type`, `subject_slug` | what it depicts, by slug (the fleet's FK convention): a person, player, team, brand or app |
| `source` | `uploaded` · `generated` · `licensed` · `imported`, with `source_url`, prompt or template for generated, license terms for licensed |
| `rights` | `owned` · `licensed` · `trademark` · `consent_required`, plus `consent_on` for people |
| `status` | `draft` · `approved` · `retired` |
| `visibility` | `public` (served from `assets.`) or `private` (signed URLs only) |
| `usages` | where it is used (polymorphic, many) |
| `drive_file_id` | for `document_ref`: a pointer to a Shared Drive file; no bytes in R2 |

**Categories, and the rule each carries.**

- **Brand**: logos, marks, palettes, templates per company and app. Originals
  live in the `Brand` Shared Drive; the catalog holds the published renditions.
- **People**: headshots and bios. Private by default; `consent_required` until
  a consent date is recorded.
- **Athletes and teams**: keyed to Turf Monster's player and team slugs. Every
  row records its source and license; team marks are trademarks.
- **Content**: generated lineups, broadcasts and social cards, with the prompt
  or template that made them, so a regenerate is reproducible.
- **Everyday**: exports and one-off files. Short-lived; a lifecycle rule on an
  `everyday/` prefix expires them.
- **Document references**: a Drive file id and title only. The document stays
  in Drive.

**Variants.** Resized and cropped renditions come from Cloudflare Images (or
a Worker) keyed on the original, so apps stop resizing in Ruby. `ImageCache`
becomes a read-through onto the catalog, then folds into it.

**Access.**

- **People**: a hub `/assets` browser — search, upload, approve, retire.
  The read-only first cut is built (`asset-tree-browser`): an admin folder
  tree over the bucket's key prefixes, read through `Studio::S3`, with a name
  search bounded to 5,000 keys under the open folder and signed previews.
  It has no catalog table yet; upload, approve and retire wait on this wave.
- **Apps**: `Studio::Asset.find_by(subject:, category:)`, with URLs from
  `Studio::S3` (public) or `signed_url` (private).
- **Agents**: a read API and an agent tool (search by subject, category and
  tags; return URL, rights and status). Agents may upload drafts; a person
  approves.

**Wave 4 order**: brand first (small, used everywhere), then athletes and
teams (bulk import with source and license per row), then people (with
consent), then content (the generating services write through the catalog).

## Wave 7 — the AWS exit record

**Done 2026-10-10.** What was retired:

- **IAM users** `mcritchie-s3`, `mcritchie-ses`,
  `mcr-mcritchie-industries-prod` and `mcr-mcritchie-industries-dev`, deleted
  with their access keys, policies and login profile.
- **SES identities**, all deleted: in `us-east-1`, `mcritchie.studio` and
  `alex@mcritchie.studio`; in `us-east-2`, `mcritchie.studio` and
  `turfmonster.media`. `include:amazonses.com` was removed from
  `turfmonster.media`'s root SPF record. The SES transport left studio-engine
  in 0.102.0.
- **S3 buckets.** Deleted on 2026-10-10: `mcritchie-studio-desk`,
  `commercial-welding-dev`, `commercial-welding-production`,
  `mcritchie-industries-dev`, `mcritchie-studio-dev` and `turf-monster-dev`.
  Deleted about 23:00 MDT the same day, after every old version's key was
  verified present on R2: `mcritchie-industries-production` and
  `moms-app-production`.
- **1Password items** `agent.aws`, `agent.aws.mcritchie-ses` and
  `mcritchie-industries.aws`, tagged `retired`
  ([`../modules/credential-inventory.md`](../modules/credential-inventory.md)).
- **Copy.** The Industries privacy page names Cloudflare only (2026-10-11).
- **The account sweep.** `agents-admin`, with `ViewOnlyAccess` (granted by
  Alex McRitchie 2026-10-07), swept the whole account and found nothing beyond S3, IAM
  and the SES identities. That covers the check the 2026-09-29 measurement
  left to Alex McRitchie's root login (EC2, Lambda, RDS, Route 53, CloudFront).

**Kept on purpose** (Alex McRitchie's decisions):

| What | Why |
|---|---|
| The AWS account itself | a foothold "in case there was ever a reason to go back" |
| IAM user `agents-admin`, with `ViewOnlyAccess` and the inline policy `agents-admin-wave7-retire` (1Password item `AWS`, vault `studio-agents-admin`) | Alex McRitchie kept both admin permissions, and the Cloudflare token's Zone WAF Edit, "to build trust" |
| S3 `mcritchie-studio-production` (6 `email/` images) | old sent emails embed these URLs; kept about one year |
| S3 `turf-monster-production` (2 `email_banners/` images) | the same, about one year |
| Resend's DNS records (`in.*` MX, `send.*` MX and SPF, `resend._domainkey`) | Resend's, not ours: Resend runs on SES, so some point at `amazonses.com` / `amazonaws.com` hosts. They stay |

**Measured access** (Cloudflare API and HEAD, 2026-10-10): each QA/dev R2
token holds Item Read on `<app>-production` and Item Write only on
`<app>-dev`, and a missing key answers it 404.

The inventory and the account measurement of 2026-09-29 were cut on 2026-12-31: everything
in them is retired or in the kept list above. Read them with
`git show d4415d685414:docs/agents/system/asset-library-plan.md`.

## Open decisions and blockers

No item blocks the storage move; it is complete. The open rows are the
plan's non-storage proposals.

| Item | Owner | State |
|---|---|---|
| Commercial Welding's document tier (Egnyte or Drive); decision 3 of [`knowledge-layer-design.md`](knowledge-layer-design.md) | Alex McRitchie, after the compliance question | **open** |
| Copy `DeskCapture`'s objects to its R2 bucket and flip `DESK_CAPTURE_BACKEND=r2` (bucket and code ready 2026-09-29); retire the SES fallback with the AWS exit | Steffon | **done 2026-10-10** |
| Does Commercial Welding carry CMMC or ITAR obligations? | Alex McRitchie | **open** |
| What writes the `commercial-welding-*` S3 buckets | Steffon | **closed 2026-10-10**: nothing did; both were empty and are deleted |
| Before closing the AWS account, check EC2, Lambda, RDS, Route 53 (zones and registered domains) and CloudFront with the root login | Alex McRitchie | **closed**: covered by the `ViewOnlyAccess` sweep (Wave 7 record); the account is kept on purpose, not closed |
| Approve or amend the proposals (catalog, Wave 4 order, Stream and CAD) | Alex McRitchie | **open**; the Wave 2 recipe and the `DeskCapture` bucket were proposals that have since run |
