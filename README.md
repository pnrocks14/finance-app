# Finance

A private, offline-first personal finance app for one person in India. Money is in
INR and everything lives on the phone. Bank statements and SMS come in, get matched
up and categorised on the device, and turn into clear pictures of where the month
went. There is no server. AI is used only when you tap a button, and nothing it
suggests changes your data until you approve it.

Status: **Phase 5** (reading bank SMS), after 6a and 6b. Phase 1 built the scaffold, the encrypted
database, the app lock (PIN plus fingerprint), the design system and a style sheet
screen. Phase 2 adds CSV statement import with presets for HDFC, ICICI, SBI, Axis
and Kotak (checked against a real Kotak export), a column mapper for other banks,
Canara and card-statement variants, text bank statement PDFs (including
password-protected ones), Google Pay (PDF) and PhonePe (CSV) statements joined
to bank rows by UPI reference, duplicate protection, transfer detection, an
import report and a transactions list. A bank SMS parser is ready for phase 5.
Phase 3 adds on-device categorisation: 29 starter categories, a built-in
dictionary of Indian merchants, your own rules made by changing a category,
and "see why" for every category. Phase 4 makes home diagram-first (what's
left of the month's income, a category donut, a spend curve against last
month) and adds filters, search and a queue for sorting uncategorised
transactions. Phase 4b turns home into an analytics dashboard (week, month
or year; money in, out and the difference; per-category bars with
percentages; a trend line; a day-by-day calendar; balances and budgets) and
adds tabs for records, budgets, accounts and categories, adding spends,
income and transfers by hand with a calculator keypad, your own categories,
monthly budgets and a saved dark mode. Phase 6a adds goals: whether each
goal fits the money you have room to save each month, what to set aside,
progress against a saved plan, what-ifs and rule-based advice, all worked
out on the phone with no AI (see ADR 0011). Phase 6b adds a record
inbox: each statement is checked (opening + money in − money out =
closing), rows that may repeat one you have or sit where the balance
breaks wait for you before they count, imports can be undone, the app asks
about gaps and regular payments it hasn't seen, and you can paste a bank
SMS to add a payment (ADR 0012). Phase 5 reads bank SMS on the phone once
you allow it: only messages from bank senders, joined to statement rows by
UPI reference, checked each time the app opens (ADR 0013). Phase 7 adds the AI helper: you add your own AI key, tap
to ask for category suggestions after seeing exactly what is sent, and
nothing changes until you approve each suggestion (ADR 0014). The plan lives in
[the plan doc](https://claude.ai/code/artifact/d641d641-c3c2-44a0-8234-2bcf6671e465).

## Repository layout

```
app/                     Flutter app (Android first)
packages/finance_core/   Pure Dart domain: money, dates, ids, enums, statement parsing
packages/finance_data/   Encrypted Drift database, importer, repositories, PIN lock
packages/finance_ui_kit/ Design tokens, themes, shared components, font
docs/adr/                Architecture decision records
knowledge/               Reference notes (statement formats, guidelines)
```

It is a [Dart pub workspace](https://dart.dev/tools/pub/workspaces), so one
`flutter pub get` at the root resolves every package.

## Setup

You need Flutter **3.47.x** (Dart 3.13) and, to build for a phone, the Android SDK
with Java 17.

```sh
flutter pub get
```

The database is encrypted with SQLite3MultipleCiphers. The root `pubspec.yaml`
selects it through the `sqlite3` build hook, and the native library is downloaded
on the first build.

## Run and test

```sh
# Static checks
dart format --output=none --set-exit-if-changed .
flutter analyze

# Tests, package by package
(cd packages/finance_core && dart test)
(cd packages/finance_data && flutter test)
(cd packages/finance_ui_kit && flutter test)
(cd app && flutter test)

# Run on a connected Android phone or emulator
cd app && flutter run
```

If you change the database tables, regenerate the Drift code:

```sh
cd packages/finance_data && dart run build_runner build
```

## Install on your phone

CI builds a release APK for every pull request and every push to `main`. Open the
workflow run on GitHub, download the `finance-apk` artifact, unzip it, and open
`app-release.apk` on the phone. Android will ask you to allow installs from that
source once.

You can also build it yourself with `cd app && flutter build apk --release`. The
output is at `app/build/app/outputs/flutter-apk/app-release.apk`.

> The release build is currently signed with the Android **debug** key. That is
> fine for sideloading onto your own phone. Before the app goes anywhere else it
> needs a private release keystore, and that keystore must never be committed.

## Importing a statement

1. Get a statement:
   - from net banking, your account statement as **CSV** (some banks call it
     "delimited") or **PDF**, or
   - from Google Pay, the transaction statement **PDF**, or
   - from PhonePe, the statement **CSV**.

   Excel downloads (XLS/XLSX, which SBI's YONO gives) aren't read yet: choose
   CSV or PDF instead. Scanned PDFs (pictures of pages) can't be read.
2. In the app, tap the upload icon on home and choose the file. The app uses
   Android's file picker, so it needs no storage permission and only sees the
   file you pick.
3. If the PDF is locked, type its password. The screen lists each bank's
   usual rule, or you can fill in your name, date of birth and the like and
   tap **Try my details**: the app tries every common rule. Those details are
   never saved; only a password that worked is kept, in secure storage, and
   only if you leave **Remember on this phone** ticked.
4. For a bank statement, pick or add its account. A Google Pay or PhonePe
   statement covers several accounts and cards, so the preview shows where
   each one's payments will go, and you can change it.
5. Check the preview, then import. The report lists every row that couldn't be
   read, with its line number and reason. Importing the same file again adds
   nothing, and a payment that's in both a bank and an app statement is kept
   once, with the app's payee name.
6. The report says whether the statement adds up. Rows that may repeat a
   transaction you already have, or that sit where the balance stops adding
   up, wait in the **Inbox** (the tray icon) and don't count until you add
   them. From the inbox you can also undo an import, put skipped rows back,
   answer check-ups about missing statements, and paste a bank SMS.

## Privacy and security

- All data stays on the device, in a SQLite database encrypted with a random
  256-bit key. The key is kept in Android Keystore-backed secure storage.
- The app locks behind a 4-digit PIN, with optional fingerprint unlock. It locks
  again after a minute in the background. Repeated wrong PINs trigger growing
  pauses.
- Screenshots and the recent-apps preview are blocked (`FLAG_SECURE`). Cloud
  backup and device-to-device transfer are turned off.
- Raw transaction contents and secrets are never logged.
- AI is off until you add a key, only runs when you tap a button for it, and
  only suggests: every change needs your approval and is written to a
  tamper-evident log. The app asks for the INTERNET permission only for this.

## Docs

- [ARCHITECTURE.md](ARCHITECTURE.md): layers, data model conventions and the main flows
- [AGENTS.md](AGENTS.md): working rules for AI coding agents (and humans)
- [docs/adr](docs/adr): decision records
