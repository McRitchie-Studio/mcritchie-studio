# Burn-down: rebuild the Mac from a fresh clone
<!-- registry: rebuild a new or wiped Mac from a fresh clone of the hub; what "go" runs there -->
<!-- kind: sop -->

**Purpose.** Bring a blank Mac back to the working McRitchie machine: toolchain, repos, agent runtime, agent state, always-on services.
**When.** A new Mac, a wiped Mac, or the word "go" in a fresh clone of the hub. No drill is planned; the next run is a real one.
**Exit.** A green verdict from `bin/ecosystem-build`, the state restored, and the run log merged with its fixes (Step 6).

**The one rule: a run is a refactor event.** Take notes at each step. The run is not done until each friction line has a merged change to the script or this page, or a written reason. Alex McRitchie's ruling, 2026-12-28.

On a blank Mac no Ruby 3 exists, so `bin/sop`, `bin/task` and `bin/agent-activity` cannot run before the build. Read this page by its path. Open the task and the activity in Step 6, when the build has installed them.

## Step 0: start the run log

Copy [`burn-down-runs/TEMPLATE.md`](../../../system/burn-down-runs/TEMPLATE.md) to `~/Library/Logs/burn-down-run-<YYYY-MM-DD>.md`. It stays outside the repo until Step 6: the hub checkout must stay clean. Write each row when its step ends, not from memory later. Record three things: what broke, what was slow, and each owner touch.

## Step 1: owner touches

Only Alex McRitchie can do these seven. Ask for each one once, in this order. The macOS user must be `alex`: the services, the hooks and `AGENTS.md` name `/Users/alex/projects`.

| # | Touch | How |
|---|-------|-----|
| 1 | Xcode Command Line Tools | `xcode-select --install`, a macOS dialog |
| 2 | Homebrew | its installer asks for the Mac password |
| 3 | Claude Code | install it, then sign in with claude.ai, not an API key |
| 4 | 1Password sign-in | at `start.1password.com`; a new machine needs the Emergency Kit (Secret Key), the password and the second factor |
| 5 | The AGENT service account token | Developer Tools, Service Accounts; read on `studio-agents`; copy the token |
| 6 | The ADMIN service account token | a second, separate account; read on `studio-agents-admin` only. It blocks nothing until a production deploy |
| 7 | Google accounts in Chrome | sign each one in by hand. It can wait; nothing blocks on it |

