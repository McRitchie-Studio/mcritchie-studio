# Credential Filing SOP (Steffon)
<!-- registry: naming, logos, vault lanes -->
<!-- kind: sop -->

Which lane, soul class and future machine may read each vault is the vault permission
map in [`credential-access`](../../../modules/credential-access.md); file a credential
where that map puts its reader.

Every credential that enters the ecosystem (an API key, an OAuth lane, a
service-account token, a wallet) is filed the same way: one naming convention,
the service's logo, its permission matrix in the notes, and a read-back. Run
this SOP top to bottom.

**Exception: the Commercial Welding 1Password account.** A record in that account
(`commercialweldingllc.1password.com`) is human-forward: section 7 replaces sections 1–3.

## 1. Choose the vault — the consumer decides

| Who consumes it | Vault |
|-----------------|-------|
| Agent sessions, day to day (deploy keys, service APIs) | `<entity>-agents` (`studio-agents`, `industries-agents`, `family-agents`) |
| Provisioning and break-glass acts (transfers, access grants, deployer identities) | `studio-agents-admin` |
| Application runtime and CI (config vars, Actions secrets) | `studio-applications` |

## 2. Name it `<service>.<entity>.<lane>`

Lowercase, dot-separated, three parts:

- **service** — the provider: `heroku`, `aws`, `github`, `resend`, `discord`.
- **entity** — `studio`, `industries`, `family`; an app slug when the
  credential is app-scoped rather than entity-wide.
- **lane** — the vault family it lives in: `agents`, `admin`, `applications`.

Live examples: `heroku.studio.agents` · `heroku.studio.admin` · `heroku.studio.applications`.
Items that predate the convention (`mcritchie-industries.aws`, `agent.gmail`) are grandfathered:
rename one only when you next touch it, and fix every reference (inventory, docs, scripts) in the same pass.

## 3. Create the item — logo and permission notes are MANDATORY

```bash
# VALUE carries the secret, and this SOP must assign it before it expands it.
# Read it silently: -s keeps it off the screen, -r keeps a backslash in the
# token intact.
read -rs VALUE
[ -n "$VALUE" ] || { echo "VALUE is unset or empty — refusing to file an empty credential"; exit 1; }

# The secret goes to `op` as a one-field JSON template on stdin (the `-`), never
# as an assignment argument: `ps` shows arguments to every local process, and
# op's own help says so. Only public values ride on the command line.
printf '%s' "$VALUE" |
  ruby -rjson -e 'print JSON.generate("fields" => [{ "id" => "credential", "label" => "credential",
                                                     "type" => "CONCEALED", "value" => STDIN.read }])' |
op item create --category "API Credential" --vault <vault> \
  --title "<service>.<entity>.<lane>" \
  --url "https://<the service's dashboard>" \
  - \
  "username[text]=<account email>" \
  "authorization-id[text]=<lane/key id, if the provider has one>" \
  "used-by[text]=<one line: which sessions/apps consume it, via which env var>" \
  "notesPlain=scope: <the provider-enforced scope>
CAN: <the acts the scope permits, one line>
CANNOT: <the acts the scope refuses, one line>
<any SOP-only prohibition the platform cannot enforce, stated as such>"
```

If `op` rejects the one-field template, start from `op item template get "API Credential"`
(it holds no secret), set its `credential` field the same way, and pipe that. Never fall back
to `credential[concealed]=…` on the command line.

**The pipe is honoured; NO pipe is the trap.** Rehearsed with `op item create --dry-run`
on op 2.34.0 (2026-10-24, fake values): this exact command files the title, the category
and the concealed `credential` from the piped template, and an empty or failed pipe is
refused (`invalid JSON in piped input`), never filed. What makes an empty
"Untitled SecureNote" is `op` getting no pipe at all (stdin a terminal or `/dev/null`):
it then builds the item from the flags alone. So a template piped with `-` and a
`--template <file>` (what [`secrets-rotation.md`](../../../system/secrets-rotation.md)
step 2 uses) are equally right, a template that names its own category must not also get
`--category` (op refuses the pair), and section 6's read-back is what proves the secret
landed. Never `--dry-run` with the real secret: its preview prints the concealed value.

- **`read -rs VALUE` is one way in.** When the agent generated the credential,
  assign `VALUE` from the command that produced it and keep the refusal. When
  Alex McRitchie holds the secret, section 5 applies and the agent never holds it.
- **The refusal is not ceremony.** An unset `VALUE` does not abort the command:
  ruby prints a well-formed template whose concealed `value` is `""` (measured
  2026-11-01), so `op` gets valid JSON. Whether it then files the empty item is
  not measured; the refusal removes the question. Guard with `[ -n "$VALUE" ]`
  or `${VALUE:+set}`. Never a DEFAULT: `${VALUE:-absent}` expands the secret
  itself whenever the variable is set.
