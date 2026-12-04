import 'dart:convert';

import 'package:finance_app/app/providers.dart';
import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Future<void> _tap(WidgetTester tester, String text) async {
  // A snackbar from the last step can sit over the button.
  tester
      .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
      .clearSnackBars();
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text(text),
    200,
    scrollable: find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

// A made-up row for a payee the built-in dictionary doesn't know.
const _statement = '''
Date,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,Closing Balance
01/10/26,UPI-ZORBLAX TRADERS-zorblax@ybl-YESB0000001-412233445566-Payment,0000412233445566,01/10/26,20.00,,"9,980.00"
''';

final _now = DateTime.utc(2026, 10, 18, 6);

Future<ProviderContainer> _open(
  WidgetTester tester,
  AiTransport ai,
  MemorySecretStore store,
) async {
  await PinLock(store, iterations: 1000).setPin('4826');
  final container = testContainer(store, now: _now, ai: ai);
  addTearDown(container.dispose);
  final db = await container.read(databaseProvider.future);
  final account = await AccountsRepository(db).create(
    kind: AccountKind.bankAccount,
    institution: 'HDFC Bank',
    displayName: 'HDFC Savings',
    last4: '1234',
  );
  await StatementImporter(db)
      .import(accountId: account.id, result: parseStatement(_statement));
  // The built-in guesses are confident about this one; clear it so the
  // payee needs a category.
  await db.customStatement('UPDATE transactions SET category_id = NULL');
  await pumpApp(tester, container);
  await typePin(tester, '4826');
  return container;
}

void main() {
  testWidgets('keys, consent, then nothing changes until you approve', (
    tester,
  ) async {
    final sent = <AiHttpRequest>[];
    final store = MemorySecretStore();
    final container = await _open(tester, (r) async {
      sent.add(r);
      if (r.headers['x-api-key'] == 'bad-key') {
        return const AiHttpResponse(401, '{}');
      }
      final body = jsonDecode(r.body) as Map<String, Object?>;
      final prompt =
          ((body['messages']! as List).first as Map)['content']! as String;
      final text = prompt.contains('Payees:')
          ? {
              'suggestions': [
                {
                  'payee': 'p1',
                  'category_id': Cat.eatingOut,
                  'reason': 'Looks like food',
                },
              ],
            }
          : {'ok': true};
      return AiHttpResponse(
        200,
        jsonEncode({
          'model': 'claude-opus-5-5',
          'stop_reason': 'end_turn',
          'content': [
            {'type': 'text', 'text': jsonEncode(text)},
          ],
          'usage': {'input_tokens': 10, 'output_tokens': 5},
        }),
      );
    }, store);

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI helper'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'AI key'), 'bad-key');
    await tester.enterText(
      find.widgetWithText(TextField, 'Backup AI key (optional)'),
      'good-key',
    );
    await tester.tap(find.byTooltip('Save AI key'));
    await tester.tap(find.byTooltip('Save Backup AI key (optional)'));
    await tester.pumpAndSettle();
    expect(find.text('Saved on this phone'), findsNWidgets(2));
    // Keys are in secure storage only.
    expect(await store.read(SecretKeys.aiPrimaryKey), 'bad-key');

    await _tap(tester, 'Test the key');
    expect(find.text('The key works.'), findsOneWidget); // backup took over
    expect(sent.map((r) => r.headers['x-api-key']), ['bad-key', 'good-key']);

    await _tap(tester, 'Suggest categories');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Send to the AI?'), findsOneWidget);
    expect(find.textContaining('payee.name'), findsOneWidget);
    expect(sent, hasLength(2)); // nothing sent before you tap Send
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 suggestions to look at'), findsOneWidget);

    final db = await container.read(databaseProvider.future);
    expect((await db.select(db.transactions).get()).single.categoryId, isNull);

    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(find.text('Why: Looks like food'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing waiting'), findsOneWidget);
    expect(
      (await db.select(db.transactions).get()).single.categoryId,
      isNotNull,
    );
    // The request log has field names and no payee text.
    final logs = await db.select(db.aiRequests).get();
    expect(logs.map((l) => l.feature), containsAll(['key_test', 'categories']));
    expect(
      jsonEncode(logs.map((l) => l.fieldsSent).toList()),
      isNot(contains('Zorblax')),
    );
  });

  testWidgets('without a key the AI is not asked', (tester) async {
    var calls = 0;
    await _open(tester, (_) async {
      calls++;
      return const AiHttpResponse(200, '{}');
    }, MemorySecretStore());
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI helper'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Suggest categories');
    expect(find.text('Add an AI key first.'), findsOneWidget);
    expect(calls, 0);
  });
}
