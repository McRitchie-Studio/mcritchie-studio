# R2 Backup
<!-- registry: backup bucket, nightly run, garbage collection, restore -->
<!-- kind: sop -->

This is Steffon's `r2-backup` SOP. Cloudflare R2 has **no object versioning**,
so an overwrite or delete on a production bucket is gone from that bucket the
moment it happens. This act is the undo: a per-app backup bucket, a mirror of
production refreshed on every run, a dated archive of everything a run saw
overwritten or deleted, garbage collection that expires the archive, and a
restore drill that proves the whole thing brings an object back. Alex McRitchie approved
it on 2026-09-26 and asked for it to be a repeatable part of the system.

It has four acts, each runnable on its own:

| Act | When | Section |
|---|---|---|
| **Enable** | once per app, when its R2 pair starts holding real objects | §2 |
| **Run** | every night (and before any bulk operation on production) | §3 |
| **Collect** | automatic (R2 lifecycle); the manual fallback on demand | §4 |
| **Restore** | when an object must come back, and as a drill after Enable | §5 |

**Recovery window.** A run every night gives a recovery point of at most one
day. The archive keeps each overwritten or deleted object for **30 days**; the
current mirror keeps the latest copy of every live object indefinitely.

**Run is automated nightly (objects only).** The workflow `.github/workflows/r2-backup.yml`
runs `bin/r2-backup run <app>` for every app in its matrix at 09:37 UTC (03:37
Denver in summer; off the hour, because GitHub runs top-of-hour schedules hours
late). A failed night opens an issue titled `R2 backup failing:
<app>` on the hub repo, and the next good night closes it; no open issue and a
fresh receipt means the undo is current. Run by hand (§3) only before a bulk
operation or to recover from a failure. The automation landed in task
`automate-nightly-r2-backup`.

**What the nightly matrix covers.** Five app pairs (`commercial-welding`,
`moms-app`, `mcritchie-industries`, `mcritchie-studio`, `turf-monster`), each mirroring
`<app>-production`, and one **single-bucket store**: `mcritchie-studio-desk`,
`DeskCapture`'s captured inbound mail, which has no dev/production pair. A
single-bucket store is enabled by §2a instead of §2; every other act is the
same, with the store's name in place of `<app>`.

**Databases are a separate act.** This SOP backs up R2 files. Heroku Postgres
databases are backed up nightly by Heroku's schedule, watched by the hub's
`DbBackupSweepJob`, and drilled monthly:
[`db-restore-drill`](db-restore-drill.md).

## What this act is NOT

- **It never writes production except in Restore**, and Restore uses the admin
  lane deliberately: no routine key can write production and read backup both.
- **It never deletes `current/`.** Collection touches only `archive/` and
  `_receipts/`. The manual collector (§4) also refuses unless a good run landed
  in the last 48 hours; the lifecycle rules do not check, and expire the archive
  on age alone, which is why a failed night must be noticed within 30 days.
- **It never merges, deploys, or moves board tasks.**

## 1. Open the lane

The same admin lane as `bucket-provision`
([`bucket-provision.md`](bucket-provision.md) §1). Prerequisites on the
machine: `op`, the `aws` CLI v2 and `rclone` (`brew install rclone`; measured
with v1.75.1).

```bash
source ~/.zprofile.admin
export OP_SERVICE_ACCOUNT_TOKEN="$OP_ADMIN_SERVICE_ACCOUNT_TOKEN"
export CF_TOKEN=$(op read "op://studio-agents-admin/cloudflare.studio.provision/api-token")
export CF_ACCOUNT=$(op read "op://studio-agents-admin/cloudflare.studio.provision/account-id")
APP=<app-slug>
mkdir -p "$HOME/.mcr-r2"
```

**The admin token's own S3 keys.** Setting lifecycle rules (§2) and Restore
(§5) use the provisioning token through the S3 API. Its access key id is the
token's id (from `tokens/verify`); its secret is the SHA-256 of the token.

