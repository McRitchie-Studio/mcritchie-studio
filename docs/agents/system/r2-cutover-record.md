# R2 Cutover Record — the hub and Turf Monster
<!-- kind: record -->

## Status: Completed (2026-10-11)

The record of the two public-object cutovers from AWS S3 to Cloudflare R2
(asset-library Wave 2, [`asset-library-plan.md`](asset-library-plan.md)): what ran,
what was measured, and the step 7 checklist that was owed around 2026-10-07
(done; see **Close-out** below).
Industries and moms-app followed the plan's recipe earlier; this page covers the
two apps whose objects are public and which needed the DNS move first.

Both runbooks were drafted and verified read-only against production by Carl
before any change, then executed one step at a time with a pre-check on a one-off
dyno before every stage change. Rolling back an Active Storage stage is a
config change; once `STUDIO_S3_BACKEND=r2` is set (step 4), rolling it back also
needs `rclone copy -M --update` R2 → S3, before and after the unset, to carry
back what `Studio::S3` wrote only to R2 (the plan's rollback table).

Steps here are the runbooks' own numbering, not the recipe's: runbook step 2 is
the recipe's step 3, step 3 its steps 4–5, step 4 its step 7 (flip
`Studio::S3`), step 6 its step 8, and the **step 7 owed here is the recipe's
steps 9–11** (drop S3, backup, record). Step 5 is each app's URL pass.

## Final state — AWS retired, 2026-10-10

Everything below this section is the record of the move as it ran. It ended
here:

- Every production and QA app runs `ACTIVE_STORAGE_BACKEND=r2` and
  `STUDIO_S3_BACKEND=r2`, and the hub runs `DESK_CAPTURE_BACKEND=r2`.
- On 2026-10-10 the AWS side was retired: IAM users and keys deleted, SES
  identities deleted, the S3 bucket `mcritchie-studio-desk` gone, and no
  `AWS_*` variable left on Heroku.
- The hub's code followed in task `hub-storage-runs-r2-only`: the `s3`,
  `mirror_to_r2` and `mirror_to_s3` stages are removed, so **the rollbacks
  described below no longer exist for the hub**. Setting either switch to a
  retired value now raises at boot. The rules are in
  [`../modules/object-storage.md`](../modules/object-storage.md) (**The hub
  runs R2 only**).
- The release-phase gap this page measured (a bad `ACTIVE_STORAGE_BACKEND`
  passing the release and then crash-looping) is closed on the hub: the storage
  initializer validates both switches and every `R2_*` variable itself, so a
  bad value fails the release phase.
- The undo for a delete is now the trash (three days, `StudioTrashS3`) and the
  nightly backup (30 days), not an S3 mirror.

The **Step 7** and **Still owed** sections are kept as written; the QA passes
and the DeskCapture move they list are done.

## Close-out — 2026-10-11

The move is complete as of 2026-10-11 09:20 MDT.

- **Code.** Turf, Industries and moms-app followed the hub to R2-only code on
  2026-10-10 (tasks `turf-storage-runs-r2-only`,
  `industries-storage-runs-r2-only`, `moms-app-storage-runs-r2-only`). All four
  production apps and all three QA apps run R2 only, with deletes going through
  `StudioTrashS3` to `trash/` (rule `expire-trash-3d`; proven on hub production
  2026-10-10, a purge left one object in `trash/`).
- **Backups.** Nightly `r2-backup` covers `mcritchie-studio`, `turf-monster`,
  `mcritchie-industries`, `moms-app` and `mcritchie-studio-desk`; all five rows
  succeeded on 2026-10-11 15:56 UTC.
