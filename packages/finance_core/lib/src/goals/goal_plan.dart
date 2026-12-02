import '../models/enums.dart';
import '../money/paise.dart';
import '../time/local_date.dart';
import 'financial_profile.dart';
import 'month_math.dart';

/// Room covers at least this share of the need: achievable.
const achievableRatio = 1.0;

/// Room covers at least this share: achievable with adjustments. Below it
/// the plan is called unrealistic.
const adjustableRatio = 0.75;

/// A budget lever never cuts a category by more than this percent of its
/// typical month.
const maxLeverCutPercent = 30;

/// What the goal maths needs from a goal.
final class GoalInput {
  const GoalInput({
    required this.id,
    required this.name,
    required this.target,
    required this.saved,
    required this.deadline,
    required this.priority,
    required this.status,
    required this.createdOn,
  });

  final String id;
  final String name;
  final Paise target;

  /// Money you've set aside for this goal so far.
  final Paise saved;

  /// The goal is due by the end of this day.
  final LocalDate deadline;

  /// 1 is high, 2 medium, 3 low.
  final int priority;
  final GoalStatus status;
  final LocalDate createdOn;

  Paise get remaining {
    final r = target - saved;
    return r.isNegative ? Paise.zero : r;
  }

  GoalInput copyWith({Paise? target, LocalDate? deadline, Paise? saved}) =>
      GoalInput(
        id: id,
        name: name,
        target: target ?? this.target,
        saved: saved ?? this.saved,
        deadline: deadline ?? this.deadline,
        priority: priority,
        status: status,
        createdOn: createdOn,
      );
}

/// Trimming one flexible category to help close a gap.
final class BudgetLever {
  const BudgetLever({
    required this.categoryId,
    required this.typical,
    required this.cut,
  });

  final String categoryId;

  /// The category's typical month.
  final Paise typical;

  /// How much less to spend each month.
  final Paise cut;

  /// The monthly limit that cut means.
  Paise get limit => typical - cut;
}

/// How one goal fits the room you have.
final class GoalAssessment {
  const GoalAssessment({
    required this.goal,
    required this.monthsLeft,
    required this.required,
    required this.allocated,
    required this.feasibility,
    required this.projectedCompletion,
    required this.reachableByDeadline,
    required this.levers,
  });

  final GoalInput goal;

  /// Monthly contributions left before the deadline; 0 when it has passed.
  final int monthsLeft;

  /// What to set aside each month to finish on time.
  final Paise required;

  /// This goal's share of your monthly room, after goals ranked above it.
  final Paise allocated;
  final Feasibility feasibility;

  /// When the goal is reached setting aside [allocated] a month; null when
  /// [allocated] is zero or the goal isn't planned.
  final LocalDate? projectedCompletion;

  /// What you'd have by the deadline at [allocated] a month.
  final Paise reachableByDeadline;

  /// Budget trims that could close [gap], biggest first.
  final List<BudgetLever> levers;

  /// How much more a month the goal needs than it gets.
  Paise get gap {
    final g = required - allocated;
    return g.isNegative ? Paise.zero : g;
  }

  /// [allocated] ÷ [required]; null when nothing is required.
  double? get ratio =>
      required.isZero ? null : allocated.value / required.value;
}

/// Every goal planned together against one month's room.
final class GoalsPlan {
  const GoalsPlan({
    required this.profile,
    required this.assessments,
    required this.totalRequired,
  });

  final FinancialProfile profile;

  /// By goal id, in priority order.
  final Map<String, GoalAssessment> assessments;

  /// What all active goals need each month together.
  final Paise totalRequired;

  /// The monthly room, or null when income is unknown.
  Paise? get capacity => profile.capacity;

  /// Room handed out; never more than [capacity].
  Paise get totalAllocated =>
      assessments.values.fold(Paise.zero, (a, g) => a + g.allocated);

  /// How much more the goals ask for than there is room for.
  Paise get conflict {
    final c = capacity;
    if (c == null) return Paise.zero;
    final d = totalRequired - c;
    return d.isNegative ? Paise.zero : d;
  }
}

/// The order goals get room in: priority, then the nearest deadline, then
/// the oldest goal. Never reordered silently.
int compareGoals(GoalInput a, GoalInput b) {
  var c = a.priority.compareTo(b.priority);
  if (c != 0) return c;
  c = a.deadline.compareTo(b.deadline);
  if (c != 0) return c;
  c = a.createdOn.compareTo(b.createdOn);
  return c != 0 ? c : a.id.compareTo(b.id);
}

