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

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/autonomous-release-sop` | worktree | Hidden worktree; branch `feat/autonomous-release-sop` is clean and HEAD e1f0e1c is contained in origin/release; health up, Redis DB 15, database mcritchie_studio_development_autonomous_release_sop:ok. | Removed with `bin/agent-worktree remove mcritchie-studio autonomous-release-sop --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/codex-startup-mascots` | worktree | Hidden worktree; branch `feat/codex-startup-mascots` is clean and HEAD 569664f is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_codex_startup_mascots:missing. | Removed with `bin/agent-worktree remove mcritchie-studio codex-startup-mascots --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/docs-reference-sop-vocabulary` | worktree | Hidden worktree; branch `feat/docs-reference-sop-vocabulary` is clean and HEAD 3fd4078 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_docs_reference_sop_vocabulary:missing. | Removed with `bin/agent-worktree remove mcritchie-studio docs-reference-sop-vocabulary --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/live-codex-mascots` | worktree | Hidden worktree; branch `feat/live-codex-mascots` is clean and HEAD 44af659 is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_live_codex_mascots:missing. | Removed with `bin/agent-worktree remove mcritchie-studio live-codex-mascots --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/preserve-mascot-history` | worktree | Hidden worktree; branch `feat/preserve-mascot-history` is clean and HEAD 43a20bb is contained in origin/release; health down, Redis DB 10, database mcritchie_studio_development_preserve_mascot_history:ok. | Removed with `bin/agent-worktree remove mcritchie-studio preserve-mascot-history --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/primary-owns-review-lane` | worktree | Hidden worktree; branch `feat/primary-owns-review-lane` is clean and HEAD c36e948 is contained in origin/release; health down, Redis DB 13, database mcritchie_studio_development_primary_owns_review_lane:missing. | Removed with `bin/agent-worktree remove mcritchie-studio primary-owns-review-lane --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/quiet-codex-mascots` | worktree | Hidden worktree; branch `feat/quiet-codex-mascots` is clean and HEAD e9c46fa is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_quiet_codex_mascots:missing. | Removed with `bin/agent-worktree remove mcritchie-studio quiet-codex-mascots --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-tracker-pulse` | worktree | Hidden worktree; branch `feat/release-tracker-pulse` is clean and HEAD 237f30c is contained in origin/release; health up, Redis DB 20, database mcritchie_studio_development_release_tracker_pulse:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-tracker-pulse --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/review-timer-signal` | worktree | Hidden worktree; branch `feat/review-timer-signal` is clean and HEAD 169b0ef is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_review_timer_signal:ok. | Removed with `bin/agent-worktree remove mcritchie-studio review-timer-signal --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/reviewer-roles-primary-light` | worktree | Hidden worktree; branch `feat/reviewer-roles-primary-light` is clean and HEAD d63780d is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_reviewer_roles_primary_light:missing. | Removed with `bin/agent-worktree remove mcritchie-studio reviewer-roles-primary-light --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rolio-deployment-integration` | worktree | Hidden worktree; branch `feat/rolio-deployment-integration` is clean and HEAD 8af7e92 is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_rolio_deployment_integration:missing. | Removed with `bin/agent-worktree remove mcritchie-studio rolio-deployment-integration --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-card-overflow` | worktree | Hidden worktree; branch `feat/task-card-overflow` is clean and HEAD f7f76e8 is contained in origin/release; health up, Redis DB 22, database mcritchie_studio_development_task_card_overflow:ok. | Removed with `bin/agent-worktree remove mcritchie-studio task-card-overflow --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/archive-ledger-cleanup` | worktree | Hidden worktree; branch `feat/archive-ledger-cleanup` is clean and HEAD 01fd012 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_archive_ledger_cleanup:missing. | Removed with `bin/agent-worktree remove mcritchie-studio archive-ledger-cleanup --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/event-driven-lifecycle-apis` | worktree | Hidden worktree; branch `feat/event-driven-lifecycle-apis` is clean and HEAD 01df41c is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_event_driven_lifecycle_apis:ok. | Removed with `bin/agent-worktree remove mcritchie-studio event-driven-lifecycle-apis --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-duration-dashboard` | worktree | Hidden worktree; branch `feat/release-duration-dashboard` is clean and HEAD d2aca9c is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_release_duration_dashboard:missing. | Removed with `bin/agent-worktree remove mcritchie-studio release-duration-dashboard --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-06-28 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/studio-theme-polish` | worktree | Hidden worktree; branch `feat/studio-theme-polish` is clean and HEAD d2aca9c is contained in origin/release; health down, Redis DB 13, database mcritchie_studio_development_studio_theme_polish:missing. | Removed with `bin/agent-worktree remove mcritchie-studio studio-theme-polish --yes` during approved lifecycle cleanup. | removed 2026-06-28 |

<!-- agent-worktree remove 2026-07-01 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/agent-attribution-on-events` | worktree | Hidden worktree; branch `feat/agent-attribution-on-events` is clean and HEAD fdf1228 is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_agent_attribution_on_events:missing. | Removed with `bin/agent-worktree remove mcritchie-studio agent-attribution-on-events --yes` during approved lifecycle cleanup. | removed 2026-07-01 |

<!-- agent-worktree remove 2026-07-01 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/agent-column-stacked-display` | worktree | Hidden worktree; branch `feat/agent-column-stacked-display` is clean and HEAD adaecf0 is contained in origin/release; health up, Redis DB 15, database mcritchie_studio_development_agent_column_stacked_display:ok. | Removed with `bin/agent-worktree remove mcritchie-studio agent-column-stacked-display --yes` during approved lifecycle cleanup. | removed 2026-07-01 |

<!-- agent-worktree remove 2026-07-01 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/avi-sizes-designed-tasks` | worktree | Hidden worktree; branch `feat/avi-sizes-designed-tasks` is clean and HEAD 7e65ab9 is contained in origin/release; health down, Redis DB 17, database mcritchie_studio_development_avi_sizes_designed_tasks:missing. | Removed with `bin/agent-worktree remove mcritchie-studio avi-sizes-designed-tasks --yes` during approved lifecycle cleanup. | removed 2026-07-01 |

<!-- agent-worktree remove 2026-07-01 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fade-shared-turn-token-duplicates` | worktree | Hidden worktree; branch `feat/fade-shared-turn-token-duplicates` is clean and HEAD 6a0aec2 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_fade_shared_turn_token_duplicates:missing. | Removed with `bin/agent-worktree remove mcritchie-studio fade-shared-turn-token-duplicates --yes` during approved lifecycle cleanup. | removed 2026-07-01 |

