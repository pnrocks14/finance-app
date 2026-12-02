import '../insights/month_summary.dart';
import '../models/enums.dart';
import '../money/inr_format.dart';
import '../money/paise.dart';
import '../time/local_date.dart';
import 'financial_profile.dart';
import 'goal_plan.dart';

/// Shown under every piece of advice.
const adviceLimitation =
    'This is an estimate from your records and the assumptions shown, not a '
    'guarantee.';

enum AdviceSeverity { info, attention }

/// What tapping a piece of advice offers to do. Nothing changes until you
/// confirm on the screen it opens.
enum AdviceAction {
  /// Open the goal's what-if sheet.
  tryWhatIf,

  /// Set a monthly budget on [GoalAdvice.categoryId].
  setBudget,

  /// Change goal priorities or dates.
  reviewGoals,

  /// Add more months of records or enter income.
  improveData,

  /// Add money to the goal.
  addMoney,
}

/// One rule-based suggestion, with the facts that triggered it.
final class GoalAdvice {
  const GoalAdvice({
    required this.ruleId,
    required this.ruleVersion,
    required this.key,
    required this.severity,
    required this.title,
    required this.evidence,
    required this.why,
    required this.action,
    this.goalId,
    this.categoryId,
  });

  /// Stable rule name, e.g. `goal.behind`.
  final String ruleId;
  final int ruleVersion;

  /// Identifies this advice for these facts. Dismissing it hides only this
  /// key: when the facts change, a new key shows it again.
  final String key;
  final AdviceSeverity severity;
  final String title;

  /// The numbers that triggered it.
  final String evidence;

  /// What it means if nothing changes.
  final String why;
  final AdviceAction action;
  final String? goalId;
  final String? categoryId;
}