/// Monthly contributions possible from [today] to [deadline]: one per
/// whole month, and at least one while the deadline hasn't passed.
int monthsLeft(LocalDate today, LocalDate deadline) {
  if (deadline.isBefore(today)) return 0;
  final m = wholeMonthsBetween(today, deadline);
  return m < 1 ? 1 : m;
}

/// Plans every goal against the profile's monthly room.
///
/// Active goals take room in [compareGoals] order, each up to what it
/// needs, so the room handed out never exceeds the room there is. Paused
/// and archived goals take none. [floors] are the lowest monthly amount
/// you want each category kept at; budget levers never go below them.
GoalsPlan planGoals(
  List<GoalInput> goals,
  FinancialProfile profile,
  LocalDate today, {
  Map<String, Paise> floors = const {},
}) {
  final capacity = profile.capacity;
  var room = capacity?.value ?? 0;
  var totalRequired = 0;
  final active = [
    for (final g in goals)
      if (g.status == GoalStatus.active) g,
  ]..sort(compareGoals);
  final out = <String, GoalAssessment>{};

  for (final g in active) {
    final left = monthsLeft(today, g.deadline);
    final remaining = g.remaining.value;
    final need = left == 0 ? remaining : ceilDiv(remaining, left);
    if (remaining > 0 && left > 0) totalRequired += need;
    final give = remaining == 0 || left == 0 ? 0 : (need < room ? need : room);
    room -= give;
    final allocated = Paise(give);
    final Feasibility f;
    if (remaining == 0) {
      f = Feasibility.reached;
    } else if (left == 0) {
      f = Feasibility.pastDue;
    } else if (capacity == null) {
      f = Feasibility.needsInfo;
    } else {
      final ratio = give / need;
      f = ratio >= achievableRatio
          ? Feasibility.achievable
          : ratio >= adjustableRatio
          ? Feasibility.needsAdjustment
          : Feasibility.unrealistic;
    }
    final gap = need - give;
    out[g.id] = GoalAssessment(
      goal: g,
      monthsLeft: left,
      required: Paise(need),
      allocated: allocated,
      feasibility: f,
      projectedCompletion: remaining == 0
          ? today
          : give > 0
          ? addMonths(today, ceilDiv(remaining, give))
          : null,
      reachableByDeadline: Paise(
        _min(g.target.value, g.saved.value + give * left),
      ),
      levers: gap > 0 && left > 0
          ? budgetLevers(profile, Paise(gap), floors: floors)
          : const [],
    );
  }
  for (final g in goals) {
    if (g.status == GoalStatus.active) continue;
    out[g.id] = GoalAssessment(
      goal: g,
      monthsLeft: monthsLeft(today, g.deadline),
      required: Paise.zero,
      allocated: Paise.zero,
      feasibility: g.remaining.isZero
          ? Feasibility.reached
          : Feasibility.notPlanned,
      projectedCompletion: null,
      reachableByDeadline: g.saved,
      levers: const [],
    );
  }
  return GoalsPlan(
    profile: profile,
    assessments: out,
    totalRequired: Paise(totalRequired),
  );
}

/// Up to three flexible categories to trim, biggest first, each by at most
/// [maxLeverCutPercent] of its typical month and never below its floor,
/// until [gap] is covered. Cuts are rounded up to whole ₹100.
List<BudgetLever> budgetLevers(
  FinancialProfile profile,
  Paise gap, {
  Map<String, Paise> floors = const {},
}) {
  var left = gap.value;
  final out = <BudgetLever>[];
  for (final (id, typical) in profile.flexibleByCategory) {
    if (left <= 0 || out.length == 3) break;
    final floor = floors[id]?.value ?? 0;
    final most = _min(
      typical.value * maxLeverCutPercent ~/ 100,
      typical.value - floor,
    );
    if (most < 10000) continue; // under ₹100 isn't worth suggesting
    var cut = _min(most, left);
    cut = _min(ceilDiv(cut, 10000) * 10000, most);
    out.add(BudgetLever(categoryId: id, typical: typical, cut: Paise(cut)));
    left -= cut;
  }
  return out;
}

/// A what-if: nothing is saved until you apply it.
final class WhatIf {
  const WhatIf({
    this.target,
    this.deadline,
    this.extraMonthly = Paise.zero,
    this.incomeChangePercent = 0,
  });

  final Paise? target;
  final LocalDate? deadline;

