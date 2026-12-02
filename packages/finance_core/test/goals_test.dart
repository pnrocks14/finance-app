import 'dart:math';

import 'package:finance_core/finance_core.dart';
import 'package:test/test.dart';

LocalDate d(String iso) => LocalDate.parse(iso);
Paise r(int rupees) => Paise.rupees(rupees);

const classes = {
  Cat.rent: SpendClass.fixed,
  Cat.loans: SpendClass.fixed,
  Cat.foodDelivery: SpendClass.flexible,
  Cat.shopping: SpendClass.flexible,
  Cat.investments: SpendClass.transfer,
  Cat.salary: SpendClass.income,
};

MoneyMove move(
  String date,
  int rupees,
  TransactionFlow flow, [
  String? category,
]) => MoneyMove(
  date: d(date),
  amount: r(rupees),
  flow: flow,
  categoryId: category,
);

/// Six months, June to November 2026, like the document's worked example.
List<MoneyMove> steadyMonths({
  int income = 45000,
  int rent = 18000,
  int emi = 5000,
  int food = 0,
}) => [
  for (var m = 6; m <= 11; m++) ...[
    move(
      '2026-${m.toString().padLeft(2, '0')}-01',
      income,
      TransactionFlow.income,
      Cat.salary,
    ),
    move(
      '2026-${m.toString().padLeft(2, '0')}-03',
      rent,
      TransactionFlow.spend,
      Cat.rent,
    ),
    move(
      '2026-${m.toString().padLeft(2, '0')}-05',
      emi,
      TransactionFlow.spend,
      Cat.loans,
    ),
    if (food > 0)
      move(
        '2026-${m.toString().padLeft(2, '0')}-10',
        food,
        TransactionFlow.spend,
        Cat.foodDelivery,
      ),
  ],
];

GoalInput goal(
  String id, {
  int target = 400000,
  int saved = 40000,
  String deadline = '2027-12-02',
  int priority = 2,
  GoalStatus status = GoalStatus.active,
}) => GoalInput(
  id: id,
  name: id,
  target: r(target),
  saved: r(saved),
  deadline: d(deadline),
  priority: priority,
  status: status,
  createdOn: d('2026-12-01'),
);

final today = d('2026-12-02');

