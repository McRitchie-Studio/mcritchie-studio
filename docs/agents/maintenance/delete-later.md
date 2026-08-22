# Delete Later Ledger

This ledger tracks files and directories that look removable once replacement docs, merged PRs, or migration checks are complete. Do not delete from this list without confirming the condition.

**Rows are moved, never deleted.** A row whose Status carries a **date** (`removed 2026-08-20`) is a teardown that already happened — immutable history. On the `archive-shipped` beat it moves to [`../archive/maintenance/delete-later-archive.md`](../archive/maintenance/delete-later-archive.md); it never leaves both files. A row with **no** date (`pending approval`, `reference only`) is an open item, and the teardown that resolves it closes that row in place.

Desk paths **recycle** — `_ship` is torn down every release cycle at the same path — so a second teardown of one path **appends a new row beside** the first. Overwriting the earlier dated row destroys a teardown record, which is what happened on 2026-08-21 (three rows, restored by zap `6c2eb98e`). The invariant is now mechanical: `bin/ledger-guard` compares this file plus its archive against git history and refuses any tree that lost a dated row, `bin/archive-docs` runs the same check at both ends of the roll, and `test/lib/ledger_guard_test.rb` runs it in CI on every PR. If it fires, recover the row with `git show <ref>:docs/agents/maintenance/delete-later.md` — do not edit the guard.

| Path | Type | Why it is a candidate | Safe-delete condition | Status |
|------|------|-----------------------|-----------------------|--------|
| `/Users/alex/.claude/projects/-Users-alex-projects/memory/*` | local memory | Local Claude memory contains useful historical feedback but should not be the durable source. | Durable lessons promoted into McRitchie Studio docs; keep local memory untouched unless the user asks. | reference only |
| `/Users/alex/.claude/agents/*.md` | local memory | Character files contain useful role expectations but are Claude-specific. | Neutral role/culture rules promoted into McRitchie Studio docs; keep local files untouched unless the user asks. | reference only |

<!-- agent-worktree cleanup 2026-06-17 -->

<!-- agent-worktree cleanup 2026-06-18 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/devops-scout-launcher-v1` | worktree | Hidden worktree; branch `feat/devops-scout-launcher-v1` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove mcritchie-studio devops-scout-launcher-v1 --yes` after operator approval. | pending approval |

