# AGENTS.md — the hub's fresh-clone entry

Codex and other agents read this file in a clone of this repo. Claude Code reads
`CLAUDE.md` beside it, which says the same thing.

This file is for one case: a Mac that is not set up yet. On a working Mac the
operating model is `/Users/alex/projects/AGENTS.md`, which
`bin/agent-runtime install` writes from `docs/agents/index.md`. That file wins;
this one adds nothing to it.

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

Follow `/Users/alex/projects/AGENTS.md`. "burn-down" is then an SOP name like any
other: `/Users/alex/projects/.agents/bin/sop burn-down`.
