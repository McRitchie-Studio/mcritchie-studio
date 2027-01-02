# Reconcile the Books: QuickBooks against the bank, and the companies against each other
<!-- registry: tie every QuickBooks account to its bank statement, then look for duplicates, double payments and one-sided money between the companies -->
<!-- kind: sop -->

Alex McRitchie says "reconcile the books" and an agent does the whole run: an audit
of every connected company, for him alone (asked 2026-12-31). It is Mack's, the CFO;
any agent may run it. The command finds; you open each finding and say which are real.

**It never changes QuickBooks.** Each fix is a proposal that waits for his yes.
**This repo is public:** no balance, payee or finding goes into a task, a PR, a
commit, a test or this page.

## Run it

### 1. Get the statements in

```bash
bin/books status studio
bin/books status industries
```

Ask for every missing statement in one line, with the Inbox link, then file them with
`bin/books intake <entity> --by mack` ([`close-the-month`](close-the-month.md), step 2).
`industries` (McRitchie Industries LLC) is the legal name of QuickBooks' Commercial Welding company.

### 2. Read the books

```bash
bin/books reconcile all 2026-12        # or one company: studio, east-49th, welding
```

Run the month that closed, not the month in progress. It takes about a minute.

| It prints | It means | Do |
|---|---|---|
| `TIES` | The books and the bank agree on the last day of the month | Nothing |
| `OFF BY` | They do not. Books less statement | Find the lines that make the difference, before anything else |
| `NO STATEMENT` | Nothing is proven. Not a pass | Step 1, or step 3 |
| `uncleared` | How many lines in the past year have no bank line matched to them | Open the account's register, and ask about any older than ten days |
| `DUPLICATE?` | A bank line was Added when a payment was already recorded | Propose Undo, then Match |
| `PAID TWICE?` | A second bank line to that payee, with one recorded payment | Check both on the statement. If both left the bank, he asks the vendor for the money back |
| `ONE-SIDED` | Money to or from a connected company that its books do not show | Find the missing side. Under ten days old, it may be in transit |
| `UNDEPOSITED` | Payments not yet matched to a deposit | Over a week old: find the deposit, and Match it |
| `NEGATIVE` | A bank account below zero in the books | Look for a duplicate or a missing transfer |
| `NOT READ` | That company's read failed | Read the error. If Intuit no longer accepts the connection, reconnect it ([`quickbooks`](../../../modules/quickbooks.md)) |

### 3. Tie by hand what the hub cannot file

The hub files Huntington bank statements for the accounts in `config/books.yml`. For
any other account, and every card, read the statement and compare its ending balance
on its closing date. Say in the report that a person's eye tied it, not the command.

### 4. Write the report, and hand it back

Write one Google Doc from the kit in Alex McRitchie's private Drive, shared with
nobody else: which accounts tie, which do not, and which are not proven; a table of
company, account, books, bank and verdict; the real findings with amount, date and
QuickBooks number; the fixes, numbered, so he can answer "yes to 1 and 3"; and what
you could not check. Commercial Welding's fixes go to the person who keeps its books.

## Traps

- **The API does not show bank lines still waiting For Review.** A clean run does not
  prove that nothing is waiting. The statement balance is the proof.
- **A matched expense cannot be deleted by the API** (Intuit error 6480). A person
  does it: Bank transactions, Categorized, Undo, then Match. Never Add.
- **The same total can hide two errors.** Read the findings even when an account ties.
