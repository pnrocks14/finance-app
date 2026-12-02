import '../goals/financial_profile.dart' show medianOf;
import '../goals/goal_advice.dart' show monthYear;
import '../goals/month_math.dart';
import '../insights/month_summary.dart';
import '../models/enums.dart';
import '../money/inr_format.dart';
import '../money/paise.dart';
import '../time/local_date.dart';

/// Days without records between two statements before it counts as a gap.
const gapAfterDays = 10;

/// An account whose newest record is older than this is flagged.
const accountStaleAfterDays = 40;

/// A regular payment or income may come this many days either side of its
/// usual day, and this many percent either side of its usual amount.
const recurringDayWindow = 5;
const recurringAmountPercent = 20;

/// The dates an imported statement covered for one account.
final class Coverage {
  const Coverage(this.accountId, this.from, this.to);

  final String accountId;
  final LocalDate from;
  final LocalDate to;
}

/// What the checks need from one confirmed transaction.
final class LedgerEntry {
  const LedgerEntry({
    required this.accountId,
    required this.date,
    required this.amount,
    required this.direction,
    required this.flow,
    this.categoryId,
    this.merchantKey,
    this.label,
  });

  final String? accountId;
  final LocalDate date;
  final Paise amount;
  final Direction direction;
  final TransactionFlow flow;
  final String? categoryId;
  final String? merchantKey;

  /// A name to show, such as the payee.
  final String? label;
}

/// A statement whose balances didn't add up.
final class StatementIssue {
  const StatementIssue({
    required this.batchId,
    required this.accountId,
    required this.from,
    required this.to,
    required this.difference,
  });

  final String batchId;
  final String? accountId;
  final LocalDate from;
  final LocalDate to;
  final Paise difference;
}

enum RecordCheckKind {
  periodGap,
  staleAccount,
  balanceMismatch,
  regularMissing,
}

/// A question about records that may be missing. Never creates or changes a
/// transaction: it only asks.
final class RecordCheck {
  const RecordCheck({
    required this.kind,
    required this.key,
    required this.title,
    required this.evidence,
    this.accountId,
    this.from,
    this.to,
    this.batchId,
  });

  final RecordCheckKind kind;

  /// Identifies this question for these facts, for dismissing it.
  final String key;
  final String title;
  final String evidence;
  final String? accountId;
  final LocalDate? from;
  final LocalDate? to;
  final String? batchId;
}

/// Looks for gaps between statements, accounts with old records,
/// statements that don't add up, and regular payments or income that
/// haven't shown up. Pure; cautious wording, since an expectation is not
/// proof.
List<RecordCheck> checkRecords({
  required List<Coverage> coverage,
  required List<LedgerEntry> entries,
  required List<StatementIssue> issues,
  required Map<String, String> accountNames,
  required LocalDate today,
}) {
  final out = <RecordCheck>[];
  String inr(Paise p) => formatInr(p, paise: PaiseDisplay.whenNonZero);
  String day(LocalDate d) => '${d.day} ${monthYear(d)}';
  String name(String? id) =>
      (id == null ? null : accountNames[id]) ?? 'An account';

  for (final i in issues) {
    final more = i.difference.isNegative ? 'less' : 'more';
    out.add(
      RecordCheck(
        kind: RecordCheckKind.balanceMismatch,
        key: 'records.balance|${i.batchId}',
        batchId: i.batchId,
        accountId: i.accountId,
        from: i.from,
        to: i.to,
        title:
            '${name(i.accountId)}\'s statement is ${inr(i.difference.abs())} off',
        evidence:
            'For ${day(i.from)} to ${day(i.to)}, the balance shows '
            '${inr(i.difference.abs())} $more than its rows explain. A row may '
            'be missing or misread. Nothing has been added to make it fit.',
      ),
    );
  }

  final byAccount = <String, List<Coverage>>{};
  for (final c in coverage) {
    (byAccount[c.accountId] ??= []).add(c);
  }
  final newestByAccount = <String, LocalDate>{};
  for (final e in byAccount.entries) {
    final spans = [...e.value]..sort((a, b) => a.from.compareTo(b.from));
    var end = spans.first.to;
    for (final s in spans.skip(1)) {
      final gapStart = end.addDays(1);
      final gapEnd = s.from.addDays(-1);
      if (gapStart.daysUntil(gapEnd) + 1 > gapAfterDays) {
        out.add(
          RecordCheck(
            kind: RecordCheckKind.periodGap,
            key: 'records.gap|${e.key}|${gapStart.toIso()}|${gapEnd.toIso()}',
            accountId: e.key,
            from: gapStart,
            to: gapEnd,
            title:
                'Nothing from ${name(e.key)} for '
                '${gapStart.daysUntil(gapEnd) + 1} days',
            evidence:
                'Your statements skip ${day(gapStart)} to ${day(gapEnd)}. If '
                'you have that statement, import it to fill the gap.',
          ),
        );
      }
      if (s.to.isAfter(end)) end = s.to;
    }
    newestByAccount[e.key] = end;
    final age = end.daysUntil(today);
    if (age > accountStaleAfterDays) {
      out.add(
        RecordCheck(
          kind: RecordCheckKind.staleAccount,
          key: 'records.stale|${e.key}|${end.toIso()}',
          accountId: e.key,
          from: end,
          title: '${name(e.key)} is $age days behind',
          evidence:
              'Its newest statement ends on ${day(end)}. Import a recent one '
              'to keep totals and goals accurate.',
        ),
      );
    }
  }

  out.addAll(_regularMissing(entries, newestByAccount, name, inr, day, today));
  return out;
}

