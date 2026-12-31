# Credential Rotation SOP (Steffon)
<!-- registry: rotate one secret everywhere -->
<!-- kind: sop -->

Every read during a rotation follows [`credential-access`](../../../modules/credential-access.md):
the 1Password item is the one place a key flips, and its derived copies (the secret cache,
the env files that SOP lists) are dropped and rewritten from it.

**When:** one filed credential is compromised, stale or due. Run top to bottom, once per
credential; never merge two credentials' Phase 4. Filing a NEW credential is
[`credential-filing`](credential-filing.md). A real exposure (money, customer data, production, a
public leak) rotates here first; lesser issues are triaged in
[`credential-issues`](../../../modules/credential-issues.md). **Precondition:** the admin lane: `source ~/.zprofile.admin` (never through a pipe), then run each
`op` call with `OP_SERVICE_ACCOUNT_TOKEN` set to the admin token's value; with no such file, Alex McRitchie runs `bin/setup-1pass-token --admin` once ([`credentials`](../../../modules/credentials.md), "Two ways the CHECK lies").
**Placeholders:** `<VAR>` is the env-var name; `<item>` `<field>` `<vault>` the 1Password home;
`<app>` `<file>` `<repo>` `<env>` one target; substitute each. This SOP assigns `$NEW`, `$OLD`,
`$APPS`, `$ROTATED_AT`.

**Never put the value on a command line.** `ps` shows every process's arguments to every local
process, so a value passes only by stdin, a pipe or a header file: `printf` (a shell builtin, not a
process) into a pipe, `op item edit` reading item JSON on stdin, and
`/Users/alex/projects/mcritchie-studio/bin/heroku-secret-set` for Heroku config (`heroku config:set`
takes values only as arguments). `test/docs/secrets_on_argv_guard_test.rb` fails on a new argv form.
**Never print the value** anywhere durable. List key names (`jq -r 'keys[]'`) and file names (`grep -rl`); hold the value in one shell variable; keep digests in the shell (the repo is
public). A pushed value survives a force-push; a GitHub Support purge is Alex McRitchie's call.

### Compare by digest — and a digest of nothing is not a comparison
Two EMPTY values match: `sha256("") = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`,
which an unset var, a stripped `.env` line and a failed read all produce. Every comparison goes
through this helper, pasted into the shell that runs Phases 4 and 5:
```bash
digest() {
  local v
  v=$(cat)
  if [ -z "$v" ]; then
    printf 'EMPTY — refusing to digest nothing. This comparison is VOID; stop.\n' >&2
    return 1
  fi
  printf '%s' "$v" | shasum -a 256 | cut -c1-16
}
```
Reads: the vault (4.2), an app (§2.1), and a `.env`, stripping one quote pair:
```bash
grep -m1 '^<VAR>=' <file> | sed -E 's/^[^=]+=//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/' | digest
```
EMPTY is the answer: stop; never retry with a bare `shasum`. `heroku config:get` is banned (absent
and empty print the same newline): ask `jq 'has("<VAR>")'` of `heroku config --json`. A failed
read is empty on stdout: first `heroku auth:whoami`, then `jq 'length'` (0 is a failed read).

## Phase 1 — Enumerate every store

Before minting, list every store (where, writer, value or public half): the list is the rotation.

| Store | How to ask | Writer |
|---|---|---|
| 1Password | `op item list --vault <vault> --format json \| jq -r '.[].title'` | the vault's lane (`credential-filing` §4) |
| Heroku, every app | the fleet sweep below | any Heroku lane |
| GitHub Actions, repo and environment | `gh secret list -R McRitchie-Studio/<repo>` (`--env <env>`) | admin lane, `github.mcritchie-admin` |
| GitHub Dependabot | `gh secret list --app dependabot -R McRitchie-Studio/<repo>` | Alex McRitchie |
| `.env`, primaries and desks | `grep -rl '^<VAR>=' /Users/alex/projects/*/.env /Users/alex/projects/*/.worktrees/*/.env` | you |
| Env snapshots | `ls /Users/alex/projects/mcritchie-studio/tmp/env-snapshot-*.json` | you |
| macOS keychain, git's copy for `git.heroku.com` | `security find-internet-password -s git.heroku.com` (attributes only, never `-g` or `-w`) | git: `osxkeychain` is its first credential helper |
| Public half | on-chain account, provider dashboard, webhook | often a third party |

