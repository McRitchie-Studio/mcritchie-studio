# Saddle evals
<!-- registry: the cold-start quiz and the dream-lift test; how to run them and read a red -->
<!-- kind: reference -->

## Status: Active

Two evals test the saddle the way tests test code. Both call models on the Mac's
own sign-ins, never an API key, so they run on the Mac and not in CI. One command
runs them: `bin/saddle-eval` (`bin/lib/saddle_eval.rb`).

## The cold-start quiz

`saddle-eval quiz` runs both runtimes and records the result; `saddle-eval status`
prints the last result and the weekly job.

- It starts a cold agent on Claude (no tools) and on Codex (read-only) in the
  workspace root, where each loads the entry docs and its session hooks.
- It asks `config/saddle_quiz.yml` and grades each answer by pattern. Every
  question must be answerable from the entry docs and the dream block alone.
- **Red (exit 1):** a runtime did not start, or it missed a question. A failed
  hook is named beside the score. Codex fails a `Stop` hook whose stdout is not
  JSON, so `bin/agent-activity close-open` prints its note on stderr.
- `bin/session-insights` prints the result as one line at every session start.
  After nine days with no run, the line says `STALE`.
- A launchd job runs it Mondays at 07:10. Alex McRitchie installs it once:
  `/Users/alex/projects/.agents/bin/saddle-eval install`. Run it by hand after
  any change to `docs/agents/index.md` or the dream bank.
- **On a red:** read the answers in the run folder it prints. Fix the doc, not the
  pattern, unless a right answer was graded wrong. `--runtime <name>` re-runs one.

## The dream-lift test

`saddle-eval lift [--dream <slug>]` runs in a hub desk; `saddle-eval check` names
what has no scenario or lift, with no model call.

- Each approved dream has one scenario and one rubric in
  `docs/agents/dreams/scenarios.yml`: the dream's situation in new words, with a
  pull toward the wrong action, and invented names (this repo is public).
- An isolated agent (no hooks, memory, tools or project docs) states its next
  action with the dream's layer loaded and with no dream. A judge model grades both.
- The **lift** is the pass rate with the dream less the rate without. `lift`
  merges it, per dream and model, into `docs/agents/dreams/lift.yml`; commit it.
  `--model`, `--judge` and `--reps` change the defaults (Fable, Opus, one run).
- The session-start loader preloads the platform dreams highest lift first
  ([`dream.md`](dream.md#the-ceiling-the-preload-follows-the-lift)).
- CI fails when an approved dream has no scenario or recorded lift, so the task
  that approves a dream adds its scenario and runs `lift --dream <slug>`.
- A lift of 0 means the model was right with no dream in a plain one-turn case.
  It is a reason to ask whether the dream belongs at a step, not a ruling: only
  Alex McRitchie retires or re-tags a dream.

Raw answers and the last quiz result: `<projects>/.agents/saddle-evals/`. Tests:
`test/lib/saddle_eval_test.rb`, `test/integration/saddle_eval_run_test.rb`.