- **`--url` is required.** It makes 1Password render the brand logo, which makes
  a vault legible at a glance; no generic `</>` icons. A **Secure Note has no URL
  field**, so drop `--url` there (met minting `solana.turf.governance.v2`, 2026-10-14).
- **Notes are a permission matrix, not prose.** `scope`, `CAN`, `CANNOT`,
  plus a line for any SOP-only rule (e.g. Heroku cannot separate app-delete
  from write, so "never delete" is policy — say so in the note).
- **The value never rides argv.** The recipe pipes it as a stdin template (the
  `-`), so `ps` never shows it. Never pass `credential[concealed]=$VALUE`.
- Scope claims are **measured, not assumed**: probe with a throwaway token where
  the provider's docs are vague, and put what you measured in the note (2026-09-02:
  a Heroku `write-protected` probe created AND destroyed an app).

## 4. Activate the writing lane

Filing is **admin work**, and you are expected to hold the writing lane: an admin
token that is absent or refused is a setup gap on THIS MACHINE, with the two
remedies and the pipe trap in [`credentials`](../../../modules/credentials.md),
"An admin lane is MEANT to hold admin credentials".

`op` reads exactly ONE variable, `OP_SERVICE_ACCOUNT_TOKEN`. Sourcing
`~/.zprofile.admin` exports the lane tokens under OTHER names, so a lane does
nothing until you ASSIGN it. `LANES` (`bin/lib/op_vaults.rb`) knows only the
`deployer` one, `OP_ADMIN_SERVICE_ACCOUNT_TOKEN`; the rest are plain exports:

```bash
source ~/.zprofile.admin
export OP_SERVICE_ACCOUNT_TOKEN="$OP_ADMIN_SERVICE_ACCOUNT_TOKEN"        # admin lane
# or: export OP_SERVICE_ACCOUNT_TOKEN="$OP_APPLICATIONS_SERVICE_ACCOUNT_TOKEN"
```

| Lane (assign it as above) | Can write |
|---------------------------|-----------|
| `OP_ADMIN_SERVICE_ACCOUNT_TOKEN` | every vault, `studio-agents-admin` included (read+write since 2026-09-02) — the default writer for this SOP |
| `OP_APPLICATIONS_SERVICE_ACCOUNT_TOKEN` | `studio-applications` |
| `OP_INDUSTRIES_SERVICE_ACCOUNT_TOKEN` | `industries-agents` — mapping INFERRED, see below |
| `OP_FAMILY_SERVICE_ACCOUNT_TOKEN` | `family-agents` — mapping INFERRED, see below |
| ambient `OP_SERVICE_ACCOUNT_TOKEN` (day-to-day agent, `~/.zprofile`) | nothing — read-only lane |

The last two rows are INFERRED: `~/.zprofile.admin` exports both token names, and
`op vault list` under the admin lane returns both vaults, but no read has proved
that each token opens the vault its name suggests (the daily cap is account-wide,
so a census is not worth it). Before you USE one, spend one read and correct the
row if it disagrees:

```bash
OP_SERVICE_ACCOUNT_TOKEN="$OP_INDUSTRIES_SERVICE_ACCOUNT_TOKEN" op vault list
```

On a `(101) You do not have permission`, in order: check the account-wide quota
(`op service-account ratelimit`; a spent quota refuses exactly like a missing
grant); confirm the assignment above ran (`(101)` under the ambient agent token
is this SOP's most common failure); then switch lanes. Escalate to Alex
McRitchie only when no lane has the grant, naming the vault and the grant.

## 5. Operator-supplied secrets: you make the item, Alex McRitchie pastes only the secret

A secret that starts in Alex McRitchie's hands (a bot token, a fresh service-account
token, a console-only key) must not be pasted into a session: transcripts are durable.
Do not hand him a filing script either (2026-10-15: "No, just make it lol"). The agent
does the filing; he does only the one step that needs his hands:

1. **You create the item** with sections 2-4 done (vault, name, logo, notes, the
   admin lane), the secret field present and **empty**, and every non-secret
   field filled (ids, URLs, scopes).
2. **Alex McRitchie pastes only the secret** into that field in the 1Password app and
   saves. Tell him the item title, the vault, the field label, and where in the
   provider's console the value is shown. Nothing else is asked of him.
3. **You verify with the provider** (section 6): read the field and pipe it
   straight into the provider's identity call (a Discord bot token into
   `GET /users/@me` must answer with the bot user id the item records), printing
   only the result's id or status, never the value.

Then apply it where it is used from the item itself
(`op read 'op://<vault>/<item>/<field>' | …`), never from a copy.

