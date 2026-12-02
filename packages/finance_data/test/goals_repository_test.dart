import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter_test/flutter_test.dart';

const draft = PlanDraft(
  reason: PlanReason.created,
  monthlyTarget: Paise(3000000),
  feasibility: Feasibility.unrealistic,
  assumptions: {'income': 4500000, 'capacity': 1500000, 'months': 6},
);

void main() {
  late FinanceDatabase db;
  late GoalsRepository goals;
  var now = DateTime.utc(2026, 12, 2, 6);

  setUp(() {
    now = DateTime.utc(2026, 12, 2, 6);
    db = openInMemoryFinanceDatabase();
    goals = GoalsRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<String> vehicle() => goals.create(
    name: ' Vehicle ',
    target: Paise.rupees(400000),
    deadline: LocalDate(2027, 12, 2),
    kind: GoalKind.purchase,
    priority: 1,
    alreadySaved: Paise.rupees(40000),
    plan: draft,
  );

  test(
    'a new goal keeps what is set aside as a contribution, and a plan',
    () async {
      final id = await vehicle();
      final g = (await goals.find(id))!;
      expect(g.name, 'Vehicle');
      expect(g.savedPaise, 4000000);
      expect(g.priority, 1);
      expect(g.kind, GoalKind.purchase);
      expect(g.status, GoalStatus.active);

      final contributions = await goals.watchContributions().first;
      expect(contributions.single.amountPaise, 4000000);
      expect(contributions.single.note, 'Already set aside');

      final plan = (await goals.watchPlans().first).single;
      expect(plan.planVersion, 1);
      expect(plan.calcVersion, goalCalculationVersion);
      expect(plan.reason, PlanReason.created);
      expect(plan.startSavedPaise, 4000000);
      expect(plan.targetPaise, 40000000);
      expect(plan.madeOn, LocalDate(2026, 12, 2));
      expect(plan.assumptions['capacity'], 1500000);
    },
  );

  test('editing with a plan keeps the old version', () async {
    final id = await vehicle();
    await goals.update(
      id,
      target: Paise.rupees(300000),
      deadline: LocalDate(2028, 6, 2),
      plan: const PlanDraft(
        reason: PlanReason.edited,
        monthlyTarget: Paise(1350000),
        feasibility: Feasibility.achievable,
        assumptions: {},
      ),
    );
    await goals.update(id, name: 'Scooter');
    final plans = await goals.watchPlans().first;
    expect(plans.map((p) => p.planVersion), [1, 2]);
    expect(plans.last.targetPaise, 30000000);
    expect(plans.last.reason, PlanReason.edited);
    expect(plans.first.targetPaise, 40000000);
    final g = (await goals.find(id))!;
    expect(g.name, 'Scooter');
    expect(g.version, 3);
  });

  test('money in and out keeps the saved total in step', () async {
    final id = await vehicle();
    await goals.addMoney(id, Paise.rupees(15000), note: 'December');
    await goals.addMoney(id, Paise.rupees(-5000));
    expect((await goals.find(id))!.savedPaise, 5000000);
    final sum = (await goals.watchContributions().first).fold(
      0,
      (a, c) => a + c.amountPaise,
    );
    expect(sum, 5000000);
    expect(() => goals.addMoney(id, Paise.rupees(-60000)), throwsStateError);
    expect((await goals.find(id))!.savedPaise, 5000000);
  });

  test('rejects bad input', () async {
    expect(
      () => goals.create(
        name: ' ',
        target: Paise.rupees(1),
        deadline: LocalDate(2027, 1, 1),
        plan: draft,
      ),
      throwsArgumentError,
    );
    expect(
      () => goals.create(
        name: 'x',
        target: Paise.zero,
        deadline: LocalDate(2027, 1, 1),
        plan: draft,
      ),
      throwsArgumentError,
    );
    final id = await vehicle();
    expect(() => goals.update(id, priority: 4), throwsArgumentError);
    expect(() => goals.addMoney(id, Paise.zero), throwsArgumentError);
  });

  test('pause, resume and delete', () async {
    final id = await vehicle();
    await goals.setStatus(id, GoalStatus.paused);
    expect((await goals.find(id))!.status, GoalStatus.paused);
    await goals.setStatus(
      id,
      GoalStatus.active,
      plan: const PlanDraft(
        reason: PlanReason.resumed,
        monthlyTarget: Paise(100),
        feasibility: Feasibility.achievable,
        assumptions: {},
      ),
    );
    expect((await goals.watchPlans().first).last.reason, PlanReason.resumed);
    await goals.dismissAdvice('goal.behind|$id|2026-12');
    await goals.dismissAdvice('goals.compete|2026-12|1');
    await goals.delete(id);
    expect(await goals.find(id), isNull);
    expect(await goals.watchContributions().first, isEmpty);
    expect(await goals.watchPlans().first, isEmpty);
    expect(await goals.watchHiddenAdvice().first, {'goals.compete|2026-12|1'});
  });

  test('dismissed advice stays hidden; snoozed advice comes back', () async {
    await goals.dismissAdvice('a');
    await goals.snoozeAdvice('b', days: 7);
    expect(await goals.watchHiddenAdvice().first, {'a', 'b'});
    now = now.add(const Duration(days: 8));
    expect(await goals.watchHiddenAdvice().first, {'a'});
    await goals.snoozeAdvice('a');
    expect(await goals.watchHiddenAdvice().first, {'a'});
  });

  test('planning settings save and update one profile row', () async {
    expect((await goals.watchSettings().first).enteredIncome, isNull);
    await goals.saveSettings(
      PlanningSettings(
        enteredIncome: Paise.rupees(60000),
        reserve: Paise.rupees(3000),
      ),
    );
    await goals.saveSettings(
      PlanningSettings(
        reserve: Paise.rupees(5000),
        otherCommitments: Paise.rupees(4000),
      ),
    );
    final s = await goals.watchSettings().first;
    expect(s.enteredIncome, isNull);
    expect(s.reserve, Paise.rupees(5000));
    expect(s.otherCommitments, Paise.rupees(4000));
    expect(await db.select(db.userProfiles).get(), hasLength(1));
  });
}
