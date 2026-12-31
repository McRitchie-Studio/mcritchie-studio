# SOP — CW Warm-Lead Sweep
<!-- registry: weekly warm-lead research for Commercial Welding, posted to the CW Outreach bench -->
<!-- kind: sop -->

**Owner:** Alex (Sales/Marketing) · **Runs:** every Sunday at 18:00 on Alex McRitchie's Mac
(`bin/lead-sweep run`, launchd job `studio.mcritchie.lead-sweep`), or by hand.
**Version:** 1 (2026-12-06), distilled from the 2026-12-05 sweep in
`/Users/alex/projects/.agents/epics/cw-warm-leads-2026-12-07/`.

This file is two things. It is the procedure a person or agent follows. It is also the
prompt: `bin/lead-sweep` sends this whole file to a headless Claude, then appends the run's
dates, the leads CW Outreach already holds, and the output format. Edit it with care; the
next Sunday run reads the version in the hub checkout.

## The goal

Find companies that need Commercial Welding (CW) **now**, and give Alex McRitchie a reason
to call each one this week. CW is a stainless, pipe and miscellaneous-metals shop in
Commerce City, Colorado. A lead is warm only when a dated event makes the call timely.

## What CW sells

Match each lead to one of these. Say which one in the angle.

- **Stainless and carbon process piping:** spools, supports, chemical-feed and gas piping;
  ASME IX carbon pipe procedures.
- **Water and wastewater metals:** weirs, launders, baffles, gates, basin and digester
  steel. CW has done stainless weirs, launders and process pipe on Aurora and Colorado
  Springs Utilities basins. Use those references.
- **Miscellaneous metals:** stairs, platforms, handrail, grating, ladders, equipment
  supports, bollards.
- **Field welding:** repairs, tie-ins and installs on site, in the Front Range.
- **Food, beverage and pharma stainless:** sanitary piping, tank and skid work, platforms.

Good segments: water and public works; food, beverage and pharma; industrial and energy
(data centers, aerospace, manufacturing, RNG); construction pipeline (GCs and CM/GCs that
buy misc metals); social signals (job posts for welders, new yards, expansions).

## The dated-event rule

Every lead needs a **dated event** from the window the run gives you (about the last ten
days), or a **deadline still to come** (a bid due, a pre-bid meeting, a construction
start). Examples: a board award, a council vote, a contract amendment, a groundbreaking, a
lease, a permit, an acquisition, a solicitation. No dated event, no lead. Put the date in
`news.published_on`. A future deadline is not a publish date: use the day the news was
published, and name the deadline in the hook.

## Sources that work

Spend effort here first. Read the agency page or PDF itself.

- **Agency board agendas, minutes and packets (PDF):** Denver Water, Metro Water Recovery,
  Aurora Water, Colorado Springs Utilities, Westminster, Thornton, Broomfield, and the city
  councils (PrimeGov and Legistar compiled documents). Awards, CMAR amendments and
  job-order contracts name the contractor and the scope.
- **SAM.gov:** Colorado place of performance. The public search API
  (`sam.gov/api/prod/sgs/v1/search`) and the opportunity API
  (`sam.gov/api/prod/opps/v2/opportunities/<id>`) read without a browser. Sign-in sheets
  name the bidders.
- **Business news:** BizWest, ColoradoBiz, Mile High CRE, Denver Gazette, KUNC, CDOT news
  releases, ENR Mountain States.
- **Company newsrooms and contact pages:** the release names the project; the contact page
  gives the phone.
- **Job posts:** LinkedIn job pages. Many welder or ironworker posts at one firm is a signal.
- **The Wayback Machine** (`web.archive.org/web/<date>/<url>`) when a live site refuses a
  read. Say in the source that you read the archived copy.

## Sites that block automated reads

Do not spend searches or fetches on these. Note the lead for a hand check instead.

- Reddit (fetch and JSON search answer 403), Nextdoor.
- Indeed, ZipRecruiter, SkilledTrades.
- Denverite, Denver Business Journal, Westword, Brewbound (403 or paywall).
- AGC Colorado (a Cloudflare block).

A search-result snippet from a blocked site is a lead to check, not a confirmation.

## The search budget

A session has a cap of **200 WebSearch calls**. The 2026-12-05 sweep ran out partway.

