import 'package:finance_app/app/providers.dart';
import 'package:finance_app/features/goals/goal_providers.dart';
import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// A made-up October statement in HDFC's layout.
const _october = '''
Date,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,Closing Balance
01/10/26,UPI-SWIGGY-swiggy@ybl-YESB0000001-412233445566-Payment,0000412233445566,01/10/26,450.00,,"24,550.00"
02/10/26,NEFT CR-ICIC0000104-ACME TECHNOLOGIES PVT LTD-SALARY OCT-ICICN52026100212345,ICICN52026100212345,02/10/26,,"85,000.00","1,09,550.00"
03/10/26,UPI-BLINKIT-blinkit@ybl-YESB0000001-412233445577-Payment,0000412233445577,03/10/26,"2,000.00",,"1,07,550.00"
''';

final _now = DateTime.utc(2026, 11, 15, 6);

Future<ProviderContainer> _open(
  WidgetTester tester, {
  Future<void> Function(FinanceDatabase db)? seed,
}) async {
  final store = MemorySecretStore();
  await PinLock(store, iterations: 1000).setPin('4826');
  final container = testContainer(store, now: _now);
  addTearDown(container.dispose);
  final db = await container.read(databaseProvider.future);
  final account = await AccountsRepository(db).create(
    kind: AccountKind.bankAccount,
    institution: 'HDFC Bank',
    displayName: 'HDFC Savings',
  );
  await StatementImporter(db)
      .import(accountId: account.id, result: parseStatement(_october));
  await seed?.call(db);
  await pumpApp(tester, container);
  await typePin(tester, '4826');
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Goals'),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _keys(WidgetTester tester, String keys) async {
  for (final k in keys.split('')) {
    await tester.tap(find.text(k).last);
    await tester.pump();
  }
}

Finder get _list => find
    .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
    .first;

void main() {
  testWidgets('add a goal, see that it fits, and set money aside', (
    tester,
  ) async {
    final container = await _open(tester);
    expect(find.text('Room for goals each month'), findsOneWidget);
    // October: ₹85,000 in, ₹2,450 out.
    expect(find.text('₹82,550'), findsOneWidget);
    expect(find.text('No goals yet'), findsOneWidget);

    await tester.tap(find.text('Add a goal'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'What are you saving for?'),
      'Scooter',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'How much'),
      '1,20,000',
    );
    await tester.tap(find.text('Pick when you need it'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Ready by 15 Nov 2027'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Already set aside for it (optional)'),
      '20000',
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Add goal'),
      200,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    expect(find.text('On course'), findsOneWidget);
    expect(
      find.textContaining('Needs ₹8,333 a month for 12 months'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add goal'));
    await tester.pumpAndSettle();

    // The goal's own screen.
    expect(find.text('Scooter'), findsWidgets);
    expect(find.text('Can I make it?'), findsOneWidget);
    expect(find.text('On course'), findsOneWidget);
    expect(find.text('₹20,000'), findsWidgets);

    await tester.tap(find.text('Add money'));
    await tester.pumpAndSettle();
    await _keys(tester, '5000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('₹5,000 set aside for Scooter.'), findsOneWidget);
    expect(find.text('₹25,000'), findsWidgets);

    final view = container.read(goalsViewProvider)!;
    final goal = view.goals.values.single;
    expect(goal.savedPaise, 2500000);
    expect(view.plans[goal.id]!.single.monthlyTargetPaise, 833334);
    expect(view.contributions[goal.id], hasLength(2));

    // Previewing a what-if changes nothing.
    // Nothing is behind: the money set aside counts from today.
    expect(find.textContaining('behind plan'), findsNothing);
    final whatIf = find.widgetWithText(OutlinedButton, 'Try a what-if');
    await tester.scrollUntilVisible(whatIf, 200, scrollable: _list);
    await tester.pumpAndSettle();
    await tester.tap(whatIf);
    await tester.pumpAndSettle();
    expect(find.text('What if…'), findsOneWidget);
    final use = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Use this plan'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(use.onPressed, isNull);
  });

  testWidgets('a goal that does not fit shows the gap and ways to close it', (
    tester,
  ) async {
    await _open(
      tester,
      seed: (db) async {
        await GoalsRepository(db).create(
          name: 'Car',
          target: Paise.rupees(2000000),
          deadline: LocalDate(2027, 11, 15),
          priority: 1,
          plan: const PlanDraft(
            reason: PlanReason.created,
            monthlyTarget: Paise(16666667),
            feasibility: Feasibility.unrealistic,
            assumptions: {},
          ),
        );
      },
    );
    await tester.scrollUntilVisible(find.text('Car'), 200, scrollable: _list);
    await tester.pumpAndSettle();
    expect(find.text('Out of reach as planned'), findsOneWidget);
    expect(find.text('₹1,66,667 a month until November 2027'), findsOneWidget);

    await tester.tap(find.text('Car'));
    await tester.pumpAndSettle();
    expect(find.text('Short each month'), findsOneWidget);
    expect(find.text('₹84,117'), findsOneWidget); // 1,66,667 − 82,550
    await tester.scrollUntilVisible(
      find.text('Ways to close the gap'),
      200,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    // ₹20,00,000 at ₹82,550 a month: 25 months.
    expect(find.text('Move the date to December 2028'), findsOneWidget);
    expect(find.text('Aim for ₹9,90,600'), findsOneWidget);
  });

  testWidgets('the numbers screen explains the room and takes a reserve', (
    tester,
  ) async {
    final container = await _open(tester);
    await tester.tap(find.byTooltip('How plans are worked out'));
    await tester.pumpAndSettle();
    expect(find.text('Income'), findsOneWidget);
    expect(find.text('₹85,000'), findsWidgets);
    expect(
      find.text('Not very sure yet. Treat these figures as a first guess.'),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('Change Reserve'));
    await tester.pumpAndSettle();
    await _keys(tester, '10000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('₹72,550'), findsOneWidget);
    final settings = container.read(planningSettingsProvider).value!;
    expect(settings.reserve, Paise.rupees(10000));
  });
}