void main() {
  group('month maths', () {
    test('adds months and clamps to month end', () {
      expect(addMonths(d('2026-01-31'), 1), d('2026-02-28'));
      expect(addMonths(d('2026-12-02'), 12), d('2027-12-02'));
      expect(addMonths(d('2026-03-15'), -3), d('2025-12-15'));
    });

    test('counts whole months without off-by-one', () {
      expect(wholeMonthsBetween(d('2026-12-02'), d('2027-12-02')), 12);
      expect(wholeMonthsBetween(d('2026-12-02'), d('2027-12-01')), 11);
      expect(wholeMonthsBetween(d('2026-01-31'), d('2026-02-28')), 1);
      expect(wholeMonthsBetween(d('2026-12-02'), d('2026-12-31')), 0);
      expect(monthsLeft(d('2026-12-02'), d('2026-12-31')), 1);
      expect(monthsLeft(d('2026-12-02'), d('2026-12-01')), 0);
    });
  });

  group('financial profile', () {
    test('the worked example has ₹15,000 room for goals', () {
      final p = buildFinancialProfile(
        moves: steadyMonths(),
        classes: classes,
        today: today,
        otherCommitments: r(4000),
        reserve: r(3000),
      );
      expect(p.months, hasLength(6));
      expect(p.observedFrom, d('2026-06-01'));
      expect(p.observedTo, d('2026-11-01'));
      expect(p.income, r(45000));
      expect(p.incomeSource, IncomeSource.observed);
      expect(p.essentials, r(18000));
      expect(p.debt, r(5000));
      expect(p.surplus, r(18000));
      expect(p.capacity, r(15000));
      expect(p.confidence, DataConfidence.high);
      expect(p.savingsConsistency, 1.0);
    });

    test('leaves out the month in progress', () {
      final p = buildFinancialProfile(
        moves: [
          ...steadyMonths(),
          move('2026-12-01', 99999, TransactionFlow.income, Cat.salary),
        ],
        classes: classes,
        today: today,
      );
      expect(p.observedTo, d('2026-11-01'));
      expect(p.income, r(45000));
      expect(p.dataThrough, d('2026-12-01'));
    });

    test('uses a lower month when income swings', () {
      final moves = [
        for (final (m, amt) in [
          ('06', 20000),
          ('07', 90000),
          ('08', 30000),
          ('09', 80000),
          ('10', 25000),
          ('11', 60000),
        ])
          move('2026-$m-01', amt, TransactionFlow.income, Cat.salary),
      ];
      final p = buildFinancialProfile(
        moves: moves,
        classes: classes,
        today: today,
      );
      expect(p.incomeSource, IncomeSource.observedConservative);
      expect(p.income, r(25000));
      expect(p.notes, contains(ProfileNote.irregularIncome));
    });

    test('one big purchase doesn\'t become a monthly expense', () {
      final p = buildFinancialProfile(
        moves: [
          ...steadyMonths(food: 3000),
          move('2026-09-20', 80000, TransactionFlow.spend, Cat.shopping),
        ],
        classes: classes,
        today: today,
      );
      expect(p.flexible, r(3000));
    });

    test('refunds come off and transfers are ignored', () {
      final p = buildFinancialProfile(
        moves: [
          ...steadyMonths(food: 3000),
          for (var m = 6; m <= 11; m++) ...[
            move(
              '2026-${m.toString().padLeft(2, '0')}-12',
              1000,
              TransactionFlow.refund,
              Cat.foodDelivery,
            ),
            move(
              '2026-${m.toString().padLeft(2, '0')}-13',
              50000,
              TransactionFlow.transfer,
            ),
          ],
        ],
        classes: classes,
        today: today,
      );
      expect(p.flexible, r(2000));
      expect(p.income, r(45000));
    });

    test('investing counts as already committed', () {
      final p = buildFinancialProfile(
        moves: [
          ...steadyMonths(),
          for (var m = 6; m <= 11; m++)
            move(
              '2026-${m.toString().padLeft(2, '0')}-07',
              5000,
              TransactionFlow.spend,
              Cat.investments,
            ),
        ],
        classes: classes,
        today: today,
      );
      expect(p.investing, r(5000));
      expect(p.capacity, r(17000));
    });

    test('says when there is too little to go on', () {
      final p = buildFinancialProfile(
        moves: [move('2026-11-01', 45000, TransactionFlow.income, Cat.salary)],
        classes: classes,
        today: today,
      );
      expect(p.months, hasLength(1));
      expect(p.confidence, DataConfidence.low);
      expect(p.notes, contains(ProfileNote.fewMonths));

      final empty = buildFinancialProfile(
        moves: const [],
        classes: classes,
        today: today,
      );
      expect(empty.income, isNull);
      expect(empty.capacity, isNull);
      expect(empty.notes, contains(ProfileNote.noIncome));
    });

    test('entered income wins and stale records are flagged', () {
      final moves = [
        for (final m in ['01', '02', '03'])
          move('2026-$m-01', 45000, TransactionFlow.income, Cat.salary),
      ];
      final p = buildFinancialProfile(
        moves: moves,
        classes: classes,
        today: today,
        enteredIncome: r(60000),
      );
      expect(p.income, r(60000));
      expect(p.incomeSource, IncomeSource.entered);
      expect(p.notes, contains(ProfileNote.staleRecords));
      expect(p.observedTo, d('2026-03-01'));
    });

    test('uncategorised spending counts as flexible and is flagged', () {
      final p = buildFinancialProfile(
        moves: [
          ...steadyMonths(),
          for (var m = 6; m <= 11; m++)
            move(
              '2026-${m.toString().padLeft(2, '0')}-15',
              9000,
              TransactionFlow.spend,
            ),
        ],
        classes: classes,
        today: today,
      );
      expect(p.flexible, r(9000));
      expect(p.notes, contains(ProfileNote.manyUncategorised));
      expect(p.confidence, DataConfidence.medium);
      expect(p.flexibleByCategory, isEmpty);
    });

    test('is the same every time for the same records', () {
      final a = buildFinancialProfile(
        moves: steadyMonths(food: 2500),
        classes: classes,
        today: today,
      );
      final b = buildFinancialProfile(
        moves: steadyMonths(food: 2500).reversed,
        classes: classes,
        today: today,
      );
      expect(a.capacity, b.capacity);
      expect(a.flexibleByCategory, b.flexibleByCategory);
    });
  });

  group('planning', () {
    final profile = buildFinancialProfile(
      moves: steadyMonths(),
      classes: classes,
      today: today,
      otherCommitments: r(4000),
      reserve: r(3000),
    );

    test('the vehicle goal is currently unrealistic', () {
      final plan = planGoals([goal('vehicle')], profile, today);
      final a = plan.assessments['vehicle']!;
      expect(a.monthsLeft, 12);
      expect(a.required, r(30000));
      expect(a.allocated, r(15000));
      expect(a.gap, r(15000));
      expect(a.ratio, 0.5);
      expect(a.feasibility, Feasibility.unrealistic);
      expect(a.projectedCompletion, d('2028-12-02'));
      expect(a.reachableByDeadline, r(220000));
    });

    test('thresholds: 75% is "needs adjustment", 100% achievable', () {
      Feasibility at(int saved) => planGoals(
        [goal('g', target: 180000 + saved, saved: saved)],
        profile,
        today,
      ).assessments['g']!.feasibility;
      // 15,000 room against 15,000 a month.
      expect(at(0), Feasibility.achievable);
      // 15,000 against 20,000: 75%.
      final p = planGoals(
        [goal('g', target: 240000, saved: 0)],
        profile,
        today,
      );
      expect(p.assessments['g']!.feasibility, Feasibility.needsAdjustment);
      final q = planGoals(
        [goal('g', target: 241200, saved: 0)],
        profile,
        today,
      );
      expect(q.assessments['g']!.feasibility, Feasibility.unrealistic);
    });

    test('reached, past due, paused and unknown income', () {
      final noIncome = buildFinancialProfile(
        moves: const [],
        classes: classes,
        today: today,
      );
      final plan = planGoals(
        [
          goal('done', target: 1000, saved: 1000),
          goal('late', deadline: '2026-11-30'),
          goal('paused', status: GoalStatus.paused),
        ],
        profile,
        today,
      );
      expect(plan.assessments['done']!.feasibility, Feasibility.reached);
      expect(plan.assessments['late']!.feasibility, Feasibility.pastDue);
      expect(plan.assessments['late']!.allocated, Paise.zero);
      expect(plan.assessments['paused']!.feasibility, Feasibility.notPlanned);
      expect(plan.totalAllocated, Paise.zero);
      expect(
        planGoals([goal('x')], noIncome, today).assessments['x']!.feasibility,
        Feasibility.needsInfo,
      );
    });

    test('several goals share the room by priority and show the conflict', () {
      // The document's example: 18,000 room; 5,000 + 15,000 + 4,000 asked.
      final p = buildFinancialProfile(
        moves: steadyMonths(),
        classes: classes,
        today: today,
        otherCommitments: r(4000),
      );
      expect(p.capacity, r(18000));
      final plan = planGoals(
        [
          goal('travel', target: 48000, saved: 0, priority: 3),
          goal('emergency', target: 60000, saved: 0, priority: 1),
          goal('vehicle', target: 180000, saved: 0),
        ],
        p,
        today,
      );
      expect(plan.totalRequired, r(24000));
      expect(plan.conflict, r(6000));
      expect(plan.assessments.keys, ['emergency', 'vehicle', 'travel']);
      expect(plan.assessments['emergency']!.allocated, r(5000));
      expect(plan.assessments['vehicle']!.allocated, r(13000));
      expect(plan.assessments['travel']!.allocated, Paise.zero);
      expect(plan.assessments['travel']!.projectedCompletion, isNull);
    });

    test('never hands out more room than there is', () {
      final rnd = Random(7);
      for (var i = 0; i < 300; i++) {
        final p = profile.withCapacityChange(r(rnd.nextInt(40000) - 15000));
        final goals = [
          for (var j = 0; j < rnd.nextInt(6); j++)
            goal(
              'g$j',
              target: 1000 + rnd.nextInt(500000),
              saved: rnd.nextInt(200000),
              deadline: addMonths(today, rnd.nextInt(40) - 3).toIso(),
              priority: 1 + rnd.nextInt(3),
            ),
        ];
        final plan = planGoals(goals, p, today);
        expect(plan.totalAllocated <= (plan.capacity ?? Paise.zero), isTrue);
        for (final a in plan.assessments.values) {
          expect(a.goal.remaining.isNegative, isFalse);
          expect(a.allocated.isNegative, isFalse);
          expect(a.allocated <= a.required, isTrue);
        }
      }
    });

    test('budget levers trim flexible spending, never below the floor', () {
      final p = buildFinancialProfile(
        moves: [
          ...steadyMonths(food: 10000),
          for (var m = 6; m <= 11; m++)
            move(
              '2026-${m.toString().padLeft(2, '0')}-18',
              6000,
              TransactionFlow.spend,
              Cat.shopping,
            ),
        ],
        classes: classes,
        today: today,
      );
      final levers = budgetLevers(
        p,
        r(5000),
        floors: {Cat.foodDelivery: r(8000)},
      );
      expect(levers.map((l) => l.categoryId), [Cat.foodDelivery, Cat.shopping]);
      expect(levers[0].cut, r(2000)); // floor 8,000 of 10,000
      expect(levers[0].limit, r(8000));
      expect(levers[1].cut, r(1800)); // 30% of 6,000
      expect(budgetLevers(p, r(500)).single.cut, r(500));
    });

    test('a what-if previews without changing the goals', () {
      final goals = [goal('vehicle')];
      final later = previewWhatIf(
        goals,
        profile,
        today,
        'vehicle',
        WhatIf(deadline: d('2028-12-02')),
      )!;
      expect(later.required, r(15000));
      expect(later.feasibility, Feasibility.achievable);
      final saveMore = previewWhatIf(
        goals,
        profile,
        today,
        'vehicle',
        WhatIf(extraMonthly: r(15000)),
      )!;
      expect(saveMore.allocated, r(30000));
      final lessIncome = previewWhatIf(
        goals,
        profile,
        today,
        'vehicle',
        const WhatIf(incomeChangePercent: -10),
      )!;
      expect(lessIncome.allocated, r(10500));
      expect(goals.single.deadline, d('2027-12-02'));
      expect(
        planGoals(goals, profile, today).assessments['vehicle']!.required,
        r(30000),
      );
    });
  });

  group('progress', () {
    final plan = PlanSnapshot(
      version: 1,
      madeOn: d('2026-09-02'),
      startSaved: r(40000),
      monthlyTarget: r(30000),
      target: r(400000),
      deadline: d('2027-09-02'),
    );

    test('expects one monthly target per whole month', () {
      expect(plan.expectedBy(d('2026-09-02')), r(40000));
      expect(plan.expectedBy(d('2026-10-01')), r(40000));
      expect(plan.expectedBy(d('2026-10-02')), r(70000));
      expect(plan.expectedBy(d('2030-01-01')), r(400000));
    });

    test('behind plan, with the pace so far', () {
      final p = progressOf(
        plan: plan,
        contributions: [
          (d('2026-09-02'), r(40000)),
          (d('2026-10-05'), r(20000)),
          (d('2026-11-05'), r(20000)),
          (d('2026-11-20'), r(-5000)),
        ],
        today: today,
      );
      expect(p.expected, r(130000));
      expect(p.actual, r(75000));
      expect(p.behindBy, r(55000));
      expect(p.onTrack(r(30000)), isFalse);
      // 35,000 in 3 months; 325,000 left → 28 months.
      expect(p.paceCompletion, d('2029-04-02'));
      expect(p.series.first.$1, d('2026-09-02'));
      expect(p.series.last, (d('2026-12-02'), r(130000), r(75000)));
      expect(p.quarters, 0);
    });

    test('ahead of plan', () {
      final p = progressOf(
        plan: plan,
        contributions: [(d('2026-09-02'), r(140000))],
        today: today,
      );
      expect(p.aheadBy, r(10000));
      expect(p.onTrack(r(30000)), isTrue);
      expect(p.quarters, 1);
    });
  });

  group('advice', () {
    final profile = buildFinancialProfile(
      moves: [
        ...steadyMonths(food: 4000),
        move('2026-11-25', 4000, TransactionFlow.spend, Cat.foodDelivery),
      ],
      classes: classes,
      today: today,
      reserve: r(3000),
    );

    List<GoalAdvice> advise(
      List<GoalInput> goals, {
      Map<String, GoalProgress> progress = const {},
    }) => adviseGoals(
      plan: planGoals(goals, profile, today),
      progress: progress,
      monthlyTargets: {for (final g in goals) g.id: r(30000)},
      categoryNames: const {Cat.foodDelivery: 'Food delivery'},
      today: today,
    );

    test('a short goal gets a gap note and a spending nudge', () {
      final advice = advise([goal('vehicle', target: 500000, saved: 0)]);
      final ids = advice.map((a) => a.ruleId).toList();
      expect(ids, containsAll(['goal.short', 'spend.rise']));
      final rise = advice.firstWhere((a) => a.ruleId == 'spend.rise');
      expect(rise.categoryId, Cat.foodDelivery);
      expect(rise.evidence, contains('₹8,000'));
      expect(rise.action, AdviceAction.setBudget);
      expect(advice.first.severity, AdviceSeverity.attention);
    });

    test('nothing to say about a goal that fits', () {
      expect(advise([goal('small', target: 12000, saved: 0)]), isEmpty);
    });

    test('behind plan, milestones and competing goals', () {
      final behind = progressOf(
        plan: PlanSnapshot(
          version: 1,
          madeOn: d('2026-09-02'),
          startSaved: r(100000),
          monthlyTarget: r(30000),
          target: r(400000),
          deadline: d('2027-09-02'),
        ),
        contributions: [(d('2026-09-02'), r(100000))],
        today: today,
      );
      final advice = advise(
        [
          goal('a', target: 400000, saved: 100000),
          goal('b', target: 400000, saved: 0),
        ],
        progress: {'a': behind},
      );
      final ids = advice.map((a) => a.ruleId);
      expect(
        ids,
        containsAll(['goals.compete', 'goal.behind', 'goal.milestone']),
      );
      final b = advice.firstWhere((a) => a.ruleId == 'goal.behind');
      expect(b.key, 'goal.behind|a|2026-12');
      expect(b.why, 'Nothing has been added since the plan was made.');
    });

    test('the same inputs give the same advice', () {
      final a = advise([goal('vehicle', target: 500000, saved: 0)]);
      final b = advise([goal('vehicle', target: 500000, saved: 0)]);
      expect(a.map((x) => x.key), b.map((x) => x.key));
    });

    test('thin data is flagged', () {
      final thin = buildFinancialProfile(
        moves: const [],
        classes: classes,
        today: today,
      );
      final advice = adviseGoals(
        plan: planGoals(const [], thin, today),
        progress: const {},
        monthlyTargets: const {},
        categoryNames: const {},
        today: today,
      );
      expect(advice.single.ruleId, 'data.thin');
      expect(advice.single.title, 'Add your income to plan goals');
    });
  });
}