<!-- agent-worktree cleanup 2026-06-19 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/devops-scout-control-v1` | worktree | Hidden worktree; branch `feat/devops-scout-control-v1` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove mcritchie-studio devops-scout-control-v1 --yes` after operator approval. | pending approval |
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-board-devops-contract` | worktree | Hidden worktree; branch `feat/task-board-devops-contract` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove mcritchie-studio task-board-devops-contract --yes` after operator approval. | pending approval |
| `/Users/alex/projects/turf-monster/.worktrees/sidebar-back-qa-sync` | worktree | Hidden worktree; branch `feat/sidebar-back-qa-sync` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove turf-monster sidebar-back-qa-sync --yes` after operator approval. | pending approval |

<!-- agent-worktree remove 2026-06-19 -->

<!-- agent-worktree remove 2026-06-21 -->

<!-- agent-worktree remove 2026-06-25 -->

<!-- agent-worktree remove 2026-06-25 -->

<!-- agent-worktree remove 2026-06-25 -->

<!-- agent-worktree remove 2026-06-25 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-06-28 -->

<!-- agent-worktree remove 2026-07-01 -->

<!-- agent-worktree remove 2026-07-01 -->

<!-- agent-worktree remove 2026-07-01 -->

<!-- agent-worktree remove 2026-07-01 -->

<!-- agent-worktree remove 2026-07-01 -->

<!-- agent-worktree remove 2026-07-01 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-03 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-04 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-05 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-06 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-08 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-10 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-12 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- agent-worktree remove 2026-07-14 -->

<!-- manual remove 2026-07-14 — reclaim gate REFUSED; removed by hand after preserving the commits -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

## 2026-08-08 — stale unmerged desk sweep (content-on-release guard overridden, 14 desks)
Side quest with Mr. McRitchie: 14 clean-but-UNMERGED desks pinned the Redis band.
`bin/agent-worktree remove` refuses unmerged content and `--force` clears only the
merged-PR case, so these were removed manually AFTER preservation. All 14 tasks were
`[archived]` (or had no task); no live session desks touched.
- Preservation: every branch verified pushed to origin; `feat/cap-full-suite-check-parallel-workers`
  pushed fresh (was local-only); `release-gate-orphans-its-suite` local HEAD (9 diverged commits)
  preserved as tag `archive/release-gate-orphans-its-suite-local` (f32687e) — orphaned-fix review
  still owed, see parking-lot.
- Removed (redis DB flushed): hub cap-full-suite-check-parallel-workers(9),
  heartbeat-global-event-feed(10), nfl-team-totals(13), devops-sop-infographic(14),
  harden-the-devops-gate(17), worktree-new-half-builds-desk(20), release-gate-orphans-its-suite(24),
  heartbeat-span-polish(32), claim-heartbeat-evidences-progress(49), repin-studio-engine-in-mcritchie(51);
  turf suite-consistency-cleanup(19), contest-payout-polish(21), worktree-new-half-builds-desk(26);
  chain-ops suite-consistency-cleanup(16).

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-08 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-10 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-13 -->

<!-- agent-worktree remove 2026-08-15 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-18 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-19 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/_ship` | worktree | Hidden worktree; branch `` is clean and HEAD be798149 is contained in origin/accepted; health missing-env, Redis DB , database unknown Cleared: merged into origin/accepted, tree clean; no open PR for (detached — no branch) (GitHub asked); no live release conductor claim (assembler/deployer); desk idle (born 8.2h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio _ship --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/shrink-agent-portrait-assets` | worktree | Hidden worktree; branch `feat/shrink-agent-portrait-assets` is clean and HEAD 15a947f9 is contained in origin/accepted; health up, Redis DB 10, database mcritchie_studio_development_shrink_agent_portrait_assets:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/shrink-agent-portrait-assets (GitHub asked); no bound task, so no build claim to hold it; desk idle (born 9.5h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio shrink-agent-portrait-assets --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->
| `/Users/alex/projects/turf-monster/.worktrees/_ship` | worktree | Hidden worktree; branch `` is clean and HEAD ddfad29 is contained in origin/accepted; health missing-env, Redis DB , database unknown Cleared: merged into origin/accepted, tree clean; no open PR for (detached — no branch) (GitHub asked); no live release conductor claim (assembler/deployer); desk idle (born 8.2h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster _ship --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-20 -->

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/quiet-and-align-ladder-cards` | worktree | Hidden worktree; branch `feat/quiet-and-align-ladder-cards` is clean and HEAD 22e95617 is contained in origin/accepted; health missing-env, Redis DB , database unknown Cleared: merged into origin/accepted, tree clean; no open PR for feat/quiet-and-align-ladder-cards (GitHub asked); no bound task, so no build claim to hold it; desk idle (born 11.8h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio quiet-and-align-ladder-cards --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/stand-up-onchain-engine` | worktree | Hidden worktree; branch `feat/stand-up-onchain-engine` is clean and HEAD 0486aee6 is contained in origin/accepted; health missing-env, Redis DB , database unknown Cleared: merged into origin/accepted, tree clean; no open PR for feat/stand-up-onchain-engine (GitHub asked); no bound task, so no build claim to hold it; desk idle (born 12.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio stand-up-onchain-engine --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/sweep-discovered-repos-safely` | worktree | Hidden worktree; branch `feat/sweep-discovered-repos-safely` is clean and HEAD fd8dab39 is contained in origin/accepted; health down, Redis DB 17, database mcritchie_studio_development_sweep_discovered_repos_safely:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/sweep-discovered-repos-safely (GitHub asked); no live build claim on sweep-discovered-repos-safely; no review in progress; desk idle (born 9.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio sweep-discovered-repos-safely --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/studio-engine/.worktrees/centralize-geo-into-engine` | worktree | Hidden worktree; branch `feat/centralize-geo-into-engine` is clean and HEAD c5358bf is contained in origin/accepted; health missing-env, Redis DB , database unknown Removed against a hold — a discovered repo's desk can never carry a bound task (bind-task routes through the registry), so the build, review and PR channels can never answer for it — and desk mtimes alone cannot prove a gem desk abandoned, because a cert writes nothing into its desk for longer than the idle window. Withholding rather than nominating a desk we cannot verify; tear it down deliberately with bin/agent-worktree remove studio-engine centralize-geo-into-engine --yes. | Removed with `bin/agent-worktree remove studio-engine centralize-geo-into-engine --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/studio-engine/.worktrees/refresh-engine-readme-release` | worktree | Hidden worktree; branch `feat/refresh-engine-readme-release` is clean and HEAD 45f66c9 is contained in origin/accepted; health missing-env, Redis DB , database unknown Removed against a hold — a discovered repo's desk can never carry a bound task (bind-task routes through the registry), so the build, review and PR channels can never answer for it — and desk mtimes alone cannot prove a gem desk abandoned, because a cert writes nothing into its desk for longer than the idle window. Withholding rather than nominating a desk we cannot verify; tear it down deliberately with bin/agent-worktree remove studio-engine refresh-engine-readme-release --yes. | Removed with `bin/agent-worktree remove studio-engine refresh-engine-readme-release --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/studio-engine/.worktrees/vendor-the-montserrat-webfont` | worktree | Hidden worktree; branch `feat/vendor-the-montserrat-webfont` is clean and HEAD b213dc8 is contained in origin/accepted; health missing-env, Redis DB , database unknown Removed against a hold — a discovered repo's desk can never carry a bound task (bind-task routes through the registry), so the build, review and PR channels can never answer for it — and desk mtimes alone cannot prove a gem desk abandoned, because a cert writes nothing into its desk for longer than the idle window. Withholding rather than nominating a desk we cannot verify; tear it down deliberately with bin/agent-worktree remove studio-engine vendor-the-montserrat-webfont --yes. | Removed with `bin/agent-worktree remove studio-engine vendor-the-montserrat-webfont --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/commit-worktree-removal-ledger` | worktree | Hidden worktree; branch `feat/commit-worktree-removal-ledger` is clean and HEAD 4714a271 is contained in origin/accepted; health down, Redis DB 19, database mcritchie_studio_development_commit_worktree_removal_ledger:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/commit-worktree-removal-ledger (GitHub asked); no live build claim on commit-worktree-removal-ledger; no review in progress; desk idle (born 14.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio commit-worktree-removal-ledger --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/sweeper-covers-every-desk` | worktree | Hidden worktree; branch `feat/sweeper-covers-every-desk` is clean and HEAD 80e32791 is contained in origin/accepted; health down, Redis DB 15, database mcritchie_studio_development_sweeper_covers_every_desk:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/sweeper-covers-every-desk (GitHub asked); no live build claim on sweeper-covers-every-desk; no review in progress; desk idle (born 44.5h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio sweeper-covers-every-desk --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/document-wallet-probe-seam` | worktree | Hidden worktree; branch `feat/document-wallet-probe-seam` is clean and HEAD 0412025 is contained in origin/accepted; health down, Redis DB 16, database turf_monster_development_document_wallet_probe_seam:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/document-wallet-probe-seam (GitHub asked); no live build claim on document-wallet-probe-seam; no review in progress; desk idle (born 14.5h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster document-wallet-probe-seam --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/enable-faucet-on-qa` | worktree | Hidden worktree; branch `feat/enable-faucet-on-qa` is clean and HEAD 42d73d0 is contained in origin/accepted; health down, Redis DB 41, database turf_monster_development_enable_faucet_on_qa:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/enable-faucet-on-qa (GitHub asked); no live build claim on enable-faucet-on-qa; no review in progress; desk idle (born 17.7h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster enable-faucet-on-qa --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/require-solana-network-in-production` | worktree | Hidden worktree; branch `feat/require-solana-network-in-production` is clean and HEAD 643c2df is contained in origin/accepted; health down, Redis DB 18, database turf_monster_development_require_solana_network_in_production:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/require-solana-network-in-production (GitHub asked); no live build claim on require-solana-network-in-production; no review in progress; desk idle (born 14.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster require-solana-network-in-production --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/run-the-gated-payment-specs` | worktree | Hidden worktree; branch `feat/run-the-gated-payment-specs` is clean and HEAD e0dd72f is contained in origin/accepted; health down, Redis DB 21, database turf_monster_development_run_the_gated_payment_specs:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/run-the-gated-payment-specs (GitHub asked); no live build claim on run-the-gated-payment-specs; no review in progress; desk idle (born 14.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster run-the-gated-payment-specs --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/sparkle-free-entry-badge` | worktree | Hidden worktree; branch `feat/sparkle-free-entry-badge` is clean and HEAD 0416073 is contained in origin/accepted; health up, Redis DB 12, database turf_monster_development_sparkle_free_entry_badge:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/sparkle-free-entry-badge (GitHub asked); no live build claim on sparkle-free-entry-badge; no review in progress; desk idle (born 14.8h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster sparkle-free-entry-badge --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/append-ledger-rows-per-teardown` | worktree | Hidden worktree; branch `feat/append-ledger-rows-per-teardown` is clean and HEAD 269e2db4 is contained in origin/accepted; health down, Redis DB 24, database mcritchie_studio_development_append_ledger_rows_per_teardown:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/append-ledger-rows-per-teardown (GitHub asked); no live build claim on append-ledger-rows-per-teardown; no review in progress; desk idle (born 17.0h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio append-ledger-rows-per-teardown --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/refuse-unknown-claim-flags` | worktree | Hidden worktree; branch `feat/refuse-unknown-claim-flags` is clean and HEAD 328561f9 is contained in origin/accepted; health down, Redis DB 33, database mcritchie_studio_development_refuse_unknown_claim_flags:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/refuse-unknown-claim-flags (GitHub asked); no live build claim on refuse-unknown-claim-flags; no review in progress; desk idle (born 16.4h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio refuse-unknown-claim-flags --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/remove-dead-compatibility-shims` | worktree | Hidden worktree; branch `feat/remove-dead-compatibility-shims` is clean and HEAD 7816c9fe is contained in origin/accepted; health down, Redis DB 45, database mcritchie_studio_development_remove_dead_compatibility_shims:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/remove-dead-compatibility-shims (GitHub asked); no live build claim on remove-dead-compatibility-shims; no review in progress; desk idle (born 25.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio remove-dead-compatibility-shims --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/resolve-own-repo-in-pin` | worktree | Hidden worktree; branch `feat/resolve-own-repo-in-pin` is clean and HEAD ec737124 is contained in origin/accepted; health down, Redis DB 34, database mcritchie_studio_development_resolve_own_repo_in_pin:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/resolve-own-repo-in-pin (GitHub asked); no live build claim on resolve-own-repo-in-pin; no review in progress; desk idle (born 14.9h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio resolve-own-repo-in-pin --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/untag-repaired-block-specs` | worktree | Hidden worktree; branch `feat/untag-repaired-block-specs` is clean and HEAD 4301e04d is contained in origin/accepted; health down, Redis DB 13, database mcritchie_studio_development_untag_repaired_block_specs:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/untag-repaired-block-specs (GitHub asked); no live build claim on untag-repaired-block-specs; no review in progress; desk idle (born 23.4h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio untag-repaired-block-specs --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/glow-typed-chat-prompts` | worktree | Hidden worktree; branch `feat/glow-typed-chat-prompts` is clean and HEAD 9d8eb94 is contained in origin/accepted; health up, Redis DB 49, database turf_monster_development_glow_typed_chat_prompts:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/glow-typed-chat-prompts (GitHub asked); no live build claim on glow-typed-chat-prompts; no review in progress; desk idle (born 24.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster glow-typed-chat-prompts --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/polish-free-entry-badge` | worktree | Hidden worktree; branch `feat/polish-free-entry-badge` is clean and HEAD 61167aa is contained in origin/accepted; health up, Redis DB 29, database turf_monster_development_polish_free_entry_badge:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/polish-free-entry-badge (GitHub asked); no live build claim on polish-free-entry-badge; no review in progress; desk idle (born 16.6h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster polish-free-entry-badge --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/require-solana-rpc-in-production` | worktree | Hidden worktree; branch `feat/require-solana-rpc-in-production` is clean and HEAD 9762371 is contained in origin/accepted; health down, Redis DB 23, database turf_monster_development_require_solana_rpc_in_production:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/require-solana-rpc-in-production (GitHub asked); no live build claim on require-solana-rpc-in-production; no review in progress; desk idle (born 17.0h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster require-solana-rpc-in-production --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/_ship` | worktree | Hidden worktree; branch `` is clean and HEAD 96f30d99 is contained in origin/accepted; health missing-env, Redis DB , database unknown Cleared: merged into origin/accepted, tree clean; no open PR for (detached — no branch) (GitHub asked); no live release conductor claim (assembler/deployer); desk idle (born 15.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio _ship --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/guard-ledger-against-stale-desks` | worktree | Hidden worktree; branch `feat/guard-ledger-against-stale-desks` is clean and HEAD 93794c6f is contained in origin/accepted; health down, Redis DB 18, database mcritchie_studio_development_guard_ledger_against_stale_desks:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/guard-ledger-against-stale-desks (GitHub asked); no live build claim on guard-ledger-against-stale-desks; no review in progress; desk idle (born 13.8h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio guard-ledger-against-stale-desks --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/refuse-unknown-release-claim-flags` | worktree | Hidden worktree; branch `feat/refuse-unknown-release-claim-flags` is clean and HEAD 0f9db7e2 is contained in origin/accepted; health down, Redis DB 15, database mcritchie_studio_development_refuse_unknown_release_claim_flags:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/refuse-unknown-release-claim-flags (GitHub asked); no live build claim on refuse-unknown-release-claim-flags; no review in progress; desk idle (born 14.0h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio refuse-unknown-release-claim-flags --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/repair-avatar-generator-and-docs` | worktree | Hidden worktree; branch `feat/repair-avatar-generator-and-docs` is clean and HEAD 447f8f91 is contained in origin/accepted; health down, Redis DB 16, database mcritchie_studio_development_repair_avatar_generator_and_docs:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/repair-avatar-generator-and-docs (GitHub asked); no live build claim on repair-avatar-generator-and-docs; no review in progress; desk idle (born 14.0h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio repair-avatar-generator-and-docs --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/roll-worktree-ledger-rows` | worktree | Hidden worktree; branch `feat/roll-worktree-ledger-rows` is clean and HEAD 6c2eb98e is contained in origin/accepted; health down, Redis DB 10, database mcritchie_studio_development_roll_worktree_ledger_rows:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/roll-worktree-ledger-rows (GitHub asked); no live build claim on roll-worktree-ledger-rows; no review in progress; desk idle (born 14.8h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio roll-worktree-ledger-rows --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/serve-or-retire-doc-avatars` | worktree | Hidden worktree; branch `feat/serve-or-retire-doc-avatars` is clean and HEAD effee7db is contained in origin/accepted; health down, Redis DB 21, database mcritchie_studio_development_serve_or_retire_doc_avatars:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/serve-or-retire-doc-avatars (GitHub asked); no live build claim on serve-or-retire-doc-avatars; no review in progress; desk idle (born 12.5h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio serve-or-retire-doc-avatars --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/unblock-consumer-executed-set` | worktree | Hidden worktree; branch `feat/unblock-consumer-executed-set` is clean and HEAD 969a90e1 is contained in origin/accepted; health down, Redis DB 35, database mcritchie_studio_development_unblock_consumer_executed_set:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/unblock-consumer-executed-set (GitHub asked); no live build claim on unblock-consumer-executed-set; no review in progress; desk idle (born 12.5h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio unblock-consumer-executed-set --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/fade-mask-follows-face-swap` | worktree | Hidden worktree; branch `feat/fade-mask-follows-face-swap` is clean and HEAD e151eec is contained in origin/accepted; health up, Redis DB 17, database turf_monster_development_fade_mask_follows_face_swap:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/fade-mask-follows-face-swap (GitHub asked); no live build claim on fade-mask-follows-face-swap; no review in progress; desk idle (born 13.8h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster fade-mask-follows-face-swap --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/redact-helius-key-from-browser` | worktree | Hidden worktree; branch `feat/redact-helius-key-from-browser` is clean and HEAD 54f1908 is contained in origin/accepted; health up, Redis DB 12, database turf_monster_development_redact_helius_key_from_browser:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/redact-helius-key-from-browser (GitHub asked); no live build claim on redact-helius-key-from-browser; no review in progress; desk idle (born 14.0h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster redact-helius-key-from-browser --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/survive-unauthorized-rpc-boot` | worktree | Hidden worktree; branch `feat/survive-unauthorized-rpc-boot` is clean and HEAD 0d9113f is contained in origin/accepted; health down, Redis DB 36, database turf_monster_development_survive_unauthorized_rpc_boot:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/survive-unauthorized-rpc-boot (GitHub asked); no live build claim on survive-unauthorized-rpc-boot; no review in progress; desk idle (born 12.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster survive-unauthorized-rpc-boot --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/honour-archive-docs-refusal` | worktree | Hidden worktree; branch `feat/honour-archive-docs-refusal` is clean and HEAD 49e434a1 is contained in origin/accepted; health down, Redis DB 37, database mcritchie_studio_development_honour_archive_docs_refusal:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/honour-archive-docs-refusal (GitHub asked); no live build claim on honour-archive-docs-refusal; no review in progress; desk idle (born 13.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio honour-archive-docs-refusal --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/refresh-overflow-fade-on-resize` | worktree | Hidden worktree; branch `feat/refresh-overflow-fade-on-resize` is clean and HEAD 50eb1e82 is contained in origin/accepted; health up, Redis DB 41, database mcritchie_studio_development_refresh_overflow_fade_on_resize:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/refresh-overflow-fade-on-resize (GitHub asked); no live build claim on refresh-overflow-fade-on-resize; no review in progress; desk idle (born 12.7h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio refresh-overflow-fade-on-resize --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/refuse-unknown-shift-flags` | worktree | Hidden worktree; branch `feat/refuse-unknown-shift-flags` is clean and HEAD 6d55361c is contained in origin/accepted; health down, Redis DB 38, database mcritchie_studio_development_refuse_unknown_shift_flags:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/refuse-unknown-shift-flags (GitHub asked); no live build claim on refuse-unknown-shift-flags; no review in progress; desk idle (born 13.0h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio refuse-unknown-shift-flags --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/resolve-hub-path-in-consumer` | worktree | Hidden worktree; branch `feat/resolve-hub-path-in-consumer` is clean and HEAD 5b78b482 is contained in origin/accepted; health down, Redis DB 46, database mcritchie_studio_development_resolve_hub_path_in_consumer:missing Cleared: merged into origin/accepted, tree clean; no open PR for feat/resolve-hub-path-in-consumer (GitHub asked); no live build claim on resolve-hub-path-in-consumer; no review in progress; desk idle (born 9.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove mcritchie-studio resolve-hub-path-in-consumer --yes` during approved lifecycle cleanup. | removed 2026-08-21 |

<!-- agent-worktree remove 2026-08-21 -->
| `/Users/alex/projects/turf-monster/.worktrees/hide-badge-for-zero-tokens` | worktree | Hidden worktree; branch `feat/hide-badge-for-zero-tokens` is clean and HEAD 9ac92a3 is contained in origin/accepted; health up, Redis DB 19, database turf_monster_development_hide_badge_for_zero_tokens:ok Cleared: merged into origin/accepted, tree clean; no open PR for feat/hide-badge-for-zero-tokens (GitHub asked); no live build claim on hide-badge-for-zero-tokens; no review in progress; desk idle (born 15.3h ago, no writes in the last 1.5h). | Removed with `bin/agent-worktree remove turf-monster hide-badge-for-zero-tokens --yes` during approved lifecycle cleanup. | removed 2026-08-21 |
