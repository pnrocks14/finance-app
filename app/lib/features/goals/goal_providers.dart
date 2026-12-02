import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/data_providers.dart';
import '../../app/providers.dart';

/// The clock goals use, overridable in tests.
final goalsClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final goalsRepositoryProvider = FutureProvider<GoalsRepository>(
  (ref) async => GoalsRepository(
    await ref.watch(databaseProvider.future),
    clock: ref.watch(goalsClockProvider),
  ),
);

final goalsProvider = StreamProvider<List<Goal>>((ref) async* {
  final repo = await ref.watch(goalsRepositoryProvider.future);
  yield* repo.watchGoals();
});

final goalContributionsProvider = StreamProvider<List<GoalContribution>>((
  ref,
) async* {
  final repo = await ref.watch(goalsRepositoryProvider.future);
  yield* repo.watchContributions();
});

final goalPlansProvider = StreamProvider<List<GoalPlan>>((ref) async* {
  final repo = await ref.watch(goalsRepositoryProvider.future);
  yield* repo.watchPlans();
});

final planningSettingsProvider = StreamProvider<PlanningSettings>((ref) async* {
  final repo = await ref.watch(goalsRepositoryProvider.future);
  yield* repo.watchSettings();
});

final hiddenAdviceProvider = StreamProvider<Set<String>>((ref) async* {
  final repo = await ref.watch(goalsRepositoryProvider.future);
  yield* repo.watchHiddenAdvice();
});

/// Every transaction as a money move, for the financial profile.
final allMovesProvider = StreamProvider<List<MoneyMove>>((ref) async* {
  final repo = await ref.watch(transactionsRepositoryProvider.future);
  yield* repo
      .watchFiltered(const TransactionFilter(), limit: 1000000)
      .map(movesOf);
});

/// Today in India, from [goalsClockProvider].
final goalsTodayProvider = Provider<LocalDate>(
  (ref) => LocalDate.ofInstant(ref.watch(goalsClockProvider)()),
);

/// Everything the goal screens show, worked out together so every screen
/// agrees. Null while loading.
final class GoalsView {
  GoalsView({
    required this.today,
    required this.goals,
    required this.plan,
    required this.plans,
    required this.contributions,
    required this.progress,
    required this.advice,
    required this.categories,
    required this.floors,
  });

  final LocalDate today;

  /// Every goal by id, archived ones too.
  final Map<String, Goal> goals;
  final GoalsPlan plan;

  /// Plan versions per goal, oldest first.
  final Map<String, List<GoalPlan>> plans;

  /// Contributions per goal, oldest first.
  final Map<String, List<GoalContribution>> contributions;

  /// Against the latest plan, for active goals with one.
  final Map<String, GoalProgress> progress;

  /// Advice you haven't dismissed or snoozed.
  final List<GoalAdvice> advice;
  final Map<String, Category> categories;
  final Map<String, Paise> floors;

  FinancialProfile get profile => plan.profile;

  List<GoalInput> get inputs => [for (final g in goals.values) goalInputOf(g)];

  GoalPlan? latestPlan(String goalId) => plans[goalId]?.lastOrNull;

  /// The plan for [goalId] as it would be with [whatIf].
  GoalAssessment? preview(String goalId, WhatIf whatIf) =>
      previewWhatIf(inputs, profile, today, goalId, whatIf, floors: floors);

  /// Plans [draft] (a goal not saved yet, or a changed one) alongside the
  /// others.
  GoalAssessment assess(GoalInput draft) {
    final others = [
      for (final g in inputs)
        if (g.id != draft.id) g,
    ];
    return planGoals(
      [...others, draft],
      profile,
      today,
      floors: floors,
    ).assessments[draft.id]!;
  }

  /// The figures a saved plan records.
  Map<String, Object?> assumptions([GoalAssessment? a]) => {
    'calcVersion': goalCalculationVersion,
    'income': profile.income?.value,
    'incomeSource': profile.incomeSource.name,
    'essentials': profile.essentials.value,
    'debt': profile.debt.value,
    'flexible': profile.flexible.value,
    'investing': profile.investing.value,
    'otherCommitments': profile.otherCommitments.value,
    'reserve': profile.reserve.value,
    'capacity': profile.capacity?.value,
    'allocated': a?.allocated.value,
    'monthsFrom': profile.observedFrom?.toIso(),
    'monthsTo': profile.observedTo?.toIso(),
    'dataThrough': profile.dataThrough?.toIso(),
    'confidence': profile.confidence.name,
  };

  PlanDraft draftFor(GoalAssessment a, PlanReason reason) => PlanDraft(
    reason: reason,
    monthlyTarget: a.required,
    feasibility: a.feasibility,
    assumptions: assumptions(a),
  );
}

final goalsViewProvider = Provider<GoalsView?>((ref) {
  final goals = ref.watch(goalsProvider).value;
  final contributions = ref.watch(goalContributionsProvider).value;
  final plans = ref.watch(goalPlansProvider).value;
  final settings = ref.watch(planningSettingsProvider).value;
  final hidden = ref.watch(hiddenAdviceProvider).value;
  final moves = ref.watch(allMovesProvider).value;
  final categories = ref.watch(categoriesProvider).value;
  if (goals == null ||
      contributions == null ||
      plans == null ||
      settings == null ||
      hidden == null ||
      moves == null ||
      categories == null) {
    return null;
  }
  final today = ref.watch(goalsTodayProvider);
  final profile = buildFinancialProfile(
    moves: moves,
    classes: {for (final c in categories) c.id: c.spendClass},
    today: today,
    enteredIncome: settings.enteredIncome,
    reserve: settings.reserve,
    otherCommitments: settings.otherCommitments,
  );
  final floors = {
    for (final c in categories)
      if (c.floorPaise > 0) c.id: Paise(c.floorPaise),
  };
  final plan = planGoals(
    [for (final g in goals) goalInputOf(g)],
    profile,
    today,
    floors: floors,
  );
  final plansByGoal = <String, List<GoalPlan>>{};
  for (final p in plans) {
    (plansByGoal[p.goalId] ??= []).add(p);
  }
  final contributionsByGoal = <String, List<GoalContribution>>{};
  for (final c in contributions) {
    (contributionsByGoal[c.goalId] ??= []).add(c);
  }
  final progress = <String, GoalProgress>{};
  for (final g in goals) {
    final latest = plansByGoal[g.id]?.lastOrNull;
    if (g.status != GoalStatus.active || latest == null) continue;
    progress[g.id] = progressOf(
      plan: planSnapshotOf(latest),
      contributions: [
        for (final c in contributionsByGoal[g.id] ?? const <GoalContribution>[])
          (c.date, Paise(c.amountPaise)),
      ],
      today: today,
    );
  }
  final advice = adviseGoals(
    plan: plan,
    progress: progress,
    monthlyTargets: {
      for (final e in plansByGoal.entries)
        e.key: Paise(e.value.last.monthlyTargetPaise),
    },
    categoryNames: {for (final c in categories) c.id: c.name},
    today: today,
  ).where((a) => !hidden.contains(a.key)).toList();

  return GoalsView(
    today: today,
    goals: {for (final g in goals) g.id: g},
    plan: plan,
    plans: plansByGoal,
    contributions: contributionsByGoal,
    progress: progress,
    advice: advice,
    categories: {for (final c in categories) c.id: c},
    floors: floors,
  );
});
