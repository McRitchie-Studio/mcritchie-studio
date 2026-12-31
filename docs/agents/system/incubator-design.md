# Incubator: one app where seeds of ideas live
<!-- kind: design -->

**Status: design accepted, not built.** Alex McRitchie asked on 2026-11-28 for "an
incubation app, which is where seeds of ideas can live", and accepted this design the
same day ("Perfect"). On 2026-12-30 he kept the default that the build waits. This
page is the design, not a build plan.

**The problem.** The seven showcase apps in `docs/ECOSYSTEM.md` are seven repos, seven
CI workflows and seven Heroku apps on one Eco pool that runs out late in each month
([`static-cloudflare.md`](../modules/static-cloudflare.md)). One chore lands as seven
pull requests, and a new half-thought app needs its own repo, Heroku app and DNS.

## The design

- **One app.** The Incubator is one public Rails app on studio-engine, on one Basic dyno.
- **One list.** `config/ideas.yml` names each idea: slug, name, pitch, stage, hosts, layout, private.
- **One engine per idea.** An idea is a mountable engine under `ideas/<slug>/` with its own module, routes, views, tests and table prefix. That folder is the unit a graduation cuts out.
- **Routes.** Each idea answers at `/<slug>` and at each host it lists. Hosts are explicit custom domains, never a wildcard.
- **Data.** The app starts on the [token database](../modules/token-database.md). The first idea that must keep data adds Postgres.
- **Sign-in.** A `private: true` idea sits behind engine sign-in. The repo is public, so a confidential idea stays out of it.
- **Layout.** An idea picks `studio` (the engine shell) or `bare` (its own full page).
- **A new seed** is one command, `bin/rails g idea <slug>`, and one submit. The generator writes the engine folder, a pitch page, a passing test and the `ideas.yml` row. No hub registry changes.

## The lifecycle

| Stage | Served at | On the index |
|-------|-----------|--------------|
| `seed` | `/<slug>` only | yes, or signed-in only when private |
| `showcase` | its own host too | yes, featured |
| `graduated` | its own repo and Heroku app; the folder and its tables move out | yes, as a link out |
| `frozen` | static files on Cloudflare R2, at its host | yes |
| `composted` | nowhere; its tables are dropped and its folder deleted | a record: name, years, pitch, why it ended |

## Defaults that stand (2026-11-28)

The name is Incubator. The repo is public. Voicebox stays its own app. The showcase
apps move in one at a time, portfolio first as the index and dads-app last because it
has its own domain; their old repos are archived, not deleted.
