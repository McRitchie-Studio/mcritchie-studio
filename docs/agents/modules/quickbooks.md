# QuickBooks Online — the hub's Intuit app, its companies, and what the API can do
<!-- registry: connect another QuickBooks company, the Intuit app and its questionnaire answers, the keys, the disclosure switch, and tested read and write recipes -->
<!-- kind: sop -->

## Status: Active (2026-12-11)

**mcritchie.studio is the QuickBooks agent integration hub.** Alex McRitchie
ruled it on 2026-12-11. One Intuit developer app connects every QuickBooks Online
company the hub reads. Its production keys live on the hub (`mcritchie-studio`)
and nowhere else; `mcritchie-industries` holds no Intuit keys.

| What | Value |
|------|-------|
| Intuit workspace | **McRitchie Industries** (developer.intuit.com → My Hub) |
| Intuit app | **Commercial Welding** (AppID begins `0f1bec16`). The name is historical: it serves every company, not only CW |
| Kind | A **private app**: "only to read and write data to your own QuickBooks Online companies" |
| Scope | `com.intuit.quickbooks.accounting` (read and write) |
| Where it runs | `/admin/quickbooks` on mcritchie.studio (admin only); the QuickBooks card on `/integrations` (dark) |
| Code | `QuickbooksConnection`, `Quickbooks::OAuthClient`, `Quickbooks::Reader`, `Admin::QuickbooksController`; engine endpoints in `studio-engine/lib/studio/integrations/quickbooks.rb` |
| Keys | 1Password `intuit.industries.applications` (`studio-applications`); detail in [credential-inventory.md](credential-inventory.md) |
| Connected companies (2026-12-11) | **Commercial Welding LLC** (legal name McRitchie Industries LLC), production |

The connector's design history is [workspace-provision.md](../agents/steffon/sops/workspace-provision.md),
section 11. This page is the operating standard.

## Connect another QuickBooks company

**No new Intuit app, no new keys, no new questionnaire.** One app connects any
number of companies; each company is one `QuickbooksConnection` row, keyed by
its Intuit `realm_id` (unique).

1. Confirm the company is **ours** (a McRitchie entity). The app is reviewed as a
   *private* app. A client's company would make it a public app: stop and ask
   Alex McRitchie before connecting one.
2. Alex McRitchie opens **https://mcritchie.studio/admin/quickbooks** and clicks
   **Connect QuickBooks**. Only he can: it needs an admin on the hub and an Intuit
   login with admin access to the company.
3. At Intuit he picks the company. If the company sits under a different Intuit
   login, he signs out of Intuit first (or uses a private window), so Intuit asks
   which login.
4. He lands back on `/admin/quickbooks`. The new company shows its name and its
   profit and loss year to date. Connecting the same company again replaces its
   row; it never duplicates.
