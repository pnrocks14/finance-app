import 'package:finance_app/app/providers.dart';
import 'package:finance_app/features/sms/sms_reader.dart';
import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// A made-up October statement in HDFC's layout. The balance after the
// Blinkit row is ₹1,200 lower than the rows explain.
const _october = '''
Date,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,Closing Balance
01/10/26,UPI-SWIGGY-swiggy@ybl-YESB0000001-412233445566-Payment,0000412233445566,01/10/26,450.00,,"24,550.00"
02/10/26,NEFT CR-ICIC0000104-ACME TECHNOLOGIES PVT LTD-SALARY OCT-ICICN52026100212345,ICICN52026100212345,02/10/26,,"85,000.00","1,09,550.00"
05/10/26,UPI-BLINKIT-blinkit@ybl-YESB0000001-412233445577-Payment,0000412233445577,05/10/26,"2,000.00",,"1,06,350.00"
''';

const _teaSms =
    'Sent Rs.20.00 from Kotak Bank AC X1234 to teastall@ybl on 06-10-26.'
    'UPI Ref 611122223333. Not you, https://kotak.com/KBANKT/Fraud';

final _now = DateTime.utc(2026, 10, 18, 6);

Future<ProviderContainer> _open(
  WidgetTester tester, {
  Future<void> Function(FinanceDatabase db, String account)? before,
  SmsSource? sms,
}) async {
  final store = MemorySecretStore();
  await PinLock(store, iterations: 1000).setPin('4826');
  final container = testContainer(store, now: _now, sms: sms);
  addTearDown(container.dispose);
  final db = await container.read(databaseProvider.future);
  final account = await AccountsRepository(db).create(
    kind: AccountKind.bankAccount,
    institution: 'HDFC Bank',
    displayName: 'HDFC Savings',
    last4: '1234',
  );
  await before?.call(db, account.id);
  await StatementImporter(db)
      .import(accountId: account.id, result: parseStatement(_october));
  await pumpApp(tester, container);
  await typePin(tester, '4826');
  return container;
}

Future<List<Transaction>> _counted(ProviderContainer c) async {
  final db = await c.read(databaseProvider.future);
  return (db.select(db.transactions)..where((t) => t.counts)).get();
}

Finder get _list => find
    .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
    .first;

void main() {
  testWidgets('rows where the balance breaks wait in the inbox', (
    tester,
  ) async {
    final container = await _open(tester);
    expect(await _counted(container), hasLength(1));
    expect(find.text('3 things to check in your records'), findsOneWidget);

    await tester.tap(find.byTooltip('Inbox, 3 waiting'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for you (2)'), findsOneWidget);
    expect(
      find.textContaining('balance stops adding up around here'),
      findsNWidgets(2),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Add').first);
    await tester.pumpAndSettle();
    expect(find.text('Waiting for you (1)'), findsOneWidget);
    expect(await _counted(container), hasLength(2));

    await tester.tap(find.widgetWithText(TextButton, 'Skip'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Waiting for you'), findsNothing);

    await tester.scrollUntilVisible(
      find.text("HDFC Savings's statement is ₹1,200 off"),
      200,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("It's fine"));
    await tester.pumpAndSettle();
    expect(find.textContaining('₹1,200 off'), findsOneWidget); // the import

    await tester.scrollUntilVisible(
      find.text('Put back'),
      200,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Put back'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for you (1)'), findsOneWidget);
  });

  testWidgets('a likely repeat is merged with the one you had', (tester) async {
    final container = await _open(
      tester,
      before: (db, account) => ManualEntries(db).add(
        kind: EntryKind.expense,
        amount: Paise.rupees(450),
        accountId: account,
        date: LocalDate(2026, 10, 2),
      ),
    );
    await tester.tap(find.byTooltip('Inbox, 4 waiting'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Might be the same as Cash spend, ₹450 on 2 Oct 2026',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Same one'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for you (2)'), findsOneWidget);
    final counted = await _counted(container);
    expect(counted.where((t) => t.amountPaise == 45000), hasLength(1));
  });

  testWidgets('paste a bank SMS to add a payment', (tester) async {
    final container = await _open(tester);
    await tester.tap(find.byTooltip('Inbox, 3 waiting'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Paste a bank SMS'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'The message'),
      _teaSms,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read it'));
    await tester.pumpAndSettle();
    expect(find.text('teastall@ybl'), findsOneWidget);
    expect(find.text('−₹20'), findsOneWidget);
    await tester.tap(find.text('Add it'));
    await tester.pumpAndSettle();
    expect(find.text('₹20 added.'), findsOneWidget);
    final added = (await _counted(container))
        .where((t) => t.amountPaise == 2000)
        .single;
    expect(added.vpa, 'teastall@ybl');
  });

  testWidgets('turn on SMS reading: bank messages join or add payments', (
    tester,
  ) async {
    final at = DateTime.utc(2026, 10, 6, 9);
    final sms = FakeSmsSource(
      messages: [
        SmsMessage(
          sender: 'JD-KOTAKB-S',
          body:
              'Sent Rs.450.00 from Kotak Bank AC X1234 to swiggy@ybl on '
              '01-10-26.UPI Ref 412233445566. Not you, '
              'https://kotak.com/KBANKT/Fraud',
          receivedAt: at,
        ),
        SmsMessage(sender: 'JD-KOTAKB-S', body: _teaSms, receivedAt: at),
      ],
    );
    final container = await _open(tester, sms: sms);
    await tester.tap(find.byTooltip('Inbox, 3 waiting'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add payments from bank SMS automatically'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Personal chats, OTPs'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Allow SMS access'),
      200,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow SMS access'));
    await tester.pumpAndSettle();
    expect(find.text('Read up to 6 Oct 2026.'), findsOneWidget);
    expect(
      find.text(
        '1 added, 1 joined to payments you had, 0 waiting in your inbox.',
      ),
      findsOneWidget,
    );
    // Six months back on the first read.
    expect(sms.reads.single, _now.subtract(const Duration(days: 180)));
    final tea = (await _counted(container))
        .where((t) => t.amountPaise == 2000)
        .single;
    expect(tea.vpa, 'teastall@ybl');

    // The next check starts where the last one ended, and adds nothing new.
    await tester.scrollUntilVisible(
      find.text('Check now'),
      200,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check now'));
    await tester.pumpAndSettle();
    expect(sms.reads.last, at);
    expect(find.textContaining('0 added'), findsOneWidget);
  });

  testWidgets('refusing SMS access leaves paste as the way in', (tester) async {
    await _open(tester, sms: FakeSmsSource(allows: false));
    await tester.tap(find.byTooltip('Inbox, 3 waiting'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set up'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Allow SMS access'),
      200,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow SMS access'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SMS access was not allowed'), findsOneWidget);
    expect(find.text('Allow SMS access'), findsOneWidget);
  });
}