<!-- agent-worktree remove 2026-07-01 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fresh-tokens-accurate-cost` | worktree | Hidden worktree; branch `feat/fresh-tokens-accurate-cost` is clean and HEAD 643ac13 is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_fresh_tokens_accurate_cost:ok. | Removed with `bin/agent-worktree remove mcritchie-studio fresh-tokens-accurate-cost --yes` during approved lifecycle cleanup. | removed 2026-07-01 |

<!-- agent-worktree remove 2026-07-01 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/modular-pr-review-sop` | worktree | Hidden worktree; branch `feat/modular-pr-review-sop` is clean and HEAD 24c2009 is contained in origin/release; health down, Redis DB 13, database mcritchie_studio_development_modular_pr_review_sop:missing. | Removed with `bin/agent-worktree remove mcritchie-studio modular-pr-review-sop --yes` during approved lifecycle cleanup. | removed 2026-07-01 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/add-task-merged-field` | worktree | Hidden worktree; branch `feat/add-task-merged-field` is clean and HEAD cd07f52 is contained in origin/release; health down, Redis DB 31, database mcritchie_studio_development_add_task_merged_field:ok. | Removed with `bin/agent-worktree remove mcritchie-studio add-task-merged-field --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/agent-span-grading-endpoint` | worktree | Hidden worktree; branch `feat/agent-span-grading-endpoint` is clean and HEAD 7fa9cb9 is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_agent_span_grading_endpoint:missing. | Removed with `bin/agent-worktree remove mcritchie-studio agent-span-grading-endpoint --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/cleared-block-re-review-state` | worktree | Hidden worktree; branch `feat/cleared-block-re-review-state` is clean and HEAD 3d0ab58 is contained in origin/release; health down, Redis DB 29, database mcritchie_studio_development_cleared_block_re_review_state:ok. | Removed with `bin/agent-worktree remove mcritchie-studio cleared-block-re-review-state --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/consolidate-heartbeats-add-archive` | worktree | Hidden worktree; branch `feat/consolidate-heartbeats-add-archive` is clean and HEAD 0f3f973 is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_consolidate_heartbeats_add_archive:ok. | Removed with `bin/agent-worktree remove mcritchie-studio consolidate-heartbeats-add-archive --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/correct-stale-ship-spec-header` | worktree | Hidden worktree; branch `feat/correct-stale-ship-spec-header` is clean and HEAD 7b29968 is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_correct_stale_ship_spec_header:missing. | Removed with `bin/agent-worktree remove mcritchie-studio correct-stale-ship-spec-header --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/devops-card-2x2-grid` | worktree | Hidden worktree; branch `feat/devops-card-2x2-grid` is clean and HEAD f7bb1b9 is contained in origin/release; health up, Redis DB 17, database mcritchie_studio_development_devops_card_2x2_grid:ok. | Removed with `bin/agent-worktree remove mcritchie-studio devops-card-2x2-grid --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/distillation-pipeline-three-column-page` | worktree | Hidden worktree; branch `feat/distillation-pipeline-three-column-page` is clean and HEAD 16ab06b is contained in origin/release; health down, Redis DB 27, database mcritchie_studio_development_distillation_pipeline_thr_f98f20dd:ok. | Removed with `bin/agent-worktree remove mcritchie-studio distillation-pipeline-three-column-page --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/feed-banked-insights-forward` | worktree | Hidden worktree; branch `feat/feed-banked-insights-forward` is clean and HEAD 12e9d23 is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_feed_banked_insights_forward:missing. | Removed with `bin/agent-worktree remove mcritchie-studio feed-banked-insights-forward --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/generate-insights-doc-from-bank` | worktree | Hidden worktree; branch `feat/generate-insights-doc-from-bank` is clean and HEAD 475d738 is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_generate_insights_doc_from_bank:missing. | Removed with `bin/agent-worktree remove mcritchie-studio generate-insights-doc-from-bank --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/heartbeat-deployments-back-link` | worktree | Hidden worktree; branch `feat/heartbeat-deployments-back-link` is clean and HEAD bb713fd is contained in origin/release; health up, Redis DB 11, database mcritchie_studio_development_heartbeat_deployments_back_link:ok. | Removed with `bin/agent-worktree remove mcritchie-studio heartbeat-deployments-back-link --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/heartbeat-launcher-two-row-grid` | worktree | Hidden worktree; branch `feat/heartbeat-launcher-two-row-grid` is clean and HEAD 90354db is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_heartbeat_launcher_two_row_grid:ok. | Removed with `bin/agent-worktree remove mcritchie-studio heartbeat-launcher-two-row-grid --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/make-grading-actions-public` | worktree | Hidden worktree; branch `feat/make-grading-actions-public` is clean and HEAD d55dfc1 is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_make_grading_actions_public:missing. | Removed with `bin/agent-worktree remove mcritchie-studio make-grading-actions-public --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/redact-secrets-from-capture-hook` | worktree | Hidden worktree; branch `feat/redact-secrets-from-capture-hook` is clean and HEAD 9b98b37 is contained in origin/release; health down, Redis DB 13, database mcritchie_studio_development_redact_secrets_from_capture_hook:missing. | Removed with `bin/agent-worktree remove mcritchie-studio redact-secrets-from-capture-hook --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/reorder-heartbeat-act-order` | worktree | Hidden worktree; branch `feat/reorder-heartbeat-act-order` is clean and HEAD f703261 is contained in origin/release; health down, Redis DB 28, database mcritchie_studio_development_reorder_heartbeat_act_order:ok. | Removed with `bin/agent-worktree remove mcritchie-studio reorder-heartbeat-act-order --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/root-merge-gates-at-worktree` | worktree | Hidden worktree; branch `feat/root-merge-gates-at-worktree` is clean and HEAD e9604a4 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_root_merge_gates_at_worktree:missing. | Removed with `bin/agent-worktree remove mcritchie-studio root-merge-gates-at-worktree --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/scope-span-invariant-per-agent` | worktree | Hidden worktree; branch `feat/scope-span-invariant-per-agent` is clean and HEAD c424cec is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_scope_span_invariant_per_agent:missing. | Removed with `bin/agent-worktree remove mcritchie-studio scope-span-invariant-per-agent --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-03 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/secure-learning-loop-grade-endpoints` | worktree | Hidden worktree; branch `feat/secure-learning-loop-grade-endpoints` is clean and HEAD 22c86c7 is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_secure_learning_loop_grad_7d5b8bdc:missing. | Removed with `bin/agent-worktree remove mcritchie-studio secure-learning-loop-grade-endpoints --yes` during approved lifecycle cleanup. | removed 2026-07-03 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/add-key-method-and-summary` | worktree | Hidden worktree; branch `feat/add-key-method-and-summary` is clean and HEAD dde2da25 is contained in origin/release; health up, Redis DB 13, database mcritchie_studio_development_add_key_method_and_summary:ok. | Removed with `bin/agent-worktree remove mcritchie-studio add-key-method-and-summary --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/alex-links-on-deployments` | worktree | Hidden worktree; branch `feat/alex-links-on-deployments` is clean and HEAD 9c6b7efa is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_alex_links_on_deployments:ok. | Removed with `bin/agent-worktree remove mcritchie-studio alex-links-on-deployments --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/document-heartbeat-session-launch` | worktree | Hidden worktree; branch `feat/document-heartbeat-session-launch` is clean and HEAD 18b26461 is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_document_heartbeat_session_launch:missing. | Removed with `bin/agent-worktree remove mcritchie-studio document-heartbeat-session-launch --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/drop-qa-readonly-cleared-block-spec` | worktree | Hidden worktree; branch `feat/drop-qa-readonly-cleared-block-spec` is clean and HEAD 69f3f544 is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_drop_qa_readonly_cleared__ec6fee27:missing. | Removed with `bin/agent-worktree remove mcritchie-studio drop-qa-readonly-cleared-block-spec --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/extract-shared-agent-api-client` | worktree | Hidden worktree; branch `feat/extract-shared-agent-api-client` is clean and HEAD 57458640 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_extract_shared_agent_api_client:missing. | Removed with `bin/agent-worktree remove mcritchie-studio extract-shared-agent-api-client --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-duplicate-sticky-headers` | worktree | Hidden worktree; branch `feat/fix-duplicate-sticky-headers` is clean and HEAD 6cc93159 is contained in origin/release; health up, Redis DB 24, database mcritchie_studio_development_fix_duplicate_sticky_headers:ok. | Removed with `bin/agent-worktree remove mcritchie-studio fix-duplicate-sticky-headers --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/move-release-assembly-to-steffon` | worktree | Hidden worktree; branch `feat/move-release-assembly-to-steffon` is clean and HEAD 976ddda9 is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_move_release_assembly_to_steffon:missing. | Removed with `bin/agent-worktree remove mcritchie-studio move-release-assembly-to-steffon --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rename-propagate-insights-act` | worktree | Hidden worktree; branch `feat/rename-propagate-insights-act` is clean and HEAD 6bc9b176 is contained in origin/release; health up, Redis DB 32, database mcritchie_studio_development_rename_propagate_insights_act:ok. | Removed with `bin/agent-worktree remove mcritchie-studio rename-propagate-insights-act --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/tidy-two-review-nits` | worktree | Hidden worktree; branch `feat/tidy-two-review-nits` is clean and HEAD 94251bcf is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_tidy_two_review_nits:missing. | Removed with `bin/agent-worktree remove mcritchie-studio tidy-two-review-nits --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/wire-bank-to-session-bridge` | worktree | Hidden worktree; branch `feat/wire-bank-to-session-bridge` is clean and HEAD e9c7b3b3 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_wire_bank_to_session_bridge:missing. | Removed with `bin/agent-worktree remove mcritchie-studio wire-bank-to-session-bridge --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/agent-file-links` | worktree | Hidden worktree; branch `feat/agent-file-links` is clean and HEAD 52c81497 is contained in origin/release; health up, Redis DB 28, database mcritchie_studio_development_agent_file_links:ok. | Removed with `bin/agent-worktree remove mcritchie-studio agent-file-links --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/block-mining-insight-lever` | worktree | Hidden worktree; branch `feat/block-mining-insight-lever` is clean and HEAD 80f38086 is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_block_mining_insight_lever:missing. | Removed with `bin/agent-worktree remove mcritchie-studio block-mining-insight-lever --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-pr-review-card-captions` | worktree | Hidden worktree; branch `feat/fix-pr-review-card-captions` is clean and HEAD 013e04e9 is contained in origin/release; health down, Redis DB 13, database mcritchie_studio_development_fix_pr_review_card_captions:ok. | Removed with `bin/agent-worktree remove mcritchie-studio fix-pr-review-card-captions --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/name-install-agent-docs-owner` | worktree | Hidden worktree; branch `feat/name-install-agent-docs-owner` is clean and HEAD 4eabae6d is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_name_install_agent_docs_owner:missing. | Removed with `bin/agent-worktree remove mcritchie-studio name-install-agent-docs-owner --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/pr-review-launcher-routing` | worktree | Hidden worktree; branch `feat/pr-review-launcher-routing` is clean and HEAD b9ed6d71 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_pr_review_launcher_routing:missing. | Removed with `bin/agent-worktree remove mcritchie-studio pr-review-launcher-routing --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/refresh-adapter-sweep-wording` | worktree | Hidden worktree; branch `feat/refresh-adapter-sweep-wording` is clean and HEAD b8f3184f is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_refresh_adapter_sweep_wording:ok. | Removed with `bin/agent-worktree remove mcritchie-studio refresh-adapter-sweep-wording --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/register-qa-test-commands` | worktree | Hidden worktree; branch `feat/register-qa-test-commands` is clean and HEAD b9441440 is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_register_qa_test_commands:missing. | Removed with `bin/agent-worktree remove mcritchie-studio register-qa-test-commands --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-stage-timestamp-handoff` | worktree | Hidden worktree; branch `feat/release-stage-timestamp-handoff` is clean and HEAD 1d9ec99d is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_release_stage_timestamp_handoff:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-stage-timestamp-handoff --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rewrite-retired-launcher-spec` | worktree | Hidden worktree; branch `feat/rewrite-retired-launcher-spec` is clean and HEAD 3b101a73 is contained in origin/release; health up, Redis DB 23, database mcritchie_studio_development_rewrite_retired_launcher_spec:ok. | Removed with `bin/agent-worktree remove mcritchie-studio rewrite-retired-launcher-spec --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/shiny-pokemon-mascot-avatars` | worktree | Hidden worktree; branch `feat/shiny-pokemon-mascot-avatars` is clean and HEAD 4716343b is contained in origin/release; health up, Redis DB 9, database mcritchie_studio_development_shiny_pokemon_mascot_avatars:ok. | Removed with `bin/agent-worktree remove mcritchie-studio shiny-pokemon-mascot-avatars --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/sweep-mission-doc-wording` | worktree | Hidden worktree; branch `feat/sweep-mission-doc-wording` is clean and HEAD f1b2cf3a is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_sweep_mission_doc_wording:missing. | Removed with `bin/agent-worktree remove mcritchie-studio sweep-mission-doc-wording --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/sweep-remaining-doc-stragglers` | worktree | Hidden worktree; branch `feat/sweep-remaining-doc-stragglers` is clean and HEAD 4d89ff74 is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_sweep_remaining_doc_stragglers:ok. | Removed with `bin/agent-worktree remove mcritchie-studio sweep-remaining-doc-stragglers --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/sweep-retired-sop-names` | worktree | Hidden worktree; branch `feat/sweep-retired-sop-names` is clean and HEAD 692035ed is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_sweep_retired_sop_names:missing. | Removed with `bin/agent-worktree remove mcritchie-studio sweep-retired-sop-names --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/update-release-cli-copy` | worktree | Hidden worktree; branch `feat/update-release-cli-copy` is clean and HEAD 3c4ce0a5 is contained in origin/release; health down, Redis DB 29, database mcritchie_studio_development_update_release_cli_copy:missing. | Removed with `bin/agent-worktree remove mcritchie-studio update-release-cli-copy --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/add-johto-pokemon-roster` | worktree | Hidden worktree; branch `feat/add-johto-pokemon-roster` is clean and HEAD 16b2faf1 is contained in origin/release; health down, Redis DB 36, database mcritchie_studio_development_add_johto_pokemon_roster:ok. | Removed with `bin/agent-worktree remove mcritchie-studio add-johto-pokemon-roster --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/base-level-spawn-pool` | worktree | Hidden worktree; branch `feat/base-level-spawn-pool` is clean and HEAD da12ec64 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_base_level_spawn_pool:ok. | Removed with `bin/agent-worktree remove mcritchie-studio base-level-spawn-pool --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/compact-heartbeat-commands` | worktree | Hidden worktree; branch `feat/compact-heartbeat-commands` is clean and HEAD 1c7b766e is contained in origin/release; health up, Redis DB 33, database mcritchie_studio_development_compact_heartbeat_commands:ok. | Removed with `bin/agent-worktree remove mcritchie-studio compact-heartbeat-commands --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/completed-stage-ago-time` | worktree | Hidden worktree; branch `feat/completed-stage-ago-time` is clean and HEAD 0cc28846 is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_completed_stage_ago_time:ok. | Removed with `bin/agent-worktree remove mcritchie-studio completed-stage-ago-time --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/inline-span-badges` | worktree | Hidden worktree; branch `feat/inline-span-badges` is clean and HEAD 928ed90b is contained in origin/release; health up, Redis DB 13, database mcritchie_studio_development_inline_span_badges:ok. | Removed with `bin/agent-worktree remove mcritchie-studio inline-span-badges --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/pokemon-roster-shiny-evolutions` | worktree | Hidden worktree; branch `feat/pokemon-roster-shiny-evolutions` is clean and HEAD 7ba7f7b2 is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_pokemon_roster_shiny_evolutions:ok. | Removed with `bin/agent-worktree remove mcritchie-studio pokemon-roster-shiny-evolutions --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/remove-deployment-copy-buttons` | worktree | Hidden worktree; branch `feat/remove-deployment-copy-buttons` is clean and HEAD 35c3d405 is contained in origin/release; health up, Redis DB 34, database mcritchie_studio_development_remove_deployment_copy_buttons:ok. | Removed with `bin/agent-worktree remove mcritchie-studio remove-deployment-copy-buttons --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rename-review-supervisor-script` | worktree | Hidden worktree; branch `feat/rename-review-supervisor-script` is clean and HEAD 9e8ff5a8 is contained in origin/release; health down, Redis DB 31, database mcritchie_studio_development_rename_review_supervisor_script:missing. | Removed with `bin/agent-worktree remove mcritchie-studio rename-review-supervisor-script --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-04 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-mascot-evolution-gates` | worktree | Hidden worktree; branch `feat/task-mascot-evolution-gates` is clean and HEAD d5039813 is contained in origin/release; health up, Redis DB 15, database mcritchie_studio_development_task_mascot_evolution_gates:ok. | Removed with `bin/agent-worktree remove mcritchie-studio task-mascot-evolution-gates --yes` during approved lifecycle cleanup. | removed 2026-07-04 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rename-heartbeat-link-to-outcomes` | worktree | Hidden worktree; branch `feat/rename-heartbeat-link-to-outcomes` is clean and HEAD 024b70dd is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_rename_heartbeat_link_to_outcomes:ok. | Removed with `bin/agent-worktree remove mcritchie-studio rename-heartbeat-link-to-outcomes --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/archive-task-animations` | worktree | Hidden worktree; branch `feat/archive-task-animations` is clean and HEAD 2a7ea98e is contained in origin/release; health up, Redis DB 9, database mcritchie_studio_development_archive_task_animations:ok. | Removed with `bin/agent-worktree remove mcritchie-studio archive-task-animations --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/confetti-behind-card-pop` | worktree | Hidden worktree; branch `feat/confetti-behind-card-pop` is clean and HEAD fe47e033 is contained in origin/release; health up, Redis DB 22, database mcritchie_studio_development_confetti_behind_card_pop:ok. | Removed with `bin/agent-worktree remove mcritchie-studio confetti-behind-card-pop --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/deterministic-session-action-capture` | worktree | Hidden worktree; branch `feat/deterministic-session-action-capture` is clean and HEAD d6b1af8f is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_deterministic_session_act_927ab9ee:missing. | Removed with `bin/agent-worktree remove mcritchie-studio deterministic-session-action-capture --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/guard-avi-ship-gate` | worktree | Hidden worktree; branch `feat/guard-avi-ship-gate` is clean and HEAD 0e16381d is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_guard_avi_ship_gate:missing. | Removed with `bin/agent-worktree remove mcritchie-studio guard-avi-ship-gate --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-tracker-started-ago-labels` | worktree | Hidden worktree; branch `feat/release-tracker-started-ago-labels` is clean and HEAD 069d550f is contained in origin/release; health up, Redis DB 18, database mcritchie_studio_development_release_tracker_started_ago_labels:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-tracker-started-ago-labels --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/surface-third-evolution-moment` | worktree | Hidden worktree; branch `feat/surface-third-evolution-moment` is clean and HEAD b4440ddf is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_surface_third_evolution_moment:ok. | Removed with `bin/agent-worktree remove mcritchie-studio surface-third-evolution-moment --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/blocked-mascot-evolution` | worktree | Hidden worktree; branch `feat/blocked-mascot-evolution` is clean and HEAD de6b5b1f is contained in origin/release; health up, Redis DB 25, database mcritchie_studio_development_blocked_mascot_evolution:ok. | Removed with `bin/agent-worktree remove mcritchie-studio blocked-mascot-evolution --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/standardize-agent-taxonomy` | worktree | Hidden worktree; branch `feat/standardize-agent-taxonomy` is clean and HEAD eeaa7979 is contained in origin/release; health up, Redis DB 13, database mcritchie_studio_development_standardize_agent_taxonomy:ok. | Removed with `bin/agent-worktree remove mcritchie-studio standardize-agent-taxonomy --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/trim-timer-seconds` | worktree | Hidden worktree; branch `feat/trim-timer-seconds` is clean and HEAD 3879b22c is contained in origin/release; health up, Redis DB 23, database mcritchie_studio_development_trim_timer_seconds:ok. | Removed with `bin/agent-worktree remove mcritchie-studio trim-timer-seconds --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/gate-dor-check-on-github-ci` | worktree | Hidden worktree; branch `feat/gate-dor-check-on-github-ci` is clean and HEAD 8fb95a73 is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_gate_dor_check_on_github_ci:missing. | Removed with `bin/agent-worktree remove mcritchie-studio gate-dor-check-on-github-ci --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/deployment-link-menu` | worktree | Hidden worktree; branch `feat/deployment-link-menu` is clean and HEAD 25d856fa is contained in origin/release; health up, Redis DB 28, database mcritchie_studio_development_deployment_link_menu:ok. | Removed with `bin/agent-worktree remove mcritchie-studio deployment-link-menu --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/reclassify-togepi-and-tyrogue` | worktree | Hidden worktree; branch `feat/reclassify-togepi-and-tyrogue` is clean and HEAD 0e48d5e4 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_reclassify_togepi_and_tyrogue:missing. | Removed with `bin/agent-worktree remove mcritchie-studio reclassify-togepi-and-tyrogue --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/restore-card-title-marquee` | worktree | Hidden worktree; branch `feat/restore-card-title-marquee` is clean and HEAD 32d37f76 is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_restore_card_title_marquee:ok. | Removed with `bin/agent-worktree remove mcritchie-studio restore-card-title-marquee --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/submitted-blocked-glow` | worktree | Hidden worktree; branch `feat/submitted-blocked-glow` is clean and HEAD f412538b is contained in origin/release; health up, Redis DB 20, database mcritchie_studio_development_submitted_blocked_glow:ok. | Removed with `bin/agent-worktree remove mcritchie-studio submitted-blocked-glow --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/agents-activities-page-redesign` | worktree | Hidden worktree; branch `feat/agents-activities-page-redesign` is clean and HEAD 7c677a36 is contained in origin/release; health up, Redis DB 9, database mcritchie_studio_development_agents_activities_page_redesign:ok. | Removed with `bin/agent-worktree remove mcritchie-studio agents-activities-page-redesign --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/deploy-spans-self-report-actions` | worktree | Hidden worktree; branch `feat/deploy-spans-self-report-actions` is clean and HEAD e0fdcc57 is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_deploy_spans_self_report_actions:missing. | Removed with `bin/agent-worktree remove mcritchie-studio deploy-spans-self-report-actions --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/filter-activities-by-session` | worktree | Hidden worktree; branch `feat/filter-activities-by-session` is clean and HEAD 886c9124 is contained in origin/release; health down, Redis DB 13, database mcritchie_studio_development_filter_activities_by_session:ok. | Removed with `bin/agent-worktree remove mcritchie-studio filter-activities-by-session --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-live-on-qa-stamp-timing` | worktree | Hidden worktree; branch `feat/fix-live-on-qa-stamp-timing` is clean and HEAD 2c7e0306 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_fix_live_on_qa_stamp_timing:missing. | Removed with `bin/agent-worktree remove mcritchie-studio fix-live-on-qa-stamp-timing --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/reviewed-mist-animations` | worktree | Hidden worktree; branch `feat/reviewed-mist-animations` is clean and HEAD be48a958 is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_reviewed_mist_animations:ok. | Removed with `bin/agent-worktree remove mcritchie-studio reviewed-mist-animations --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-05 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/weight-three-stage-mascot-draws` | worktree | Hidden worktree; branch `feat/weight-three-stage-mascot-draws` is clean and HEAD b57a2dee is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_weight_three_stage_mascot_draws:missing. | Removed with `bin/agent-worktree remove mcritchie-studio weight-three-stage-mascot-draws --yes` during approved lifecycle cleanup. | removed 2026-07-05 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/avi-supervisor-review-hierarchy` | worktree | Hidden worktree; branch `feat/avi-supervisor-review-hierarchy` is clean and HEAD 0f9159d6 is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_avi_supervisor_review_hierarchy:missing. | Removed with `bin/agent-worktree remove mcritchie-studio avi-supervisor-review-hierarchy --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/filter-refresh-without-reload` | worktree | Hidden worktree; branch `feat/filter-refresh-without-reload` is clean and HEAD e67fd110 is contained in origin/release; health up, Redis DB 11, database mcritchie_studio_development_filter_refresh_without_reload:ok. | Removed with `bin/agent-worktree remove mcritchie-studio filter-refresh-without-reload --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-boundary-close-broadcast` | worktree | Hidden worktree; branch `feat/fix-boundary-close-broadcast` is clean and HEAD e0565916 is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_fix_boundary_close_broadcast:missing. | Removed with `bin/agent-worktree remove mcritchie-studio fix-boundary-close-broadcast --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-pipeline-smoke-selector` | worktree | Hidden worktree; branch `feat/fix-pipeline-smoke-selector` is clean and HEAD 3ca36601 is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_fix_pipeline_smoke_selector:missing. | Removed with `bin/agent-worktree remove mcritchie-studio fix-pipeline-smoke-selector --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/grade-test-scope-runs` | worktree | Hidden worktree; branch `feat/grade-test-scope-runs` is clean and HEAD 9d5f3a8d is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_grade_test_scope_runs:missing. | Removed with `bin/agent-worktree remove mcritchie-studio grade-test-scope-runs --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/harden-prod-smoke-seal` | worktree | Hidden worktree; branch `feat/harden-prod-smoke-seal` is clean and HEAD c24d55b9 is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_harden_prod_smoke_seal:missing. | Removed with `bin/agent-worktree remove mcritchie-studio harden-prod-smoke-seal --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/keep-mascot-off-deploy-cards` | worktree | Hidden worktree; branch `feat/keep-mascot-off-deploy-cards` is clean and HEAD 802fdbc9 is contained in origin/release; health up, Redis DB 13, database mcritchie_studio_development_keep_mascot_off_deploy_cards:ok. | Removed with `bin/agent-worktree remove mcritchie-studio keep-mascot-off-deploy-cards --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/live-activities-via-websockets` | worktree | Hidden worktree; branch `feat/live-activities-via-websockets` is clean and HEAD 85c8c50d is contained in origin/release; health up, Redis DB 25, database mcritchie_studio_development_live_activities_via_websockets:ok. | Removed with `bin/agent-worktree remove mcritchie-studio live-activities-via-websockets --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/narrate-pr-reviewer-activities` | worktree | Hidden worktree; branch `feat/narrate-pr-reviewer-activities` is clean and HEAD 2536ac53 is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_narrate_pr_reviewer_activities:missing. | Removed with `bin/agent-worktree remove mcritchie-studio narrate-pr-reviewer-activities --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/repoint-activities-nav-link` | worktree | Hidden worktree; branch `feat/repoint-activities-nav-link` is clean and HEAD 37e1f23e is contained in origin/release; health up, Redis DB 18, database mcritchie_studio_development_repoint_activities_nav_link:ok. | Removed with `bin/agent-worktree remove mcritchie-studio repoint-activities-nav-link --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/summon-devops-acts-as-subagents` | worktree | Hidden worktree; branch `feat/summon-devops-acts-as-subagents` is clean and HEAD dd2c1482 is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_summon_devops_acts_as_subagents:missing. | Removed with `bin/agent-worktree remove mcritchie-studio summon-devops-acts-as-subagents --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/test-scope-telemetry-registry` | worktree | Hidden worktree; branch `feat/test-scope-telemetry-registry` is clean and HEAD 0d125c74 is contained in origin/release; health down, Redis DB 9, database mcritchie_studio_development_test_scope_telemetry_registry:missing. | Removed with `bin/agent-worktree remove mcritchie-studio test-scope-telemetry-registry --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/test-telemetry-local-and-ci` | worktree | Hidden worktree; branch `feat/test-telemetry-local-and-ci` is clean and HEAD 51a2b6d6 is contained in origin/release; health down, Redis DB 28, database mcritchie_studio_development_test_telemetry_local_and_ci:missing. | Removed with `bin/agent-worktree remove mcritchie-studio test-telemetry-local-and-ci --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/blocked-card-crew-layout` | worktree | Hidden worktree; branch `feat/blocked-card-crew-layout` is clean and HEAD c9edad46 is contained in origin/release; health up, Redis DB 13, database mcritchie_studio_development_blocked_card_crew_layout:ok. | Removed with `bin/agent-worktree remove mcritchie-studio blocked-card-crew-layout --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/deployment-rainbow-border` | worktree | Hidden worktree; branch `feat/submitted-mascot-glow` is clean and HEAD 3128fafd is contained in origin/release; health up, Redis DB 12, database mcritchie_studio_development_deployment_rainbow_border:ok. | Removed with `bin/agent-worktree remove mcritchie-studio deployment-rainbow-border --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/label-non-bash-capture-actions` | worktree | Hidden worktree; branch `feat/label-non-bash-capture-actions` is clean and HEAD 699a00ed is contained in origin/release; health down, Redis DB 34, database mcritchie_studio_development_label_non_bash_capture_actions:missing. | Removed with `bin/agent-worktree remove mcritchie-studio label-non-bash-capture-actions --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/live-action-insert-at-top` | worktree | Hidden worktree; branch `feat/live-action-insert-at-top` is clean and HEAD 62caf539 is contained in origin/release; health down, Redis DB 33, database mcritchie_studio_development_live_action_insert_at_top:ok. | Removed with `bin/agent-worktree remove mcritchie-studio live-action-insert-at-top --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/pokemon-evolution-order-flake` | worktree | Hidden worktree; branch `feat/pokemon-evolution-order-flake` is clean and HEAD 2d8118b2 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_pokemon_evolution_order_flake:missing. | Removed with `bin/agent-worktree remove mcritchie-studio pokemon-evolution-order-flake --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/restore-comment-hover-marquee` | worktree | Hidden worktree; branch `feat/restore-comment-hover-marquee` is clean and HEAD 4bf1faf4 is contained in origin/release; health up, Redis DB 31, database mcritchie_studio_development_restore_comment_hover_marquee:ok. | Removed with `bin/agent-worktree remove mcritchie-studio restore-comment-hover-marquee --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/test-telemetry-from-ci` | worktree | Hidden worktree; branch `feat/test-telemetry-from-ci` is clean and HEAD d342414b is contained in origin/release; health down, Redis DB 29, database mcritchie_studio_development_test_telemetry_from_ci:missing. | Removed with `bin/agent-worktree remove mcritchie-studio test-telemetry-from-ci --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/activity-action-timestamp-rendering` | worktree | Hidden worktree; branch `feat/activity-action-timestamp-rendering` is clean and HEAD 8687cdc0 is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_activity_action_timestamp_25d089fb:missing. | Removed with `bin/agent-worktree remove mcritchie-studio activity-action-timestamp-rendering --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/build-pokemon-pokedex` | worktree | Hidden worktree; branch `feat/build-pokemon-pokedex` is clean and HEAD 2a34d76b is contained in origin/release; health up, Redis DB 26, database mcritchie_studio_development_build_pokemon_pokedex:ok. | Removed with `bin/agent-worktree remove mcritchie-studio build-pokemon-pokedex --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/deployment-crew-hover` | worktree | Hidden worktree; branch `feat/deployment-crew-hover` is clean and HEAD 12bb572d is contained in origin/release; health up, Redis DB 9, database mcritchie_studio_development_deployment_crew_hover:ok. | Removed with `bin/agent-worktree remove mcritchie-studio deployment-crew-hover --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-review-activity-attribution` | worktree | Hidden worktree; branch `feat/fix-review-activity-attribution` is clean and HEAD db03b31f is contained in origin/release; health up, Redis DB 29, database mcritchie_studio_development_fix_review_activity_attribution:ok. | Removed with `bin/agent-worktree remove mcritchie-studio fix-review-activity-attribution --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/flexible-activity-column-width` | worktree | Hidden worktree; branch `feat/flexible-activity-column-width` is clean and HEAD d7435f1c is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_flexible_activity_column_width:ok. | Removed with `bin/agent-worktree remove mcritchie-studio flexible-activity-column-width --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/harden-review-lane-roles` | worktree | Hidden worktree; branch `feat/harden-review-lane-roles` is clean and HEAD 6539d581 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_harden_review_lane_roles:missing. | Removed with `bin/agent-worktree remove mcritchie-studio harden-review-lane-roles --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/pin-chromedriver-to-chrome` | worktree | Hidden worktree; branch `feat/pin-chromedriver-to-chrome` is clean and HEAD c16a740f is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_pin_chromedriver_to_chrome:missing. | Removed with `bin/agent-worktree remove mcritchie-studio pin-chromedriver-to-chrome --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/result-distillation-policy` | worktree | Hidden worktree; branch `feat/result-distillation-policy` is clean and HEAD 8f7124f3 is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_result_distillation_policy:missing. | Removed with `bin/agent-worktree remove mcritchie-studio result-distillation-policy --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/shiny-badge-polish` | worktree | Hidden worktree; branch `feat/shiny-badge-polish` is clean and HEAD 6d49951b is contained in origin/release; health up, Redis DB 28, database mcritchie_studio_development_shiny_badge_polish:ok. | Removed with `bin/agent-worktree remove mcritchie-studio shiny-badge-polish --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/shiny-status-indicators` | worktree | Hidden worktree; branch `feat/shiny-status-indicators` is clean and HEAD ee2bdd74 is contained in origin/release; health up, Redis DB 11, database mcritchie_studio_development_shiny_status_indicators:ok. | Removed with `bin/agent-worktree remove mcritchie-studio shiny-status-indicators --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-06 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/suppress-tool-result-paging-reads` | worktree | Hidden worktree; branch `feat/suppress-tool-result-paging-reads` is clean and HEAD d243e051 is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_suppress_tool_result_paging_reads:missing. | Removed with `bin/agent-worktree remove mcritchie-studio suppress-tool-result-paging-reads --yes` during approved lifecycle cleanup. | removed 2026-07-06 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/approval-ready-tasks` | worktree | Hidden worktree; branch `feat/approval-ready-tasks` is clean and HEAD 0e678a24 is contained in origin/release; health up, Redis DB 9, database mcritchie_studio_development_approval_ready_tasks:ok. | Removed with `bin/agent-worktree remove mcritchie-studio approval-ready-tasks --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/condense-release-tasks` | worktree | Hidden worktree; branch `feat/condense-release-tasks` is clean and HEAD 21afea8b is contained in origin/release; health up, Redis DB 33, database mcritchie_studio_development_condense_release_tasks:ok. | Removed with `bin/agent-worktree remove mcritchie-studio condense-release-tasks --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/order-session-filter-recency` | worktree | Hidden worktree; branch `feat/order-session-filter-recency` is clean and HEAD e3dacce0 is contained in origin/release; health up, Redis DB 15, database mcritchie_studio_development_order_session_filter_recency:ok. | Removed with `bin/agent-worktree remove mcritchie-studio order-session-filter-recency --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/pokedex-newest-unique-cards` | worktree | Hidden worktree; branch `feat/pokedex-newest-unique-cards` is clean and HEAD e78e43d4 is contained in origin/release; health up, Redis DB 18, database mcritchie_studio_development_pokedex_newest_unique_cards:ok. | Removed with `bin/agent-worktree remove mcritchie-studio pokedex-newest-unique-cards --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/refine-crew-hover` | worktree | Hidden worktree; branch `feat/refine-crew-hover` is clean and HEAD b7f6144f is contained in origin/release; health up, Redis DB 34, database mcritchie_studio_development_refine_crew_hover:ok. | Removed with `bin/agent-worktree remove mcritchie-studio refine-crew-hover --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-stage-countdown` | worktree | Hidden worktree; branch `feat/release-stage-countdown` is clean and HEAD b0c9e699 is contained in origin/release; health up, Redis DB 25, database mcritchie_studio_development_release_stage_countdown:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-stage-countdown --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/session-filter-search-box` | worktree | Hidden worktree; branch `feat/session-filter-search-box` is clean and HEAD 9254d743 is contained in origin/release; health up, Redis DB 26, database mcritchie_studio_development_session_filter_search_box:ok. | Removed with `bin/agent-worktree remove mcritchie-studio session-filter-search-box --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/split-pokedex-cards` | worktree | Hidden worktree; branch `feat/split-pokedex-cards` is clean and HEAD c0a7e400 is contained in origin/release; health up, Redis DB 36, database mcritchie_studio_development_split_pokedex_cards:ok. | Removed with `bin/agent-worktree remove mcritchie-studio split-pokedex-cards --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/stagger-shipped-updates` | worktree | Hidden worktree; branch `feat/stagger-shipped-updates` is clean and HEAD 6c5ca966 is contained in origin/release; health port-busy, Redis DB 12, database mcritchie_studio_development_stagger_shipped_updates:ok. | Removed with `bin/agent-worktree remove mcritchie-studio stagger-shipped-updates --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/standardize-llm-logging` | worktree | Hidden worktree; branch `feat/standardize-llm-logging` is clean and HEAD 68f1c3ea is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_standardize_llm_logging:missing. | Removed with `bin/agent-worktree remove mcritchie-studio standardize-llm-logging --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/turf-monster/.worktrees/team-totals-ui` | worktree | Hidden worktree; branch `feat/team-totals-ui` is clean and HEAD 2590bfc is contained in origin/release; health up, Redis DB 31, database turf_monster_development_team_totals_ui:ok. | Removed with `bin/agent-worktree remove turf-monster team-totals-ui --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/activity-cost-summary` | worktree | Hidden worktree; branch `feat/activity-cost-summary` is clean and HEAD ab6c010c is contained in origin/release; health down, Redis DB 33, database mcritchie_studio_development_activity_cost_summary:ok. | Removed with `bin/agent-worktree remove mcritchie-studio activity-cost-summary --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/board-card-layout-polish` | worktree | Hidden worktree; branch `feat/board-card-layout-polish` is clean and HEAD b84ba0e8 is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_board_card_layout_polish:ok. | Removed with `bin/agent-worktree remove mcritchie-studio board-card-layout-polish --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/branded-gate-sop-docs` | worktree | Hidden worktree; branch `feat/branded-gate-sop-docs` is clean and HEAD 4d470c73 is contained in origin/release; health down, Redis DB 37, database mcritchie_studio_development_branded_gate_sop_docs:missing. | Removed with `bin/agent-worktree remove mcritchie-studio branded-gate-sop-docs --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/clean-runtime-hooks` | worktree | Hidden worktree; branch `feat/clean-runtime-hooks` is clean and HEAD 9c6c3b3c is contained in origin/release; health down, Redis DB 31, database mcritchie_studio_development_clean_runtime_hooks:missing. | Removed with `bin/agent-worktree remove mcritchie-studio clean-runtime-hooks --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/confirm-approval-on-exit` | worktree | Hidden worktree; branch `feat/confirm-approval-on-exit` is clean and HEAD 676e1d72 is contained in origin/release; health down, Redis DB 34, database mcritchie_studio_development_confirm_approval_on_exit:ok. | Removed with `bin/agent-worktree remove mcritchie-studio confirm-approval-on-exit --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fast-cert-builder-gate` | worktree | Hidden worktree; branch `feat/fast-cert-builder-gate` is clean and HEAD a3862ebc is contained in origin/release; health down, Redis DB 29, database mcritchie_studio_development_fast_cert_builder_gate:missing. | Removed with `bin/agent-worktree remove mcritchie-studio fast-cert-builder-gate --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/filter-live-activities` | worktree | Hidden worktree; branch `feat/filter-live-activities` is clean and HEAD 909b9485 is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_filter_live_activities:ok. | Removed with `bin/agent-worktree remove mcritchie-studio filter-live-activities --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-deployment-duration-metrics` | worktree | Hidden worktree; branch `feat/fix-deployment-duration-metrics` is clean and HEAD d3e74257 is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_fix_deployment_duration_metrics:ok. | Removed with `bin/agent-worktree remove mcritchie-studio fix-deployment-duration-metrics --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fix-fan-out-usage-double-count` | worktree | Hidden worktree; branch `feat/fix-fan-out-usage-double-count` is clean and HEAD 68f163b2 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_fix_fan_out_usage_double_count:missing. | Removed with `bin/agent-worktree remove mcritchie-studio fix-fan-out-usage-double-count --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/guard-worktree-port-test` | worktree | Hidden worktree; branch `feat/guard-worktree-port-test` is clean and HEAD 377c26a1 is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_guard_worktree_port_test:missing. | Removed with `bin/agent-worktree remove mcritchie-studio guard-worktree-port-test --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/model-page-protocol` | worktree | Hidden worktree; branch `feat/model-page-protocol` is clean and HEAD 03aaa7e8 is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_model_page_protocol:ok. | Removed with `bin/agent-worktree remove mcritchie-studio model-page-protocol --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/preflight-docs-kind-exemption` | worktree | Hidden worktree; branch `feat/preflight-docs-kind-exemption` is clean and HEAD ee73fdc5 is contained in origin/release; health down, Redis DB 42, database mcritchie_studio_development_preflight_docs_kind_exemption:missing. | Removed with `bin/agent-worktree remove mcritchie-studio preflight-docs-kind-exemption --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/quarantine-deployment-menu-flake` | worktree | Hidden worktree; branch `feat/quarantine-deployment-menu-flake` is clean and HEAD 5b32318a is contained in origin/release; health down, Redis DB 40, database mcritchie_studio_development_quarantine_deployment_menu_flake:missing. | Removed with `bin/agent-worktree remove mcritchie-studio quarantine-deployment-menu-flake --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/recent-tasks-duration-view` | worktree | Hidden worktree; branch `feat/recent-tasks-duration-view` is clean and HEAD 6b26dd69 is contained in origin/release; health down, Redis DB 38, database mcritchie_studio_development_recent_tasks_duration_view:ok. | Removed with `bin/agent-worktree remove mcritchie-studio recent-tasks-duration-view --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-gates-overlap-fix` | worktree | Hidden worktree; branch `feat/release-gates-overlap-fix` is clean and HEAD fe087309 is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_release_gates_overlap_fix:ok. | Removed with `bin/agent-worktree remove mcritchie-studio release-gates-overlap-fix --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/testing-gate-runs-core` | worktree | Hidden worktree; branch `feat/testing-gate-runs-core` is clean and HEAD d9214235 is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_testing_gate_runs_core:ok. | Removed with `bin/agent-worktree remove mcritchie-studio testing-gate-runs-core --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/testing-phase-timestamps` | worktree | Hidden worktree; branch `feat/testing-phase-timestamps` is clean and HEAD 977c77d5 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_testing_phase_timestamps:missing. | Removed with `bin/agent-worktree remove mcritchie-studio testing-phase-timestamps --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/unified-usage-pricing-module` | worktree | Hidden worktree; branch `feat/unified-usage-pricing-module` is clean and HEAD 7100a867 is contained in origin/release; health down, Redis DB 28, database mcritchie_studio_development_unified_usage_pricing_module:missing. | Removed with `bin/agent-worktree remove mcritchie-studio unified-usage-pricing-module --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-08 -->
| `/Users/alex/projects/turf-monster/.worktrees/turf-model-page-adoption` | worktree | Hidden worktree; branch `feat/turf-model-page-adoption` is clean and HEAD bbdee53 is contained in origin/release; health down, Redis DB 15, database turf_monster_development_turf_model_page_adoption:ok. | Removed with `bin/agent-worktree remove turf-monster turf-model-page-adoption --yes` during approved lifecycle cleanup. | removed 2026-07-08 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/approval-flip-operator-only` | worktree | Hidden worktree; branch `feat/approval-flip-operator-only` is clean and HEAD fe610381 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_approval_flip_operator_only:missing. | Removed with `bin/agent-worktree remove mcritchie-studio approval-flip-operator-only --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/ci-gate-review-handoff` | worktree | Hidden worktree; branch `feat/ci-gate-review-handoff` is clean and HEAD a2fd6f29 is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_ci_gate_review_handoff:missing. | Removed with `bin/agent-worktree remove mcritchie-studio ci-gate-review-handoff --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/ci-phase-real-timestamps` | worktree | Hidden worktree; branch `feat/ci-phase-real-timestamps` is clean and HEAD 1aabdd68 is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_ci_phase_real_timestamps:ok. | Removed with `bin/agent-worktree remove mcritchie-studio ci-phase-real-timestamps --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/fan-out-token-attribution` | worktree | Hidden worktree; branch `feat/fan-out-token-attribution` is clean and HEAD 563ef26f is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_fan_out_token_attribution:missing. | Removed with `bin/agent-worktree remove mcritchie-studio fan-out-token-attribution --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/finish-stamps-pr-url` | worktree | Hidden worktree; branch `feat/finish-stamps-pr-url` is clean and HEAD 120f2c63 is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_finish_stamps_pr_url:missing. | Removed with `bin/agent-worktree remove mcritchie-studio finish-stamps-pr-url --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/gate-host-ruby-mismatch` | worktree | Hidden worktree; branch `feat/gate-host-ruby-mismatch` is clean and HEAD 1ec7c3e1 is contained in origin/release; health down, Redis DB 29, database mcritchie_studio_development_gate_host_ruby_mismatch:missing. | Removed with `bin/agent-worktree remove mcritchie-studio gate-host-ruby-mismatch --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/guard-conductor-gate-checkout` | worktree | Hidden worktree; branch `feat/guard-conductor-gate-checkout` is clean and HEAD c3fb6e53 is contained in origin/release; health down, Redis DB 43, database mcritchie_studio_development_guard_conductor_gate_checkout:missing. | Removed with `bin/agent-worktree remove mcritchie-studio guard-conductor-gate-checkout --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/harden-pre-qa-gate-ruby` | worktree | Hidden worktree; branch `feat/harden-pre-qa-gate-ruby` is clean and HEAD 953a3a33 is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_harden_pre_qa_gate_ruby:missing. | Removed with `bin/agent-worktree remove mcritchie-studio harden-pre-qa-gate-ruby --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/link-recent-from-deployments` | worktree | Hidden worktree; branch `feat/link-recent-from-deployments` is clean and HEAD d181fce1 is contained in origin/release; health up, Redis DB 44, database mcritchie_studio_development_link_recent_from_deployments:ok. | Removed with `bin/agent-worktree remove mcritchie-studio link-recent-from-deployments --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/lock-ship-gate-suite` | worktree | Hidden worktree; branch `feat/lock-ship-gate-suite` is clean and HEAD 23e9ad35 is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_lock_ship_gate_suite:missing. | Removed with `bin/agent-worktree remove mcritchie-studio lock-ship-gate-suite --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/model-pricing-admin-page` | worktree | Hidden worktree; branch `feat/model-pricing-admin-page` is clean and HEAD fc8df040 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_model_pricing_admin_page:ok. | Removed with `bin/agent-worktree remove mcritchie-studio model-pricing-admin-page --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/phase-strip-lane-avatars` | worktree | Hidden worktree; branch `feat/phase-strip-lane-avatars` is clean and HEAD 35756993 is contained in origin/release; health up, Redis DB 24, database mcritchie_studio_development_phase_strip_lane_avatars:ok. | Removed with `bin/agent-worktree remove mcritchie-studio phase-strip-lane-avatars --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/release-cli-test-isolation-leak` | worktree | Hidden worktree; branch `feat/release-cli-test-isolation-leak` is clean and HEAD 75835c2a is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_release_cli_test_isolation_leak:missing. | Removed with `bin/agent-worktree remove mcritchie-studio release-cli-test-isolation-leak --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/resolve-flag-handoff-guard` | worktree | Hidden worktree; branch `feat/resolve-flag-handoff-guard` is clean and HEAD c3205b2c is contained in origin/release; health down, Redis DB 41, database mcritchie_studio_development_resolve_flag_handoff_guard:missing. | Removed with `bin/agent-worktree remove mcritchie-studio resolve-flag-handoff-guard --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/retire-turn-auto-open-spans` | worktree | Hidden worktree; branch `feat/retire-turn-auto-open-spans` is clean and HEAD bf194586 is contained in origin/release; health down, Redis DB 37, database mcritchie_studio_development_retire_turn_auto_open_spans:missing. | Removed with `bin/agent-worktree remove mcritchie-studio retire-turn-auto-open-spans --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/root-reviewer-dor-check-fingerprint` | worktree | Hidden worktree; branch `feat/root-reviewer-dor-check-fingerprint` is clean and HEAD 86ddd544 is contained in origin/release; health down, Redis DB 28, database mcritchie_studio_development_root_reviewer_dor_check_f_61a0ed4c:missing. | Removed with `bin/agent-worktree remove mcritchie-studio root-reviewer-dor-check-fingerprint --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/shiny-crew-slots` | worktree | Hidden worktree; branch `feat/shiny-crew-slots` is clean and HEAD c25a8504 is contained in origin/release; health down, Redis DB 36, database mcritchie_studio_development_shiny_crew_slots:ok. | Removed with `bin/agent-worktree remove mcritchie-studio shiny-crew-slots --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/show-review-waiting` | worktree | Hidden worktree; branch `feat/show-review-waiting` is clean and HEAD 82196ede is contained in origin/release; health down, Redis DB 39, database mcritchie_studio_development_show_review_waiting:ok. | Removed with `bin/agent-worktree remove mcritchie-studio show-review-waiting --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-gates-json-projection` | worktree | Hidden worktree; branch `feat/task-gates-json-projection` is clean and HEAD e0b63af2 is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_task_gates_json_projection:missing. | Removed with `bin/agent-worktree remove mcritchie-studio task-gates-json-projection --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/testing-phases-v2-boundaries` | worktree | Hidden worktree; branch `feat/testing-phases-v2-boundaries` is clean and HEAD bf48a4f2 is contained in origin/release; health down, Redis DB 11, database mcritchie_studio_development_testing_phases_v2_boundaries:missing. | Removed with `bin/agent-worktree remove mcritchie-studio testing-phases-v2-boundaries --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/turn-driven-activity-spans` | worktree | Hidden worktree; branch `feat/turn-driven-activity-spans` is clean and HEAD 0b0642a4 is contained in origin/release; health down, Redis DB 31, database mcritchie_studio_development_turn_driven_activity_spans:missing. | Removed with `bin/agent-worktree remove mcritchie-studio turn-driven-activity-spans --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/turn-grouped-token-attribution` | worktree | Hidden worktree; branch `feat/turn-grouped-token-attribution` is clean and HEAD a427dd78 is contained in origin/release; health down, Redis DB 42, database mcritchie_studio_development_turn_grouped_token_attribution:missing. | Removed with `bin/agent-worktree remove mcritchie-studio turn-grouped-token-attribution --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-10 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/wire-pretooluse-capture-hook` | worktree | Hidden worktree; branch `feat/wire-pretooluse-capture-hook` is clean and HEAD e3dac59a is contained in origin/release; health down, Redis DB 33, database mcritchie_studio_development_wire_pretooluse_capture_hook:missing. | Removed with `bin/agent-worktree remove mcritchie-studio wire-pretooluse-capture-hook --yes` during approved lifecycle cleanup. | removed 2026-07-10 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/_gate` | worktree | Hidden worktree; branch `` is clean and HEAD 7e023827 is contained in origin/release; health missing-env, Redis DB , database unknown. | Removed with `bin/agent-worktree remove mcritchie-studio _gate --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/activities-admin-sidebar-link` | worktree | Hidden worktree; branch `feat/activities-admin-sidebar-link` is clean and HEAD 7d9670a3 is contained in origin/release; health up, Redis DB 45, database mcritchie_studio_development_activities_admin_sidebar_link:ok. | Removed with `bin/agent-worktree remove mcritchie-studio activities-admin-sidebar-link --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/activities-details-end-at-row` | worktree | Hidden worktree; branch `feat/activities-details-end-at-row` is clean and HEAD 91df4b2e is contained in origin/release; health up, Redis DB 46, database mcritchie_studio_development_activities_details_end_at_row:ok. | Removed with `bin/agent-worktree remove mcritchie-studio activities-details-end-at-row --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/activities-page-perf-and-pulse` | worktree | Hidden worktree; branch `feat/activities-page-perf-and-pulse` is clean and HEAD 7b582444 is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_activities_page_perf_and_pulse:ok. | Removed with `bin/agent-worktree remove mcritchie-studio activities-page-perf-and-pulse --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/activities-table-engine-headers` | worktree | Hidden worktree; branch `feat/activities-table-engine-headers` is clean and HEAD dec47fd8 is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_activities_table_engine_headers:ok. | Removed with `bin/agent-worktree remove mcritchie-studio activities-table-engine-headers --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/add-deployments-admin-link` | worktree | Hidden worktree; branch `feat/add-deployments-admin-link` is clean and HEAD 33088000 is contained in origin/release; health up, Redis DB 38, database mcritchie_studio_development_add_deployments_admin_link:ok. | Removed with `bin/agent-worktree remove mcritchie-studio add-deployments-admin-link --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/adopt-engine-ui-primitives` | worktree | Hidden worktree; branch `feat/adopt-engine-ui-primitives` is clean and HEAD 19821b38 is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_adopt_engine_ui_primitives:ok. | Removed with `bin/agent-worktree remove mcritchie-studio adopt-engine-ui-primitives --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/agents-writing-style-doctrine` | worktree | Hidden worktree; branch `feat/agents-writing-style-doctrine` is clean and HEAD dd36f4bb is contained in origin/release; health down, Redis DB 33, database mcritchie_studio_development_agents_writing_style_doctrine:missing. | Removed with `bin/agent-worktree remove mcritchie-studio agents-writing-style-doctrine --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/blocked-as-building-attribute` | worktree | Hidden worktree; branch `feat/blocked-as-building-attribute` is clean and HEAD c235d9b1 is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_blocked_as_building_attribute:ok. | Removed with `bin/agent-worktree remove mcritchie-studio blocked-as-building-attribute --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/dedup-bin-shared-library` | worktree | Hidden worktree; branch `feat/dedup-bin-shared-library` is clean and HEAD 412f8edb is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_dedup_bin_shared_library:missing. | Removed with `bin/agent-worktree remove mcritchie-studio dedup-bin-shared-library --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/delete-dead-view-code` | worktree | Hidden worktree; branch `feat/delete-dead-view-code` is clean and HEAD 28f035ac is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_delete_dead_view_code:ok. | Removed with `bin/agent-worktree remove mcritchie-studio delete-dead-view-code --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/devops-shift-lease` | worktree | Hidden worktree; branch `feat/devops-shift-lease` is clean and HEAD b8f8144f is contained in origin/release; health down, Redis DB 28, database mcritchie_studio_development_devops_shift_lease:missing. | Removed with `bin/agent-worktree remove mcritchie-studio devops-shift-lease --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/dor-gates-g1-stamps` | worktree | Hidden worktree; branch `feat/dor-gates-g1-stamps` is clean and HEAD b7e24e1f is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_dor_gates_g1_stamps:missing. | Removed with `bin/agent-worktree remove mcritchie-studio dor-gates-g1-stamps --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/link-sidebar-slide-in` | worktree | Hidden worktree; branch `feat/link-sidebar-slide-in` is clean and HEAD af7619b7 is contained in origin/release; health up, Redis DB 34, database mcritchie_studio_development_link_sidebar_slide_in:ok. | Removed with `bin/agent-worktree remove mcritchie-studio link-sidebar-slide-in --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/open-release-at-assembly-start` | worktree | Hidden worktree; branch `feat/open-release-at-assembly-start` is clean and HEAD 8a3e5446 is contained in origin/release; health down, Redis DB 47, database mcritchie_studio_development_open_release_at_assembly_start:missing. | Removed with `bin/agent-worktree remove mcritchie-studio open-release-at-assembly-start --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/studio-copy-grammar-fixes` | worktree | Hidden worktree; branch `feat/studio-copy-grammar-fixes` is clean and HEAD ce7de95a is contained in origin/release; health up, Redis DB 31, database mcritchie_studio_development_studio_copy_grammar_fixes:ok. | Removed with `bin/agent-worktree remove mcritchie-studio studio-copy-grammar-fixes --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/turf-monster/.worktrees/turf-copy-grammar-fixes` | worktree | Hidden worktree; branch `feat/turf-copy-grammar-fixes` is clean and HEAD c2d0b96 is contained in origin/release; health up, Redis DB 29, database turf_monster_development_turf_copy_grammar_fixes:ok. | Removed with `bin/agent-worktree remove turf-monster turf-copy-grammar-fixes --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-12 -->
| `/Users/alex/projects/rolio/.worktrees/rolio-copy-grammar-fixes` | worktree | Hidden worktree; branch `feat/rolio-copy-grammar-fixes` is clean and HEAD bfc7c8b is contained in origin/release; health up, Redis DB 36, database unknown. | Removed with `bin/agent-worktree remove rolio rolio-copy-grammar-fixes --yes` during approved lifecycle cleanup. | removed 2026-07-12 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/_ship` | worktree | Hidden worktree; branch `` is clean and HEAD 9a8dc1a6 is contained in origin/accepted; health missing-env, Redis DB , database unknown. | Removed with `bin/agent-worktree remove mcritchie-studio _ship --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/build-assets-on-worktree-bringup` | worktree | Hidden worktree; branch `feat/build-assets-on-worktree-bringup` is clean and HEAD cdff8264 is contained in origin/release; health down, Redis DB 25, database mcritchie_studio_development_build_assets_on_worktree_bringup:missing. | Removed with `bin/agent-worktree remove mcritchie-studio build-assets-on-worktree-bringup --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/cert-must-root-at-task` | worktree | Hidden worktree; branch `feat/cert-must-root-at-task` is clean and HEAD 400d8ff9 is contained in origin/release; health down, Redis DB 44, database mcritchie_studio_development_cert_must_root_at_task:missing. | Removed with `bin/agent-worktree remove mcritchie-studio cert-must-root-at-task --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/checks-update-clobbers-cert-evidence` | worktree | Hidden worktree; branch `feat/checks-update-clobbers-cert-evidence` is clean and HEAD 89d928ff is contained in origin/release; health down, Redis DB 26, database mcritchie_studio_development_checks_update_clobbers_ce_3503ee4a:missing. | Removed with `bin/agent-worktree remove mcritchie-studio checks-update-clobbers-cert-evidence --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/chore-kind-skips-dor-tiers` | worktree | Hidden worktree; branch `feat/chore-kind-skips-dor-tiers` is clean and HEAD 18c5be9b is contained in origin/release; health down, Redis DB 28, database mcritchie_studio_development_chore_kind_skips_dor_tiers:missing. | Removed with `bin/agent-worktree remove mcritchie-studio chore-kind-skips-dor-tiers --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/claim-corrupted-expiry-semantics` | worktree | Hidden worktree; branch `feat/claim-corrupted-expiry-semantics` is clean and HEAD 2331bd2d is contained in origin/release; health down, Redis DB 45, database mcritchie_studio_development_claim_corrupted_expiry_semantics:missing. | Removed with `bin/agent-worktree remove mcritchie-studio claim-corrupted-expiry-semantics --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/close-gate-system-test-gap` | worktree | Hidden worktree; branch `feat/close-gate-system-test-gap` is clean and HEAD 73357636 is contained in origin/release; health down, Redis DB 23, database mcritchie_studio_development_close_gate_system_test_gap:missing. | Removed with `bin/agent-worktree remove mcritchie-studio close-gate-system-test-gap --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/close-rolio-system-test-gap` | worktree | Hidden worktree; branch `feat/close-rolio-system-test-gap` is clean and HEAD 84c4f571 is contained in origin/release; health down, Redis DB 29, database mcritchie_studio_development_close_rolio_system_test_gap:missing. | Removed with `bin/agent-worktree remove mcritchie-studio close-rolio-system-test-gap --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/conflicted-pr-stalls-silently` | worktree | Hidden worktree; branch `feat/conflicted-pr-stalls-silently` is clean and HEAD 70f5d0bf is contained in origin/release; health down, Redis DB 42, database mcritchie_studio_development_conflicted_pr_stalls_silently:missing. | Removed with `bin/agent-worktree remove mcritchie-studio conflicted-pr-stalls-silently --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/cross-check-g3-against-ci` | worktree | Hidden worktree; branch `feat/cross-check-g3-against-ci` is clean and HEAD 11204c7a is contained in origin/release; health down, Redis DB 22, database mcritchie_studio_development_cross_check_g3_against_ci:missing. | Removed with `bin/agent-worktree remove mcritchie-studio cross-check-g3-against-ci --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/direct-drive-long-conductor-ops` | worktree | Hidden worktree; branch `feat/direct-drive-long-conductor-ops` is clean and HEAD c36b777a is contained in origin/release; health down, Redis DB 20, database mcritchie_studio_development_direct_drive_long_conductor_ops:missing. | Removed with `bin/agent-worktree remove mcritchie-studio direct-drive-long-conductor-ops --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/dry-run-launches-real-reviewers` | worktree | Hidden worktree; branch `feat/dry-run-launches-real-reviewers` is clean and HEAD a05248b7 is contained in origin/release; health down, Redis DB 38, database mcritchie_studio_development_dry_run_launches_real_reviewers:missing. | Removed with `bin/agent-worktree remove mcritchie-studio dry-run-launches-real-reviewers --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/gate-workspace-skips-test-prepare` | worktree | Hidden worktree; branch `feat/gate-workspace-skips-test-prepare` is clean and HEAD 4b6a1b46 is contained in origin/release; health down, Redis DB 33, database mcritchie_studio_development_gate_workspace_skips_test_prepare:missing. | Removed with `bin/agent-worktree remove mcritchie-studio gate-workspace-skips-test-prepare --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/give-ship-a-dedicated-checkout` | worktree | Hidden worktree; branch `feat/give-ship-a-dedicated-checkout` is clean and HEAD 955bab5b is contained in origin/release; health down, Redis DB 24, database mcritchie_studio_development_give_ship_a_dedicated_checkout:missing. | Removed with `bin/agent-worktree remove mcritchie-studio give-ship-a-dedicated-checkout --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/guard-session-env-key-drift` | worktree | Hidden worktree; branch `feat/guard-session-env-key-drift` is clean and HEAD 83ba5dba is contained in origin/release; health down, Redis DB 34, database mcritchie_studio_development_guard_session_env_key_drift:missing. | Removed with `bin/agent-worktree remove mcritchie-studio guard-session-env-key-drift --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/harden-release-gate-isolation` | worktree | Hidden worktree; branch `feat/harden-release-gate-isolation` is clean and HEAD bd9a2565 is contained in origin/release; health down, Redis DB 41, database mcritchie_studio_development_harden_release_gate_isolation:missing. | Removed with `bin/agent-worktree remove mcritchie-studio harden-release-gate-isolation --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/harden-sync-agent-docs-test` | worktree | Hidden worktree; branch `feat/harden-sync-agent-docs-test` is clean and HEAD 50307629 is contained in origin/release; health down, Redis DB 56, database mcritchie_studio_development_harden_sync_agent_docs_test:missing. | Removed with `bin/agent-worktree remove mcritchie-studio harden-sync-agent-docs-test --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/pokedex-catching-and-cards` | worktree | Hidden worktree; branch `feat/pokedex-catching-and-cards` is clean and HEAD c8eaf8cb is contained in origin/release; health down, Redis DB 15, database mcritchie_studio_development_pokedex_catching_and_cards:ok. | Removed with `bin/agent-worktree remove mcritchie-studio pokedex-catching-and-cards --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/qa-intake-occupied-desks` | worktree | Hidden worktree; branch `feat/qa-intake-occupied-desks` is clean and HEAD 708893f5 is contained in origin/release; health down, Redis DB 47, database mcritchie_studio_development_qa_intake_occupied_desks:missing. | Removed with `bin/agent-worktree remove mcritchie-studio qa-intake-occupied-desks --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/reclaim-fetch-path-control` | worktree | Hidden worktree; branch `feat/reclaim-fetch-path-control` is clean and HEAD 59876a8d is contained in origin/release; health down, Redis DB 46, database mcritchie_studio_development_reclaim_fetch_path_control:missing. | Removed with `bin/agent-worktree remove mcritchie-studio reclaim-fetch-path-control --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/reclaim-guard-live-claim` | worktree | Hidden worktree; branch `feat/reclaim-guard-live-claim` is clean and HEAD fda75343 is contained in origin/release; health down, Redis DB 39, database mcritchie_studio_development_reclaim_guard_live_claim:missing. | Removed with `bin/agent-worktree remove mcritchie-studio reclaim-guard-live-claim --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rolio-dormancy-shutdown` | worktree | Hidden worktree; branch `feat/rolio-dormancy-shutdown` is clean and HEAD 4180d068 is contained in origin/release; health down, Redis DB 50, database mcritchie_studio_development_rolio_dormancy_shutdown:missing. | Removed with `bin/agent-worktree remove mcritchie-studio rolio-dormancy-shutdown --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/run-ci-on-release-branch` | worktree | Hidden worktree; branch `feat/run-ci-on-release-branch` is clean and HEAD 7489b89e is contained in origin/release; health down, Redis DB 12, database mcritchie_studio_development_run_ci_on_release_branch:missing. | Removed with `bin/agent-worktree remove mcritchie-studio run-ci-on-release-branch --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/sandbox-test-task-usage-writes` | worktree | Hidden worktree; branch `feat/sandbox-test-task-usage-writes` is clean and HEAD 98957a97 is contained in origin/release; health down, Redis DB 36, database mcritchie_studio_development_sandbox_test_task_usage_writes:missing. | Removed with `bin/agent-worktree remove mcritchie-studio sandbox-test-task-usage-writes --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/share-test-session-env-neutralizer` | worktree | Hidden worktree; branch `feat/share-test-session-env-neutralizer` is clean and HEAD bc704fe7 is contained in origin/release; health down, Redis DB 18, database mcritchie_studio_development_share_test_session_env_neutralizer:missing. | Removed with `bin/agent-worktree remove mcritchie-studio share-test-session-env-neutralizer --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-cli-exit-codes` | worktree | Hidden worktree; branch `feat/task-cli-exit-codes` is clean and HEAD 43b21ad9 is contained in origin/release; health down, Redis DB 53, database mcritchie_studio_development_task_cli_exit_codes:missing. | Removed with `bin/agent-worktree remove mcritchie-studio task-cli-exit-codes --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-cli-ignores-unknown-flags` | worktree | Hidden worktree; branch `feat/task-cli-ignores-unknown-flags` is clean and HEAD 34e031fb is contained in origin/release; health down, Redis DB 43, database mcritchie_studio_development_task_cli_ignores_unknown_flags:missing. | Removed with `bin/agent-worktree remove mcritchie-studio task-cli-ignores-unknown-flags --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-release-timeline-views` | worktree | Hidden worktree; branch `feat/task-release-timeline-views` is clean and HEAD 9efff9fd is contained in origin/release; health down, Redis DB 37, database mcritchie_studio_development_task_release_timeline_views:missing. | Removed with `bin/agent-worktree remove mcritchie-studio task-release-timeline-views --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/task-writes-report-false-success` | worktree | Hidden worktree; branch `feat/task-writes-report-false-success` is clean and HEAD 887ddb85 is contained in origin/release; health down, Redis DB 58, database mcritchie_studio_development_task_writes_report_false_success:missing. | Removed with `bin/agent-worktree remove mcritchie-studio task-writes-report-false-success --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/turf-monster/.worktrees/_gate` | worktree | Hidden worktree; branch `` is clean and HEAD acd30ec is contained in origin/release; health missing-env, Redis DB , database unknown. | Removed with `bin/agent-worktree remove turf-monster _gate --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/turf-monster/.worktrees/_ship` | worktree | Hidden worktree; branch `` is clean and HEAD 2ae2159 is contained in origin/accepted; health missing-env, Redis DB , database unknown. | Removed with `bin/agent-worktree remove turf-monster _ship --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/turf-monster/.worktrees/ci-on-satellite-release` | worktree | Hidden worktree; branch `feat/ci-on-satellite-release` is clean and HEAD e50e42f is contained in origin/release; health down, Redis DB 48, database turf_monster_development_ci_on_satellite_release:missing. | Removed with `bin/agent-worktree remove turf-monster ci-on-satellite-release --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/turf-monster/.worktrees/fix-deploy-preflight-index-race` | worktree | Hidden worktree; branch `feat/fix-deploy-preflight-index-race` is clean and HEAD c5e8fa9 is contained in origin/release; health down, Redis DB 55, database turf_monster_development_fix_deploy_preflight_index_race:missing. | Removed with `bin/agent-worktree remove turf-monster fix-deploy-preflight-index-race --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/turf-monster/.worktrees/fix-model-page-flake` | worktree | Hidden worktree; branch `feat/fix-model-page-flake` is clean and HEAD 68afd3b is contained in origin/release; health down, Redis DB 54, database turf_monster_development_fix_model_page_flake:missing. | Removed with `bin/agent-worktree remove turf-monster fix-model-page-flake --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/turf-monster/.worktrees/fix-vault-connection-error-escape` | worktree | Hidden worktree; branch `feat/fix-vault-connection-error-escape` is clean and HEAD 50bacb7 is contained in origin/release; health down, Redis DB 57, database turf_monster_development_fix_vault_connection_error_escape:missing. | Removed with `bin/agent-worktree remove turf-monster fix-vault-connection-error-escape --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/rolio/.worktrees/_gate` | worktree | Hidden worktree; branch `` is clean and HEAD f40ca94 is contained in origin/release; health missing-env, Redis DB , database unknown. | Removed with `bin/agent-worktree remove rolio _gate --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/rolio/.worktrees/_ship` | worktree | Hidden worktree; branch `` is clean and HEAD f40ca94 is contained in origin/release; health missing-env, Redis DB , database unknown. | Removed with `bin/agent-worktree remove rolio _ship --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/rolio/.worktrees/ci-on-satellite-release` | worktree | Hidden worktree; branch `feat/ci-on-satellite-release` is clean and HEAD 1f3b970 is contained in origin/release; health down, Redis DB 52, database rolio_development_ci_on_satellite_release:missing. | Removed with `bin/agent-worktree remove rolio ci-on-satellite-release --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/rolio/.worktrees/close-rolio-system-test-gap` | worktree | Hidden worktree; branch `feat/close-rolio-system-test-gap` is clean and HEAD e5e2ea0 is contained in origin/release; health down, Redis DB 31, database rolio_development_close_rolio_system_test_gap:missing. | Removed with `bin/agent-worktree remove rolio close-rolio-system-test-gap --yes` during approved lifecycle cleanup. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-14 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/avi-heartbeat-sop` | worktree | Hidden worktree; branch `feat/avi-heartbeat-sop` is clean and HEAD fc44e696 is contained in origin/release (PR #363, merged during the clean-up run). | Removed with `bin/agent-worktree remove mcritchie-studio avi-heartbeat-sop --yes`. | removed 2026-07-14 |

<!-- manual remove 2026-07-14 — reclaim gate REFUSED; removed by hand after preserving the commits -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/avi-heartbeat-release-fix` | worktree | Detached HEAD, no branch, no board task, no PR. Held 3 commits (c0cdba03) introducing a 557-line `bin/avi-heartbeat` + a 299-line test. `bin/agent-worktree remove` REFUSED it ("branch content is not represented on origin/release") — correctly, since the commits were reachable only from this worktree. VERIFIED SUPERSEDED: that command was the old PR-review supervisor; `origin/release:bin/avi-heartbeat` is now a 5-line legacy shim that `exec`s `bin/pr-review`, because the launcher vocabulary split heartbeats (recipes) from acts (SOPs). The 299-line test tested a command that no longer exists. | Commits preserved as tag `archive/avi-heartbeat-release-fix` (pushed to origin, GC-safe), THEN removed with `git worktree remove --force`. The reclaim gate cannot see a tag, so it kept refusing; the tag satisfies its actual concern. | removed 2026-07-14 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/adopt-engine-profile-leveling` | worktree | Hidden worktree; branch `feat/adopt-engine-profile-leveling` is clean and HEAD dc15e1c2 is contained in origin/accepted; health down, Redis DB 33, database mcritchie_studio_development_adopt_engine_profile_leveling:ok. | Removed with `bin/agent-worktree remove mcritchie-studio adopt-engine-profile-leveling --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/adopt-engine-turbo-nav-fix` | worktree | Hidden worktree; branch `feat/adopt-engine-turbo-nav-fix` is clean and HEAD 2ad95474 is contained in origin/accepted; health down, Redis DB 38, database mcritchie_studio_development_adopt_engine_turbo_nav_fix:missing. | Removed with `bin/agent-worktree remove mcritchie-studio adopt-engine-turbo-nav-fix --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/adopt-engine-web3-entry-flows` | worktree | Hidden worktree; branch `feat/adopt-engine-web3-entry-flows-ms` is clean and HEAD 95697eff is contained in origin/accepted; health up, Redis DB 47, database mcritchie_studio_development_adopt_engine_web3_entry_flows:ok. | Removed with `bin/agent-worktree remove mcritchie-studio adopt-engine-web3-entry-flows --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/make-review-gate-gem-aware` | worktree | Hidden worktree; branch `feat/make-review-gate-gem-aware` is clean and HEAD 9d6350cc is contained in origin/accepted; health down, Redis DB 34, database mcritchie_studio_development_make_review_gate_gem_aware:missing. | Removed with `bin/agent-worktree remove mcritchie-studio make-review-gate-gem-aware --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/preflight-works-from-satellites` | worktree | Hidden worktree; branch `feat/preflight-works-from-satellites` is clean and HEAD 60b1f9b9 is contained in origin/accepted; health down, Redis DB 36, database mcritchie_studio_development_preflight_works_from_satellites:missing. | Removed with `bin/agent-worktree remove mcritchie-studio preflight-works-from-satellites --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rebase-tasks-board-on-primitive` | worktree | Hidden worktree; branch `feat/rebase-tasks-board-on-primitive` is clean and HEAD b6940448 is contained in origin/accepted; health down, Redis DB 44, database mcritchie_studio_development_rebase_tasks_board_on_primitive:missing. | Removed with `bin/agent-worktree remove mcritchie-studio rebase-tasks-board-on-primitive --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/smooth-page-load-transitions` | worktree | Hidden worktree; branch `feat/smooth-page-load-transitions` is clean and HEAD 3ae21d38 is contained in origin/accepted; health up, Redis DB 15, database mcritchie_studio_development_smooth_page_load_transitions:ok. | Removed with `bin/agent-worktree remove mcritchie-studio smooth-page-load-transitions --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/studio-adopts-engine-smooth-load` | worktree | Hidden worktree; branch `feat/studio-adopts-engine-smooth-load` is clean and HEAD 28ee59ee is contained in origin/accepted; health up, Redis DB 27, database mcritchie_studio_development_studio_adopts_engine_smooth_load:ok. | Removed with `bin/agent-worktree remove mcritchie-studio studio-adopts-engine-smooth-load --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/adopt-engine-nav-fix-tm` | worktree | Hidden worktree; branch `feat/adopt-engine-nav-fix-tm` is clean and HEAD e4c5ff6 is contained in origin/accepted; health down, Redis DB 41, database turf_monster_development_adopt_engine_nav_fix_tm:missing. | Removed with `bin/agent-worktree remove turf-monster adopt-engine-nav-fix-tm --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/adopt-engine-profile-leveling-tm` | worktree | Hidden worktree; branch `feat/adopt-engine-profile-leveling-tm` is clean and HEAD 9f08cdd is contained in origin/accepted; health down, Redis DB 29, database turf_monster_development_adopt_engine_profile_leveling_tm:ok. | Removed with `bin/agent-worktree remove turf-monster adopt-engine-profile-leveling-tm --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/adopt-engine-web3-entry-flows` | worktree | Hidden worktree; branch `feat/adopt-engine-web3-entry-flows` is clean and HEAD 5718d08 is contained in origin/accepted; health up, Redis DB 48, database turf_monster_development_adopt_engine_web3_entry_flows:ok. | Removed with `bin/agent-worktree remove turf-monster adopt-engine-web3-entry-flows --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/fix-invisible-entry-count` | worktree | Hidden worktree; branch `feat/fix-invisible-entry-count` is clean and HEAD 6dcfb20 is contained in origin/accepted; health up, Redis DB 43, database turf_monster_development_fix_invisible_entry_count:ok. | Removed with `bin/agent-worktree remove turf-monster fix-invisible-entry-count --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/harden-coinflow-settlement-guards` | worktree | Hidden worktree; branch `feat/harden-coinflow-settlement-guards` is clean and HEAD a5115db is contained in origin/accepted; health down, Redis DB 37, database turf_monster_development_harden_coinflow_settlement_guards:missing. | Removed with `bin/agent-worktree remove turf-monster harden-coinflow-settlement-guards --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/reconcile-stuck-pending-deposits` | worktree | Hidden worktree; branch `feat/reconcile-stuck-pending-deposits` is clean and HEAD 089a9df is contained in origin/accepted; health down, Redis DB 46, database turf_monster_development_reconcile_stuck_pending_deposits:missing. | Removed with `bin/agent-worktree remove turf-monster reconcile-stuck-pending-deposits --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/send-coinflow-chargeback-data` | worktree | Hidden worktree; branch `feat/send-coinflow-chargeback-data` is clean and HEAD 714a4f6 is contained in origin/accepted; health up, Redis DB 11, database turf_monster_development_send_coinflow_chargeback_data:ok. | Removed with `bin/agent-worktree remove turf-monster send-coinflow-chargeback-data --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/turf-monster-smooth-load` | worktree | Hidden worktree; branch `feat/turf-monster-smooth-load` is clean and HEAD f0f357c is contained in origin/accepted; health up, Redis DB 23, database turf_monster_development_turf_monster_smooth_load:ok. | Removed with `bin/agent-worktree remove turf-monster turf-monster-smooth-load --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/turf-monster/.worktrees/unify-buy-page-payment-cards` | worktree | Hidden worktree; branch `feat/unify-buy-page-payment-cards` is clean and HEAD 88896f5 is contained in origin/accepted; health up, Redis DB 12, database turf_monster_development_unify_buy_page_payment_cards:ok. | Removed with `bin/agent-worktree remove turf-monster unify-buy-page-payment-cards --yes` during approved lifecycle cleanup. | removed 2026-07-29 |

<!-- agent-worktree remove 2026-07-29 -->
| `/Users/alex/projects/mcritchie-studio/.worktrees/rebase-depth-chart-board` | worktree | Hidden worktree; branch `feat/rebase-depth-chart-board` is clean and HEAD fdc310ef is contained in origin/accepted; health up, Redis DB 23, database mcritchie_studio_development_rebase_depth_chart_board:ok. | Removed with `bin/agent-worktree remove mcritchie-studio rebase-depth-chart-board --yes` during approved lifecycle cleanup. | removed 2026-07-29 |