```bash
export ADMIN_ID=$(curl -s -H @<(printf 'Authorization: Bearer %s\n' "$CF_TOKEN") \
  "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT/tokens/verify" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["id"])')
export ADMIN_SECRET=$(printf %s "$CF_TOKEN" | shasum -a 256 | cut -d' ' -f1)
export R2_ENDPOINT="https://$CF_ACCOUNT.r2.cloudflarestorage.com"
```

## 2. Enable — backup bucket, backup token, lifecycle

- **Bucket** `<app>-backup`, location hint `enam`, private.
- **Token** `r2-<app>-backup`: *Bucket Item Read* on `<app>-production` plus
  *Bucket Item Write* on `<app>-backup`. It can read production and nothing
  else there; the app's own prod and dev tokens cannot see the backup bucket at
  all, so a compromised app key cannot delete its own history.
- **Record** two fields added to the existing `r2.<app>` item:
  `access-key-id-backup`, `secret-access-key-backup`.

```bash
cat > "$HOME/.mcr-r2/enable.py" <<'PY'
import hashlib, json, os, subprocess, sys, urllib.request, urllib.error
APP = sys.argv[1]
TOK, ACCT = os.environ["CF_TOKEN"], os.environ["CF_ACCOUNT"]
API = f"https://api.cloudflare.com/client/v4/accounts/{ACCT}"
ITEM_WRITE = "2efd5506f9c8494dacb1fa10a3e7d5b6"  # Workers R2 Storage Bucket Item Write
ITEM_READ = "6a018a9f2fc74eb6b293b0c548f38b39"   # Workers R2 Storage Bucket Item Read

def cf(method, path, body=None):
    req = urllib.request.Request(API + path, method=method,
        data=json.dumps(body).encode() if body else None,
        headers={"Authorization": f"Bearer {TOK}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r: return json.load(r)
    except urllib.error.HTTPError as e: return json.load(e)

def res(bucket): return {f"com.cloudflare.edge.r2.bucket.{ACCT}_default_{bucket}": "*"}

got = subprocess.run(["op", "item", "get", f"r2.{APP}", "--vault", "studio-agents", "--format", "json"],
                     capture_output=True, text=True)
if got.returncode != 0: sys.exit(f"cannot read r2.{APP}: {got.stderr.strip()[:200]} (run bucket-provision first)")
if any(f.get("label") == "access-key-id-backup" for f in json.loads(got.stdout)["fields"]):
    sys.exit(f"r2.{APP} already holds a backup token; refusing to mint a second")
d = cf("POST", "/r2/buckets", {"name": f"{APP}-backup", "locationHint": "enam"})
if not d.get("success"): sys.exit(f"bucket {APP}-backup: FAILED {d.get('errors')}")
print(f"bucket {APP}-backup: created")
d = cf("POST", "/tokens", {"name": f"r2-{APP}-backup", "policies": [
    {"effect": "allow", "permission_groups": [{"id": ITEM_READ}], "resources": res(f"{APP}-production")},
    {"effect": "allow", "permission_groups": [{"id": ITEM_WRITE}], "resources": res(f"{APP}-backup")}]})
if not d.get("success"): sys.exit(f"token r2-{APP}-backup: FAILED {d.get('errors')}")
t = d["result"]
p = subprocess.run(["op", "item", "edit", f"r2.{APP}", "--vault", "studio-agents",
    f"access-key-id-backup[concealed]={t['id']}",
    f"secret-access-key-backup[concealed]={hashlib.sha256(t['value'].encode()).hexdigest()}"],
    capture_output=True, text=True)
if p.returncode != 0: sys.exit(f"1Password write FAILED: {p.stderr.strip()[:200]} — revoke token r2-{APP}-backup; bucket {APP}-backup was created and is empty")
print(f"token r2-{APP}-backup: minted and filed in r2.{APP}")
PY
python3 "$HOME/.mcr-r2/enable.py" "$APP"
```

