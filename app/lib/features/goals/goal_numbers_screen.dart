import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/amount_sheet.dart';
import 'goal_providers.dart';
import 'goal_visuals.dart';

/// Every figure the goal plans use, where it came from, and the three you
/// can set yourself. Worked out on this phone; nothing is sent anywhere.
class GoalNumbersScreen extends ConsumerWidget {
  const GoalNumbersScreen({super.key});

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref, {
    required String title,
    required String message,
    required Paise? initial,
    required PlanningSettings Function(PlanningSettings s, Paise? v) apply,
  }) async {
    final r = await showAmountSheet(
      context,
      title: title,
      message: message,
      initial: initial,
      canRemove: initial != null && initial > Paise.zero,
    );
    if (r == null) return;
    final repo = await ref.read(goalsRepositoryProvider.future);
    final now =
        ref.read(planningSettingsProvider).value ?? const PlanningSettings();
    await repo.saveSettings(apply(now, r.remove ? null : r.amount));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final view = ref.watch(goalsViewProvider);
    if (view == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final p = view.profile;
    final from = p.observedFrom;
    final to = p.observedTo;
    PlanningSettings withIncome(PlanningSettings s, Paise? v) =>
        PlanningSettings(
          enteredIncome: v,
          reserve: s.reserve,
          otherCommitments: s.otherCommitments,
        );
    PlanningSettings withReserve(PlanningSettings s, Paise? v) =>
        PlanningSettings(
          enteredIncome: s.enteredIncome,
          reserve: v ?? Paise.zero,
          otherCommitments: s.otherCommitments,
        );
    PlanningSettings withCommitments(PlanningSettings s, Paise? v) =>
        PlanningSettings(
          enteredIncome: s.enteredIncome,
          reserve: s.reserve,
          otherCommitments: v ?? Paise.zero,
        );

    final incomeNote = switch (p.incomeSource) {
      IncomeSource.observed => 'Your typical month (the median).',
      IncomeSource.observedConservative =>
        'Your income changes a lot, so a lower month is used: three in four '
            'of your months were at least this.',
      IncomeSource.entered => 'You entered this.',
      IncomeSource.unknown => 'No income found in your records.',
    };

    return Scaffold(
      appBar: AppBar(title: const Text('How plans are worked out')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          Space.s,
          Space.screen,
          Space.xxl,
        ),
        children: [
          Text(
            from == null || to == null
                ? 'There are no complete months of records yet.'
                : 'From ${p.months.length} complete '
                      '${p.months.length == 1 ? 'month' : 'months'} of records, '
                      '${monthsSpan(from, to)}. Typical means '
                      'the middle month, so one unusual month doesn\'t '
                      'change your plans.',
            style: theme.bodyMedium,
          ),
          const SizedBox(height: Space.m),
          AppCard(
            child: Column(
              children: [
                _Line(
                  'Income',
                  p.income == null ? 'Unknown' : inr(p.income!),
                  note: incomeNote,
                  onEdit: () => _edit(
                    context,
                    ref,
                    title: 'Your monthly income',
                    message:
                        'Take-home pay after tax. Remove it to go back to '
                        'your records.',
                    initial: view.profile.incomeSource == IncomeSource.entered
                        ? p.income
                        : null,
                    apply: withIncome,
                  ),
                  editLabel: p.incomeSource == IncomeSource.entered
                      ? 'Change'
                      : 'Enter',
                ),
                _Line(
                  'Essentials',
                  '− ${inr(p.essentials)}',
                  note: 'Rent, bills, insurance and other fixed categories.',
                ),
                _Line(
                  'Loans and EMIs',
                  '− ${inr(p.debt)}',
                  note: 'The Loans and EMIs category.',
                ),
                _Line(
                  'Everyday spending',
                  '− ${inr(p.flexible)}',
                  note: p.uncategorisedShare > 0
                      ? 'Flexible categories, plus spending with no category '
                            '(${(p.uncategorisedShare * 100).round()}% of '
                            'everything).'
                      : 'Flexible categories.',
                ),
                if (p.investing > Paise.zero)
                  _Line(
                    'Already investing',
                    '− ${inr(p.investing)}',
                    note: 'Kept as it is, not counted as free for goals.',
                  ),
                _Line(
                  'Other commitments',
                  '− ${inr(p.otherCommitments)}',
                  note:
                      'Payments not in your records, like an EMI from '
                      'another bank.',
                  onEdit: () => _edit(
                    context,
                    ref,
                    title: 'Other monthly commitments',
                    message: 'Regular payments your records don\'t show.',
                    initial: p.otherCommitments,
                    apply: withCommitments,
                  ),
                ),
                const Divider(),
                _Line(
                  'Left over',
                  p.surplus == null ? 'Unknown' : inr(p.surplus!),
                ),
                _Line(
                  'Reserve',
                  '− ${inr(p.reserve)}',
                  note: 'Kept back each month for emergencies, before goals.',
                  onEdit: () => _edit(
                    context,
                    ref,
                    title: 'Monthly reserve',
                    message:
                        'How much to keep back each month before any goal '
                        'gets money.',
                    initial: p.reserve,
                    apply: withReserve,
                  ),
                ),
                const Divider(),
                _Line(
                  'Room for goals',
                  p.capacity == null ? 'Unknown' : inr(p.capacity!),
                  strong: true,
                ),
              ],
            ),
          ),
          const SectionHeader('How sure this is'),
          Text(switch (p.confidence) {
            DataConfidence.high => 'Fairly sure: six months of fresh records.',
            DataConfidence.medium =>
              'Somewhat sure. More months of records would help.',
            DataConfidence.low =>
              'Not very sure yet. Treat these figures as a first guess.',
          }, style: theme.bodyMedium),
          for (final n in p.notes)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text('• ${_note(n)}', style: theme.bodySmall),
            ),
          if (p.months.isNotEmpty) ...[
            const SectionHeader('Month by month'),
            _MonthTable(p.months),
          ],
          const SizedBox(height: Space.l),
          Text(
            'Worked out on this phone from your records. Plans are '
            'estimates, not guarantees, and never suggest investments.',
            style: theme.bodySmall,
          ),
        ],
      ),
    );
  }
}

