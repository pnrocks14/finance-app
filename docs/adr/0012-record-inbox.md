# 0012: Record inbox, statement checks and missing-record questions

- Status: accepted
- Date: 2026-12-02

## Context

Kartick shared a specification for a "Financial Record Import and
Management System". Its core: imported records are reviewed before they
count; a statement's opening balance plus money in less money out must
equal its closing balance, and a mismatch is flagged, never fixed by
inventing a transaction; the app asks about records that may be missing
(gaps between statements, accounts gone quiet, regular income or payments
not seen) in cautious words; duplicates become one transaction with several
pieces of evidence; every record action has a history. It also asks for
automatic SMS reading, OCR, Excel, iOS and encrypted cloud storage of
documents, and its own roadmap puts the import-and-review foundation first.

## Decision

- **A review state on every transaction** (`pending`, `confirmed`,
  `rejected`; default `confirmed`). Only confirmed, undeleted rows count in
  totals, balances, budgets, goals, transfer pairing and the
  needs-a-category count (`LiveTransactions.counts`). Existing rows stay
  confirmed.
- **Doubtful rows wait; clean rows go straight in.** A new row waits when an
  existing counted transaction has the same account, direction and amount
  within two days (and no different UPI reference), or when it sits where
  the statement's running balance breaks. Everything else is confirmed on
  import, so a normal statement still shows up at once, and the whole
  import can be undone from the inbox. Making every row wait would turn a
  300-row statement into 300 taps.
- **The balance check is arithmetic only** (`checkStatement`): the stated
  or derived opening, money in, money out, the stated or last closing, the
  difference, and each break between rows. It is stored with the import as
  figures. It never adds, removes or changes a row.
- **Missing-record checks only ask** (`checkRecords`): a gap of more than
  10 days between statements for an account, an account whose newest
  statement is over 40 days old, a statement that doesn't add up, and
  income or a payment seen in each of the last three months at a steady
  amount (±20%, at least ₹500) and day (±5) that hasn't appeared once the
  records cover its usual window. Answers are "Import a statement", "Add
  it myself" or "It's fine"; dismissals reuse the advice-state table with
  `records.` keys.
- **Merging keeps one transaction.** "Same one" moves the duplicate's
  evidence onto the existing transaction where it has none of that kind and
  removes the duplicate; "Keep both" confirms it and stops asking.
- **An append-only record history** (`record_events`, guarded by triggers
  like the audit log) holds the action, the transaction or import id and a
  small detail map. No transaction text.
- **SMS is pasted, not read.** The inbox takes a pasted bank SMS, shows what
  it says and whether it joins an existing payment (same UPI reference) or
  may repeat one, and adds it only when you tap. No SMS permission. Reading
  the inbox automatically stays in phase 5, after a Play policy review.

## Not done, and why

- **Cloud storage of documents**: the app is offline-first with no backend
  (ADR 0001, 0002). Encrypted backup is a separate decision.
- **OCR of images and scanned PDFs, and Excel**: each needs a parser and
  test files; text PDFs and CSV cover the banks in use today.
- **iOS**: phase 12.
- **Edit history with field-level diffs**: the history records actions;
  edits still go through the existing screens.

## Consequences

Schema 5 adds `review_state`, `review_flags` and `possible_duplicate_of` to
`transactions`, `balance_check` to `import_batches`, and the
`record_events` table. Any new query over transactions must use
`counts`, or pending and skipped rows will leak into totals.
