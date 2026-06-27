# Delete Later Ledger

This ledger tracks files and directories that look removable once replacement docs, merged PRs, or migration checks are complete. Do not delete from this list without confirming the condition.

| Path | Type | Why it is a candidate | Safe-delete condition | Status |
|------|------|-----------------------|-----------------------|--------|
| `/Users/alex/projects/turf-monster-admin-error-logs` | worktree | Visible sibling worktree; current `turf-monster/main` already contains the useful admin error log work. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-allow-browser-preview-fix` | worktree | Visible sibling worktree; branch patch was equivalent to `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-compliance` | worktree | Visible sibling worktree; `HEAD` was contained in `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-cosign-entry-validation` | worktree | Visible sibling worktree; `HEAD` was contained in `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-dashboard-dropdown-link` | worktree | Visible sibling worktree; current `turf-monster/main` already contains the admin dashboard dropdown link. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-docs-worktree-stack` | worktree | Visible sibling worktree; useful guidance was promoted to neutral McRitchie Studio docs. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-entry-confirmed-spinner` | worktree | Visible sibling worktree; `HEAD` was contained in `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-paypal` | worktree | Visible sibling worktree; `HEAD` was contained in `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-phantom-signing-order` | worktree | Visible sibling worktree; `HEAD` was contained in `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-quest-mailing-list` | worktree | Visible sibling worktree; `HEAD` was contained in `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-quest-navbar-cleanup` | worktree | Visible sibling worktree; current `turf-monster/main` already contains the useful navbar/link hub/vault state work. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-welcome-email` | worktree | Visible sibling worktree; old email work is obsolete relative to current `turf-monster/main` email infrastructure and would revert newer work if merged wholesale. | Removed with `git worktree remove`; empty wrapper containing only `tmp/` removed with `rm -rf`. | removed 2026-06-13 |
| `/Users/alex/projects/turf-vault/.worktrees/grant-seeds-salvage` | worktree | Hidden old feature worktree; `HEAD` is contained in `origin/main`, but dirty `Cargo.lock` was preserved for historical review. | Dirty `Cargo.lock` reviewed; no durable content remained. Worktree removed and local branch `feat/v0.22-grant-seeds` deleted. | removed 2026-06-14 |
| `/Users/alex/projects/turf-vault-v024-mainnet` | worktree | Old mainnet worktree; `HEAD` was contained in `origin/main` at cleanup classification. | Removed with `git worktree remove`. | removed 2026-06-13 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/broadcasts-salvage` | worktree | Hidden old feature worktree; still has 2 unique commits and dirty `docs/agents/system/email-delivery.md`. | Durable broadcast direction promoted into `modules/email-operations.md`; keep branch refs as historical source material. Worktree removed; branch `feat/broadcasts` retained. | removed 2026-06-14 |
| `*/CLAUDE.md` | docs | Legacy LLM-specific context. Archive-only banners added 2026-06-14. | Final review found no durable knowledge that only lived in these files; useful context is covered by README/RUNBOOK/topic docs and stale Claude-specific instructions were intentionally dropped. | removed 2026-06-14 |
| `turf-monster/docs/STASH_3_HANDOFF.md` | docs | Handoff-style document likely superseded by shipped work. | Archive-only salvage banner added; keep only as historical stash recovery context. | archive-only 2026-06-14 |
| `turf-monster/docs/ONCHAIN_UI_AUDIT_PROMPT.md` | docs | Prompt artifact, not active operational docs. Archive-only banner added 2026-06-14. | Useful scope promoted into `turf-monster/docs/SECURITY_REVIEW.md`; file deleted. | removed 2026-06-14 |
| `turf-monster/docs/REFACTOR_AUDIT_2026_05_23.md` | docs | Dated audit likely should be archived once still-live findings are promoted. | Archive-only banner added; current status lives in app docs and June ecosystem audits. | archive-only 2026-06-14 |
| `turf-monster/docs/SECURITY_AUDIT_2026_05_23.md` | docs | Historical security audit; may contain stale production assumptions. | Archive-only banner added; use newer security docs and current app runbooks before acting on any item. | archive-only 2026-06-14 |
| `turf-monster/docs/TESTS_TO_ADD.md` | docs | Backlog-style doc likely overlaps with tests and issue tracking. | Superseded by `turf-monster/docs/TEST_COVERAGE_STATUS.md`; keep only for historical detail. | archive-only 2026-06-14 |
| `turf-monster/docs/TEST_COVERAGE_AUDIT_2026_05_24.md` | docs | Historical test audit contains stale "zero tests" claims. | Archive-only banner added; current status lives in `turf-monster/docs/TEST_COVERAGE_STATUS.md`. | archive-only 2026-06-14 |
| `turf-monster/docs/DEVNET_INTEGRATION_TESTS_TO_ADD.md` | docs | Historical devnet test plan may not reflect current CI. | Archive-only banner added; current status lives in `turf-monster/docs/TEST_COVERAGE_STATUS.md`. | archive-only 2026-06-14 |
| `turf-monster/DEVNET_REHEARSAL.md` | docs | Historical v0.15.0 rehearsal runbook for a retired launch shape. Archive-only banner added 2026-06-14. | Current proof lives in `turf-monster/docs/SOLANA.md`, `turf-vault/RUNBOOK.md`, and `turf-vault/docs/VERIFICATION_MATRIX.md`; file deleted. | removed 2026-06-14 |
| `mcritchie-studio/docs/agents/system/ecosystem-audit-prompt.md` | docs | Prompt artifact for Claude-era audit workflow. Archive-only banner added 2026-06-14. | Neutral process promoted into `docs/agents/modules/audit-playbook.md`; file deleted. | removed 2026-06-14 |
| `mcritchie-studio/docs/agents/system/ecosystem-audit-2026-05-17.md` | docs | Historical audit contains stale examples such as old ports/domains. | Archive-only banner added; current ecosystem state lives in `docs/ECOSYSTEM.md` and June audit docs. | archive-only 2026-06-14 |
| `mcritchie-studio/docs/agents/system/md-audit-2026-05-23.md` | docs | Historical drift audit. | Archive-only banner added; current drift checks live in `docs/agents/modules/docs-maintenance.md`. | archive-only 2026-06-14 |
| `/Users/alex/projects/dev-stack-smoothing.md` | root stray file | Root-level implementation brief for isolated worktree stacks. Valuable, but outside durable repo docs. | Live requirements promoted into `mcritchie-studio/docs/agents/modules/worktrees.md` and `mcritchie-studio/bin/agent-worktree`; root copy deleted. | removed 2026-06-14 |
| `/Users/alex/projects/bin/clean-artifacts` | root local script | Useful maintenance script, but duplicated into `mcritchie-studio/bin/clean-artifacts` during cleanup. | Tracked copy confirmed to cover the root layout via `PROJECTS_DIR` and broader repo/worktree reporting. Root script and empty `bin/` wrapper deleted. | removed 2026-06-14 |
| `/Users/alex/projects/turf-monster-cdp` | stray directory | Empty wrapper directory with only `tmp/`; not registered as a git worktree. | Removed after final local-file check showed no files. | removed 2026-06-13 |
| `/Users/alex/projects/turf-monster-og-config` | stray directory | Empty wrapper directory with only `tmp/`; not registered as a git worktree. | Removed after final local-file check showed no files. | removed 2026-06-13 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/admin-models-qa` | worktree | Hidden generated worktree; branch `feat/admin-models-qa` was clean and contained in `origin/main`. | Stopped stale local server process and removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/admin-models-refactor` | worktree | Hidden generated worktree; branch `feat/admin-models-refactor` was clean and contained in `origin/main`. | Stopped stale local server process and removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/agent-isolation-policy` | worktree | Hidden generated worktree; branch `feat/agent-isolation-policy` was clean and contained in `origin/main`. | Removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/chain-ops-localnet` | worktree | Hidden generated worktree; branch `feat/chain-ops-localnet` was clean and contained in `origin/main`. | Removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/final-audit-docket` | worktree | Hidden generated worktree; branch `feat/final-audit-docket` was clean and contained in `origin/main`. | Removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/link-sidebar-trigger-cleanup` | worktree | Hidden generated worktree; branch `feat/link-sidebar-trigger-cleanup` was clean and contained in `origin/main`. | Removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/parallel-agent-devops` | worktree | Hidden generated worktree; branch `feat/parallel-agent-devops` was clean and contained in `origin/main`. | Removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/ses-proof-credentials` | worktree | Hidden generated worktree; branch `feat/ses-proof-credentials` was clean and contained in `origin/main`. | Removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/turf-monster/.worktrees/admin-models-qa` | worktree | Hidden generated worktree; branch `feat/admin-models-qa` was clean and contained in `origin/main`. | Stopped stale local server process and removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/turf-monster/.worktrees/admin-models-refactor` | worktree | Hidden generated worktree; branch `feat/admin-models-refactor` was clean and contained in `origin/main`. | Stopped stale local server process and removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/turf-monster/.worktrees/cdp-phantom-create-hardening` | worktree | Hidden generated worktree; branch `feat/cdp-phantom-create-hardening` was clean and contained in `origin/main`. | Stopped stale local server process and removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/projects/turf-monster/.worktrees/nfl-starts-in-seeds` | worktree | Hidden generated worktree; branch `feat/nfl-starts-in-seeds` was clean and contained in `origin/main`. | Stopped stale local server process and removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-16 |
| `/Users/alex/.claude/projects/-Users-alex-projects/memory/*` | local memory | Local Claude memory contains useful historical feedback but should not be the durable source. | Durable lessons promoted into McRitchie Studio docs; keep local memory untouched unless the user asks. | reference only |
| `/Users/alex/.claude/agents/*.md` | local memory | Character files contain useful role expectations but are Claude-specific. | Neutral role/culture rules promoted into McRitchie Studio docs; keep local files untouched unless the user asks. | reference only |

<!-- agent-worktree cleanup 2026-06-17 -->
| `/Users/alex/projects/turf-monster/.worktrees/tailwind-v4-upgrade` | stale directory | Former hidden worktree path; Git no longer registered it as a worktree and it contained only `tmp/cache` bootsnap artifacts. | Removed the specific cache file, then removed the empty directory stack with `rmdir` during approved lifecycle cleanup. | removed 2026-06-17 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/broadcasts` | worktree | Hidden worktree; branch `feat/broadcasts` was squash-merged into `origin/main` by #8; final diff against current `origin/main` only reverted the QA banner helper/tests. | Stopped local web process on port 3001 and removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-17 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/qa-environment-banner` | worktree | Hidden worktree; branch `feat/qa-environment-banner` was squash-merged into `origin/main` by #22; final diff against current `origin/main` was empty. | Removed with `git worktree remove` during approved lifecycle cleanup. | removed 2026-06-17 |
| `/Users/alex/projects/mcritchie-studio/.worktrees/ai-builder-multiple-ui` | worktree | Hidden worktree; branch `feat/ai-builder-multiple-ui` was squash-merged into `origin/main` by #21; the old local branch only lacked later main commits from the QA banner and cleanup ledger. | Stopped local web process on port 3001, removed with `git worktree remove`, and deleted the stale local branch during closeout cleanup. | removed 2026-06-17 |
| `/private/tmp/mcritchie-pr21-merge` | temp worktree | Detached PR #21 merge-check worktree; dirty relative to old detached base but zero diff against current `main`. | Removed with `git worktree remove --force` after confirming no content diff against current `main`. | removed 2026-06-17 |
| `/Users/alex/projects/studio-engine/.worktrees/tailwind-v4-upgrade` | worktree | Studio Engine Tailwind v4 release worktree; branch `feat/tailwind-v4-upgrade` was fast-forwarded into `main` at `72c72eb`, tag `v0.6.0` was pushed, RubyGems `studio-engine (0.6.0)` was confirmed, and consumer apps were locked to `0.6.0`. | Removed with `git worktree remove`; merged local branch deleted with `git branch -d`; remote branch and release tag retained. | removed 2026-06-17 |
| `/Users/alex/projects/turf-monster/.worktrees/bot-admin-email` | worktree | Turf Monster PR #149 worktree; branch `feat/bot-admin-email` was squash-merged into `origin/main` as `ecf6154 Bot Admin Email (#149)`, and final diff from the branch to `origin/main` was empty. | Stopped the local stack on port 3101, removed with `git worktree remove`, and deleted the stale local branch. | removed 2026-06-17 |

<!-- agent-worktree cleanup 2026-06-18 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/devops-scout-launcher-v1` | worktree | Hidden worktree; branch `feat/devops-scout-launcher-v1` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove mcritchie-studio devops-scout-launcher-v1 --yes` after operator approval. | pending approval |

<!-- agent-worktree cleanup 2026-06-19 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/devops-scout-control-v1` | worktree | Hidden worktree; branch `feat/devops-scout-control-v1` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove mcritchie-studio devops-scout-control-v1 --yes` after operator approval. | pending approval |
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-board-devops-contract` | worktree | Hidden worktree; branch `feat/task-board-devops-contract` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove mcritchie-studio task-board-devops-contract --yes` after operator approval. | pending approval |
| `/Users/alex/projects/turf-monster/.worktrees/sidebar-back-qa-sync` | worktree | Hidden worktree; branch `feat/sidebar-back-qa-sync` is clean and its final diff against origin/main is empty, usually after a squash merge. | Remove with `bin/agent-worktree remove turf-monster sidebar-back-qa-sync --yes` after operator approval. | pending approval |

<!-- agent-worktree remove 2026-06-19 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/add-coach-admin-model` | worktree | Hidden worktree; branch `feat/add-coach-admin-model` is clean and its final diff against origin/main is empty, usually after a squash merge. | Removed with `bin/agent-worktree remove mcritchie-studio add-coach-admin-model --yes` during approved lifecycle cleanup. | removed 2026-06-19 |

<!-- agent-worktree remove 2026-06-21 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/readable-task-slugs` | worktree | Hidden worktree; branch `feat/readable-task-slugs` is clean and HEAD f8f0cbf is contained in origin/main. | Removed with `bin/agent-worktree remove mcritchie-studio readable-task-slugs --yes` during approved lifecycle cleanup. | removed 2026-06-21 |

<!-- agent-worktree remove 2026-06-25 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/cache-pokemon-primary-type` | worktree | Hidden worktree; branch `feat/cache-pokemon-primary-type` is clean and HEAD 7c738f0 is contained in origin/release. | Removed with `bin/agent-worktree remove mcritchie-studio cache-pokemon-primary-type --yes` during approved lifecycle cleanup. | removed 2026-06-25 |

<!-- agent-worktree remove 2026-06-25 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-wrap-verify-and-scope` | worktree | Hidden worktree; branch `feat/fix-wrap-verify-and-scope` is clean and HEAD 167a730 is contained in origin/release. | Removed with `bin/agent-worktree remove mcritchie-studio fix-wrap-verify-and-scope --yes` during approved lifecycle cleanup. | removed 2026-06-25 |

<!-- agent-worktree remove 2026-06-25 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-notes-header-refactor` | worktree | Hidden worktree; branch `feat/release-notes-header-refactor` is clean and HEAD 838a3e7 is contained in origin/release. | Removed with `bin/agent-worktree remove mcritchie-studio release-notes-header-refactor --yes` during approved lifecycle cleanup. | removed 2026-06-25 |

<!-- agent-worktree remove 2026-06-25 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-intelligence-dashboard` | worktree | Hidden worktree; branch `feat/task-intelligence-dashboard` is clean and HEAD 97f9bd0 is contained in origin/release. | Removed with `bin/agent-worktree remove mcritchie-studio task-intelligence-dashboard --yes` during approved lifecycle cleanup. | removed 2026-06-25 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/auto-record-deploy-lane-intents` | worktree | Hidden worktree; branch `feat/auto-record-deploy-lane-intents` is clean and HEAD 5ad09d8 is contained in origin/release; health down, Redis DB 17, database mcritchie_studio_development_auto_record_deploy_lane_intents:missing. | Removed with `bin/agent-worktree remove mcritchie-studio auto-record-deploy-lane-intents --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/autocommit-release-artifacts` | worktree | Hidden worktree; branch `feat/autocommit-release-artifacts` is clean and HEAD a8d8c77 is contained in origin/release; health down, Redis DB 10, database mcritchie_studio_development_autocommit_release_artifacts:missing. | Removed with `bin/agent-worktree remove mcritchie-studio autocommit-release-artifacts --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/blocked-task-websocket` | worktree | Hidden worktree; branch `feat/blocked-task-websocket` is clean and HEAD 46b0225 is contained in origin/release; health up, Redis DB 29, database mcritchie_studio_development_blocked_task_websocket:ok. | Removed with `bin/agent-worktree remove mcritchie-studio blocked-task-websocket --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/cap-session-concurrency` | worktree | Hidden worktree; branch `feat/cap-session-concurrency` is clean and HEAD 95b9810 is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_cap_session_concurrency:missing. | Removed with `bin/agent-worktree remove mcritchie-studio cap-session-concurrency --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/close-handoff-label-gap` | worktree | Hidden worktree; branch `feat/close-handoff-label-gap` is clean and HEAD 349a574 is contained in origin/release; health down, Redis DB 16, database mcritchie_studio_development_close_handoff_label_gap:missing. | Removed with `bin/agent-worktree remove mcritchie-studio close-handoff-label-gap --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/codex-mascot-kickoff` | worktree | Hidden worktree; branch `feat/codex-mascot-kickoff` is clean and HEAD 1be2f45 is contained in origin/release; health down, Redis DB 34, database mcritchie_studio_development_codex_mascot_kickoff:missing. | Removed with `bin/agent-worktree remove mcritchie-studio codex-mascot-kickoff --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/codex-session-mascots` | worktree | Hidden worktree; branch `feat/codex-session-mascots` is clean and HEAD 0ba907b is contained in origin/release; health up, Redis DB 23, database mcritchie_studio_development_codex_session_mascots:ok. | Removed with `bin/agent-worktree remove mcritchie-studio codex-session-mascots --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/commit-backlogged-retros` | worktree | Hidden worktree; branch `feat/commit-backlogged-retros` is clean and HEAD 023fa8e is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_commit_backlogged_retros:missing. | Removed with `bin/agent-worktree remove mcritchie-studio commit-backlogged-retros --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/cross-llm-docs-audit` | worktree | Hidden worktree; branch `feat/cross-llm-docs-audit` is clean and HEAD 50ffe9b is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_cross_llm_docs_audit:missing. | Removed with `bin/agent-worktree remove mcritchie-studio cross-llm-docs-audit --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/docs-gate-cleanup` | worktree | Hidden worktree; branch `feat/docs-gate-cleanup` is clean and HEAD 86659ab is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_docs_gate_cleanup:missing. | Removed with `bin/agent-worktree remove mcritchie-studio docs-gate-cleanup --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/live-animate-release-deploy` | worktree | Hidden worktree; branch `feat/live-animate-release-deploy` is clean and HEAD a007c27 is contained in origin/release; health up, Redis DB 14, database mcritchie_studio_development_live_animate_release_deploy:ok. | Removed with `bin/agent-worktree remove mcritchie-studio live-animate-release-deploy --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/managed-codex-mascot` | worktree | Hidden worktree; branch `feat/managed-codex-mascot` is clean and HEAD 00e1583 is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_managed_codex_mascot:missing. | Removed with `bin/agent-worktree remove mcritchie-studio managed-codex-mascot --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/prune-cached-commit-observations` | worktree | Hidden worktree; branch `feat/prune-cached-commit-observations` is clean and HEAD 879ff3c is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_prune_cached_commit_observations:ok. | Removed with `bin/agent-worktree remove mcritchie-studio prune-cached-commit-observations --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-autonomy-cleanup` | worktree | Hidden worktree; branch `feat/release-autonomy-cleanup` is clean and HEAD 654590b is contained in origin/release; health up, Redis DB 26, database mcritchie_studio_development_release_autonomy_cleanup:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-autonomy-cleanup --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-progress-tracker` | worktree | Hidden worktree; branch `feat/release-progress-tracker` is clean and HEAD 5fdfad2 is contained in origin/release; health up, Redis DB 31, database mcritchie_studio_development_release_progress_tracker:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-progress-tracker --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/seed-usage-baseline-at-create` | worktree | Hidden worktree; branch `feat/seed-usage-baseline-at-create` is clean and HEAD 5fc851b is contained in origin/release; health down, Redis DB 19, database mcritchie_studio_development_seed_usage_baseline_at_create:missing. | Removed with `bin/agent-worktree remove mcritchie-studio seed-usage-baseline-at-create --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/shared-wrap-skill` | worktree | Hidden worktree; branch `feat/shared-wrap-skill` is clean and HEAD c2707cd is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_shared_wrap_skill:missing. | Removed with `bin/agent-worktree remove mcritchie-studio shared-wrap-skill --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/skip-self-claim-on-create` | worktree | Hidden worktree; branch `feat/skip-self-claim-on-create` is clean and HEAD 27a800e is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_skip_self_claim_on_create:missing. | Removed with `bin/agent-worktree remove mcritchie-studio skip-self-claim-on-create --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-card-comment-layout` | worktree | Hidden worktree; branch `feat/task-card-comment-layout` is clean and HEAD 2a9ac9f is contained in origin/release; health up, Redis DB 27, database mcritchie_studio_development_task_card_comment_layout:ok. | Removed with `bin/agent-worktree remove mcritchie-studio task-card-comment-layout --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-slug-row` | worktree | Hidden worktree; branch `feat/task-slug-row` is clean and HEAD 7da5d84 is contained in origin/release; health up, Redis DB 21, database mcritchie_studio_development_task_slug_row:ok. | Removed with `bin/agent-worktree remove mcritchie-studio task-slug-row --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/timeline-sizing-strip` | worktree | Hidden worktree; branch `feat/timeline-sizing-strip` is clean and HEAD 0bf30ef is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_timeline_sizing_strip:ok. | Removed with `bin/agent-worktree remove mcritchie-studio timeline-sizing-strip --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/worktree-hygiene-cleanup` | worktree | Hidden worktree; branch `feat/worktree-hygiene-cleanup` is clean and HEAD fca07ed is contained in origin/release; health down, Redis DB 28, database mcritchie_studio_development_worktree_hygiene_cleanup:missing. | Removed with `bin/agent-worktree remove mcritchie-studio worktree-hygiene-cleanup --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/turf-monster/.worktrees/buy-usdc-account-buttons` | worktree | Hidden worktree; branch `feat/buy-usdc-account-buttons` is clean and HEAD bd03c73 is contained in origin/release; health up, Redis DB 13, database turf_monster_development_buy_usdc_account_buttons:ok. | Removed with `bin/agent-worktree remove turf-monster buy-usdc-account-buttons --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/add-session-preflight` | worktree | Hidden worktree; branch `feat/add-session-preflight` is clean and HEAD a973ae1 is contained in origin/release; health down, Redis DB 36, database mcritchie_studio_development_add_session_preflight:missing. | Removed with `bin/agent-worktree remove mcritchie-studio add-session-preflight --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/blocked-websocket-refresh` | worktree | Hidden worktree; branch `feat/blocked-websocket-refresh` is clean and HEAD 91853f6 is contained in origin/release; health up, Redis DB 33, database mcritchie_studio_development_blocked_websocket_refresh:ok. | Removed with `bin/agent-worktree remove mcritchie-studio blocked-websocket-refresh --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/center-timeline-card-layout` | worktree | Hidden worktree; branch `feat/center-timeline-card-layout` is clean and HEAD d409e0e is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_center_timeline_card_layout:ok. | Removed with `bin/agent-worktree remove mcritchie-studio center-timeline-card-layout --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-live-timeline-stage-badge` | worktree | Hidden worktree; branch `feat/fix-live-timeline-stage-badge` is clean and HEAD 1df7558 is contained in origin/release; health up, Redis DB 11, database mcritchie_studio_development_fix_live_timeline_stage_badge:ok. | Removed with `bin/agent-worktree remove mcritchie-studio fix-live-timeline-stage-badge --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/production-smoke-seal-agent` | worktree | Hidden worktree; branch `feat/production-smoke-seal-agent` is clean and HEAD ade9ad5 is contained in origin/release; health down, Redis DB 13, database mcritchie_studio_development_production_smoke_seal_agent:missing. | Removed with `bin/agent-worktree remove mcritchie-studio production-smoke-seal-agent --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-progress-labels` | worktree | Hidden worktree; branch `feat/release-progress-labels` is clean and HEAD be99795 is contained in origin/release; health up, Redis DB 32, database mcritchie_studio_development_release_progress_labels:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-progress-labels --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-task-stack-row` | worktree | Hidden worktree; branch `feat/release-task-stack-row` is clean and HEAD c397a36 is contained in origin/release; health up, Redis DB 24, database mcritchie_studio_development_release_task_stack_row:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-task-stack-row --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/reviewer-roles-primary-light` | worktree | Hidden worktree; branch `feat/reviewer-roles-primary-light` is clean and HEAD 6f92fee is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_reviewer_roles_primary_light:missing. | Removed with `bin/agent-worktree remove mcritchie-studio reviewer-roles-primary-light --yes` during approved lifecycle cleanup. | removed 2026-06-26 |

<!-- agent-worktree remove 2026-06-26 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/save-codex-stage-usage` | worktree | Hidden worktree; branch `feat/save-codex-stage-usage` is clean and HEAD 873893d is contained in origin/release; health up, Redis DB 10, database mcritchie_studio_development_save_codex_stage_usage:ok. | Removed with `bin/agent-worktree remove mcritchie-studio save-codex-stage-usage --yes` during approved lifecycle cleanup. | removed 2026-06-26 |