5. An agent proves it with the [read check](#recipes) and reports the company
   name, legal name and the read's `intuit_tid` (`Reader#last_intuit_tid`).
6. Update the "Connected companies" row above in the same task, and the
   privacy page's section 16, which names our companies, once that section is on
   production (`hub-privacy-covers-quickbooks`: reviewed 2026-12-11, not yet
   shipped).

Disconnect is per company, on the same page. It asks Intuit to revoke the token
and deletes our row even if Intuit does not confirm.

## The keys

| Where | Holds |
|-------|-------|
| 1Password `intuit.industries.applications` | `Development/client-id-development`, `client-secret-development` (sandbox); `Production/client-id-production`, `client-secret-production` (filed 2026-12-11; ID 50 characters, secret 40) |
| Heroku `mcritchie-studio` | `INTUIT_CLIENT_ID`, `INTUIT_CLIENT_SECRET` (production pair), `INTUIT_ENVIRONMENT=production` (release v743) |
| Heroku `mcritchie-studio-qa` | The development pair; `INTUIT_ENVIRONMENT` unset = sandbox |
| `quickbooks_connections` | Each company's refresh token, encrypted (Active Record Encryption); the access token is never stored |

Any value of `INTUIT_ENVIRONMENT` other than `production` means the sandbox.

**Set or rotate them without printing them, and never on a command line**
(`ps` shows arguments to every local process). Pipe each value from 1Password
into `bin/heroku-secret-set`, which takes it on stdin, then compare SHA-256
fingerprints, never values:

```bash
B=/Users/alex/projects/.agents/bin       # or the hub's bin/
REF=op://studio-applications/intuit.industries.applications/Production
op read "$REF/client-id-production"     | $B/heroku-secret-set mcritchie-studio INTUIT_CLIENT_ID
op read "$REF/client-secret-production" | $B/heroku-secret-set mcritchie-studio INTUIT_CLIENT_SECRET
heroku config:set -a mcritchie-studio INTUIT_ENVIRONMENT=production >/dev/null   # not a secret
fp(){ shasum -a 256 | cut -c1-8; }
for pair in id:INTUIT_CLIENT_ID secret:INTUIT_CLIENT_SECRET; do
  name=${pair#*:}; field=client-${pair%%:*}-production
  app=$(heroku config -a mcritchie-studio --json | ruby -rjson -e "print JSON.parse(STDIN.read)['$name'].to_s" | fp)
  vault=$(op read "$REF/$field" | tr -d '\n' | fp)
  echo "$name $([ "$app" = "$vault" ] && echo matches || echo DIFFERS)"
done
```

A fresh `DIFFERS` right after a set is usually Heroku's read lag: re-read for up
to two minutes before you act on it. Then prove the pair at Intuit with the
[read check](#recipes); every read refreshes the token, and a refresh needs the
secret.

**Rotations.** The production secret was rotated on 2026-12-12 by Alex McRitchie
(after it had passed through a command line on 2026-12-11), set on the hub by
stdin, matched by fingerprint, and proven by a live read.

Two traps, both met on 2026-12-11:

- **`heroku config:get` read back empty** for a minute after a `config:set` that
  had landed (the release was listed). Read with `heroku config --json` instead,
  and check `heroku releases -n 1` before you conclude anything.
- **The client ID leaks URL-encoded.** Intuit's sign-in redirect carries it as
  `client_id%3D…`, which a `client_id=` filter misses. The ID is not a secret
  (every sign-in URL shows it), but filter both forms anyway. The secret never
  appears in a URL.

## The Intuit app's settings (production)

| Setting | Value |
|---------|-------|
| Redirect URIs | `https://mcritchie.studio/admin/quickbooks/callback` (the hub). `https://mcritchie.industries/admin/integrations/quickbooks/callback` stays registered but has no keys behind it. Remove the OAuth2 Playground URI: we told Intuit we do not use it |
| App URLs | Host domain `mcritchie.studio`; Launch, Disconnect and Connect/Reconnect URLs all `https://mcritchie.studio/admin/quickbooks` |
| Privacy policy URL | `https://mcritchie.studio/privacy` (section 16, `#quickbooks-data`) once `hub-privacy-covers-quickbooks` has shipped |
| Regulated industries | **Payments/Money Movement must be unticked.** While it is ticked, the questionnaire shows a Payments tab whose first question has no "we take no payments" answer, and the "payment processor" answer is what produced the 2026-12-05 rejection |

## The app assessment questionnaire

Intuit rejected the first submission (2026-12-05) for two reasons, both prefixed
"If your app uses the Intuit platform as a payment processor": marketing and
product material must say the service is "provided by Intuit Payments Inc."
The cause was the Payments tab's answer "Our app uses the Intuit platform as a
payment processor". The app takes no payments. The fix is the regulated
industries setting above, not the disclosure, though the hub shows it as well
([The disclosure](#the-intuit-disclosure)).

Answers as resubmitted 2026-12-11, read against the code:

| Tab | Answer |
|-----|--------|
| General | 1 No · 2 No (legal counsel; keep it the same as any later counsel question) · 3 Yes, comply with security policies · 4 Yes · 5 No · 6 Yes, generative AI, with the text below · training on QuickBooks data: No |
| Payments/Money Movement | Should not appear (regulated industries). If it does, do not answer "Intuit platform as a payment processor", "another payments platform" or "processes all payments directly": none is true |
| App Information | 1 Private app · 2 Built from scratch · 3 **It reads data** · 4 Yes: "Egnyte (file storage), Microsoft 365 (email and documents) and Anthropic (Claude AI models, used by our internal agents to answer staff questions about our books)." |
| Authorization | 1 Yes (endpoints from Intuit's discovery document; stored as constants, not fetched live) · 2 No (no OAuth Playground) |
| API Usage | 1 Accounting API only · 2 **Only on-demand** (no job calls QuickBooks on a schedule) |
| Accounting API | 1 No webhooks · 2 No CDC |
| Error Handling | 1 Yes, `intuit_tid` captured · 2 Yes, support contact |
| Security | 1 No breach · 2 No security team · 3 Yes, secrets stored securely · 4 No MFA (magic-link sign-in) · 5 No Captcha · 6 No WebSocket · 7 "No, only for the benefit of the original customer" |

Error Handling 1 is true of the code: the engine's provider
(`studio-engine/lib/studio/integrations/quickbooks.rb`) keeps the `intuit_tid` of
every token, refresh and revoke call, and `Quickbooks::Reader` keeps it on data
calls (`#last_intuit_tid`, and in its error message).

General question 6 text (no AI feature reads QuickBooks yet, so it says "plan"):

> McRitchie Industries uses this app only for its own companies, including its Commercial Welding division. It does not sell or offer the app to other businesses. The app reads our QuickBooks Online data (company information and financial reports such as Profit and Loss) into our internal back office at mcritchie.studio, our QuickBooks agent integration hub, where only our own administrators can see it. We plan to let AI agents built on Anthropic's Claude models use that data to answer questions from our own staff about our books: summaries, reconciliation checks, month-end close preparation and reporting. The agents will read the data on request and will not change it. The app only reads from QuickBooks; it does not write to it.
>
> The QuickBooks data is not sold, shared with other customers, or used to train any AI model. It is sent to the AI provider only to answer a request from our staff. OAuth tokens are encrypted at rest, all traffic uses HTTPS, and only signed-in administrators can connect or disconnect the company.

**Owed when writes ship.** Alex McRitchie decided on 2026-12-11 that the paperwork
will add creating and editing of **clients, projects and invoices**. In one pass
with the feature: App Information 3 adds "It writes data"; question 6 replaces
"The agents will read the data on request and will not change it. The app only
reads from QuickBooks; it does not write to it." with what is written; the privacy page's section 16 replaces "We only
read". Never answer payments questions as if the app processes payments: it
creates invoices, it does not charge them.

## The Intuit disclosure

`IntuitBrandingHelper` renders "QuickBooks services provided by Intuit Payments
Inc." on `/admin/quickbooks` under the intro and on the `/integrations`
QuickBooks card above its action row. **`INTUIT_BRANDING=false` hides every
copy** (read per request; `heroku config:set` restarts, no deploy). It is unset,
so it shows. The disclosure answers Intuit support's 2026-12-05 reply; it applies
to payment processors, which we are not, so it may be turned off once Intuit
approves without it.

## What the API does (tested on production, 2026-12-11)

| Record | Create | Edit | Delete |
|--------|--------|------|--------|
| Company info, reports | — | — | — (read: CompanyInfo, ProfitAndLoss) |
| **Customers** | ✅ | ✅ name, company, email, phone, billing address, notes | ✅ as **make inactive** |
| **Projects** | ❌ makes a **sub-customer** (`Job=true`, `IsProject=false`): Intuit ignores `IsProject` on create | ✅ (a sparse rename) | ✅ as make inactive |
| **Invoices** | ✅ | ✅ amount, lines, notes | ✅ truly deleted (`operation=delete`) |

The app's code still only reads (`Quickbooks::Reader` holds GETs only, and a
unit test pins it). Every write above was a one-time test run on the server,
read back, and recorded with its `intuit_tid` on the task
`quickbooks-api-standard-doc`.

What the tests taught:

- **Projects are Customer rows** with `IsProject=true`. Query them with
  `select * from Customer where Job = true` and filter `IsProject`; the query
  returns `ParentRef` as an id only, so map ids to names with a second query.
- **Real project creation needs Intuit's Projects API**, separate from the
  Accounting API and not yet researched (scope, approval). Do that before the
  write feature's paperwork, so Intuit reviews once.
- **"Delete" for customers and projects is make inactive.** QuickBooks keeps the
  row and appends "(deleted)" to its name; it shows under Customers, filter
  Inactive.
- **Invoice numbers.** Custom transaction numbers are on for Commercial Welding,
  so a `DocNumber` we send is used as given. A test invoice named `API-TEST-1`
  left the real sequence (#1021 on 2026-12-11) untouched.
- **An expense matched to a bank line cannot be deleted** (error 6480, "Matched
  Transaction Delete Error"), and no API call undoes the match. A person does it:
  Bank transactions, Categorized, Undo, then Match (never Add).
- **An invoice update turns online payment back on.** A sparse update that leaves out
  `AllowOnlineACHPayment` and `AllowOnlineCreditCardPayment` sets both to true. Send
  both every time, and read them back.
- **Reports answer their columns in Intuit's order**, not the order asked. Find each
  one by its `ColKey` (`Quickbooks::Reader#ledger`).
- **Never email by accident.** Create invoices with `EmailStatus` and
  `PrintStatus` `NotSet`; creating never sends, only the send endpoint does.
- **Invoices are money records.** Ask Alex McRitchie before each invoice write
  until the write feature ships with its paperwork; use real service items, never
  the first item a query returns.
- Every change shows in QuickBooks' audit log as the app:
  https://qbo.intuit.com/app/auditlog

Leftovers from the tests, both inactive with no transactions: customer 124
"[API test] Customer 0601 (edited) (deleted)", and sub-customer 123
"[API test] Project create-edit-delete 0557 (edited) (deleted)" under
WLK - Walk-In.

## Recipes

Run on production with `heroku run -a mcritchie-studio --no-tty -x "bin/rails runner '…'"`.
For a longer script, write it to your scratchpad, base64 it and
`eval(Base64.decode64("…"))` inside the runner, which avoids shell quoting. Writes
go through a DevOps task once they are app code; a one-time write needs Alex
McRitchie's word for that write.

```ruby
# Read check: the connection works.
c = QuickbooksConnection.order(:connected_at).last
r = Quickbooks::Reader.new(c)
info = r.company_info
puts [c.company_name, c.environment, info.name, info.legal_name].join(" | ")

# List projects (read).
all = r.send(:get_json, "/query", query: "select * from Customer maxresults 1000").dig("QueryResponse", "Customer") || []
names = all.to_h { [_1["Id"], _1["DisplayName"]] }
all.select { _1["IsProject"] }.each { puts [names[_1.dig("ParentRef", "value")], _1["DisplayName"], _1["Active"]].join(" | ") }

# A write (sparse update): POST JSON to "#{r.send(:base_url)}/customer?minorversion=75"
# with Authorization "Bearer #{r.send(:token)}" and the body
#   { "Id" => id, "SyncToken" => sync, "sparse" => true, "DisplayName" => "new name" }.
# Read the record back with r.send(:get_json, "/customer/#{id}"). Take the POST's
# intuit_tid from its own response header (response["intuit_tid"]); a read's is
# r.last_intuit_tid.
# Invoice delete: POST { "Id" => id, "SyncToken" => sync } to "/invoice?operation=delete".
```

Portal pages: keys at developer.intuit.com → My Hub → the app → Keys and
credentials → Production; settings (redirect URIs, app URLs, regulated
industries) under Settings; the questionnaire under Compliance. QuickBooks
pages: projects https://qbo.intuit.com/app/projects, a customer or project
https://qbo.intuit.com/app/customerdetail?nameId=<id>.

## The satellite read window (task expected-vs-actual, 2026-12-27)

A satellite app reads its company's QuickBooks through the hub; it never holds
an Intuit key. Commercial Welding's Time and Materials card is the first.

| Piece | What |
|-------|------|
| Credential | An `AppCredential` with purpose `qbo-read` (prefix `hubqbo_`), one live per app, minted with `bin/rails app_credentials:mint APP=<app> PURPOSE=qbo-read`; the satellite sends it as a bearer (`HUB_QBO_TOKEN`). |
| Which company | `config/quickbooks_reads.yml`: app slug → the connection's company name (`commercial-welding` → Commercial Welding LLC). An app not listed is refused (403). |
| `GET /api/v1/quickbooks/project_actuals?customer_id=&since=` | `Quickbooks::ProjectActuals`: Bill, Purchase and VendorCredit lines whose line `CustomerRef` is the project (credits and card refunds negative), since the date (default 400 days back), and the project's Invoices. |
| `GET /api/v1/quickbooks/vendors` | `Quickbooks::VendorList`: id, name, company, website, active. |
| Code | `Api::V1::QuickbooksReadsController`; `Quickbooks::Reader#query` runs one plain `select * from X [where ...]` and refuses anything else before Intuit is asked. |

Read only, end to end: the routes are GET only, the reader holds GETs only, and
tests pin both. A refusal is 401 (no `qbo-read` credential, or an `agent-chat`
one), 403 (an app not listed), 422 (a bad customer id or date), 503
`NOT_CONNECTED` or `QUICKBOOKS_UNAVAILABLE`. The calls stay on-demand (a person's
click), as the questionnaire says; the satellite's nightly sync is built and
off, and turning it on needs that answer changed first.

## Open items

- **Satellite credential:** minting CW's `qbo-read` credential and setting
  `HUB_QBO_TOKEN` on the commercial-welding apps needs Alex McRitchie's yes,
  after the release that ships the endpoint.

- **Approval.** The questionnaire was resubmitted 2026-12-11; production keys were
  already issued. Watch the Intuit Developer email and the Intuit support ticket.
- **QuickBooks Reads For Agents:** wire `Quickbooks::Reader` into an agent tool,
  so the "plan" in question 6 becomes true; then change section 16's AI sentence
  from a limit to a description.
- **The write feature:** customers, projects (after the Projects API research) and
  invoices as drafts that never auto-send, with the paperwork above.
- **The `/integrations` card copy** speaks to customers ("Your agents read your
  company info"); rewrite it before the card leaves `dark`.
- **Entity wording:** the privacy page is McRitchie Studio LLC's and calls the
  McRitchie Industries books "our own". Alex McRitchie to confirm.
- **QuickBooks Time** is a different product and key (`qbtime.commercial-welding.applications`,
  expires 2027-01-25), read only, on the commercial-welding app.
