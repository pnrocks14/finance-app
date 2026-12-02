import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter_test/flutter_test.dart';

// Made-up statements in HDFC's layout.
const header =
    'Date,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,'
    'Closing Balance';
const swiggy =
    '01/10/26,UPI-SWIGGY-swiggy@ybl-YESB0000001-412233445566-Payment,'
    '0000412233445566,01/10/26,450.00,,"24,550.00"';
const salary =
    '02/10/26,NEFT CR-ICIC0000104-ACME TECHNOLOGIES PVT LTD-SALARY OCT-'
    'ICICN52026100212345,ICICN52026100212345,02/10/26,,"85,000.00",'
    '"1,09,550.00"';
// The balance falls ₹1,200 more than this row explains: a row is missing.
const blinkitBroken =
    '05/10/26,UPI-BLINKIT-blinkit@ybl-YESB0000001-412233445577-Payment,'
    '0000412233445577,05/10/26,"2,000.00",,"1,06,350.00"';
const blinkit =
    '05/10/26,UPI-BLINKIT-blinkit@ybl-YESB0000001-412233445577-Payment,'
    '0000412233445577,05/10/26,"2,000.00",,"1,07,550.00"';

const swiggySms =
    'Sent Rs.450.00 from Kotak Bank AC X1234 to swiggy@ybl on 01-10-26.'
    'UPI Ref 412233445566. Not you, https://kotak.com/KBANKT/Fraud';
const teaSms =
    'Sent Rs.20.00 from Kotak Bank AC X1234 to teastall@ybl on 06-10-26.'
    'UPI Ref 611122223333. Not you, https://kotak.com/KBANKT/Fraud';

