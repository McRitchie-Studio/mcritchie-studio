# Grade Events
<!-- kind: sop -->

## Status: Optional — not a heartbeat act since 2026-09-25

Every task is now graded once when it ships (`Insights::TaskGrader`; thresholds in
`config/learning_loop.yml`), so this manual act runs only when Alex McRitchie asks
for it by name.

## The learning loop, in four parts

This page owns the learning capability. It runs in four parts:

1. **Every task is graded at ship, automatically.** When a task moves to
   `shipped`, `Insights::TaskGrader` grades it once from facts already on the
   board: bounces, gate failures, escalations, cost, and build and review time.
   The thresholds live in `config/learning_loop.yml`; change a number there, not
   in code. Nothing tripped means "nothing to learn", and nothing is written.
   Something tripped writes ONE learning line, as a task note and as a banked
   insight that `bin/session-insights` serves. No one runs this by hand.
   The same call proposes at most one dream for a task whose notes carry a
   signal ([`dream.md`](../../../modules/dream.md#the-grader-proposes-one-at-ship)).
2. **Grade recent activities by hand, only when named.** This SOP, below.
3. **Share the bank out.** [`share-insights.md`](share-insights.md) regenerates
   the lessons doc from the banked insights.
4. **Read the week's cause clusters.** [Below](#weekly-cause-clusters).

## Weekly cause clusters

Most graded learnings report a number and nothing else: a slow build, a cost
above the percentile, a gate that failed three times. One such row tells an agent
nothing to do, so the session-start feed leaves them out
(`bin/lib/learning_signal.rb`). Read together they do say something. Once a week,
read them by cause:

```bash
bin/insight-clusters            # the last 7 days; --days 30, --all, --json
```

`Insights::LearningClusters` groups every measurement-only learning in the window.
A gate row joins the cluster of its gate. A slow or costly row joins the cluster
of the first cause its own facts show: it bounced, a gate failed on the way, it
shipped larger than its forecast, or no recorded cause.

- **A cluster of three or more is one finding.** Write one card for its cause
  (`bin/task begin`), or one dream proposal when the fix is a decision and not a
  mechanism. Name the cluster and its count in the card.
- **A smaller cluster is an outlier.** The report counts it and drops it. Do the same.
- **Nothing to cluster** is a full answer. Report it and stop.

`InsightClustersJob` posts the same report on Mondays to the
`weekly_learning_clusters` report destination, once Alex McRitchie picks its channel
at `/admin/report_destinations`.

This is Mason's `grade-events` SOP. It grades recent resolved trajectory activities so
useful agent behavior can become reusable memory.

## Scope

This SOP is part of Mason's learning loop. It does not review PRs, merge release
work, deploy QA, ship production, or archive work.

## Entry

Run this SOP from the McRitchie Studio primary checkout:

```bash
cd /Users/alex/projects/mcritchie-studio
```

Use the production board by default. Do not add `--local`.

## Preconditions

Resolved agent activities are awaiting Mason's grade. If none are waiting,
report "nothing to grade" and stop.

## Procedure

Review the waiting queue:

```bash
bin/agent-activity awaiting --limit 10
```

Grade the oldest waiting activities first:

```bash
bin/agent-activity grade <activity-id> --disposition good --slug "<4-7 words>" --bank
bin/agent-activity grade <activity-id> --disposition not --slug "<4-7 words>" --discard
```

Bank only insights that make the next agent smarter. Discard generic narration,
routine success, and anything that should not become instruction.

The browser path at `/mason/heartbeat` is the operator/admin equivalent. The CLI
grades as Mason, stored under the `mason` grader key (`ray` until ritch-renamed-alex). Whose work a grade
judges is the graded activity's own `agent`: orchestration under `mason`, client work under `alex`. Alex McRitchie's confirmation lane remains in the browser
pipeline.

## Exit Seam

About 10 activities are graded, with useful insights banked and weak ones discarded.
Report how many were banked and discarded.

## Related

- [`share-insights.md`](share-insights.md) - shares the banked insights (the bank
  is `ActionGrade.banked`, whichever grader recorded each row).
