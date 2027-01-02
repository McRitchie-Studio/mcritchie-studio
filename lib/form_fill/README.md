# Form-fill engine: `bin/form-fill`

The engine does the mechanical part of the [`form-fill`](../../docs/agents/modules/form-fill.md) SOP for a
spreadsheet or a Word form. It fills a **copy** from a facts pack, lists the
questions the facts cannot answer, and leaves the owner's items blank. The SOP's
rules stand: pin the applicant first, cite every value, never fill a signature.

> **Public repo.** A facts pack, a plan and a filled copy hold real company
> facts. Keep them out of this repository, the task board and a PR.

## The four steps

```bash
bin/form-fill extract FORM.xls --out fields.json
bin/form-fill plan fields.json --facts pack.yml [--audience office_admin] --out plan.json
bin/form-fill fill FORM.xls plan.json --out "FORM - FILLED.xls"
bin/form-fill file "FORM - FILLED.xls" --drive-folder <folder id> --subject <workspace address>
```

| Step | What it does | Service |
|------|--------------|---------|
| `extract` | Code reads the form and lists its answer fields: address, label, kind, context, options. Nothing in the file is executed | `FormFill::Extract.call(path)` |
| `plan` | ONE `claude -p --safe-mode --tools ""` run maps the fields to the facts. Code checks the reply | `FormFill::Plan.call(extraction:, facts:, runner:)` |
| `fill` | Writes the plan's values into the copy and reads each one back. The original is never opened for writing | `FormFill::Fill.call(source:, plan:, out:)` |
| `file` | Uploads the copy as a new file to a Drive folder (shared drives included) and prints the link | `FormFill::Filer.call(path:, folder_id:, subject:)` |

The library is this folder. Only `file` boots the app. The forms chat (below)
drives the same services turn by turn: a person's answer is added to the pack as
one more fact, with that person as its source, and `plan` runs again.

`--out` never names a file the step reads: `extract`, `plan` and `fill` refuse
it (exit 1), so the form, the pack or the plan is never overwritten. The plan
run saves no session (`--no-session-persistence`), and a transcript the CLI
writes anyway is deleted: the facts pack does not stay on the disk.

## Formats

| Format | State |
|--------|-------|
| `.xls` (Excel 97 to 2003) | Read and written. The Workbook stream is patched record by record, so every byte the fill does not mean to change is kept: fonts, borders, merged ranges, drawings, protection. No Excel and no LibreOffice is needed |
| `.xlsx`, `.xlsm` | Read and written. A value is an inline string that keeps the cell's style |
| `.docx` | Read and written: content controls, empty table cells, underscore blanks |
| `.doc` | **Not read.** Save it as `.docx` in Word first |
| PDF | **Not read.** Fill it by [`form-fill` §5](../../docs/agents/modules/form-fill.md) |

A value is always written as text. A formula cell is never overwritten.

**Limits** (`FormFill::Limits`). A file is read inside one 15-second deadline
and fixed counts: streams, records, cells, merged ranges, fields. A file past
one is refused with a plain line, never read slowly: two streams that share a
sector chain, a stream padded with empty records, a merged range the size of a
sheet, an XML part of millions of tags (counted before it is parsed). One
form's prompt is at most `Plan::MAX_PROMPT` bytes.

## How a field is found

A spreadsheet has no field objects, so the engine reads how the form is drawn.

- A blank cell with a line under it is a place to write. So is a blank unlocked
  cell on a protected sheet.
- A blank boxed cell left of a short label is a checkbox option. The mark is `X`.
- A merged range is one cell, addressed by its top-left. An answer beside a
  merged label lands in the range's first cell.
- The label is the text to the left; else the caption above; else the caption below.
- A blank no words point at is not a field.

In Word: `sdt:N` is a content control, `cell:T.R.C` an empty table cell, and
`blank:P.K` a run of three or more underscores.

## What the plan may not do

`plan.json` holds `fills` (address, value, source), numbered `questions`,
`owner_only`, `refused` and `blank`. Code enforces these rules, at `plan` and
again at `fill`:

