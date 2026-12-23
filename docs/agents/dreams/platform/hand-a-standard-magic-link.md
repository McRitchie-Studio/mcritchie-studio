---
question: "What link do I hand Alex McRitchie for a local page?"
answer: "A task's Local URL is its forever link; `bin/magic-link --task <slug>` re-mints it. Else hand what `bin/magic-link <app> <path>` prints, never a `local_review?return_to=` URL or a console mint."
why: "He asked for one shape, the destination in the record, and a forever link on the task."
status: approved
source: "2026-12-21 · magic-link-standard · approved by Alex McRitchie 2026-12-21: \"yes approve the dream\""
topic: [magic-link, review, handoff]
---

# Hand a standard magic link

## Situation

A page on a local server is ready for Alex McRitchie to look at, and he asks for
a link that signs him in and lands him on it.

## The pull

Paste the `magic link:` line `bin/task begin` printed, a
`/_studio/local_review?return_to=/<path>` mint URL, because it worked. Or mint a
token in a console because that is one command.

## What happened

He asked what `/_studio/local_review?return_to=/admin/projects/…` meant, and said
he would rather the magic link hold the redirect in the record, so each link has
the standard structure. `bin/magic-link` asks the running server to mint, so the
token lands in the database that server serves, and it prints
`http://localhost:<port>/l/<token>` with its expiry in Denver time. A GET of the
link does not spend it, so a `curl` check is safe.

Later he asked for "a forever and multi click magic link pasted to the task"
(task-magic-link-forever). `bin/task begin` now mints a development-only link
that never expires and signs in on every click, and saves it on the task; the
board's Local URL card opens it. `bin/magic-link --task <slug>` re-mints it once
the desk server runs. It dies with its desk.
