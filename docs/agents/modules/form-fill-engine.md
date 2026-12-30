# Form-fill engine: `bin/form-fill`
<!-- kind: reference -->

The engine does the mechanical part of the [`form-fill`](form-fill.md) SOP for a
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

The library is `lib/form_fill/`. Only `file` boots the app. A chat flow drives
the same services turn by turn: a person's answer is added to the pack as one
more fact, with that person as its source, and `plan` runs again.

## Formats

| Format | State |
|--------|-------|
| `.xls` (Excel 97 to 2003) | Read and written. The Workbook stream is patched record by record, so every byte the fill does not mean to change is kept: fonts, borders, merged ranges, drawings, protection. No Excel and no LibreOffice is needed |
| `.xlsx`, `.xlsm` | Read and written. A value is an inline string that keeps the cell's style |
| `.docx` | Read and written: content controls, empty table cells, underscore blanks |
| `.doc` | **Not read.** Save it as `.docx` in Word first |
| PDF | **Not read.** Fill it by [`form-fill` §5](form-fill.md#5-fill-it--rebuild-from-the-original-every-time) |

A value is always written as text. A formula cell is never overwritten.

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
  beside a signature, a sworn or certified statement, an ownership statement.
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
reader may not see never reaches the model.