List<RecordCheck> _regularMissing(
  List<LedgerEntry> entries,
  Map<String, LocalDate> newestByAccount,
  String Function(String?) name,
  String Function(Paise) inr,
  String Function(LocalDate) day,
  LocalDate today,
) {
  // Group by account, direction and payee (or category).
  final groups = <String, List<LedgerEntry>>{};
  for (final e in entries) {
    if (e.flow == TransactionFlow.transfer || e.accountId == null) continue;
    final who = e.merchantKey ?? e.categoryId;
    if (who == null) continue;
    (groups['${e.accountId}|${e.direction.wire}|$who'] ??= []).add(e);
  }
  final out = <RecordCheck>[];
  for (final g in groups.entries) {
    final list = g.value;
    final accountId = list.first.accountId!;
    final through = newestByAccount[accountId];
    if (through == null) continue;
    final months = {for (final e in list) monthIndex(e.date)};
    final last = months.reduce((a, b) => a > b ? a : b);
    // Seen in each of the three months up to the last one.
    if (!months.containsAll([last - 1, last - 2])) continue;
    final recent = [
      for (final e in list)
        if (monthIndex(e.date) >= last - 2) e,
    ];
    // One a month, at a similar amount and day.
    if (recent.length != 3) continue;
    final usual = medianOf([for (final e in recent) e.amount]);
    if (usual < Paise.rupees(500)) continue;
    final usualDay = ([for (final e in recent) e.date.day]..sort())[1];
    final steady = recent.every(
      (e) =>
          (e.amount - usual).abs().value * 100 <=
              usual.value * recurringAmountPercent &&
          (e.date.day - usualDay).abs() <= recurringDayWindow,
    );
    if (!steady) continue;

    final next = addMonths(monthOf(recent.last.date), 1);
    final dueDay = usualDay > next.daysInMonth ? next.daysInMonth : usualDay;
    final latestDue = LocalDate(
      next.year,
      next.month,
      dueDay,
    ).addDays(recurringDayWindow);
    // Only ask once the records cover the whole window, and not about the
    // future.
    if (through.isBefore(latestDue) || today.isBefore(latestDue)) continue;

    final label = recent.last.label ?? 'A regular payment';
    final income = list.first.direction == Direction.credit;
    out.add(
      RecordCheck(
        kind: RecordCheckKind.regularMissing,
        key: 'records.regular|${g.key}|${next.monthKey}',
        accountId: accountId,
        from: next,
        to: latestDue,
        title: income
            ? 'We haven\'t seen $label in ${monthYear(next)} yet'
            : 'We haven\'t seen your usual payment to $label in '
                  '${monthYear(next)}',
        evidence:
            'It ${income ? 'came in' : 'went out'} around the $usualDay'
            '${_ordinal(usualDay)} of each of the last three months, about '
            '${inr(usual)}, in ${name(accountId)}. Records there run to '
            '${day(through)}. Was it ${income ? 'received' : 'paid'} '
            'elsewhere, delayed or stopped?',
      ),
    );
  }
  return out;
}

String _ordinal(int d) {
  if (d >= 11 && d <= 13) return 'th';
  return switch (d % 10) {
    1 => 'st',
    2 => 'nd',
    3 => 'rd',
    _ => 'th',
  };
}