**Recovering a partial Enable.** The script creates the bucket before it mints
the token, so a failure after that leaves `<app>-backup` behind and a re-run
stops at bucket creation. Revoke any `r2-<app>-backup` token the run minted
(**Manage Account → Account API Tokens**), confirm the bucket is empty, delete
it (`DELETE /accounts/<id>/r2/buckets/<app>-backup`), and re-run. Like
`bucket-provision`, the script hands the derived keys to `op item edit` as
command-line arguments, visible to the same macOS user's `ps` for a second; run
it on Alex McRitchie's machine only.

**Why the backup key lives in `r2.<app>`.** One item per app keeps every key
for that app's storage in one record, and the backup key cannot write
production, so filing it beside the app keys widens nothing.

**Lifecycle rules are the garbage collector.** R2 deletes an object under a
prefix once it is N days old, measured from when it was written into the
backup bucket (an archived object is written on the night it was archived),
typically within 24 hours of expiry.

```bash
cat > "$HOME/.mcr-r2/lifecycle.json" <<'J'
{"Rules":[
 {"ID":"expire-archive-30d","Status":"Enabled","Filter":{"Prefix":"archive/"},"Expiration":{"Days":30}},
 {"ID":"expire-receipts-180d","Status":"Enabled","Filter":{"Prefix":"_receipts/"},"Expiration":{"Days":180}}]}
J
AWS_ACCESS_KEY_ID=$ADMIN_ID AWS_SECRET_ACCESS_KEY=$ADMIN_SECRET AWS_DEFAULT_REGION=auto \
  aws s3api put-bucket-lifecycle-configuration --endpoint-url "$R2_ENDPOINT" \
  --bucket "$APP-backup" --lifecycle-configuration "file://$HOME/.mcr-r2/lifecycle.json"
AWS_ACCESS_KEY_ID=$ADMIN_ID AWS_SECRET_ACCESS_KEY=$ADMIN_SECRET AWS_DEFAULT_REGION=auto \
  aws s3api get-bucket-lifecycle-configuration --endpoint-url "$R2_ENDPOINT" --bucket "$APP-backup" \
  --query 'Rules[].[ID,Status,Filter.Prefix,Expiration.Days]' --output text
# must print both rules, Enabled, archive/ 30 and _receipts/ 180
```

`current/` has no rule on purpose: it is the mirror, and expiring it would
delete the backup of every object that has not changed in 30 days.

**Isolation probes.** Every probe must be refused with `AccessDenied`; any
other error is inconclusive, not a pass.

```bash
cat > "$HOME/.mcr-r2/isolation.sh" <<'SH'
#!/bin/zsh
APP=$1; I="op://studio-agents/r2.$APP"; EP=$(op read "$I/endpoint")
BID=$(op read "$I/access-key-id-backup"); BSEC=$(op read "$I/secret-access-key-backup")
PID=$(op read "$I/access-key-id-prod");   PSEC=$(op read "$I/secret-access-key-prod")
DID=$(op read "$I/access-key-id-dev");    DSEC=$(op read "$I/secret-access-key-dev")
BODY=$(mktemp); ERR=$(mktemp); echo probe > "$BODY"; FAILS=0
s3()  { local id=$1 sec=$2; shift 2; AWS_ACCESS_KEY_ID=$id AWS_SECRET_ACCESS_KEY=$sec AWS_DEFAULT_REGION=auto \
        aws s3api --endpoint-url "$EP" "$@" >/dev/null 2>"$ERR"; }
bad() { if "$@"; then echo "  VIOLATION"; FAILS=$((FAILS+1))
        elif grep -q AccessDenied "$ERR"; then echo "  PASS (AccessDenied)"
        else echo "  INCONCLUSIVE: $(head -c 160 "$ERR")"; FAILS=$((FAILS+1)); fi; }
echo "backup key cannot write production";  bad s3 $BID $BSEC put-object --bucket $APP-production --key _probe/x --body "$BODY"
echo "backup key cannot delete production"; bad s3 $BID $BSEC delete-object --bucket $APP-production --key _probe/x
echo "prod key cannot read backup";         bad s3 $PID $PSEC list-objects-v2 --bucket $APP-backup
echo "prod key cannot delete backup";       bad s3 $PID $PSEC delete-object --bucket $APP-backup --key current/_probe/x
echo "dev key cannot read backup";          bad s3 $DID $DSEC list-objects-v2 --bucket $APP-backup
rm -f "$BODY" "$ERR"; echo "$APP: $FAILS failure(s)"; exit $FAILS
SH
zsh "$HOME/.mcr-r2/isolation.sh" "$APP"   # must end "<app>: 0 failure(s)"
```

