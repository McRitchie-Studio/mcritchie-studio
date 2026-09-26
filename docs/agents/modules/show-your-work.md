# Show Your Work — the agent narration SOP

## Status: Active

Every unit of work leaves a **scannable trail** — a distilled goal and a distilled
result, **authored by the agent doing the work**. Not a scrape, not a model guess:
the mind that did the work compresses it. This is how the `/agents/activities` feed
and the Alex learning loop see what happened, and it is the primary narration path
(the auto-scraped `turn_open` lifecycle was tried and **retired** — see "Why
authored" below).

## The contract

- **Unit** = a coherent goal **you** (the agent) declare. Agent-chosen boundary — a
  real goal, not one-per-tool-call and not one-per-turn.
- **OPEN → reason, 3–6 words.** *What am I about to do.* Forward-declared **before**
  you touch a tool. Even exploring, name the target: "find sidebar toggle code" —
  never "(working)".
- **CLOSE → outcome, 3–6 words.** *What I found / did*, carrying the judgment:
  "x-show, no transition; JS fights it". **A unit is not done until its outcome is
  authored** — stating the outcome is how you close.
- **Roll the boundary.** Close prior + open next in one move — the outcome of N and
  the reason of N+1 are the same breath ("found the bug → apply the fix").
- **Parallel = fan-out at the seam.** When a seam yields two tracks, author both
  reasons together; they open as concurrent units in separate lanes (main + subagent).

Mechanically:

```bash
bin/agent-activity start --category <Explore|Edit|Verify|…> --reason "find sidebar toggle code"
# … do the work; raw tool-calls attribute to the open unit …
bin/agent-activity next  --outcome "x-show, no transition" --category Edit --reason "apply slide-in fix"
# … more work …
bin/agent-activity end   --outcome "drawer slides, 200ms ease"
```

## Compression is the point

3–6 words is a **feature, not a limit** — it forces you to distill, which is what
makes the trail readable at a glance. The rule binds the **outcome as tightly as the
reason**: outcomes drift long in practice ("verified live: admin Site shows
Deployments → /deployments; waiting approval" is ~10 words — tighten to "admin Site
shows Deployments link"). Verbosity can be layered on later; tightness can't be added
after.

## Accountability — measure-only

- The **meter** (deterministic, no model) watches every tool call. A tool call with
  **no open unit = an orphan**.
- Orphans roll up into a flagged **red "unnarrated" unit** on `/agents/activities` —
  **never** a fake "(working)" that launders a skip into looking done.
- **Per-session compliance:** `N / M units narrated`, on the heartbeat, fed to the
  learning loop to grade.
- **No block, no nudge.** You flow freely; misses are **seen and audited**, not
  corrected live. The occasional gap is fine *because it's visible and counted* — a
  checklist, not a vibe. Trust over guardrails: you commit to the protocol; the
  meter shows whether you kept it.

## Why authored, not auto

Auto-scraping the assistant preamble into spans was tried and **retired** — it
produced only noise ("(working)", chat filler, 0 actions; prod session `39736e86`).
AAA quality comes from a **mind compressing** intent and finding; a scrape compresses
nothing. So **you** author the reason and the outcome. The meter only audits their
**presence**, never their content — the judgment is yours.
```
