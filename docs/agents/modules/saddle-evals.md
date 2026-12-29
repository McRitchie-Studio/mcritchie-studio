# Saddle evals
<!-- registry: the cold-start quiz and the dream-lift test; how to run them and read a red -->

## Status: Active

Two evals test the saddle the way tests test code. Both call models on the Mac's
own sign-ins (claude.ai, ChatGPT), never an API key, so they run on the Mac and
not in CI. One command runs them: `bin/saddle-eval` (`bin/lib/saddle_eval.rb`).

## The cold-start quiz

```bash
/Users/alex/projects/.agents/bin/saddle-eval quiz     # both runtimes; records the result
/Users/alex/projects/.agents/bin/saddle-eval status   # the last result, and the weekly job
```

- It starts a cold agent on Claude and on Codex in the workspace root. Each
  loads what a real session loads: the entry docs and its session hooks. Claude
  has no tools; Codex is read-only.
- It asks `config/saddle_quiz.yml` and grades each answer by pattern. Every
  question must be answerable from the entry docs and the dream block alone.
- **Red (exit 1):** a runtime did not start, or it missed a question. A failed
  hook is named beside the score.
- The result is one line at every session start, from `bin/session-insights`:
  `Saddle quiz 2026-12-28: Claude 13/13 · Codex 12/13 RED, missed 1.` After nine
  days with no run, the line says `STALE`.
- **Weekly:** a launchd job runs it Mondays at 07:10. Alex McRitchie installs it
  once (a launchd job is persistence): `/Users/alex/projects/.agents/bin/saddle-eval install`.
- Run it by hand after any change to `docs/agents/index.md` or the dream bank.

**On a red:** read the answers in the run folder the command prints. A missed
question means the entry docs or the dream block do not say it plainly: fix the
doc, not the pattern. Change a pattern only when a right answer was graded wrong.
`--runtime claude|codex` re-runs one runtime and records nothing.

## The dream-lift test

```bash
bin/saddle-eval lift                     # every approved dream; in a hub desk
bin/saddle-eval lift --dream <slug>      # one dream, after you add or change it
bin/saddle-eval check                    # no model call: what has no scenario or lift
```

- Each approved dream has one scenario and one rubric in
  `docs/agents/dreams/scenarios.yml`. The scenario restates the dream's situation
  in new words, with a pull toward the wrong action. This repo is public: write
  it with invented names and figures.
- An isolated agent (no hooks, memory, tools or project docs) states its next
  action twice: with the dream's layer loaded as its loader prints it, and with no
  dream. A judge model grades both against the rubric.
- The **lift** is the pass rate with the dream less the rate without. `lift`
  merges it, per dream and model, into `docs/agents/dreams/lift.yml`. Commit that
  file. Defaults: subject `claude-fable-5-2`, judge `claude-opus-5-6`, one run;
  `--model`, `--judge` and `--reps` change them.
- The session-start loader preloads the platform dreams highest lift first
  ([`dream.md`](dream.md#the-ceiling-the-preload-follows-the-lift)).
- `test/lib/saddle_eval_test.rb` fails CI when an approved dream has no scenario
  or no recorded lift. So the task that approves a dream adds its scenario and
  runs `lift --dream <slug>`.

A lift of 0 means the model gave the right answer with no dream, in a plain
one-turn situation. It is a reason to ask whether the dream belongs at session
start or at a step ([moment cards](dream.md#moment-cards-step-dreams-at-the-step)).
It is not a ruling: only Alex McRitchie retires or re-tags a dream.

## Files

| Piece | Path |
|---|---|
| Command and library | `bin/saddle-eval`, `bin/lib/saddle_eval.rb` |
| Quiz questions and patterns | `config/saddle_quiz.yml` |
| Scenarios and recorded lift | `docs/agents/dreams/scenarios.yml`, `docs/agents/dreams/lift.yml` |
| Weekly job template | `config/launchd/studio.mcritchie.saddle-eval.plist` |
| Run folders and the last quiz result | `<projects>/.agents/saddle-evals/` (not in a repo) |
| Tests | `test/lib/saddle_eval_test.rb`, `test/integration/saddle_eval_run_test.rb` |