Then run §3 once and the §5 drill. Enable is not done until a restore has
brought an object back.

## 2a. Enable a single-bucket store (`mcritchie-studio-desk`)

Some stores are one private bucket with no `-production` half. `bin/r2-backup`
knows them by name: `R2Backup::SOURCE_BUCKETS` in `bin/lib/r2_backup.rb` maps
the backup's name to the bucket it mirrors. Today it holds one entry.

| Backup name (`<app>` everywhere below) | Source bucket | Backup bucket | 1Password item | Repo secrets |
|---|---|---|---|---|
| `mcritchie-studio-desk` | `mcritchie-studio-desk` | `mcritchie-studio-desk-backup` | `r2.mcritchie-studio-desk` | `R2_BACKUP_MCRITCHIE_STUDIO_DESK_ACCESS_KEY_ID`, `R2_BACKUP_MCRITCHIE_STUDIO_DESK_SECRET_ACCESS_KEY` |

What differs from §2:

- **Bucket** `mcritchie-studio-desk-backup`, location hint `enam`, private.
- **Token** `r2-mcritchie-studio-desk-backup`: *Bucket Item Read* on
  `mcritchie-studio-desk` (the source itself, not a `-production` bucket) plus
  *Bucket Item Write* on `mcritchie-studio-desk-backup`.
- **Record** `access-key-id-backup` and `secret-access-key-backup` added to the
  existing item `r2.mcritchie-studio-desk`. That item already carries
  `endpoint`, which `bin/r2-backup --op` reads.
- **Enable script.** §2's `enable.py` grants the read on `{APP}-production`.
  For this store, change that one resource to the source bucket before running
  it: `res(f"{APP}-production")` becomes `res(APP)`, with
  `APP=mcritchie-studio-desk`.
- **Lifecycle rules** on `mcritchie-studio-desk-backup`: the same two as §2
  (`expire-archive-30d`, `expire-receipts-180d`).
- **Isolation probes.** The store has one app key, not a prod and dev pair, so
  §2's script does not fit as written. Prove the same three facts by hand, each
  refused with `AccessDenied`: the backup key cannot write
  `mcritchie-studio-desk`, the backup key cannot delete from it, and the desk's
  own key (`access-key-id` / `secret-access-key` in the same item) cannot list
  `mcritchie-studio-desk-backup`.
- **Run, Collect, Restore** are §3 to §5 with `APP=mcritchie-studio-desk`. The
  source in every command is `mcritchie-studio-desk`, wherever §5 writes
  `$APP-production`.
- **The drill** seeds with the desk's own key. Use a `_backup-drill/` prefix:
  `DeskCapture` reads only the keys its rows name, so drill objects are
  invisible to the app. The mail itself is never part of a drill.

The hub app never deletes from the desk bucket, so a drop there is not ordinary
churn. If a run refuses on the drop guard, find out what removed the mail
before reaching for `--accept-drop`.

**Until this section has been run, the nightly row fails** on a missing
credential and opens the issue `R2 backup failing: mcritchie-studio-desk`. The
row was added on 2026-10-10 (task `hub-storage-runs-r2-only`) ahead of the
bucket, token and secrets, which are an operator act.

## 3. Run — mirror plus archive, with a receipt

