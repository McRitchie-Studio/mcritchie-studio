---
question: "Alex McRitchie wants a link to a local page. What do I hand him?"
answer: "Run `bin/magic-link <app> <path>` and hand him the `/l/<token>` line it prints, with its expiry. Never the `/_studio/local_review?return_to=` URL, and never a console mint."
why: "On 2026-12-21 he asked for the standard structure, with the destination held in the record, not in the URL."
status: proposed
source: "2026-12-21 · magic-link-standard"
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
