# Pre-flight — the builder's local check before the push
<!-- kind: reference -->

`bin/fast-check` is the builder's **local pre-flight**: it runs the tests the
branch diff maps to, the core spine, rubocop on the changed files and the
whole-repo ratchets, prints its result, and **records nothing**. It is not the
verdict. The one
verdict per tree is the PR's **settled GREEN GitHub CI**, which
[DoR](gates/dor.md) reads at the submit seam and review's gate-zero reads again.
The pre-flight buys earliness: it catches the obvious break in about a minute,
before the push and the ten-minute CI round-trip.

The gate flow order: [DoR](gates/dor.md) → [G2 Review](gates/g2-review.md) →
[G3 Candidate](gates/g3-candidate.md) → [G4 Ship](gates/g4-ship.md).

## Who runs it

The **feature (builder) agent**, from the task worktree, by hand or through
`bin/submit`, which runs it at step 2/8, after the commit and **before the
push**. A red pre-flight **stops the push**, because it almost always means a red
CI ten minutes later and pushing it buys nothing but that cycle (before
2026-10-12 it ran after the push and stopped nothing; 407 of 1,121 submits in the
previous 14 days came back refused). `bin/submit <slug> --skip-preflight` (or
`SHIP_PREFLIGHT=off`) pushes past a red the builder has judged unrelated to the
diff, and CI decides. A resumed submit with nothing new to push skips it.

## Procedure

```bash
cd <desk>
/Users/alex/projects/mcritchie-studio/bin/fast-check <task-slug>
/Users/alex/projects/mcritchie-studio/bin/fast-check <task-slug> --list   # the selection, no run
```

It is a hub script (`mcritchie-studio/bin` alone), so name it by its absolute
path from a satellite or gem desk, standing in that desk.

Lanes, in order:

- `test-prepare` — `bin/rails db:test:prepare test:prepare` (abort on red).
  Both tasks in one boot: the test DB, and Rails' `test:prepare` hook, which
  builds the gitignored `app/assets/builds/tailwind.css`. The lanes below pass
  explicit test paths, and Rails skips its own `test:prepare` whenever an
  argument looks like a path. A red here is usually an ENV gap, not your diff,
  but a broken stylesheet in your diff fails it too. A runner that is simply not
  in this checkout prints `COULD NOT RUN` and names the fix: a `release_check:`
  on the repo's row in `config/release_repos.yml`.
- **A registry-gated repo runs its declared gate instead.** A gem, or an `apps`
  row that declares `release_check:` (turf-vault), has no `bin/rails` and no
  diff-mapped subset: the declared command (`bin/release-check` for all three
  today) runs as the whole lane, the prepare lane does not apply, and there is
  no rubocop lane. `bin/lib/release_registry.rb` reads the declaration; nothing
  probes a tree for a runner.
- `mapped-tests` — `bin/rails test <files the diff maps to>`: path convention,
  a tool's test family, then a grep for the subject's identity
  (`bin/lib/fast_cert.rb`). Past the cap (15 after the spine dedupe,
  `FAST_CHECK_MAPPED_CAP`) the lane falls back to the convention twins, or to
  the spine alone, and says so; near the cap it warns one run early.
- `spine` — `config/fast_cert_spine.yml`, the always-run core (~10-20s). It is
  anchored in the hub, so a satellite checkout resolves none of it.
- `rubocop-changed` — `bin/rubocop --force-exclusion <changed lintable files>`,
  never the whole repo. The flag makes rubocop obey the repo's `.rubocop.yml`
  `AllCops: Exclude` (for example `db/schema.rb`) for a file named on the command
  line, as CI's whole-repo run does.