- An address the extractor did not find is refused.
- A field marked owner-only is never filled: a signature or initials, a date
  beside a signature, a sworn or certified statement, an ownership statement,
  an agreement or acknowledgement ("I agree", "I accept the terms"). A Word
  content control is read by its alias, its tag AND its printed words. Every
  label is read whole, not as it is clipped to show. A caption under a blank
  ("By: ____" over "Authorized Signature") makes it a signature. So does one
  under its label or, in a spreadsheet, one empty row lower; and so does a
  signature heading, in Word or Excel: EVERYTHING to fill in under it is the
  owner's (the name, the title, the second signer), for 12 lines or rows or until
  words that follow an empty line. So is a table column headed "Signature".
  "The signed form" is an instruction, not a caption. A statement
  over a row of boxes binds the boxes.
  The model may add to that list. It cannot remove from it.
- A value is at most 500 characters. A checkbox value is one of its options.
- A fill cites a fact in the pack. When the cited fact does not hold the value's
  words and numbers, the value is not written: it becomes a question to confirm.
- A plan made for another file is refused (`form_sha256`).

## The facts pack

A YAML or JSON file, kept outside this repository:

```yaml
applicant: Example Fabrication LLC      # form-fill §2: who is applying
audience: [office_admin]                # who may see a fact that names no audience
facts:
  - key: legal_name                     # a fill cites this key as its source
    value: Example Fabrication LLC
    as_of: 2026-11-01
    source: Articles of organization
    audience: [office_admin, owner]     # optional
```

`--audience NAME` keeps only the facts that name that audience, so a fact the
reader may not see never reaches the model. With no `--audience` the reader is
`office_admin` (`FactsPack::DEFAULT_AUDIENCE`): a fact for the owner alone is
left out unless the owner is named.

## The forms chat

In a one-to-one Microsoft Teams chat with the bot, a listed sender (or Alex
McRitchie) uploads a form. `AgentMessages::FormFlow` runs the steps above, one
turn a message, and keeps the state on a `FormThread` (encrypted at rest).

| Turn | What happens |
|------|--------------|
| Upload | Code reads the fields and opens the thread. `bin/dispatcher` makes ONE no-tools run on the prompt the hub wrote (`Responder#form_plan`). The hub checks the reply and WRITES the answer: what it filled, one numbered list of questions, one list "For Alex McRitchie" |
| Answers | "1. ..." lines are split in code and stored on the thread with the sender as source. The plan runs again with them as facts. The reply asks only what is still open |
| Filed | With no question open, code fills the copy, uploads it to the Drive folder, and replies with the link. The stored original is only read |
| Not filed | Drive refused it (403, 404), or a fault came before the upload: the form stays open, and `file it` tries again. An upload that did not confirm, or a process that died during one, closes the form and says to look in the folder: it is never uploaded twice |

- **The model proposes; it never speaks.** Its text is never posted. A reply
  that is not a plan becomes one code-written line; after two the thread stops.
- **The sender has the form and nothing else.** No tool, no soul, no memory, no
  board read. With no form open, the same sender's message is held like any
  other non-owner's. Channels, group chats and other media stay held.
- **Words to the bot:** a numbered answer, `file it` (file the copy as it is),
  `cancel`. A new upload replaces the open form. After five rounds the copy is
  filed with what it has. A `.doc` or a PDF is answered "not read".
- **Facts** are the hub's `Fact` records for one subject, at the sensitivity
  levels the yml lists. A sensitive value is written into the copy; the chat
  reply names the field and the fact's key and does not show the value, and a question that quotes
  one is replaced (`FormFlow::Redaction`). Answers are NOT written
  to fact records.

**Switch it on** (`forms:` in `config/agent_answerers.yml`; ids live in the
environment, never in this repository). The flow is off until the last three
are set, and a sender is nobody until listed:

| Variable | Value |
|----------|-------|
| `FORMS_CHAT_SENDERS` | Entra object ids of the senders, comma separated. Empty: only the owner |
| `FORMS_CHAT_FACTS_SUBJECT` | `company/<slug>`: whose `Fact` records fill the form. It needs a `legal-name` fact |
| `FORMS_CHAT_DRIVE_FOLDER` | The Drive folder id the copy is filed in |
| `FORMS_CHAT_DRIVE_SUBJECT` | The Workspace address the upload is made as |

Teams itself must be on too (`teams.enabled`, the bot's credentials, the
private chat bucket). Tests: `test/services/agent_messages/form_flow_test.rb`,
`form_sender_rule_test.rb`, `test/integration/teams_forms_chat_test.rb`.
