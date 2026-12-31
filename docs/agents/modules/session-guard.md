# Session guard — the PreToolUse hook that refuses two things
<!-- kind: reference -->

`bin/session-guard` runs before every Bash, Read, Edit and Grep call in a Claude Code
session. It refuses a call with one line: what, why, and the fix. Rules:
`bin/lib/session_guard.rb`. It is a seatbelt for the accident and the plain injected
instruction; a command built to hide its target passes. Agent tool lists stay as they are.

| Refused | Allowed |
|---------|---------|
| Printing a key file with Read, Edit, Grep, `cat`, `head`, `grep`, `sed`, `cp`, a redirect or an inline script: `~/.zprofile*`, `~/.netrc`, `.secret-cache/`, `~/.config/op`, `~/.config/gh/hosts.yml`, `~/.config/solana/*.json`, `~/.aws/credentials`, `~/.ssh` private keys, `master.key`, `config/credentials/*.key`, `target/deploy/*-keypair.json`, a `.pem` in a key folder | `source ~/.zprofile.admin` in the admin lane ([`credentials.md`](credentials.md)), `bin/secret get`, `ls`, `test -f`, `wc`, `grep -c`, a tool that takes the key as a path (`ssh -i`, `solana -k`) |
| Printing a `.env*` file that holds a real secret value | `grep '^PORT=' .env`, `cut -d= -f1 .env`, `sed -i`, an Edit, an example or ports-only file |
| `git push` whose destination is `main` or `master` (`origin main`, `HEAD:main`, `+main`, `--force`, `--all`, a bare push on `main`) in a repo whose origin has `accepted`, and any push to a Heroku remote | A task-branch push, `main:refs/heads/accepted`, tags, `bin/submit`, and `bin/release`, whose pushes run inside its own process |

**Unsure means allow.** A crash, a timeout (3 seconds) or unreadable input allows the call and writes one
line to `~/.mcritchie/session-guard.log`: time, session, tool and rule; never a command or a value.

**Kill switch, Alex McRitchie only.** Start the session with `MCR_SESSION_GUARD=off claude`.
The hook reads the variable from the session's environment, so a command an agent types
cannot set it. Each skipped call is logged.

**Install.** `bin/install-agent-docs` wires it as its own `PreToolUse` entry with the
ship; nobody wires it by hand. Test a rule without a session:
`echo '<PreToolUse JSON>' | bin/session-guard --check`.

**Not covered.** Codex sessions (the installer wires Codex no `PreToolUse` hook), a
headless run with `--setting-sources project`, `heroku config`, `printenv`, a push to
`accepted` or `release`, and GitHub API writes to `main`. Branch protection
(`lock-repos-and-mail`) and the vault lanes are the hard controls.

**Preserve scan.** The same key-shape list (`bin/lib/secret_patterns.rb`) scans a desk's
unpushed commits before a preserve push ([`worktrees.md`](worktrees.md)). By hand:
`bin/session-guard --scan-unpushed <dir>`. Tests: `test/lib/session_guard_test.rb`.
