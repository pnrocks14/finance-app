import 'dart:math' as math;

import '../categories/seed_categories.dart';
import '../insights/month_summary.dart';
import '../models/enums.dart';
import '../money/paise.dart';
import '../time/local_date.dart';
import 'month_math.dart';

/// Bump whenever any goal formula changes, so saved plans say which maths
/// produced them.
const goalCalculationVersion = 1;

/// How far back the profile looks by default, in whole months.
const defaultObservationMonths = 6;

/// Records older than this many days make the profile "stale".
const staleAfterDays = 45;

/// Money in and out for one calendar month, split the way goal planning
/// needs it.
final class MonthFigures {
  const MonthFigures({
    required this.month,
    required this.income,
    required this.essentials,
    required this.debt,
    required this.flexible,
    required this.investing,
    required this.uncategorised,
    required this.flexibleByCategory,
  });

  /// The first day of the month.
  final LocalDate month;
  final Paise income;

  /// Spending in "fixed" categories (rent, bills, insurance…), except loans.
  final Paise essentials;

  /// Loans and EMIs.
  final Paise debt;

  /// Spending in "flexible" categories, plus anything uncategorised.
  final Paise flexible;

  /// Money paid into investment-type categories: already being saved, so
  /// it isn't free for a new goal unless you choose to redirect it.
  final Paise investing;

  /// The part of [flexible] with no category yet.
  final Paise uncategorised;

  /// [flexible] per category id (null for uncategorised).
  final Map<String?, Paise> flexibleByCategory;

  Paise get spent => essentials + debt + flexible + investing;

  /// Income left after everything that went out.
  Paise get left => income - spent;
}

/// Where the income figure came from.
enum IncomeSource {
  /// The median of observed months.
  observed,

  /// Income varies a lot, so a lower month (the 25th percentile) is used.
  observedConservative,

  /// You entered it.
  entered,

  /// No income in the records and none entered.
  unknown,
}

/// Why the profile is less certain than it could be.
enum ProfileNote {
  /// Fewer than three months of records.
  fewMonths,

  /// Between three and six months of records.
  someMonths,

  /// The newest record is more than [staleAfterDays] days old.
  staleRecords,

  /// More than a fifth of spending has no category, and is counted as
  /// flexible spending.
  manyUncategorised,

  /// Income swings from month to month; a lower month is used.
  irregularIncome,

  /// No income found; enter your monthly income to plan.
  noIncome,
}

enum DataConfidence { low, medium, high }

/// What the goal maths knows about your money, worked out from your records
/// and the few figures you entered. Every number says where it came from.
final class FinancialProfile {
  const FinancialProfile({
    required this.months,
    required this.dataThrough,
    required this.income,
    required this.incomeSource,
    required this.essentials,
    required this.debt,
    required this.flexible,
    required this.investing,
    required this.otherCommitments,
    required this.reserve,
    required this.savingsConsistency,
    required this.uncategorisedShare,
    required this.confidence,
    required this.notes,
    required this.flexibleByCategory,
  });

  /// The months looked at, oldest first. Complete months only.
  final List<MonthFigures> months;

  /// The date of the newest record, or null with no records.
  final LocalDate? dataThrough;

  /// Monthly income used for planning; null when unknown.
  final Paise? income;
  final IncomeSource incomeSource;

  /// Typical (median) monthly figures across [months].
  final Paise essentials;
  final Paise debt;
  final Paise flexible;
  final Paise investing;

  /// Commitments you entered that aren't in the records (an EMI paid from
  /// another bank, for example).
  final Paise otherCommitments;

  /// What you want kept back every month for emergencies before any goal
  /// gets money.
  final Paise reserve;

  /// Share of [months] where more came in than went out, 0 to 1.
  final double savingsConsistency;

  /// Share of spending with no category, 0 to 1.
  final double uncategorisedShare;
  final DataConfidence confidence;
  final List<ProfileNote> notes;

  /// Typical flexible spending per category id, biggest first. Uncategorised
  /// spending is left out: it can't be budgeted.
  final List<(String, Paise)> flexibleByCategory;

  /// Income less everything that goes out in a typical month; null when
  /// income is unknown.
  Paise? get surplus => income == null
      ? null
      : income! - essentials - debt - flexible - investing - otherCommitments;

  /// What's left for goals each month after the reserve; never negative.
  /// Null when income is unknown.
  Paise? get capacity {
    final s = surplus;
    if (s == null) return null;
    final c = s - reserve;
    return c.isNegative ? Paise.zero : c;
  }