- **The CI-only guards**, one lane each, only when the diff touches what the
  guard reads (`bin/lib/ci_guard_lanes.rb`). They read the whole tree, so no
  mapping ever selected them, and each cost a full CI cycle on 2026-10-10/11:
  - `template-ratchets` (a change under `app/views`, `app/components` or
    `app/helpers`): the inline `<script>`/`x-data` ratchet and the fixed
    Tailwind status-colour rule, the two `test/views` guards CI runs.
  - `e2e-census` (a change under `e2e/`, or to `playwright.config.js` or
    `config/e2e_lane.yml`): `bin/e2e-census-check` asks Playwright to list the
    lane (`playwright test --list`, about a second) and compares that with the
    source census CI's executed-set gate counts by. A `test(` written in a loop
    is one declaration to the census and many specs to Playwright, so the gate
    goes red; here it fails first, with the gate's own message. Then the static
    guard `test/lib/e2e_quarantine_ratchet_test.rb`. Playwright is found in the
    checkout or above it (a desk resolves the hub's `node_modules`); with none,
    the lane says `NOT CHECKED` and CI is the only check.
  - `repo-ratchets` (hub) and `turf-ratchets` (turf-monster), on ANY change: the
    cheap guards that read every file, so any line can trip them. The hub's are
    the test-health ratchet, the bin help-flag classification, the fast-cert
    subject cap margin, the citation-resolution guard and the doc budget (~20s together); turf's
    are its workflow-citation and dated-comment ratchets. About 30 of 139 failed
    PR jobs in the 14 days to 2026-10-12 were one of these. Each repo carries only
    its own files, so each desk runs only its own.
- `ui-lint (advisory)` — `bin/ui-lint <root>`, the front-end house-rule
  report (inline style, raw hex in a class or style, arbitrary pixel utilities,
  scripts without a nonce, long `x-data`), printed whenever the tree has
  `app/views` or `app/components`. It reads the hub's `config/ui_lint.yml` and
  scans the desk's tree, so a Turf or Cyvasse desk gets the same rules, and it
  names this diff's counts. It is a REPORT: its counts, its exit status, a hang
  (cut off at 120s) or a missing script never change the verdict. Run it by hand
  over any tree with `bin/ui-lint ../turf-monster`; `--strict` exits 1 on an
  offense.

Exit 0 means every lane that ran is green (the advisory lane never counts), including a run where **no test
lane ran at all** (a diff that maps to nothing on a checkout with no spine),
which the script says out loud: CI runs the full suite on the PR either way.
Exit 1 means a lane was red, hung (`FAST_CHECK_LANE_TIMEOUT`, default 900s,
reported as a hung runner, never as a red suite), or could not launch, or the
run was refused before any lane ran.

## What it guards

- **The tree check.** Given a task slug and no `FAST_CHECK_ROOT`, the run
  refuses a root that is not the task's tree (its branch, or its desk in either
  layout, `<repo>/.worktrees/<slug>` or `<repo>.worktrees/<slug>`) and names the
  desk to `cd` into (`bin/lib/task_tree.rb`). A pre-flight of an unrelated tree
  tells you nothing about your diff, and reads as green.
- **The desk guard.** A desk whose test database resolves to the repo's
  **shared** one is refused before any lane runs (`bin/lib/desk_guard.rb`): the
  prepare lane would reset that database under every concurrent suite.
- **The process group.** Each lane runs in its own process group and a signal
  aimed at the pre-flight reaps the lane with it (`bin/lib/lane_runner.rb`), so
  a harness timeout does not leave `bin/rails test` holding the desk's test DB.
- **The control lane.** The `test-only` shape still owes `bin/control-check`,
  which is not a cert: it replays the pre-change tests and stamps the one
  fingerprint-bound line the DoR verdict still grades, `[control@<fp>]`.

A dirty tree is not refused: nothing is stamped, so there is nothing to stamp
wrong.

## Traps the pre-flight cannot see

A green pre-flight covers only what the diff maps to. Each of these reaches CI
first, at the cost of a full submit cycle:

- **`test/docs` guards.** A prose or `bin/` change maps to its neighbours, never to
  `test/docs/`, so a guard that pins a line or a citation reddens only in CI. Run
  `bin/rails test test/docs` yourself before submitting such a diff. When you reword
  a comment, keeping its line count keeps every citation below it in place.
- **A new hub `bin/` script.** It fails `test/lib/bin_help_flag_class_test.rb`
  until it has a row in that file's `MANIFEST` constant; there is no file named
  "manifest". Add the row in the same commit.
- **Your own test run.** A suite left running in the background holds the desk's
  test database, so `test-prepare` dies on `PG::ObjectInUse` and reads like a red
  diff. Stop it, and confirm `pg_stat_activity` shows no sessions on that database.
- **Prose that widens the mapped lane.** The grep rung matches a config by its full
  path or its quoted basename, in comments too. Name a config the file does not
  read by its bare basename, or it counts toward the cap.
- **Lint by the wrapper.** Run `bin/rubocop --force-exclusion <paths>`, as the lane
  does. It drops a path the repo's `.rubocop.yml` excludes (`db/schema.rb`) without a
  word, as CI does; "Inspecting N files" below your count is that, not a fault.

## Background — not needed to execute

- The design: `docs/agents/system/devops-v3-design.md` §5 (the rigor protocol)
  and §7 (the guard catalog, "Certs and evidence").
- Test selection: `bin/lib/fast_cert.rb`; the lane runner: `bin/lib/lane_runner.rb`;
  the registry read: `bin/lib/release_registry.rb`.

## Related

- [`gates/dor.md`](gates/dor.md) — the DoR verdict (`bin/dor-check`) the builder
  runs at submit (`dor`) and the primary reviewer re-runs as gate-zero
  (`dor_review`, `--gate-role review`).
- [`building-sop.md`](building-sop.md) — where the pre-flight sits in the
  builder's flow.