`bin/r2-backup run <app>` makes `<app>-backup/current/` equal production (for a
single-bucket store from §2a, equal that bucket; the receipt still calls its
count `production`).
Every object the sync would overwrite or delete is first moved into
`archive/<stamp>/` by rclone's `--backup-dir`, so the archive holds exactly what
changed, keyed by run. Each run writes `_receipts/<stamp>.json`. Logic and
guards: `bin/lib/r2_backup.rb`, unit-tested in `test/lib/r2_backup_test.rb`.

```bash
cd /Users/alex/projects/mcritchie-studio
bin/r2-backup run "$APP" --op   # --op reads the backup keys from r2.<app>
```

A run is **ok** only when rclone exits 0 **and** `current/` holds as many
objects as production; the receipt records `ok`, and a not-ok run exits 1 with
the reason. Two guards stop a wipe in production from being copied into the
mirror:

- **The drop guard.** If production holds at least 20% fewer objects (and at
  least 10 fewer, or none at all) than at the last ok run, the run refuses,
  writes a not-ok receipt and exits 1. Nothing is synced.
- **The delete cap.** Every sync carries `--max-delete`, set to twice a fifth of
  `current/` (floor 20). Twice, because rclone counts more than one delete per
  object when `--backup-dir` is set: measured on R2 2026-09-26, deleting 12
  objects tripped a cap of 13 with only 3 gone. A tripped cap stops the sync
  partway (rclone exit 7). That is safe: every object it touched is already in
  the archive, and the next run finishes.

**A deliberate large delete** in production refuses the next run by design.
Once someone has confirmed the delete was intended, mirror it once:

```bash
bin/r2-backup run "$APP" --accept-drop --op
```

That lifts both guards for that run only and records `accepted_drop` in the
receipt. The deleted objects still land in the archive for 30 days.

**Before any bulk delete or rewrite on a production bucket, run a backup first
and read its output.** That is the one moment the undo matters most.

## 4. Collect — garbage collection

**Automatic.** The lifecycle rules from §2 expire `archive/` at 30 days and
`_receipts/` at 180. Re-read them with the `get-bucket-lifecycle-configuration`
command in §2 whenever this act runs; a missing rule is a leak, not an
emergency.

**Manual fallback** (a rule was removed, or the archive must shrink now):

```bash
bin/r2-backup gc "$APP" --op                    # dry run, 30 days
bin/r2-backup gc "$APP" --days 30 --apply --op  # only after reading the dry run
```

It deletes only stamp-named `archive/<stamp>/` folders older than `--days`,
never `current/`, and **refuses** (exit 2) unless the newest receipt is under 48
hours old and ok, counts included. A broken backup must never let collection eat
the only history.

## 5. Restore — and the drill

Restore reads the backup and writes production, which no routine key may do,
so it runs as the admin lane from §1. Find the object first: the latest copy of
a live object is under `current/`; an overwritten or deleted one is under the
newest `archive/<stamp>/` that holds it.

```bash
export RCLONE_CONFIG_ADMIN_TYPE=s3 RCLONE_CONFIG_ADMIN_PROVIDER=Cloudflare RCLONE_CONFIG_ADMIN_NO_CHECK_BUCKET=true
export RCLONE_CONFIG_ADMIN_ENDPOINT="$R2_ENDPOINT"
export RCLONE_CONFIG_ADMIN_ACCESS_KEY_ID="$ADMIN_ID" RCLONE_CONFIG_ADMIN_SECRET_ACCESS_KEY="$ADMIN_SECRET"
KEY=<object-key-as-the-app-stores-it>
rclone lsf -R "admin:$APP-backup/archive/" | grep -F "$KEY"      # which runs archived it
STAMP=<the archive stamp to restore from>
rclone copyto "admin:$APP-backup/archive/$STAMP/$KEY" "admin:$APP-production/$KEY"
rclone cat "admin:$APP-production/$KEY" | head -c 200           # read it back
```