  LocalDate? get observedFrom => months.isEmpty ? null : months.first.month;
  LocalDate? get observedTo => months.isEmpty ? null : months.last.month;

  /// Same records, different figures you entered.
  FinancialProfile withCapacityChange(Paise extra) => FinancialProfile(
    months: months,
    dataThrough: dataThrough,
    income: income == null ? null : income! + extra,
    incomeSource: incomeSource,
    essentials: essentials,
    debt: debt,
    flexible: flexible,
    investing: investing,
    otherCommitments: otherCommitments,
    reserve: reserve,
    savingsConsistency: savingsConsistency,
    uncategorisedShare: uncategorisedShare,
    confidence: confidence,
    notes: notes,
    flexibleByCategory: flexibleByCategory,
  );
}

/// Splits [moves] into [MonthFigures] for every month from [from] to [to].
List<MonthFigures> monthFigures(
  Iterable<MoneyMove> moves,
  Map<String, SpendClass> classes, {
  required LocalDate from,
  required LocalDate to,
}) {
  final first = monthOf(from);
  final last = monthOf(to);
  final count = monthIndex(last) - monthIndex(first) + 1;
  if (count <= 0) return const [];
  final income = List<int>.filled(count, 0);
  final essentials = List<int>.filled(count, 0);
  final debt = List<int>.filled(count, 0);
  final investing = List<int>.filled(count, 0);
  final flexible = List.generate(count, (_) => <String?, int>{});

  for (final m in moves) {
    final i = monthIndex(m.date) - monthIndex(first);
    if (i < 0 || i >= count) continue;
    final signed = switch (m.flow) {
      TransactionFlow.spend => m.amount.value,
      TransactionFlow.refund => -m.amount.value,
      TransactionFlow.income => 0,
      TransactionFlow.transfer => 0,
    };
    if (m.flow == TransactionFlow.income) {
      income[i] += m.amount.value;
      continue;
    }
    if (signed == 0) continue;
    final id = m.categoryId;
    final cls = id == null ? null : classes[id];
    if (id == Cat.loans) {
      debt[i] += signed;
    } else if (cls == SpendClass.fixed) {
      essentials[i] += signed;
    } else if (cls == SpendClass.transfer) {
      investing[i] += signed;
    } else {
      // Flexible, income-class spending and anything uncategorised or in a
      // category that no longer exists.
      final key = cls == null ? null : id;
      flexible[i][key] = (flexible[i][key] ?? 0) + signed;
    }
  }

  Paise pos(int v) => Paise(v < 0 ? 0 : v);
  return [
    for (var i = 0; i < count; i++)
      () {
        final byCat = {
          for (final e in flexible[i].entries)
            if (e.value > 0) e.key: Paise(e.value),
        };
        return MonthFigures(
          month: addMonths(first, i),
          income: Paise(income[i]),
          essentials: pos(essentials[i]),
          debt: pos(debt[i]),
          investing: pos(investing[i]),
          flexible: byCat.values.fold(Paise.zero, (a, b) => a + b),
          uncategorised: byCat[null] ?? Paise.zero,
          flexibleByCategory: byCat,
        );
      }(),
  ];
}