String _note(ProfileNote n) => switch (n) {
  ProfileNote.fewMonths => 'Fewer than three months of records.',
  ProfileNote.someMonths => 'Fewer than six months of records.',
  ProfileNote.staleRecords =>
    'Your newest record is over $staleAfterDays days old. Import a recent '
        'statement.',
  ProfileNote.manyUncategorised =>
    'Over a fifth of spending has no category, so it counts as everyday '
        'spending.',
  ProfileNote.irregularIncome => 'Your income changes a lot month to month.',
  ProfileNote.noIncome => 'No income found. Enter your monthly income.',
};

class _Line extends StatelessWidget {
  const _Line(
    this.label,
    this.value, {
    this.note,
    this.onEdit,
    this.editLabel = 'Change',
    this.strong = false,
  });

  final String label;
  final String value;
  final String? note;
  final VoidCallback? onEdit;
  final String editLabel;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: strong ? theme.titleMedium : theme.bodyLarge,
                ),
              ),
              Text(value, style: strong ? theme.titleLarge : theme.titleSmall),
            ],
          ),
          if (note != null || onEdit != null)
            Row(
              children: [
                Expanded(child: Text(note ?? '', style: theme.bodySmall)),
                if (onEdit != null)
                  TextButton(
                    onPressed: onEdit,
                    child: Text(editLabel, semanticsLabel: '$editLabel $label'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A plain table, so the figures can be read without a chart.
class _MonthTable extends StatelessWidget {
  const _MonthTable(this.months);

  final List<MonthFigures> months;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    TableRow row(List<String> cells, {TextStyle? style}) => TableRow(
      children: [
        for (final (i, c) in cells.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Text(
              c,
              style: style,
              textAlign: i == 0 ? TextAlign.start : TextAlign.end,
            ),
          ),
      ],
    );
    const short = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return Table(
      columnWidths: const {0: FlexColumnWidth(1.1)},
      children: [
        row(['Month', 'In', 'Out', 'Left'], style: theme.labelLarge),
        for (final m in months.reversed)
          row([
            '${short[m.month.month - 1]} ${m.month.year}',
            inr(m.income),
            inr(m.spent),
            '${m.left.isNegative ? '−' : ''}${inr(m.left.abs())}',
          ], style: theme.bodyMedium),
      ],
    );
  }
}