- Spend searches on **discovery**: finding the agenda, the article, the notice.
- Read agency pages, PDFs and company pages **directly with WebFetch**. A fetch is not a search.
- Do not search for a page you can reach by its known address.
- Stop a thread when it costs more than three searches without a dated event.

## Verify every phone and every event

- Read each phone number on the page you cite. A number from a search snippet is not
  verified. A directory listing or an archived page counts, but mark it.
- Read each event on its source page: the date, the money, the owner and the contractor.
  Quote the page where you can.
- Put every URL you read in `sources`, one per line.
- Mark a name, title or phone **(confirm)** when its source is older than 12 months, is
  a directory, or is a snippet you could not open.
- Never invent a person, a phone, an email or a date. Leave the field out instead.

## Write each lead

- **company:** the firm to call. On a public job this is usually the contractor, not the
  agency. Name the owner in the hook.
- **phone:** the number to call, with what it is in brackets: "(Metro office; contact page)".
- **hook:** the dated event in one or two sentences, then `Project owner: <owner>.`
- **angle:** why CW fits, in one sentence: the scope CW would quote.
- **opener:** the first line of the call, as Alex McRitchie would say it. Name the event,
  say who CW is and how close, and ask one question. Example: "I saw Metro approved your
  stainless digester-cover work in September. We're a Commerce City stainless and pipe
  shop ten minutes from Hite, and we'd like to quote the piping, platforms and rail."
- **contacts:** named people from the pages you read: name, title, phone, email, link and
  a note (for example "owner side" or "(confirm)").
- **news:** the dated event as one news item: date, headline, URL, source site, summary.

News about a lead CW Outreach already holds goes in the `news` list, with `company` spelled
exactly as the run lists it. Do not add a held lead again.

## The weekly runner

`bin/lead-sweep` runs this SOP on Alex McRitchie's Mac. Library: `bin/lib/lead_sweep.rb`,
on `bin/lib/lead_job.rb`, which [`research`](research.md) and [`validate`](validate.md) share.

| Step | What happens |
|---|---|
| 1 | Holds the shared keep-awake hold (`keep-awake start --by lead-sweep`), renews it every 20 minutes, stops it at the end |
| 2 | Holds no static token. Each request runs under a one-hour tooling session (soul `hank`, tool `lead-validation-sweep`, scope `cw:prospecting`) minted at the hub with Hank's root key ([`tool-root-key`](../../steffon/sops/tool-root-key.md)). It never prints the token or the key |
| 3 | `GET https://commercialwelding.llc/_studio/outreach_sweep`: the held leads and their headlines. When CW says the session ended, it mints once more and retries once |
| 4 | Runs `claude -p` in the run folder with WebSearch, WebFetch, Read and Write only; Read and Write on the run folder only; an allow-listed environment, so Claude bills the claude.ai subscription. Stopped after 90 minutes |
| 5 | Validates `sweep.json`: required fields, http(s) URLs, dates not in the future, at most 150 leads and 300 news. One error fails the run, and nothing is posted. News dated before the window is dropped and listed |
| 6 | `POST` the payload (`batch_id` `lead-sweep-<date>`). New companies land on the CW Outreach bench (no rank). A repeated batch_id saves nothing |
| 7 | Records the success in `state.json`; the next run's window starts on that day |

- Files: `/Users/alex/projects/.agents/epics/lead-sweeps/<YYYY-MM-DD>/` holds `prompt.md`,
  `claude-stream.jsonl`, `raw-output.json`, `payload.json`, `response.json` and `summary.md`.
  `state.json` sits beside the date folders.
- Log: `~/Library/Logs/lead-sweep.log`. A macOS notification carries the result line.
- Try it without a session: `bin/lead-sweep run --dry-run` (no mint, no GET, no POST, no state change).
  Rerun a window: `bin/lead-sweep run --since 2026-12-01`.
- Install the weekly job (Alex McRitchie only; launchd is persistence):
  `/Users/alex/projects/.agents/bin/lead-sweep install`. Check it: `bin/lead-sweep status`.
  Remove it: `bin/lead-sweep uninstall`.
- A failure exits 1 with one line that says why: no tooling session (the refusal code and its fix; a
  missing root key names the `tool-root-key` SOP), a 401 or 404 from CW, Claude stopped or signed out,
  or invalid JSON (`errors.txt` in the run folder lists each error).