**Bound every `op` call you run by hand** (`op item create`, a read-back, an
`op read` piped into a provider): the 1Password cache daemon can hang one for
fifteen minutes. `perl -e 'alarm N; exec @ARGV' -- op …` does NOT bound it (`op`
ignores SIGALRM; measured 2026-10-29). Use `op_metered`, from bash or zsh:

```bash
. /Users/alex/projects/.agents/bin/lib/op-meter.sh
op_metered op whoami --format json >/dev/null && echo "1Password answers"
op_metered op read 'op://<vault>/<item>/<field>' | <the provider call>
```

Exit 124 means both attempts ran out: quit and reopen the 1Password app; do not
loop. Its limits are in [`credentials`](../../../modules/credentials.md), "Every `op` read is bounded".

**Fallback, only when the app is out of reach** (the value must go straight into
a command on his machine), hand him this two-step for HIS terminal:

```bash
read -rs T       # he pastes the secret, screen stays blank (-r: a backslash
                 # in the token survives; without it read corrupts silently)
# then the apply command, interpolating $T where the value goes
```

Keep `T` set until section 6's read-back has digested it: transcript and history then
hold the literal `$T`, never the value. For the reverse direction (a value he pastes into
a UI), put it on his clipboard (`printf '%s' "$VALUE" | pbcopy`), then clear it (`pbcopy < /dev/null`).

## 6. Verify, then record

1. **Read-back, by digest — never by plaintext.** Run by whoever held the
   source value. An agent that filed `$VALUE` from a shell variable compares
   digests without printing either side:

   ```bash
   op item get <title> --vault <vault> --fields label=credential --reveal \
     | tr -d '\n' | shasum -a 256
   printf '%s' "$VALUE" | shasum -a 256    # the two digests must match
   ```

   For an operator-supplied secret the agent never held, the agent verifies with
   the provider instead (section 5, step 3). Only on the section 5 fallback does
   Alex McRitchie run that same pair in HIS terminal, with `"$T"` in place of
   `"$VALUE"`, and `unset T` only after the two digests match; or he reopens the
   item in the 1Password UI. `--reveal` piped straight to a digest never lands
   plaintext in a transcript; `--reveal` alone does.
2. **Proof by refusal**: where the design says a lane must NOT reach the item, run
   that read and confirm it fails. A wall nobody has probed is a hope, not a wall.
3. **Census in the same pass**: add or update the item's row in
   [`credential-inventory.md`](../../../modules/credential-inventory.md), and the
   recipe in [`secrets-rotation.md`](../../../system/secrets-rotation.md) if it rotates.

## 7. Commercial Welding records are human-forward

Commercial Welding LLC has its own 1Password account, `commercialweldingllc.1password.com`.
The people at the shop read it, so every record there is written for a person, not for
an agent (Alex McRitchie, 2026-11-30).

| Part | Rule | Example |
|------|------|---------|
| Title | `CW <Service> <Role>`, in plain words | `CW Google Admin` |
| Website | The root domain only, so every subdomain fills | `https://google.com`, not `https://admin.google.com` |
| Notes | One short sentence: what the login is | `Google Workspace super admin for commercialwelding.llc.` |
| Fields | Only what a person uses: username, password, one-time password, backup codes, recovery email | — |
| Never | `used-by`, a `scope:`/`CAN:`/`CANNOT:` block, filing dates, the `<service>.<entity>.<lane>` name | — |

The same rule applies when you edit a record. If you touch a CW record that
carries agent metadata, remove that metadata in the same edit.

**The agent lane.** A service account reads and writes the account's vaults.
Its token is in `~/.zprofile.cw` as `OP_CW_SERVICE_ACCOUNT_TOKEN`. No shell
loads that file automatically, and nothing may print it. Hand the token to `op`
for one command only, so the Studio token stays in place:

```bash
source ~/.zprofile.cw
OP_SERVICE_ACCOUNT_TOKEN="$OP_CW_SERVICE_ACCOUNT_TOKEN" op item create \
  --category Login --vault Admin \
  --title "CW Google Admin" \
  --url "https://google.com" \
  --generate-password='letters,digits,symbols,24' \
  "username=admin@commercialwelding.llc" \
  "notesPlain=Google Workspace super admin for commercialwelding.llc."
```

- **Let `op` generate the password.** A password that an agent types in chat
  is in the transcript, so it is not secret.
- **Never use `bin/setup-1pass-token` for this token.** That script writes
  `OP_SERVICE_ACCOUNT_TOKEN` and replaces the Studio token.
- **Read back without the secret.** Pipe `--format json` through a filter that
  prints field labels and the length of each concealed value, never the value.
- **A new vault needs a new service account.** The vault list of a service
  account is fixed when it is created. The census is in
  [`credential-inventory.md`](../../../modules/credential-inventory.md#commercial-welding-1password-account).