```bash
for app in $(heroku apps --all --json | jq -r '.[].name'); do
  printf '%-26s keys=%-4s has=%s\n' "$app" "$(heroku config --json --app "$app" | jq 'length')" \
    "$(heroku config --json --app "$app" | jq 'has("<VAR>")')"
done
```
A rotated Heroku key leaves the keychain copy stale: on 2026-12-30 a QA deploy's `git push` failed
on it until git erased it. Clear it on purpose in Phase 4:
`printf 'protocol=https\nhost=git.heroku.com\n\n' | git credential-osxkeychain erase`.
`keys=0` is a failed read. A lane sees only its own vaults (on `(101)`, check
`op service-account ratelimit`). Dependabot is its own store; `studio-engine`'s `consumer-ci.yml` reads
`MCRITCHIE_AGENT_APP_ID` and `MCRITCHIE_AGENT_PRIVATE_KEY` there. Desks hold birth-day `.env`
copies. The hub's CI `HEROKU_API_KEY` (`heroku.studio.applications`) is scripted:
`bin/rotate-heroku-ci-key --dry-run`, then without the flag; no profile holds a Heroku key, so
there is nothing to refresh by hand (`bin/heroku-token`). Actions secrets (4.4), admin lane:
```bash
export GH_TOKEN="$(GH_APP_ITEM=github.mcritchie-admin /Users/alex/projects/mcritchie-studio/bin/gh-token)"
: "${NEW:?refusing to set an empty value}" && printf '%s' "$NEW" | gh secret set <VAR> --env <env> -R McRitchie-Studio/<repo>
```

## Phase 2 — The data question

What did the old value authenticate or ENCRYPT, and does it survive? A key that only authenticates
costs nothing extra. A bare `SECRET_KEY_BASE` swap logs everyone out and 401s every board token;
on the hub, run it with `OLD_SECRET_KEY_BASE` per `secrets-rotation.md` § Hub `SECRET_KEY_BASE`
(sessions survive; magic links are `studio_links` rows and survive either way). A
registered public half (a Solana key, a webhook secret) moves first (Phase 3).
`MANAGED_WALLET_ENCRYPTION_KEY` is §2.1 (it replaces 4.1 to 4.5). `RAILS_MASTER_KEY` re-encrypts:
`EDITOR='code --wait' bin/rails credentials:edit`, copy the plaintext to
`(umask 077; : > "$TMPDIR/creds.$$")`, delete the `.enc` and `config/master.key`, re-run
`credentials:edit`, paste, commit the new `.enc`, `rm -f` the scratch file; key and ciphertext go
live in one deploy, per app. Keep the old value until a migration verifies; no migration in the
running release, no rotation.

