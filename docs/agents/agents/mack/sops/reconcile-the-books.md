# Reconcile the Books: QuickBooks against the bank, and the companies against each other
<!-- registry: tie every QuickBooks account to its bank statement, then look for duplicates, double payments and one-sided money between the companies -->
<!-- kind: sop -->

Alex McRitchie asked for it on 2026-12-31: a standard process he starts by name
("reconcile the books") that hands an agent the whole run, with an audit of every
connected company that is only for him. It is Mack's, the CFO. Any agent may run it.

**It never changes QuickBooks.** The command only reads. Each fix is a proposal, and
Alex McRitchie says yes to it first. **This repo is public:** no balance, payee or
finding goes into a task, a PR, a commit, a test or this page.

## The split

| Deterministic: the hub (`bin/books reconcile`) | Agentic: you |
|---|---|
| Each account's month-end balance against the filed statement that ends that day | Getting the missing statements, and comparing by hand those the hub cannot file |
| Payments in the books twice, bank lines with no bill behind them, one-sided money between companies, old undeposited funds, accounts below zero | Opening each finding, and saying which ones are real |
| | The report, and the list of fixes for his yes |

## Run it

### 1. Get the statements in

```bash
bin/books status studio
bin/books status industries
```

An account whose statements stop before the month has nothing to tie to. Ask for all
the missing ones in one line, with the Inbox link, then file them with
`bin/books intake <entity> --by mack` ([`close-the-month`](close-the-month.md), step 2).
`industries` holds the Commercial Welding accounts.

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
| `uncleared` | Lines with no bank line matched to them | Ask about one older than ten days |
| `DUPLICATE?` | A bank line was Added when a payment was already recorded | Propose Undo, then Match |
| `PAID TWICE?` | A second bank line to that payee, with one recorded payment | Check both on the statement. If both left the bank, he asks the vendor for the money back |
| `ONE-SIDED` | Money to or from a connected company that its books do not show | Find the missing side. Under ten days old, it may be in transit |
| `UNDEPOSITED` | Payments not yet matched to a deposit | Over a week old: find the deposit, and Match it |
| `NEGATIVE` | A bank account below zero in the books | Look for a duplicate or a missing transfer |
| `NOT READ` | Intuit refused that company | Reconnect it ([`quickbooks`](../../../modules/quickbooks.md)) |

### 3. Tie by hand what the hub cannot file

The hub files Huntington bank statements for the accounts in `config/books.yml`. For
any other account, and every card, read the statement and compare its ending balance
on its closing date. Say in the report that a person's eye tied it, not the command.

### 4. Write the report

Write one Google Doc from the kit (dream `build-documents-from-the-kit`), in Alex
McRitchie's private Drive, shared with nobody else. In this order:

1. The answer: which accounts tie, which do not, and which are not proven.
2. A table: company, account, books, bank, verdict.
3. The real findings, each with its amount, date and QuickBooks number.
4. The fixes, numbered, so he can answer "yes to 1 and 3".
5. What you could not check, and why.

### 5. Hand back

Give him the link, the count of accounts that tie, and the numbered fixes. Make no fix
before his yes. Commercial Welding's fixes go to the person who keeps its books.

## Traps

- **The API does not show bank lines still waiting For Review.** A clean run does not
  prove that nothing is waiting. The statement balance is the proof.
- **A matched expense cannot be deleted by the API** (Intuit error 6480). A person
  does it: Bank transactions, Categorized, Undo, then Match. Never Add.
- **A finding is a question.** Two real purchases can share a payee, a week and an amount.
- **The same total can hide two errors.** Read the findings even when an account ties.