Restoring a whole prefix is the same with `rclone copy` on a folder. Restore
never deletes from production; a restore that must also remove objects is a
bulk operation and needs Alex McRitchie's yes.

**The drill** (after Enable, and whenever the scripts change): put two objects
under `_backup-drill/` in production with the prod key, Run, overwrite one and
delete the other, Run again, confirm `archive/<stamp>/_backup-drill/` holds the
old version of the first and the deleted second, restore the second, read it
back, then delete the drill objects from production and Run once more so the
mirror is clean. The drill's archive expires with the rest. Seeding with the
prod key, from the lane in §1:

```bash
export RCLONE_CONFIG_P_TYPE=s3 RCLONE_CONFIG_P_PROVIDER=Cloudflare RCLONE_CONFIG_P_NO_CHECK_BUCKET=true
export RCLONE_CONFIG_P_ENDPOINT="$R2_ENDPOINT"
export RCLONE_CONFIG_P_ACCESS_KEY_ID=$(op read "op://studio-agents/r2.$APP/access-key-id-prod")
export RCLONE_CONFIG_P_SECRET_ACCESS_KEY=$(op read "op://studio-agents/r2.$APP/secret-access-key-prod")
echo "version-1" | rclone rcat "p:$APP-production/_backup-drill/a.txt"
echo "to be deleted" | rclone rcat "p:$APP-production/_backup-drill/b.txt"
```

Deleting the drill objects afterwards is a deliberate drop only if production
held few other objects; if the next run refuses, confirm and use
`--accept-drop` (§3).

## 6. Record

- **Automate it.** File the backup keys as the hub repo's Actions secrets
  `R2_BACKUP_<APP>_ACCESS_KEY_ID` and `R2_BACKUP_<APP>_SECRET_ACCESS_KEY`
  (upper-cased, dashes to underscores; the deployer identity can write them,
  the agent App cannot), and add the app to the matrix in
  `.github/workflows/r2-backup.yml`. A single-bucket store also needs its entry
  in `R2Backup::SOURCE_BUCKETS` (§2a), or the run looks for a `-production`
  bucket that does not exist; `test/lib/r2_backup_workflow_test.rb` holds the
  matrix and that map together. Pipe each value through `printf %s
  "$(op read …)"`: `op read` ends in a newline, and a newline in a key breaks
  it. `R2_ENDPOINT` is one secret for the whole account.
- Mark the app's backup as enabled in the R2 census in
  [`../../../modules/object-storage.md`](../../../modules/object-storage.md),
  with the date of the drill.
- The `r2.<app>` row in
  [`../../../modules/credential-inventory.md`](../../../modules/credential-inventory.md)
  already names the backup fields; nothing to add per app.
- Remove the Enable helpers: `rm -rf "$HOME/.mcr-r2"`.
- Close the activity:
  `bin/agent-activity end --outcome "r2-backup <act> for <app>"`.

## 7. Agent state backup (`mcritchie-agents-backup`)

A separate store with its own tool. `/Users/alex/projects/.agents` and Claude
Code's memory folder (`~/.claude/projects/-Users-alex/memory`) live in no git
repository, so this Mac was their only copy until 2026-11-06 (task
`safety-floor-settings`; 11-02 system audit, finding 8).

- **Sources.** Eight, each a folder under `current/` in the bucket:

  | Source | What it reads | Since |
  |--------|---------------|-------|
  | `agents` | `/Users/alex/projects/.agents` | 2026-11-06 |
  | `memory` | `~/.claude/projects/-Users-alex/memory` | 2026-11-06 |
  | `memory-archive` | `~/.claude/projects/-Users-alex/memory-archive` | 2026-12-20 |
  | `commercial-welding-llc` | `/Users/alex/projects/commercial-welding-llc` | 2026-12-20 |
  | `memory-projects` | `~/.claude/projects/-Users-alex-projects/memory` | 2026-12-28 |
  | `claude-config` | `~/.claude/settings.json` and `~/.claude/disciplines/` | 2026-12-28 |
  | `codex-config` | `~/.codex/config.toml` | 2026-12-28 |
  | `dotfiles` | `~/.gitconfig`, `~/.zshrc`, `~/.config/mcritchie/app-ids.json` | 2026-12-28 |

  The first three must plan at least one file, or the run fails. The others
  are optional: a Mac without them skips them. The last three read only the
  entries named (`AgentsBackup::ONLY`), never a sibling: `~/.claude` also
  holds the transcripts, and `~/.codex` a login file.
