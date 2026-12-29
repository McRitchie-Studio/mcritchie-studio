# CLAUDE.md — the hub's fresh-clone entry

This file is for one case: a session that starts in a clone of this repo on a Mac
that is not set up yet. On a working Mac the operating model is
`/Users/alex/projects/CLAUDE.md` and `/Users/alex/projects/AGENTS.md`, which
`bin/agent-runtime install` writes from `docs/agents/claude.md` and
`docs/agents/index.md`. Those files win; this one adds nothing to them.

## Is this a fresh Mac?

It is when `/Users/alex/projects/AGENTS.md` does not exist. Check that before
anything else.

## On a fresh Mac, "go" means: run the burn-down SOP

Read `docs/agents/agents/steffon/sops/burn-down.md` in this repo and run it from
Step 0. Open it by that path: `bin/sop burn-down` resolves to the same file, but
`bin/sop` needs Ruby 3 and a blank Mac has only the system's Ruby 2.6.

- The first command is `bin/ecosystem-build --preflight`. It installs nothing and
  prints each step only Alex McRitchie can take.
- Take notes from the first step. A burn-down run is a refactor event: the SOP's
  last step turns the notes into fixes to the protocol.
- Until the build has run, no task board, desk or `bin/agent-activity` exists on
  this Mac. The SOP says when to open them.

## On a working Mac

Follow `/Users/alex/projects/CLAUDE.md`. "burn-down" is then an SOP name like any
other: `/Users/alex/projects/.agents/bin/sop burn-down`.
