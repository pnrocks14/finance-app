import 'package:drift/drift.dart' show Value;
import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late FinanceDatabase db;
  late AiRepository ai;
  late String bank;
  var now = DateTime.utc(2026, 12, 4, 6);
  DateTime clock() => now;

  setUp(() async {
    now = DateTime.utc(2026, 12, 4, 6);
    db = openInMemoryFinanceDatabase();
    ai = AiRepository(db, clock: clock);
    bank = (await AccountsRepository(db, clock: clock).create(
      kind: AccountKind.bankAccount,
      institution: 'HDFC Bank',
      displayName: 'HDFC Savings',
      last4: '1234',
    )).id;
  });
  tearDown(() => db.close());

  Future<String> spend(int rupees) => ManualEntries(db, clock: clock).add(
    kind: EntryKind.expense,
    amount: Paise.rupees(rupees),
    accountId: bank,
    date: LocalDate(2026, 12, 1),
  );

  Future<CategorySuggestion> suggest(List<String> ids, String category) async {
    return CategorySuggestion(
      payee: PayeeToSort(
        key: 'k',
        name: 'Tea Stall',
        direction: Direction.debit,
        transactionIds: ids,
      ),
      categoryId: category,
      reason: 'Looks like a tea stall',
    );
  }

  Future<Transaction> tx(String id) =>
      (db.select(db.transactions)..where((t) => t.id.equals(id))).getSingle();

  Future<String> category() async =>
      (await db.select(db.categories).get()).first.id;

  Future<void> seed() async => seedCategoryRows(db, now);

  test('a suggestion changes nothing until you approve it', () async {
    await seed();
    final id = await spend(20);
    final cat = await category();
    final n = await ai.proposeCategories(
      [
        await suggest([id], cat),
      ],
      categoryNames: {cat: 'Food'},
      proposer: 'anthropic:test',
    );
    expect(n, 1);
    expect((await tx(id)).categoryId, isNull);
    final waiting = await ai.waiting();
    expect(waiting.single.status, ProposalStatus.proposed);
    expect(waiting.single.after['category_name'], 'Food');

    expect(await ai.approve(waiting.single.id), ApplyResult.applied);
    final t = await tx(id);
    expect(t.categoryId, cat);
    expect(t.categorizedBy, CategorizationMethod.manual);
    expect(await ai.waiting(), isEmpty);
    expect((await ai.auditEntries()).map((e) => e.event).toList().reversed, [
      AuditEvent.proposalCreated,
      AuditEvent.proposalApproved,
      AuditEvent.proposalApplied,
    ]);
    expect(await ai.auditIntact(), isTrue);
    // Approving again does nothing.
    expect(await ai.approve(waiting.single.id), ApplyResult.notWaiting);
  });

  test('rejecting leaves the transactions alone', () async {
    await seed();
    final id = await spend(20);
    await ai.proposeCategories(
      [
        await suggest([id], await category()),
      ],
      categoryNames: const {},
      proposer: 'anthropic:test',
    );
    final p = (await ai.waiting()).single;
    await ai.reject(p.id);
    expect((await tx(id)).categoryId, isNull);
    expect(await ai.waiting(), isEmpty);
    expect((await ai.auditEntries()).first.event, AuditEvent.proposalRejected);
  });

  test('a transaction changed since the suggestion makes it stale', () async {
    await seed();
    final a = await spend(20);
    final b = await spend(30);
    final cat = await category();
    await ai.proposeCategories(
      [
        await suggest([a, b], cat),
      ],
      categoryNames: const {},
      proposer: 'anthropic:test',
    );
    // You sort one by hand in the meantime.
    final other = (await db.select(db.categories).get()).last.id;
    await CategoryService(db, clock: clock).setCategory(b, other);
    final p = (await ai.waiting()).single;
    expect(await ai.approve(p.id), ApplyResult.stale);
    // Nothing was applied, not even to the untouched one.
    expect((await tx(a)).categoryId, isNull);
    expect((await tx(b)).categoryId, other);
    expect((await ai.auditEntries()).first.event, AuditEvent.proposalStale);
  });

  test('old proposals expire instead of applying', () async {
    await seed();
    final id = await spend(20);
    await ai.proposeCategories(
      [
        await suggest([id], await category()),
      ],
      categoryNames: const {},
      proposer: 'anthropic:test',
    );
    final p = (await ai.waiting()).single;
    now = now.add(proposalLifetime + const Duration(days: 1));
    expect(await ai.approve(p.id), ApplyResult.expired);
    expect((await tx(id)).categoryId, isNull);
    expect(await ai.waiting(), isEmpty);
  });

  test('the audit log notices tampering and refuses edits', () async {
    await seed();
    final id = await spend(20);
    await ai.proposeCategories(
      [
        await suggest([id], await category()),
      ],
      categoryNames: const {},
      proposer: 'anthropic:test',
    );
    await expectLater(
      db.customStatement("UPDATE audit_log SET actor = 'x'"),
      throwsA(anything),
    );
    expect(await ai.auditIntact(), isTrue);
  });

  test('request logs hold field names, never content', () async {
    await ai.logRequest(
      feature: 'categories',
      provider: 'anthropic',
      model: 'claude-opus-5-5',
      fieldsSent: categoryAskFields,
      outcome: 'ok',
      tokens: 150,
    );
    final r = (await ai.requests()).single;
    expect(r.fieldsSent, categoryAskFields);
    expect(r.tokenCount, 150);
    expect(Value(r.outcome).value, 'ok');
  });
}