- **Not backed up, on purpose or not yet.** `~/.claude.json` and
  `~/.codex/auth.json` (they hold logins); the session transcripts and
  `/Users/alex/projects/.corpus` (about 1 GB each; Alex McRitchie has not
  ruled on them); git stashes and desks (they belong to their repos).

- **Bucket** `mcritchie-agents-backup`, private, `enam`. **Token**
  `r2-mcritchie-agents-backup`: Bucket Item Write on that bucket alone; it is
  refused (403) on every other bucket. **Item** `r2.mcritchie-agents-backup` in
  `studio-agents`: `access-key-id`, `secret-access-key`, `endpoint`, `region`,
  `bucket`, and the rclone `crypt-password` and `crypt-salt`. **Losing the
  two crypt fields makes every copy unreadable**; never rotate them in place.
- **Encrypted.** `bin/agents-backup` writes through an rclone `crypt` remote:
  contents and file and folder names are encrypted, so a raw listing of the
  bucket shows only random names, and each object begins `RCLONE`.
- **What it copies.** `bin/agents-backup plan` lists it, with no credential and
  no network. Regular files only; symlinks are never followed. Never copied:
  `.secret-cache/`, `tooling/`, `bin.pre-tooling-*`, `locks/`, and any file
  named like a token or secret (`*.token`, `token.json`, `*tokens.json`,
  `.env*`, `*.pem`, `*.key`, `keys.txt`, `harness-key.json`,
  `*credentials*.json`, `*secret*.json`, `*.lock`, `op-reads.log`). The list is
  `AgentsBackup::EXCLUDE_*` in `bin/lib/agents_backup.rb`, held by
  `test/lib/agents_backup_test.rb`.
- **Layout.** `current/<source>/…` holds the latest copy of every file
  ever backed up: a run uses `rclone copy`, never `sync`, so a file deleted on
  the Mac stays backed up. `archive/<stamp>/…` holds what a run overwrote, and a
  good run deletes stamps older than 30 days.
- **Nightly.** launchd job `studio.mcritchie.agents-backup`
  (`config/launchd/studio.mcritchie.agents-backup.plist`, 03:41 local) runs
  the fixed-path copy `/Users/alex/projects/.agents/bin/agents-backup run`
  in a login shell. The plist header has the one install command. Read a
  night with `bin/agents-backup status` (the receipt in `~/.agent-state-backup/`)
  or `~/Library/Logs/agents-backup.log`.
- **Fails loud.** Every real run writes `~/.agent-state-backup/last-run.json`,
  a failed run too. A failed 1Password read, a failed `rclone obscure`, an
  rclone that cannot start, or a source that fails to copy writes `"ok": false`
  and a `"reason"` (it names the item and field, never a value), keeps the last
  good stamp in `"last_good"`, and exits 1. A `--dry-run` writes no receipt.
- **Status is a gate.** `bin/agents-backup status` prints the receipt and a
  verdict. It exits 1, and says why on stderr, when the last run failed, when
  no good run is on record, or when the last good run is older than 36 hours.
  Before 2026-12-20 a failed credential read aborted before it wrote a
  receipt, so `status` showed the last good night: the job failed unseen on
  11-07..11-27 and 12-06..12-14. On a red, read the reason, fix it (usually
  the `op` read: `bin/secret status`), then run
  `/Users/alex/projects/.agents/bin/agents-backup run` once and confirm
  `status` exits 0.