### 2.1 `MANAGED_WALLET_ENCRYPTION_KEY` — deploy first, then migrate
`MANAGED_WALLET_ENCRYPTION_KEY_PREVIOUS` opens old rows, never seals. Per app: **Gate 0**, the
code RUNS (only `VERIFIED -- N of N row(s) open under the current key alone.`, N equal to the
runner's count; record N); mint; hold the live old key (vault and app digests match, none EMPTY,
`$OLD` is 64 hex; otherwise stop and route to Jasper):
```bash
heroku run --exit-code --app turf-monster-mainnet bin/rails solana:verify_managed_wallet_keys
heroku run --exit-code --app turf-monster-mainnet bin/rails runner \
  'puts User.where.not(encrypted_web2_solana_private_key: [nil, ""]).count'
NEW=$(ruby -e 'require "securerandom"; print SecureRandom.hex(32)')
OLD=$(op item get agent.managed_wallet --vault studio-agents --fields label="encryption key" --reveal)
printf '%s' "$NEW" | digest; printf '%s' "$OLD" | digest
heroku config --json --app turf-monster-mainnet | jq -r '.["MANAGED_WALLET_ENCRYPTION_KEY"] // empty' | digest
[[ "$OLD" =~ ^[0-9a-fA-F]{64}$ ]] && echo "OLD: 64 hex" || echo "OLD: NOT 64 hex"
```
Rehearse on a one-off dyno, app untouched. Pass only on header `ROTATION`, the counts
`total: N  would-migrate: N  already-new: 0  failed: 0`, and a last line `DRY RUN CLEAN`. The two
keys reach the dyno on its stdin and `read` puts them straight into the variables the task reads,
so neither is an argument of the local `heroku` process or of the dyno's command:
```bash
: "${NEW:?NEW is not set}" && : "${OLD:?OLD is not set}" && [ "$NEW" != "$OLD" ] &&
printf '%s\n%s\n' "$NEW" "$OLD" |
heroku run --no-tty --exit-code --app turf-monster-mainnet -- bash -c \
  'set -e; IFS= read -r MANAGED_WALLET_ENCRYPTION_KEY && IFS= read -r MANAGED_WALLET_ENCRYPTION_KEY_PREVIOUS && export DRY_RUN=1 MANAGED_WALLET_ENCRYPTION_KEY MANAGED_WALLET_ENCRYPTION_KEY_PREVIOUS && exec bin/rails solana:reencrypt_managed_wallets'
```
**No `$` and no backtick in the dyno's command.** `heroku run` joins its arguments into one string, wraps it in
double quotes and hands it to the dyno's shell, which expands every `$` BEFORE your script runs,
and runs every backtick command substitution then too. `IFS= read -r` keeps the line byte-exact
(no backslash escapes, no leading or trailing whitespace trimmed) without a `$`.
Rehearsed on `turf-monster-qa` 2026-10-24 with heroku/11.12.0 and fake values: stdin arrives
byte-exact, but the earlier form, which read into a scratch variable `K_NEW` and exported the key
by expanding it, exported an EMPTY key: the expansion ran at launch, before `read`. The form above, with
`read` naming the variable and a bare `export NAME`, passed: a stand-in
(`ROTATION_REHEARSAL=1` plus two fake keys) printed `["1", true, true]` from `bin/rails runner`
and `heroku run --exit-code` exited 0,
the command `heroku run` printed carried no value, and the app's config never held
`ROTATION_REHEARSAL` (checked before and after; a one-off dyno's env dies with it).
`test/docs/heroku_run_quoting_guard_test.rb` refuses a `$` in a `heroku run … -- bash -c` script;
its header lists the forms it cannot see (no `--`, `/bin/bash`, backticks, a `$` handed to
`rails runner`), which review still owns.
File both (replaces 4.2): add field `previous encryption key` = `$OLD` to `agent.managed_wallet`
first, then replace `encryption key`; read both back. Write the app in ONE PATCH, so one release
carries both keys (replaces 4.4); from here `$NEW` never leaves the app:
```bash
: "${NEW:?refusing -- NEW is empty}" && : "${OLD:?refusing -- OLD is empty}" &&
[ "$NEW" != "$OLD" ] &&
printf '%s\n%s\n' "$OLD" "$NEW" |
  ruby -rjson -e 'prev, cur = STDIN.read.split("\n")
    print JSON.generate("MANAGED_WALLET_ENCRYPTION_KEY_PREVIOUS" => prev, "MANAGED_WALLET_ENCRYPTION_KEY" => cur)' |
  /Users/alex/projects/mcritchie-studio/bin/heroku-secret-set turf-monster-mainnet --json
```
Migrate (replaces 4.5): the same task, with both keys now on the app:
`heroku run --exit-code --app turf-monster-mainnet --env "DRY_RUN=1" bin/rails solana:reencrypt_managed_wallets`,
then without the `--env`. Complete only on
`failed: 0`, `Read-back: T of T` and a last line `COMPLETE`; `NOT COMPLETE` is safe to re-run.
A COMPROMISED key is an incident (old backups still open with it): rotate, move funds, tell Alex McRitchie.

## Phase 3 — Order the moves

Registration before config: mint, file in 1Password, update and prove every registration, write
the runtime stores, migrate, verify every store, then revoke (the point of no return). Where a
provider allows two live keys (`agent.aws`, IAM user `mcritchie-s3`), add the second, deploy and
verify everywhere, then delete the first. The signing-key case, as it stood before the
2026-10-14 rotation retired it: `agent.xan.solana` (`studio-agents-admin`, field `private key`,
`8K81…`), `SOLANA_ADMIN_KEY` on `turf-monster-qa` and `turf-monster-mainnet`. Production's key
is now `solana.turf.server` (`4S39…`):

| Registration | Updated by | Proof |
|---|---|---|
| turf-vault `VaultState.signers` | `update_signers`, cosigned by signers who stay | read `VaultState` back |
| Squads V4 upgrade multisig, per cluster | one config transaction, `app.squads.so` | `check_squads_rotation` below |
| `scripts/squad-upgrade.js` devnet seat `ray` (`scripts/lib/squad-clusters.js`) | a turf-vault PR to the seat's `pubkey` | the bot key comes per run from `SQUAD_KEY_XAN`, filled by an admin-lane 1Password read; Alex McRitchie's key (`7ZDJ…`) is a Phantom export with no filed item |

`update_signers` replaces the whole set (v0.26: five slots, 3 signatures) and its cosigners must
survive it (`SignerContinuityRequired`, 6017), so **the outgoing key never signs**. Fund the new
key first; it pays fees for `create_contest`, `mint_entry_token` and `enter_contest`. Verify: new
in, old out, cosigners kept. Squads is a separate authority: land or cancel approved upgrade
proposals, read the mask below, then propose ONE transaction, `removeMember(<old pubkey>)` +
`addMember(<new pubkey>, { mask: $WANT_MASK })`, threshold unchanged, clean approvers only (two
transactions stale the second, 6007). Then the devnet seat PR, then Phase 4.
```bash
OLD_MEMBER=<old pubkey>   # squads_members() is defined in the next section
BEFORE=$(squads_members) || BEFORE=
WANT_MASK=$(printf '%s\n' "$BEFORE" | awk -v k="$OLD_MEMBER" '$1==k { print $2 }')
WANT_THRESHOLD=$(printf '%s\n' "$BEFORE" | awk '$1=="threshold" { print $2 }')
WANT_COUNT=$(printf '%s\n' "$BEFORE" | awk '$1!="threshold"' | wc -l | tr -d ' ')
: "${WANT_MASK:?the outgoing key is not a member; read again}" "${WANT_THRESHOLD:?no threshold in the read}"
printf 'grant the new key mask %s (what %s holds now)\n' "$WANT_MASK" "$OLD_MEMBER"
printf 'expect %s members at threshold %s after the rotation\n' "$WANT_COUNT" "$WANT_THRESHOLD"
```

#### Verifying the Squads rotation
```bash
SQUADS_CLUSTER=<cluster>   # devnet or mainnet; no default. Live chain, not squad.json.
squads_members() {
  ( cd /Users/alex/projects/turf-vault && SQUADS_CLUSTER="$SQUADS_CLUSTER" node -e "
      const multisig = require(\"@sqds/multisig\"); const { Connection, PublicKey } = require(\"@solana/web3.js\");
      const c = require(\"./scripts/lib/squad-clusters\").resolveCluster(process.env.SQUADS_CLUSTER);
      (async () => { const conn = new Connection(c.rpcUrl);
        if ((await conn.getGenesisHash()) !== c.genesisHash) throw new Error(\"wrong cluster RPC\");
        const ms = await multisig.accounts.Multisig.fromAccountAddress(conn, new PublicKey(c.multisigPda));
        console.log(\"threshold \" + ms.threshold);
        for (const m of ms.members) console.log(m.key.toBase58() + \" \" + m.permissions.mask);
      })().catch((e) => { console.error(e.message); process.exit(1); });" )
}
```
```bash
NEW_MEMBER=<new pubkey>
: "${OLD_MEMBER:?}" "${WANT_MASK:?}" "${WANT_COUNT:?}" "${WANT_THRESHOLD:?run the mask step first}"
check_squads_rotation() {
  local ms; local bad=0; local threshold count new_mask old_hit
  ms=$(squads_members) || { printf 'FAIL  could not read the Multisig account; VOID\n' >&2; return 1; }
  threshold=$(printf '%s\n' "$ms" | awk '$1=="threshold" {print $2}')
  count=$(printf '%s\n' "$ms" | awk '$1!="threshold"' | wc -l | tr -d ' ')
  new_mask=$(printf '%s\n' "$ms" | awk -v k="$NEW_MEMBER" '$1==k {print $2}')
  old_hit=$(printf '%s\n' "$ms" | awk -v k="$OLD_MEMBER" '$1==k {print $1}')
  [ "$count" = "$WANT_COUNT" ] || { printf 'FAIL  %s members, expected %s\n' "$count" "$WANT_COUNT"; bad=1; }
  [ "$threshold" = "$WANT_THRESHOLD" ] || { printf 'FAIL  threshold %s, expected %s\n' "$threshold" "$WANT_THRESHOLD"; bad=1; }
  [ -z "$old_hit" ] || { printf 'FAIL  the rotated-out key is STILL a member\n'; bad=1; }
  [ "$new_mask" = "$WANT_MASK" ] || { printf 'FAIL  new member mask is %s, expected %s\n' "${new_mask:-none}" "$WANT_MASK"; bad=1; }
  [ "$bad" = 0 ] && printf 'PASS  %s members, threshold %s, new key at mask %s, old key gone\n' "$count" "$threshold" "$WANT_MASK"
  return "$bad"
}
check_squads_rotation
```
Fix a mask FAIL now with one more transaction: `removeMember(<new pubkey>)` + `addMember(<new pubkey>, { mask: $WANT_MASK })`.

## Phase 4 — Execute

### 4.1 Mint, and put the value in `$NEW`
Mint at the provider. An empty `$NEW` empties every store, so each write chains its guard with `&&`
(an interactive shell prints a bare refusal and runs on). If Alex McRitchie holds the value as `$T`
(`credential-filing` §5's fallback, used only when the 1Password app is out of
his reach; normally he pastes it into the item and you read it from there), he
runs Phases 4 and 5 or enters it here; say which.
```bash
read -rs NEW                   # in the shell that runs Phases 4 and 5
printf '%s' "$NEW" | digest    # non-EMPTY, matches the provider's copy
```

### 4.2 File it in 1Password FIRST
On the writing lane, which field history makes reversible. Update `authorization-id`, `used-by`
and the scope notes in the same edit when they changed. The value never rides as an assignment
argument (`op`'s own help warns those are visible to other processes): the item's JSON, with the
field replaced, goes to `op item edit` on stdin, and `$NEW` reaches Ruby on the same pipe:
```bash
: "${NEW:?refusing to file an empty value}" &&
{ printf '%s\n' "$NEW"; op item get "<item>" --vault <vault> --format json; } |
  ruby -rjson -e 'value = STDIN.readline.chomp; item = JSON.parse(STDIN.read)
    field = item.fetch("fields").find { |f| f["label"] == ARGV[0] } or abort "refusing: no field #{ARGV[0]}"
    field["value"] = value; print JSON.generate(item)' "<field>" |
  op item edit "<item>" --vault <vault> > /dev/null
op item get "<item>" --vault <vault> --fields label="<field>" --reveal | digest   # equals $NEW's digest
```

### 4.3 Update every registration, and prove each is accepted
Per registration row: update it, then make the far side accept the new identity (an on-chain
read, a signed request, a test webhook). A dashboard that looks updated is not a proof.

### 4.4 Write the runtime stores
Heroku, never for `MANAGED_WALLET_ENCRYPTION_KEY` (§2.1). `bin/heroku-secret-set` reads the value
on stdin, refuses an empty one, and prints only the HTTP status; `ROTATED_AT` is stamped only when
every app answered 200:
```bash
: "${NEW:?refusing to write — NEW is empty and this would blank <VAR> on every app}" &&
APPS="${APPS:?set APPS to the apps from your Phase 1 list, space separated}" &&
failed=0 && for app in $APPS; do
  printf '%s' "$NEW" | /Users/alex/projects/mcritchie-studio/bin/heroku-secret-set "$app" <VAR> || failed=1
done && [ "$failed" = 0 ] && ROTATED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
```
GitHub: Actions by the Phase 1 recipe; Dependabot is Alex McRitchie's tab, given the repos and secret
names, the value handed over per `credential-filing` §5. Primaries: `bin/ecosystem-build`.
Desks: reclaim finished ones ([`clean-infra`](clean-infra.md)) and rewrite live ones:
```bash
: "${NEW:?refusing to write — NEW is empty and this would strip <VAR> out of every desk .env}" &&
for f in /Users/alex/projects/*/.worktrees/*/.env; do
  [ -f "$f" ] || continue
  grep -q '^<VAR>=' "$f" || continue
  tmp=$(mktemp); grep -v '^<VAR>=' "$f" > "$tmp"; printf '<VAR>=%s\n' "$NEW" >> "$tmp"
  mv "$tmp" "$f"; chmod 600 "$f"
done
```
The local [secret cache](../../../modules/secret-cache.md): drop every entry the rotated
item feeds, so the old value never lingers on this Mac (prints names, never a value):
```bash
/Users/alex/projects/.agents/bin/secret forget --source "<item>"
/Users/alex/projects/.agents/bin/secret status
```
Env snapshots, after `bin/ecosystem-build`; this irreversible sweep keeps only the fresh one:
```bash
: "${ROTATED_AT:?stamp ROTATED_AT above, when the Heroku writes finished}" &&
for snap in /Users/alex/projects/mcritchie-studio/tmp/env-snapshot-*.json; do
  [ -f "$snap" ] || continue
  cap=$(jq -r '.captured_at // empty' "$snap")
  if [ -n "$cap" ] && [[ "$cap" > "$ROTATED_AT" ]]; then
    printf 'KEEP   %s (captured %s — written after the rotation)\n' "$snap" "$cap"
  else
    printf 'DELETE %s (captured %s — holds the dead value)\n' "$snap" "${cap:-unknown}"
    rm -f "$snap"
  fi
done
```

### 4.5 Migrate the data
Phase 2's answer, while the old value still works.

## Phase 5 — Verify liveness, store by store

| Store | Proof |
|---|---|
| 1Password, Heroku config, `.env` | the digest equals `$NEW`'s, and neither side is EMPTY |
| Heroku runtime | `heroku run --exit-code --app <app> bin/rails runner '<a call only the new value can make>'` |
| Actions · Dependabot | the consuming workflow re-runs green · the next Dependabot `consumer-ci` run is green |
| Managed wallets | `solana:verify_managed_wallet_keys` prints `still-previous-key: 0` and `VERIFIED -- T of T` |

Not proofs: a green deploy, `config:get` returning, a task exiting 0 (read its counters), "the
app is still up".

## Phase 6 — Retire the old value

Only after Phase 5 passed everywhere (after a migration, 24 to 48 hours later); then `unset NEW T`.

| Source | Revoke with |
|---|---|
| Heroku authorization | the admin lane (`bin/heroku-token admin -- ...`), or Alex McRitchie at https://dashboard.heroku.com/account/applications; never this session's own |
| AWS key · provider key | delete it on the IAM user · revoke it in the provider console |
| Signer, Squads member | already evicted in 4.3 |
| Managed-wallet old key | `heroku config:unset MANAGED_WALLET_ENCRYPTION_KEY_PREVIOUS --app <app>`, then the verifier; keep the 1Password field while an old backup could return |

## Discord bot tokens

A Discord bot token follows Phases 1 to 7 with these differences. The mint and
the Heroku write are a card: [`agent-onboarding`](agent-onboarding.md) (Alex
McRitchie resets the token in the portal and pastes it into 1Password;
`bin/agent-setup verify` reads, checks and installs it). The rest is here.

**Phase 1, the stores.** The 1Password item in `studio-agents`
(`discord.<soul>.agents`, or a grandfathered `agents.discord.<bot>`); Heroku config
on `mcritchie-studio` only, `DISCORD_BOT_TOKEN_<SOUL>`, plus
`DISCORD_AGENT_BOT_TOKEN` when the bot is the shared one (never on
`mcritchie-studio-qa`, whose listener would store the guild into a second
database); the local [secret cache](../../../modules/secret-cache.md); a desk
`.env` only if someone set it (they should be blank); for Tyrion, the OpenClaw
host, which is outside this SOP. `heroku config --json | jq 'has("DISCORD_BOT_TOKEN_<SOUL>")'`,
never `heroku config`, which prints every value.

**The overlap window: none on the same application.** Discord keeps one token per
application, and Reset Token kills the old one at the click, so the new token cannot be
verified before the old one stops; only a second application gives an overlap. So:

- **Same application (the usual case, and every leak).** There is no overlap:
  the gap runs from the reset to the verify's release. Keep it to minutes:
  Steffon is at the keyboard when Alex McRitchie resets, verifies the moment the
  card reads waiting, and the card goes in that order. While the gap is open a
  soul bot's replies fall back to the shared bot (a 401, logged, then the shared
  bot posts, signed); the shared bot's own gap stops the listener, the poll and
  every shared reply. For a leak, speed beats overlap: reset now.
- **A new application (an overlap, when downtime matters and nothing leaked).**
  Make the new bot through a card, invite it, install it and prove it live
  (below) while the old one still runs; only then reset or delete the old
  application's token. A new application is a new bot user id, so
  `config/agent_routes.yml` (`users`, or `bot_user_id` for the shared bot) moves
  in the same pass.

**Phase 4.4, the listener restart.** The config write is a new release on
`mcritchie-studio`, which restarts every dyno: the worker's scheduler re-boots
`AgentMessages::DiscordGateway` on the new token (a listener that stopped on a
4004 during the gap does not come back without it). No separate
`heroku ps:restart`. First check the release SUCCEEDED, not just its
description: `heroku releases -n 1 --app mcritchie-studio --json | jq -r '.[0] | "\(.status) \(.description)"'`
must print `succeeded Set DISCORD_BOT_TOKEN_<SOUL> config vars`. The
description alone proves nothing: a release whose release phase fails (a
migration waiting on `main`) keeps its description, reads `failed`, and the
dynos stay on the old config, holding the token the reset already killed. Then check `heroku ps --app mcritchie-studio` shows the worker
`up` since the release. Each restart is one IDENTIFY against the token's daily
budget of about 1,000 ([`agent-message-loop`](../../../system/agent-message-loop.md)), so
never restart in a loop. The release phase also runs `bin/rails db:migrate`.

**Phase 5, the live proof.** `verify`'s Discord check (`GET /users/@me` from the
Mac, then from the dyno's own environment) proves the token, not the bot's work.
Then, in the McRitchie Studio guild: an @mention of the bot answered by that bot,
unsigned, with `reply_posted` `via: soul_bot` on `/admin/agent_messages`. For the
shared bot, a new message stored within a minute of being posted (the
listener's push, not the 10-minute poll), and a signed reply from it. A green
release, a Ready card or a non-blank var is not a proof.

**Phase 6, retiring the old.** The old token is already dead (same application) or is
reset now (a new application). Archive the old 1Password item only after the live proof,
and repoint every reference to the new item in one docs PR (`grep -rn "<old item>"`).

**Transcript hygiene.** The token is never on screen, in a chat, in a log or in
an argument:

- Never `op read` or `op item get` a token to the terminal. `op item get
  --format json` prints every field's value; look ids up with `op item list
  --vault <vault> --format json` (ids and titles only), as `bin/agent-setup open`
  does. A value goes from `op read` straight into a pipe to its consumer
  (`bin/heroku-secret-set`, which prints only a status).
- **zsh MULTIOS.** zsh turns MULTIOS on by default, and redirect order differs
  from bash: Steffon found `2>&1 >/dev/null` still printing a command's stdout
  to the terminal. To silence a command write `>/dev/null 2>&1` (stdout first),
  and never rely on a redirect to hide a secret: do not produce it on stdout at
  all.
- Never `echo`, `printf` or interpolate the token into a message, a commit, a
  card or a reason; `DiscordBot` and `bin/agent-setup` redact it from every
  error, and a hand-rolled curl does not.
- Alex McRitchie pastes the token into the 1Password item, never into a chat.
  A token that reached a transcript is leaked: rotate it here, now.

## Rollback

Before Phase 6: put the old value back in the runtime stores, revert every registration, restore
the 1Password field from history, and re-run Phase 5. After Phase 6: forward only, an incident.

| Symptom | Do this |
|---|---|
| The far side rejects the app | old value back on the app, finish 4.3, re-flip |
| The app cannot read credentials | restore the old `RAILS_MASTER_KEY`; deploy key and `.enc` together |
| Managed-wallet reads fail | put `$OLD` back as `MANAGED_WALLET_ENCRYPTION_KEY_PREVIOUS` (`printf '%s' "$OLD" \| bin/heroku-secret-set <app> MANAGED_WALLET_ENCRYPTION_KEY_PREVIOUS`), keeping the new key |
| Stores read `<VAR>=` and Phase 5 said MATCH | restore the old value everywhere; restart at 4.1 |

## Phase 7 — The receipt

Append, with no values or digests, to the **Rotation log** in [`secrets-rotation.md`](../../../system/secrets-rotation.md):
`| <YYYY-MM-DD, UTC> | <1Password item name> | <why> | <stores updated> | <how verified> | <old value revoked: yes/no + when> | <task URL> |`.
Update [`credential-inventory.md`](../../../modules/credential-inventory.md) only when a recorded fact changed.

## Background — not needed to execute

`system/secrets-rotation.md` (recipes; this SOP wins), `modules/credentials.md`, `turf-monster/docs/SOLANA.md`.

History: the long form, with rationale and measurements, is [`credential-rotation-2026-10-05.md`](../../../archive/README.md).