/// Builds the profile from your records.
///
/// Looks at up to [window] complete months, ending with the month before
/// [today] (or the month of the newest record, if records stop earlier).
/// Typical figures are medians, so one unusual month (a big one-off
/// purchase, a bonus) doesn't move the plan. When income swings by more
/// than a quarter around its average, the 25th percentile is used instead.
///
/// [classes] maps category id to its class; [enteredIncome], [reserve] and
/// [otherCommitments] are what you entered.
FinancialProfile buildFinancialProfile({
  required Iterable<MoneyMove> moves,
  required Map<String, SpendClass> classes,
  required LocalDate today,
  int window = defaultObservationMonths,
  Paise? enteredIncome,
  Paise reserve = Paise.zero,
  Paise otherCommitments = Paise.zero,
}) {
  LocalDate? newest;
  LocalDate? oldest;
  for (final m in moves) {
    if (m.date.isAfter(today)) continue;
    if (newest == null || m.date.isAfter(newest)) newest = m.date;
    if (oldest == null || m.date.isBefore(oldest)) oldest = m.date;
  }

  var months = const <MonthFigures>[];
  if (newest != null && oldest != null) {
    final thisMonth = monthOf(today);
    final end = monthOf(newest) == thisMonth
        ? previousMonth(thisMonth)
        : monthOf(newest);
    final windowStart = addMonths(end, -(window - 1));
    final start = monthOf(oldest).isAfter(windowStart)
        ? monthOf(oldest)
        : windowStart;
    if (!start.isAfter(end)) {
      months = monthFigures(moves, classes, from: start, to: end);
    }
  }

  final notes = <ProfileNote>[];
  Paise median(Iterable<Paise> values) => medianOf(values.toList());

  Paise? income;
  var source = IncomeSource.unknown;
  final incomes = [for (final m in months) m.income];
  if (enteredIncome != null && enteredIncome > Paise.zero) {
    income = enteredIncome;
    source = IncomeSource.entered;
  } else if (incomes.any((p) => p > Paise.zero)) {
    if (isIrregular(incomes)) {
      income = percentileOf(incomes, 25);
      source = IncomeSource.observedConservative;
      notes.add(ProfileNote.irregularIncome);
    } else {
      income = median(incomes);
      source = IncomeSource.observed;
    }
  } else {
    notes.add(ProfileNote.noIncome);
  }

  if (months.length < 3) {
    notes.insert(0, ProfileNote.fewMonths);
  } else if (months.length < window) {
    notes.insert(0, ProfileNote.someMonths);
  }
  final staleDays = newest?.daysUntil(today);
  if (staleDays != null && staleDays > staleAfterDays) {
    notes.add(ProfileNote.staleRecords);
  }
  final spentTotal = months.fold(0, (a, m) => a + m.spent.value);
  final uncatTotal = months.fold(0, (a, m) => a + m.uncategorised.value);
  final uncatShare = spentTotal == 0 ? 0.0 : uncatTotal / spentTotal;
  if (uncatShare > 0.2) notes.add(ProfileNote.manyUncategorised);

  final confidence =
      months.length >= 6 &&
          !notes.contains(ProfileNote.staleRecords) &&
          !notes.contains(ProfileNote.manyUncategorised) &&
          income != null
      ? DataConfidence.high
      : months.length >= 3 && income != null
      ? DataConfidence.medium
      : DataConfidence.low;

  final catIds = {
    for (final m in months)
      for (final id in m.flexibleByCategory.keys) ?id,
  };
  final byCategory = [
    for (final id in catIds)
      (
        id,
        median([
          for (final m in months) m.flexibleByCategory[id] ?? Paise.zero,
        ]),
      ),
  ]..removeWhere((e) => e.$2 <= Paise.zero);
  byCategory.sort((a, b) {
    final c = b.$2.value.compareTo(a.$2.value);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });

  return FinancialProfile(
    months: months,
    dataThrough: newest,
    income: income,
    incomeSource: source,
    essentials: median(months.map((m) => m.essentials)),
    debt: median(months.map((m) => m.debt)),
    flexible: median(months.map((m) => m.flexible)),
    investing: median(months.map((m) => m.investing)),
    otherCommitments: otherCommitments,
    reserve: reserve,
    savingsConsistency: months.isEmpty
        ? 0
        : months.where((m) => m.left > Paise.zero).length / months.length,
    uncategorisedShare: uncatShare,
    confidence: confidence,
    notes: notes,
    flexibleByCategory: byCategory,
  );
}

/// The middle value; the lower-middle one rounded toward it for an even
/// count, so the result is always whole paise.
Paise medianOf(List<Paise> values) {
  if (values.isEmpty) return Paise.zero;
  final sorted = [for (final v in values) v.value]..sort();
  final mid = sorted.length ~/ 2;
  if (sorted.length.isOdd) return Paise(sorted[mid]);
  return Paise((sorted[mid - 1] + sorted[mid]) ~/ 2);
}

/// The [p]th percentile by nearest rank (never interpolated).
Paise percentileOf(List<Paise> values, int p) {
  if (values.isEmpty) return Paise.zero;
  final sorted = [for (final v in values) v.value]..sort();
  final rank = ((p * sorted.length) + 99) ~/ 100; // ceil(p/100 × n)
  return Paise(sorted[(rank < 1 ? 1 : rank) - 1]);
}

/// True when monthly values swing by more than a quarter around their
/// mean (coefficient of variation above 0.25), with at least three months.
bool isIrregular(List<Paise> values) {
  if (values.length < 3) return false;
  final n = values.length;
  final mean = values.fold(0, (a, v) => a + v.value) / n;
  if (mean <= 0) return false;
  var sq = 0.0;
  for (final v in values) {
    final d = v.value - mean;
    sq += d * d;
  }
  final sd = math.sqrt(sq / n);
  return sd / mean > 0.25;
}