void main() {
  late FinanceDatabase db;
  late String bank;
  late RecordsRepository records;
  DateTime clock() => DateTime.utc(2026, 10, 18, 6);

  setUp(() async {
    db = openInMemoryFinanceDatabase();
    bank = (await AccountsRepository(db, clock: clock).create(
      kind: AccountKind.bankAccount,
      institution: 'HDFC Bank',
      displayName: 'HDFC Savings',
      last4: '1234',
    )).id;
    records = RecordsRepository(db, clock: clock);
  });
  tearDown(() => db.close());

  Future<ImportOutcome> import(List<String> rows) =>
      StatementImporter(db, clock: clock).import(
        accountId: bank,
        result: parseStatement([header, ...rows].join('\n')),
      );
  Future<Paise> balance() async =>
      (await AccountsRepository(db).watchBalances().first)[bank]!;
  Future<List<RecordEvent>> events() => records.history();

  test(
    'a clean statement goes straight in and is shown as adding up',
    () async {
      final out = await import([swiggy, salary, blinkit]);
      expect(out.toReview, 0);
      expect(out.balance!.state, StatementBalance.balanced);
      expect(await balance(), Paise.rupees(85000 - 450 - 2000));
      final inbox = await records.loadInbox();
      expect(inbox.pending, isEmpty);
      expect(inbox.batches.single.balance, StatementBalance.balanced);
    },
  );

  test(
    'rows where the balance breaks wait, and count once confirmed',
    () async {
      final out = await import([swiggy, salary, blinkitBroken]);
      expect(out.balance!.state, StatementBalance.mismatch);
      expect(out.toReview, 2); // 2 Oct (last good) to 5 Oct
      final inbox = await records.loadInbox();
      expect(inbox.pending.map((t) => t.amountPaise), [8500000, 200000]);
      expect(inbox.pending.first.reviewFlags, [ReviewFlag.balanceBreak.wire]);
      expect(inbox.clean, 0);
      expect(inbox.batches.single.balance, StatementBalance.mismatch);
      expect(inbox.batches.single.difference, Paise.rupees(-1200));
      // Pending rows don't count; nothing was added to make it fit.
      expect(await balance(), Paise.rupees(-450));
      expect(await db.select(db.transactions).get(), hasLength(3));
      expect(
        inbox.checks.single.title,
        'HDFC Savings\'s statement is ₹1,200 off',
      );

      await records.confirm([for (final t in inbox.pending) t.id]);
      expect(await balance(), Paise.rupees(85000 - 450 - 2000));
      expect((await records.loadInbox()).pending, isEmpty);
      expect(
        (await events()).map((e) => e.action),
        everyElement(RecordAction.confirmed),
      );

      await records.dismissCheck(inbox.checks.single.key);
      expect((await records.loadInbox()).checks, isEmpty);
    },
  );

  test('a possible duplicate can be merged or kept', () async {
    // Added by hand first, then the statement arrives.
    final manual = await ManualEntries(db, clock: clock).add(
      kind: EntryKind.expense,
      amount: Paise.rupees(450),
      accountId: bank,
      date: LocalDate(2026, 10, 2),
    );
    final out = await import([swiggy, salary, blinkit]);
    expect(out.toReview, 1);
    var inbox = await records.loadInbox();
    final dup = inbox.pending.single;
    expect(dup.reviewFlags, [ReviewFlag.possibleDuplicate.wire]);
    expect(inbox.duplicateOf[dup.id]!.id, manual);

    await records.merge(dup.id, manual);
    inbox = await records.loadInbox();
    expect(inbox.pending, isEmpty);
    expect(inbox.skipped, isEmpty);
    // Counted once, and the hand entry now carries the bank's evidence.
    expect(await balance(), Paise.rupees(85000 - 450 - 2000));
    final kept = await (db.select(
      db.transactions,
    )..where((t) => t.id.equals(manual))).getSingle();
    expect(kept.upiRef, '412233445566');
    expect(kept.reconciliationStatus, ReconciliationStatus.matched);
    final last = (await events()).first;
    expect(last.action, RecordAction.merged);
    expect(last.detail, {'into': manual});
  });

  test('keeping both counts both and stops asking', () async {
    await ManualEntries(db, clock: clock).add(
      kind: EntryKind.expense,
      amount: Paise.rupees(450),
      accountId: bank,
      date: LocalDate(2026, 10, 1),
    );
    await import([swiggy]);
    final dup = (await records.loadInbox()).pending.single;
    await records.keepSeparate(dup.id);
    expect((await records.loadInbox()).pending, isEmpty);
    expect(await balance(), Paise.rupees(-900));
  });

  test('skip, restore and undo an import', () async {
    await import([swiggy, salary, blinkitBroken]);
    final pending = (await records.loadInbox()).pending;
    await records.skip([pending.first.id]);
    var inbox = await records.loadInbox();
    expect(inbox.skipped.single.id, pending.first.id);
    expect(inbox.pending, hasLength(1));
    await records.restore([pending.first.id]);
    inbox = await records.loadInbox();
    expect(inbox.pending, hasLength(2));
    expect(inbox.skipped, isEmpty);

    final batch = inbox.batches.single.batch.id;
    expect(await records.undoImport(batch), 3);
    inbox = await records.loadInbox();
    expect(inbox.pending, isEmpty);
    expect(inbox.skipped, hasLength(3));
    expect(inbox.batches, isEmpty);
    expect(await balance(), Paise.zero);
    // The history can't be rewritten.
    await expectLater(
      db.customStatement('DELETE FROM record_events'),
      throwsA(anything),
    );
  });

  test('a pasted SMS joins its statement row or adds a new one', () async {
    await import([swiggy, salary, blinkit]);
    final joined = await records.previewSms(swiggySms);
    expect(joined!.sameAs, isNotNull);
    expect(joined.accountId, bank);
    expect(await records.addSms(swiggySms, accountId: bank), joined.sameAs!.id);
    expect(await balance(), Paise.rupees(85000 - 450 - 2000));

    final tea = await records.previewSms(teaSms);
    expect(tea!.sameAs, isNull);
    expect(tea.possibleDuplicate, isNull);
    expect(tea.sms.amount, Paise.rupees(20));
    final id = await records.addSms(teaSms, accountId: bank);
    expect(id, isNotNull);
    expect(await balance(), Paise.rupees(85000 - 450 - 2000 - 20));
    final t = await (db.select(
      db.transactions,
    )..where((t) => t.id.equals(id!))).getSingle();
    expect(t.vpa, 'teastall@ybl');
    expect(t.localDate, LocalDate(2026, 10, 6));

    // The same message again adds nothing.
    expect((await records.previewSms(teaSms))!.alreadyAdded, isTrue);
    expect(await records.addSms(teaSms, accountId: bank), isNull);
    expect(await records.previewSms('Your OTP is 123456'), isNull);
  });

  test('reading the SMS inbox joins, adds and skips the rest', () async {
    await import([swiggy, salary, blinkit]);
    final at = DateTime.utc(2026, 10, 6, 9);
    final messages = [
      SmsMessage(sender: 'JD-KOTAKB-S', body: swiggySms, receivedAt: at),
      SmsMessage(sender: 'JD-KOTAKB-S', body: teaSms, receivedAt: at),
      SmsMessage(
        sender: 'JD-KOTAKB-S',
        body: 'Your OTP for login is 482611. Do not share it.',
        receivedAt: at,
      ),
      SmsMessage(
        sender: 'VM-SHOPZZ-P',
        body: 'Sent Rs.999 to you as cashback!',
        receivedAt: at,
      ),
    ];
    final out = await records.importSms(messages);
    expect(out.joined, 1);
    expect(out.added, 1);
    expect(out.ignored, 2);
    expect(out.toReview, 0);
    expect(await balance(), Paise.rupees(85000 - 450 - 2000 - 20));
    // Only the two bank transactions were stored.
    final sms = await (db.select(
      db.sourceRecords,
    )..where((s) => s.kind.equals(SourceKind.sms.wire))).get();
    expect(sms, hasLength(2));

    final again = await records.importSms(messages);
    expect(again.alreadyHere, 2);
    expect(again.added + again.joined, 0);
    expect(await balance(), Paise.rupees(85000 - 450 - 2000 - 20));
  });
}