- **Red at session start.** The SessionStart hook (`bin/session-insights`)
  reads the receipt and prints ONE line, first in the context, when the last
  run failed, when the last good run is older than 36 hours (a night was
  missed), or when the receipt is unreadable or absent (the job was never
  installed on this Mac):
  `RED agents-backup: the last run FAILED (<stamp>: <reason>); last good run
  <stamp>, <n> h ago. Check: bin/agents-backup status`. It is silent on a good
  night. The line is capped at 300
  characters (`AgentsBackup.session_line`).
- **Keys warmed by day.** The five keys are served from the secret cache for 7
  days. `bin/agents-backup warm` re-reads from 1Password each key that has
  under 72 hours left, and keeps the old copy when the read fails. The
  SessionStart hook starts it, detached, between 07:00 and 22:00, at most once
  in 4 hours, when the keys are that short; it records
  `~/.agent-state-backup/warm.json` and logs to `warm.log` beside it. So the
  03:41 run reads the cache and never waits on 1Password. Two backstops: a
  failed warm with under 48 hours left joins the red line, and a night run
  that finds a copy past its date with 1Password silent uses the copy on disk.
  Before this, most failed nights were that one read.
  `AGENTS_BACKUP_WARM_SPAWN=0` turns the hook's warm off.
- **Restore one file** into a folder, never in place:
  `bin/agents-backup restore memory MEMORY.md --to /tmp/restore`. Copy it back
  by hand after you read it.
- **Restore everything** into one empty folder:
  `bin/agents-backup restore-all --to <dir> --verify`. It lists the sources
  the bucket holds and copies each to `<dir>/<source>/`; name sources to
  restore only those. It reads the bucket and writes nothing there. `<dir>`
  must be empty or new, and may not be, hold, or sit inside a live source: a
  restore never lands in place. The report names where each source belongs;
  move it there by hand. On a new Mac this is the step that brings `.agents`
  and memory back.
- **Compare.** `--verify`, or `bin/agents-backup compare --to <dir>` later,
  checks the restored folder against the live sources by SHA-256. A live file
  touched after the last good run cannot match a backup taken before it, so
  it is counted apart ("changed" or "new since the backup") and is not a
  failure. An older file that differs or is missing is, and the command exits 1. Files
  the backup holds that are gone here are counted too: `current/` keeps
  every file ever copied.
- **Proven 2026-11-06.** First run: 2,796 + 502 files, 0 failures; a raw listing
  showed 0 plaintext names and objects that begin `RCLONE`; the token was refused
  (403) on `mcritchie-studio-production`. Restore of `memory/MEMORY.md` and
  `agents/character-sheet-recipe.md` into a scratch folder matched the originals
  by SHA-256. A second run archived the 2 files it overwrote.
- **Whole restore drilled 2026-12-28** (task `backup-restores-whole-state`).
  `restore-all --verify` into an empty scratch folder: 4 sources, 4,470 files,
  3 minutes 51 seconds, 5 cache reads and no 1Password read. Against 4,346
  live files: 3,596 matched by SHA-256, 11 had changed and 739 were new since
  that morning's run, 0 differed, 0 were missing; 863 restored files were
  gone or moved here. The four sources added that day were not yet in the
  bucket. Repeat the drill after their first night.

## Background — not needed to execute

R2's gaps against the S3 rules (no versioning, why this act exists), the tiers,
and the census: [`../../../modules/object-storage.md`](../../../modules/object-storage.md).
The first live run was on `moms-app` on 2026-09-26 with hand-written scripts:
three runs, archive held the
overwritten and deleted objects, restore brought the deleted one back, the
collection refusal fired on a simulated failed run, and all five isolation
probes were refused with `AccessDenied`. The same evening `bin/r2-backup`
replaced the scripts and was proven on the same bucket: an ok run, a wipe of 12
objects refused with `current/` intact, and an `--accept-drop` run that
mirrored the deliberate delete.