The two-token model: [`credentials.md`](../../../modules/credentials.md#1password-service-account). Chrome: [`chrome-profiles`](chrome-profiles.md).

**Mac settings and prompts no script can answer** (learned on the daily Mac, 2026-11-28). Each needs a click, a password or Touch ID. Count them apart from the seven, and finish them before agents run unattended.

| When | Touch | How |
|------|-------|-----|
| Before the build | FileVault, the firewall, Software Update | FileVault on. Firewall on with stealth mode on and "block all incoming" off. Automatic security updates on; install the pending update |
| During the build | "ruby" or "node" wants to accept incoming connections | **Deny**. Localhost still works |
| After the services phase | "ruby would like to access data from other apps" | **Allow**, once for Homebrew ruby (it runs the dispatcher) and once for each terminal app. Until then each `op` call hangs. The prompt returns after a Homebrew ruby upgrade. Undo: `tccutil reset SystemPolicyAppData` |
| Any time | Office file types | Sign in to Word, Excel and PowerPoint. In Finder: Get Info on a `.docx`, Open with Word, **Change All**; repeat for `.xlsx` and `.pptx` |
| Any time | Egnyte, Docker Desktop | Install the Egnyte app, never Egnyte Connect. Approve Docker's helper once |

## Step 2: go

```bash
git clone https://github.com/McRitchie-Studio/mcritchie-studio.git /Users/alex/projects/mcritchie-studio
cd /Users/alex/projects/mcritchie-studio
bin/ecosystem-build --preflight        # installs nothing; prints each touch still owed, once
brew install --cask 1password-cli && bin/setup-1pass-token && source ~/.zprofile   # touch 5, from the clipboard
bin/ecosystem-build                    # one pass, about 25 minutes cold
bin/ecosystem-build --phase services   # again after each sign-in the checklist names
bin/setup-1pass-token --admin          # touch 6
```

The hub repo is public, so the clone needs no sign-in. The preflight exits 1 while something blocks the build. The build runs the preflight first and stops there, before the first install, if the token is missing.

## Step 3: what the build does

The script is the manual: `bin/ecosystem-build --help`, and [`ecosystem-build.md`](../../../system/ecosystem-build.md) for each phase's rules. For a phase that fails with no clear line, `bash -x bin/ecosystem-build` shows each command.

| Phase | Does |
|-------|------|
| Preflight | checks Xcode tools, Homebrew, the `Brewfile`, network, the token and its vault; lists what is owed |
| 1 | `brew bundle` on the hub's `Brewfile`, Chrome, Postgres and Redis |
| 2, 3 | Node, yarn, Rust, Solana CLI, Anchor, a new local Solana keypair; `~/.zshrc` |
| 4, 5c | the token and vault guard, the Heroku lane, each app's local env files |
| 5 | clones the libraries, the active satellites, and every other repo in `config/apps.yml` (clone only) |
| 5b | `bin/agent-runtime install`: `AGENTS.md`, `CLAUDE.md`, skills, hooks, the fast-lane tooling, subagents |
| 6, 6b, 6c | bundles, databases, seeds, NFL data; headshots with `WITH_NFL_HEADSHOTS=1` |
| 7, 8, 9 | Anchor build and e2e dependencies; restarts each Rails server; the env snapshot |
| 10 | the always-on services in `config/local_services.yml`, the allow-rules, the owed sign-ins |
| 11 | `bin/agent-runtime doctor` |

The build ends on a verdict and a checklist. Any red line makes the verdict `Ecosystem build FAILED (n)` and the exit code 1. Phase times go to `~/Library/Logs/ecosystem-build-<stamp>.log`; copy them into the run log.

## Step 4: restore the agent state

The build brings back the toolchain and the apps. The agent's working state comes from the R2 backup ([`r2-backup`](r2-backup.md)):

```bash
bin/agents-backup restore-all --to ~/burn-down-restore --verify   # reads the bucket; writes only into an empty folder
```

1. Copy each restored source into its live place. Do not overwrite what the build installed: `rsync -a --ignore-existing ~/burn-down-restore/<source>/ <live path>/`. `bin/agents-backup plan` lists the files of each source on a live Mac (local only, no credential).
2. Install the nightly backup job ([`r2-backup` §7](r2-backup.md#7-agent-state-backup-mcritchie-agents-backup): the plist header has the one command), then run `bin/agents-backup status`.
3. Write in the run log each thing you find missing after this step ("Not restored"). Each row becomes a backup source or a line in the list below.

Lost on purpose: session transcripts, tool sign-ins (`gh` and Heroku come back from 1Password; `gcloud`, Stripe and the claude.ai connectors need a new sign-in), local databases (rebuilt from seeds; production data is on Heroku with nightly backups, see [`db-restore-drill`](db-restore-drill.md)), and the local Solana dev keypair (a new address).

## Step 5: verify

`bin/ecosystem-build` exits 0 and prints `Ecosystem at steady state` (or `Ecosystem up, DEGRADED`: no PFF grades, expected on a clean checkout). The checklist reads "Nothing" when no touch is owed. Then:

```bash
bin/agent-runtime doctor && bin/dispatcher status && bin/client-build-launcher status && bin/agents-backup status
```

## If a phase fails

Re-run the build after the fix: each phase detects before it acts.

| Phase | Read this first |
|-------|-----------------|
| Preflight, 4 | `bin/setup-1pass-token`; a token that cannot see the vault needs its grant, or `MCR_OP_VAULT_AGENT` |
| 1 | `brew bundle install --no-upgrade --file=Brewfile`; a socket error means the wrong Ruby: `brew reinstall ruby@3.3` |
| 2 | the `try:` command on the red line; Anchor compiles for about 5 minutes |
| 5 | `eval "$(bin/gh-auth-refresh --export)"`, then re-run |
| 5b, 11 | `bin/agent-runtime install && bin/agent-runtime doctor` |
| 6 | the hub stops here with no Spotrac contracts: the red line names the R2 keys and `bin/rails db:seed` |
| 6b, 6c | [`ecosystem-build.md`](../../../system/ecosystem-build.md#how-6b-and-6c-decide-they-failed) |
| 8 | `tail -50 <app>/log/development.log` |
| any, `op` hangs | the "data from other apps" prompt (Step 1) is waiting: `log show --last 1h --predicate 'process == "tccd" AND eventMessage CONTAINS "AppData"'` shows `AUTHREQ_PROMPTING` with no `AUTHREQ_RESULT`. Ask Alex McRitchie to answer it; an agent never clicks it |
| 10 | `bin/local-services list`; [`agent-dispatcher`](agent-dispatcher.md), [`client-build-launcher.md`](../../../system/client-build-launcher.md) |

## Step 6: close the run, notes become fixes

1. `bin/task begin --title "Burn Down Run Notes" --repo mcritchie-studio --kind chore --accept "friction lines fixed or waived equal friction lines found"`.
2. In the desk, save the run log as `docs/agents/system/burn-down-runs/<YYYY-MM-DD>-<machine label>.md`. It holds no secret and no serial number.
3. Give each friction line one end: a **script change** (preferred), a **change to this page**, or **waived** with a reason Alex McRitchie accepts. Each "Not restored" row and each owner touch a script could take is a friction line.
4. Add the run's totals as one row in Run history below.
5. Ship the log and the fixes in one PR: `bin/submit-wait <slug> --launch -m "<message>"`.

## Run history

The trend is the measure. Targets: 7 owner touches, fewer than 5 friction lines.

| Date | Reason | Wall time | Owner touches | Friction lines | Fixed | Waived |
|------|--------|-----------|---------------|----------------|-------|--------|
| | no run since this log began (2026-12-28) | | | | | |

## Links

- [`ecosystem-build.md`](../../../system/ecosystem-build.md): the script's phases, verdicts, local env files and the gotchas it encodes
- [`conductor-host`](conductor-host.md): the always-on Mac mini, and a Mac that handed the services away
- [`bootstrap.md`](../../../system/bootstrap.md): first setup of one app
- [`program-upgrade`](program-upgrade.md): deploying `turf-vault`; never from this page
- The 2026-10-15 first-run audit and the manual phase-by-phase commands are in git history: `git log --follow docs/agents/agents/steffon/sops/burn-down.md`