- **The S3 buckets.** The rule below to keep them "public and intact until the
  AWS exit" ended this way: every app and dev bucket was deleted on
  2026-10-10 (the last two production buckets, Industries and moms-app, after
  every old version's key was verified on R2). Two stay, on purpose, for about
  a year: `mcritchie-studio-production` (6 `email/` images) and
  `turf-monster-production` (2 `email_banners/` images), because sent emails
  embed their URLs.
- The rest of the AWS exit, and what Alex McRitchie kept: the plan's
  [Wave 7 record](asset-library-plan.md#wave-7--the-aws-exit-record).

## Where each app stood, 2026-09-30

| App | Heroku | Stage | Since | Release |
|---|---|---|---|---|
| `mcritchie-studio` | `mcritchie-studio` | `STUDIO_S3_BACKEND=r2`, `ACTIVE_STORAGE_BACKEND=mirror_to_s3` | 2026-09-30 | v530 |
| `turf-monster` | `turf-monster-mainnet` | `STUDIO_S3_BACKEND=r2`, `ACTIVE_STORAGE_BACKEND=mirror_to_s3` | 2026-09-30 | v297 |

Both serve public objects from `assets.<domain>` (`R2_PUBLIC_URL`), R2 is the
Active Storage primary, and every Active Storage write is still mirrored to S3.
QA (`mcritchie-studio-qa`, `turf-monster-qa`) is untouched and still on S3.

## Rules that apply to both

- **Pre-check every stage on a one-off dyno** before setting it:
  `heroku run -a <app> --env "ACTIVE_STORAGE_BACKEND=<stage>" -- bin/rails runner 'p ActiveStorage::Blob.service …'`.
  Measured on Turf: a bad `ACTIVE_STORAGE_BACKEND` passes the release phase with
  only a warning, then crash-loops web and worker; a bad `STUDIO_S3_BACKEND` fails
  the release.
- **Rollback unsets every stage variable in the same `config:unset` as any
  `R2_*` variable**, or boot raises.
- **Copy with `-M`.** The 2026-09-29 pre-copy ran without it and R2 objects lost
  `Cache-Control` (`public, max-age=31536000, immutable` on S3). Turf's step 3
  re-copied with `-M --ignore-times`; the hub's objects were re-copied the same
  way on 2026-09-30, scoped to files `rclone check` reported identical so no
  newer R2 object could be overwritten.
- **Check the verify command's own output.** `rclone check` prints its summary
  as a `NOTICE` line; filter for "differences found" and "matching files", not
  away from `NOTICE`.
- **Keep the S3 buckets public and intact** until the AWS exit (Wave 7): emails
  already sent embed S3 image URLs, and inboxes cannot be rewritten.
  *Outcome (2026-10-10):* the buckets were deleted at the exit except the two
  production buckets' email images (`mcritchie-studio-production`, 6 `email/`
  objects; `turf-monster-production`, 2 `email_banners/` objects), kept for
  about a year for that reason. See **Close-out** above.

## The hub (`mcritchie-studio`)

Measured before step 1: 3 Active Storage blobs (one `User#avatar`, private,
served by redirect); 6,155 `ImageCache` rows; jobs on Solid Queue (durable);
9,314 objects on S3.

| Step | Result, 2026-09-30 |
|---|---|
| 1. `R2_ENDPOINT`, keys, `R2_PUBLIC_URL=https://assets.mcritchie.studio` (inert) | v527; stages still `s3`/`s3` |
| 2. `ACTIVE_STORAGE_BACKEND=mirror_to_r2` | v528; S3 primary, R2 mirror |
| 3. Catch-up copy and verify | 9,314 files, 0 differences; all 6,158 DB keys on R2 |
| 4. `STUDIO_S3_BACKEND=r2`, catch-up copy | v529; 0 differences; `ImageCache`, headshots and a probe upload answer 200 on the assets domain |
| 5. `s3_urls:rewrite` (APPLY=1) | 3,152 `pokemons` URLs, 4 `artifacts`, 15,625 `task_events` avatars; closing dry run all 0; seed JSON and `e2e/seed.rb` rewritten in their own tasks |
| 6. `ACTIVE_STORAGE_BACKEND=mirror_to_s3` | v530; probe blob on R2 at once, on S3 in 2 s; signed URL on R2 answers 200 |

## Turf Monster (`turf-monster-mainnet`)

Measured before step 1: 19 blobs, all on `amazon` (none on `amazon_public` yet);
8,399 `ImageCache` rows (8,397 headshots, 2 email banners); jobs on Sidekiq
(durable); 8,418 objects on S3; no stored S3 URL anywhere in the database, so no
rewrite step.

| Step | Result, 2026-09-30 |
|---|---|
| 1. `R2_*` and `R2_PUBLIC_URL=https://assets.turfmonster.media` (inert) | v294 |
| 2. `ACTIVE_STORAGE_BACKEND=mirror_to_r2` | v295; probe mirrored to R2 by the worker |
| 3. `rclone copy -M --ignore-times` and verify | 8,418 files, 0 differences; all 8,418 DB keys on R2 and 200 on the assets domain; `Cache-Control` restored |
| 4. `STUDIO_S3_BACKEND=r2`, catch-up copy | v296; headshots and the email banner resolve to the assets domain and answer 200 |
| 5. Re-scan for stored bucket URLs: the pre-step-1 column scan less its per-service lines (`.bucket` raises on a `MirrorService`), run at `r2`/`mirror_to_r2` | 0 URLs naming either bucket or the assets domain (only 251 old Redis errors in `error_logs` mention `amazonaws.com`); no record of the runbook's `SiteSetting.bust_og_defaults_cache!`, a no-op today |
| 6. `ACTIVE_STORAGE_BACKEND=mirror_to_s3` | v297; probe on R2 at once and mirrored to S3; a contest image's signed URL answers 200 |

## Step 7 — owed around 2026-10-07 (Steffon)

For each app, after a clean week (no Active Storage job in retry, dead, or
failed; `/up` 200):

1. **Final copy, Active Storage keys only**, with metadata:
   `rclone copy -M --update --files-from <keys> s3:<bucket> r2:<bucket>`, where
   `<keys>` is `ActiveStorage::Blob.pluck(:key)` from a one-off dyno. Not the
   whole bucket: after step 4, `Studio::S3` writes and deletes happen only on
   R2, so a whole-bucket copy would resurrect deleted objects.
2. **Pre-check `r2`** on a one-off dyno, then set `ACTIVE_STORAGE_BACKEND=r2`.
   Hub: confirm no pending or failed `ActiveStorage::MirrorJob` in Solid Queue
   first. Turf: none in Sidekiq retry or dead.
3. **Hub only:** a last `s3_urls:rewrite` dry run, expecting all 0.
4. **Enable nightly backups** per [`r2-backup`](../agents/steffon/sops/r2-backup.md):
   its §2 Enable creates the `<app>-backup` bucket and the `r2-<app>-backup`
   token; then repo secrets `R2_BACKUP_<APP>_*`, a row in the workflow matrix,
   and its §5 drill.
5. Update this page and the census in
   [`../modules/object-storage.md`](../modules/object-storage.md).

**Rollback after step 7** (R2 alone): `rclone copy -M --update` R2 → S3 for all
blob keys first (new uploads exist only on R2), then set
`ACTIVE_STORAGE_BACKEND=mirror_to_s3`. Rolling back `Studio::S3` as well needs
the step 4 reverse copy above.

## Still owed

- **QA passes.** `mcritchie-studio-qa` and `turf-monster-qa` both hold no AWS
  keys (measured on one-off dynos 2026-09-30), so there is no mirror stage to
  run: each goes `s3` → `r2` in one move on its dev bucket. Each needs a public
  URL on its R2 dev bucket (for example `assets-dev.<domain>`, never the
  production domain), a catch-up `rclone copy -M` of the dev bucket, a
  key-presence check, and one `config:set` of all six variables (`R2_ENDPOINT`,
  `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_PUBLIC_URL`,
  `STUDIO_S3_BACKEND=r2`, `ACTIVE_STORAGE_BACKEND=r2`) after a one-off-dyno
  pre-check.
- **DeskCapture** stays on its own S3 bucket (`mcritchie-studio-desk`) until
  `DESK_CAPTURE_BACKEND=r2`, a separate step in the plan's open decisions.
- **AWS keys stay** on both apps until the AWS exit: the S3 half of the mirror
  and DeskCapture still use them.