  /// More (or less) set aside each month, from trims you'd make.
  final Paise extraMonthly;

  /// Income up or down by this percent, e.g. -10.
  final int incomeChangePercent;
}

/// Re-plans every goal with [whatIf] applied to one goal and to your
/// income, and returns that goal's new assessment. Inputs aren't changed.
GoalAssessment? previewWhatIf(
  List<GoalInput> goals,
  FinancialProfile profile,
  LocalDate today,
  String goalId,
  WhatIf whatIf, {
  Map<String, Paise> floors = const {},
}) {
  final income = profile.income;
  final change =
      (income == null
          ? Paise.zero
          : income.percent(whatIf.incomeChangePercent)) +
      whatIf.extraMonthly;
  final changed = [
    for (final g in goals)
      g.id == goalId
          ? g.copyWith(target: whatIf.target, deadline: whatIf.deadline)
          : g,
  ];
  return planGoals(
    changed,
    profile.withCapacityChange(change),
    today,
    floors: floors,
  ).assessments[goalId];
}

/// A saved version of a goal's plan.
final class PlanSnapshot {
  const PlanSnapshot({
    required this.version,
    required this.madeOn,
    required this.startSaved,
    required this.monthlyTarget,
    required this.target,
    required this.deadline,
  });

  final int version;
  final LocalDate madeOn;

  /// What was set aside when the plan was made.
  final Paise startSaved;
  final Paise monthlyTarget;
  final Paise target;
  final LocalDate deadline;

  /// What the plan expects set aside by [day]: the start plus one monthly
  /// target per whole month since, up to the target.
  Paise expectedBy(LocalDate day) {
    final months = wholeMonthsBetween(madeOn, day);
    final e =
        startSaved.value + monthlyTarget.value * (months < 0 ? 0 : months);
    return Paise(_min(e, target.value));
  }
}

/// Actual against planned.
final class GoalProgress {
  const GoalProgress({
    required this.expected,
    required this.actual,
    required this.target,
    required this.paceCompletion,
    required this.series,
  });

  /// What the plan expected by today.
  final Paise expected;
  final Paise actual;
  final Paise target;

  /// When the goal is reached at the pace you've actually kept since the
  /// plan was made; null before a month has passed or with no money added.
  final LocalDate? paceCompletion;

  /// Month by month since the plan: (month end or today, planned, actual).
  final List<(LocalDate, Paise, Paise)> series;

  Paise get behindBy {
    final b = expected - actual;
    return b.isNegative ? Paise.zero : b;
  }

  Paise get aheadBy {
    final a = actual - expected;
    return a.isNegative ? Paise.zero : a;
  }

  /// Within a tenth of a month's target counts as on track.
  bool onTrack(Paise monthlyTarget) =>
      behindBy.value <= monthlyTarget.value ~/ 10;

  /// Quarters reached: 0 to 4 (25 %, 50 %, 75 %, 100 %).
  int get quarters =>
      target.isZero ? 4 : _min(4, actual.value * 4 ~/ target.value);
}

/// Compares money set aside ([contributions], dated, positive in and
/// negative out) with [plan].
GoalProgress progressOf({
  required PlanSnapshot plan,
  required List<(LocalDate, Paise)> contributions,
  required LocalDate today,
}) {
  int savedBy(LocalDate day) => contributions
      .where((c) => !c.$1.isAfter(day))
      .fold(0, (a, c) => a + c.$2.value);
  final actual = savedBy(today);
  final months = wholeMonthsBetween(plan.madeOn, today);
  final series = <(LocalDate, Paise, Paise)>[
    for (var i = 0; i <= months; i++)
      (
        addMonths(plan.madeOn, i),
        plan.expectedBy(addMonths(plan.madeOn, i)),
        Paise(savedBy(addMonths(plan.madeOn, i))),
      ),
    if (addMonths(plan.madeOn, months) != today)
      (today, plan.expectedBy(today), Paise(actual)),
  ];
  LocalDate? pace;
  final added = actual - plan.startSaved.value;
  final remaining = plan.target.value - actual;
  if (months >= 1 && added > 0 && remaining > 0) {
    pace = addMonths(today, ceilDiv(remaining * months, added));
  }
  return GoalProgress(
    expected: plan.expectedBy(today),
    actual: Paise(actual),
    target: plan.target,
    paceCompletion: pace,
    series: series,
  );
}

int _min(int a, int b) => a < b ? a : b;
