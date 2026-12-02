# 0013: Reading bank SMS on the phone

- Status: accepted
- Date: 2026-12-02

## Context

Phase 5 of the plan: payments should show up from the bank's SMS without
importing a statement. Kartick asked for it after trying the record inbox,
where SMS could only be pasted (ADR 0012).

## Decision

- **READ_SMS only**, asked for from a screen that explains what is read and
  why, and only after you tap "Allow SMS access". No RECEIVE_SMS (no
  background listener), no SEND_SMS. New messages are read when the app is
  opened or comes back to the front, and on "Check now".
- **The filter runs before Dart sees anything.** `MainActivity` reads the
  SMS inbox and returns only messages whose sender id contains a known bank
  code from `smsSenders` (promotional `-P` senders skipped). Dart then keeps
  only messages `parseTransactionSms` reads as a transaction. Everything
  else is dropped and never stored or logged.
- **The first read goes back 180 days**; after that, from the newest
  message read (kept in secure storage as `sms_read_until`).
- **Same rules as every other import**: a message with a UPI reference that
  a statement or earlier SMS already has is joined to it; a new one is a
  transaction, waiting in the inbox if it may repeat one you have. The
  message is kept in the encrypted database as evidence and deduped by
  `smsHash`, so reading again adds nothing. The account is the one whose
  last digits match, or the only account at that bank.
- **Reading runs only while the app is unlocked** (from the tab shell).

## Consequences

Google Play restricts READ_SMS to apps whose main purpose needs it and
asks for a declaration. The app is installed from the CI-built APK, so this
doesn't block it today; publishing on Play would need that declaration, or
switching to the SMS paste only. Card payments carry no UPI reference, so
a card SMS and the later statement row for it meet as a possible
duplicate in the inbox rather than being joined silently.