/// Evaluates the rules. Pure: same inputs, same advice, same order
/// (attention first, then by rule).
List<GoalAdvice> adviseGoals({
  required GoalsPlan plan,
  required Map<String, GoalProgress> progress,
  required Map<String, Paise> monthlyTargets,
  required Map<String, String> categoryNames,
  required LocalDate today,
}) {
  final out = <GoalAdvice>[];
  final profile = plan.profile;
  final month = monthOf(today).monthKey;
  String inr(Paise p) => formatInr(p, paise: PaiseDisplay.never);

  // Goals compete for the same money.
  if (plan.conflict > Paise.zero) {
    final active = plan.assessments.values
        .where(
          (a) => a.goal.status == GoalStatus.active && a.required > Paise.zero,
        )
        .length;
    if (active > 1) {
      out.add(
        GoalAdvice(
          ruleId: 'goals.compete',
          ruleVersion: 1,
          key: 'goals.compete|$month|${plan.conflict.value ~/ 100000}',
          severity: AdviceSeverity.attention,
          title: 'Your goals ask for more than you have room for',
          evidence:
              'Together they need ${inr(plan.totalRequired)} a month; there is '
              'room for ${inr(plan.capacity ?? Paise.zero)}.',
          why:
              'Higher-priority goals get room first, so the others fall '
              '${inr(plan.conflict)} a month short. Change priorities, move '
              'a date or lower an amount.',
          action: AdviceAction.reviewGoals,
        ),
      );
    }
  }

  for (final a in plan.assessments.values) {
    final g = a.goal;
    if (g.status != GoalStatus.active) continue;
    final p = progress[g.id];
    final target = monthlyTargets[g.id];

    // Behind the saved plan.
    if (p != null && target != null && !p.onTrack(target)) {
      final pace = p.paceCompletion;
      out.add(
        GoalAdvice(
          ruleId: 'goal.behind',
          ruleVersion: 1,
          key: 'goal.behind|${g.id}|$month',
          severity: AdviceSeverity.attention,
          goalId: g.id,
          title: '${g.name} is behind plan',
          evidence:
              'You have set aside ${inr(p.actual)}; the plan expected '
              '${inr(p.expected)} by now, ${inr(p.behindBy)} more.',
          why: pace == null
              ? 'Nothing has been added since the plan was made.'
              : 'At your pace so far it would be reached around '
                    '${monthYear(pace)}, against ${monthYear(g.deadline)}.',
          action: AdviceAction.tryWhatIf,
        ),
      );
    }

    // Didn't fit to begin with.
    if (a.feasibility == Feasibility.unrealistic ||
        a.feasibility == Feasibility.needsAdjustment) {
      final when = a.projectedCompletion;
      out.add(
        GoalAdvice(
          ruleId: 'goal.short',
          ruleVersion: 1,
          key: 'goal.short|${g.id}|$month|${a.gap.value ~/ 100000}',
          severity: AdviceSeverity.attention,
          goalId: g.id,
          title: '${g.name} needs ${inr(a.gap)} more a month',
          evidence:
              'It needs ${inr(a.required)} a month to be ready by '
              '${monthYear(g.deadline)}; ${inr(a.allocated)} is free for it.',
          why: when == null
              ? 'There is no room left for it after your other goals.'
              : 'At ${inr(a.allocated)} a month it would be ready around '
                    '${monthYear(when)}.',
          action: AdviceAction.tryWhatIf,
        ),
      );
    }

    // Milestones.
    if (p != null && p.quarters >= 1 && p.quarters < 4) {
      out.add(
        GoalAdvice(
          ruleId: 'goal.milestone',
          ruleVersion: 1,
          key: 'goal.milestone|${g.id}|${p.quarters}',
          severity: AdviceSeverity.info,
          goalId: g.id,
          title: '${g.name} is ${p.quarters * 25}% of the way',
          evidence: '${inr(p.actual)} of ${inr(g.target)} set aside.',
          why:
              'Next stop: ${(p.quarters + 1) * 25}%, at '
              '${inr(g.target.percent((p.quarters + 1) * 25))}.',
          action: AdviceAction.addMoney,
        ),
      );
    }
  }

  final needsRoom = plan.assessments.values.any(
    (a) =>
        a.gap > Paise.zero ||
        ((progress[a.goal.id]?.behindBy ?? Paise.zero) > Paise.zero),
  );
  final months = profile.months;
  if (months.length >= 3) {
    final last = months.last;
    final before = months.sublist(0, months.length - 1);

    // Flexible spending jumped last month.
    if (needsRoom) {
      for (final (id, _) in profile.flexibleByCategory) {
        final usual = medianOf([
          for (final m in before) m.flexibleByCategory[id] ?? Paise.zero,
        ]);
        final now = last.flexibleByCategory[id] ?? Paise.zero;
        final rise = now - usual;
        if (usual > Paise.zero &&
            now.value * 4 > usual.value * 5 &&
            rise >= Paise.rupees(1000)) {
          final name = categoryNames[id] ?? 'A category';
          out.add(
            GoalAdvice(
              ruleId: 'spend.rise',
              ruleVersion: 1,
              key: 'spend.rise|$id|${last.month.monthKey}',
              severity: AdviceSeverity.info,
              categoryId: id,
              title: '$name went up in ${monthYear(last.month)}',
              evidence:
                  '${inr(now)} against a usual ${inr(usual)}, '
                  '${inr(rise)} more.',
              why:
                  'A monthly budget for $name would show you as it fills, '
                  'and any money it saves can go to your goals.',
              action: AdviceAction.setBudget,
            ),
          );
          break; // one at a time
        }
      }
    }

    // Income fell last month.
    if (profile.incomeSource != IncomeSource.entered) {
      final usual = medianOf([for (final m in before) m.income]);
      if (usual > Paise.zero && last.income.value * 5 < usual.value * 4) {
        out.add(
          GoalAdvice(
            ruleId: 'income.drop',
            ruleVersion: 1,
            key: 'income.drop|${last.month.monthKey}',
            severity: AdviceSeverity.attention,
            title: 'Less came in during ${monthYear(last.month)}',
            evidence:
                '${inr(last.income)} against a usual ${inr(usual)}. Plans '
                'use the typical month, so one low month doesn\'t change them.',
            why:
                'If this is the new normal, enter your monthly income so the '
                'plans use it.',
            action: AdviceAction.improveData,
          ),
        );
      }
    }
  }

  // Not enough to go on.
  if (profile.confidence == DataConfidence.low ||
      profile.notes.contains(ProfileNote.staleRecords)) {
    final through = profile.dataThrough;
    out.add(
      GoalAdvice(
        ruleId: 'data.thin',
        ruleVersion: 1,
        key: 'data.thin|${through?.toIso() ?? 'none'}',
        severity: AdviceSeverity.info,
        title: profile.notes.contains(ProfileNote.noIncome)
            ? 'Add your income to plan goals'
            : 'Plans are based on little data',
        evidence: through == null
            ? 'There are no records yet.'
            : '${profile.months.length} complete '
                  '${profile.months.length == 1 ? 'month' : 'months'} of records, '
                  'up to ${monthYear(through)}.',
        why:
            'Import more statements or enter your monthly income for figures '
            'you can lean on.',
        action: AdviceAction.improveData,
      ),
    );
  }

  out.sort((a, b) {
    if (a.severity != b.severity) {
      return a.severity == AdviceSeverity.attention ? -1 : 1;
    }
    return 0;
  });
  return out;
}

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// `March 2028`.
String monthYear(LocalDate d) => '${_monthNames[d.month - 1]} ${d.year}';
