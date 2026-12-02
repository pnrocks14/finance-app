import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/amount_sheet.dart';
import '../../common/format.dart';
import 'goal_providers.dart';
import 'goal_visuals.dart';

/// Sets money aside for a goal, or takes some back.
Future<void> showGoalMoneySheet(
  BuildContext context,
  WidgetRef ref, {
  required String goalId,
  required bool takeBack,
}) async {
  final goal = ref.read(goalsViewProvider)?.goals[goalId];
  if (goal == null) return;
  final r = await showAmountSheet(
    context,
    title: takeBack
        ? 'Take money back from ${goal.name}'
        : 'Set money aside for ${goal.name}',
    message: takeBack
        ? '${inr(Paise(goal.savedPaise))} is set aside now.'
        : 'A note in this app: nothing moves between your accounts. Keep '
              'the money wherever you save it.',
  );
  final amount = r?.amount;
  if (amount == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (takeBack && amount.value > goal.savedPaise) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Only ${inr(Paise(goal.savedPaise))} is set aside for ${goal.name}.',
        ),
      ),
    );
    return;
  }
  final repo = await ref.read(goalsRepositoryProvider.future);
  await repo.addMoney(goalId, takeBack ? -amount : amount);
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        takeBack
            ? '${inr(amount)} taken back from ${goal.name}.'
            : '${inr(amount)} set aside for ${goal.name}.',
      ),
    ),
  );
}

/// Try other dates, amounts and savings without changing anything until
/// you choose "Use this plan".
Future<void> showWhatIfSheet(BuildContext context, String goalId) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _WhatIfSheet(goalId: goalId),
    );

class _WhatIfSheet extends ConsumerStatefulWidget {
  const _WhatIfSheet({required this.goalId});

  final String goalId;

  @override
  ConsumerState<_WhatIfSheet> createState() => _WhatIfSheetState();
}

class _WhatIfSheetState extends ConsumerState<_WhatIfSheet> {
  int _months = 0;
  int _amountPercent = 0;
  int _extraRupees = 0;
  int _incomePercent = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final view = ref.watch(goalsViewProvider);
    final goal = view?.goals[widget.goalId];
    if (view == null || goal == null) return const SizedBox.shrink();
    final now = view.plan.assessments[goal.id];
    final deadline = addMonths(goal.deadline, _months);
    final target = Paise(goal.targetPaise).percent(100 + _amountPercent);
    final changesGoal = _months != 0 || _amountPercent != 0;
    final validDeadline = !deadline.isBefore(view.today);
    final preview = validDeadline
        ? view.preview(
            goal.id,
            WhatIf(
              deadline: deadline,
              target: target,
              extraMonthly: Paise.rupees(_extraRupees),
              incomeChangePercent: _incomePercent,
            ),
          )
        : null;

    String signed(int v, String unit) =>
        v == 0 ? 'No change' : '${v > 0 ? '+' : '−'}${v.abs()}$unit';

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          0,
          Space.screen,
          Space.l,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('What if…', style: theme.headlineSmall),
            const SizedBox(height: Space.xs),
            Text(
              'Previewing changes nothing. Only "Use this plan" saves a new '
              'date or amount.',
              style: theme.bodyMedium,
            ),
            _Slider(
              label: 'Move the date',
              value: _months.toDouble(),
              min: -12,
              max: 36,
              divisions: 48,
              shown: _months == 0
                  ? formatShortDate(goal.deadline)
                  : '${formatShortDate(deadline)} '
                        '(${signed(_months, _months.abs() == 1 ? ' month' : ' months')})',
              onChanged: (v) => setState(() => _months = v.round()),
            ),
            _Slider(
              label: 'Change the amount',
              value: _amountPercent.toDouble(),
              min: -50,
              max: 50,
              divisions: 20,
              shown: '${inr(target)} (${signed(_amountPercent, '%')})',
              onChanged: (v) => setState(() => _amountPercent = v.round()),
            ),
            _Slider(
              label: 'Set aside more each month',
              value: _extraRupees.toDouble(),
              min: 0,
              max: 50000,
              divisions: 100,
              shown: _extraRupees == 0
                  ? 'No change'
                  : '+${inr(Paise.rupees(_extraRupees))} a month',
              onChanged: (v) => setState(() => _extraRupees = v.round()),
            ),
            _Slider(
              label: 'If income changes',
              value: _incomePercent.toDouble(),
              min: -30,
              max: 30,
              divisions: 12,
              shown: signed(_incomePercent, '%'),
              onChanged: (v) => setState(() => _incomePercent = v.round()),
            ),
            const SizedBox(height: Space.m),
            AppCard(
              soft: true,
              child: preview == null
                  ? Text(
                      'That date has already passed.',
                      style: theme.bodyMedium,
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FeasibilityChip(preview.feasibility),
                        const SizedBox(height: Space.s),
                        _Compare(
                          'Needs each month',
                          now?.required,
                          preview.required,
                        ),
                        _Compare(
                          'Free for it each month',
                          now?.allocated,
                          preview.allocated,
                        ),
                        Text(
                          preview.projectedCompletion == null
                              ? 'No room left for it at this level.'
                              : 'Ready around '
                                    '${monthYear(preview.projectedCompletion!)}.',
                          style: theme.bodyMedium,
                        ),
                      ],
                    ),
            ),
            if (_extraRupees != 0 || _incomePercent != 0) ...[
              const SizedBox(height: Space.s),
              Text(
                'Saving more and income changes are for comparing only; the '
                'plan keeps using your records.',
                style: theme.bodySmall,
              ),
            ],
            const SizedBox(height: Space.l),
            PillButton(
              label: 'Use this plan',
              expand: true,
              onPressed: changesGoal && preview != null
                  ? () async {
                      final navigator = Navigator.of(context);
                      final repo = await ref.read(
                        goalsRepositoryProvider.future,
                      );
                      final a = view.assess(
                        goalInputOf(goal)
                            .copyWith(target: target, deadline: deadline),
                      );
                      await repo.update(
                        goal.id,
                        target: target,
                        deadline: deadline,
                        plan: view.draftFor(a, PlanReason.whatIfApplied),
                      );
                      navigator.pop();
                    }
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.shown,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String shown;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.titleSmall),
          Text(shown, style: theme.bodySmall),
          Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: shown,
            semanticFormatterCallback: (_) => '$label: $shown',
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _Compare extends StatelessWidget {
  const _Compare(this.label, this.before, this.after);

  final String label;
  final Paise? before;
  final Paise after;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.bodyMedium)),
          if (before != null && before != after)
            Text('${inr(before!)} → ', style: theme.bodySmall),
          Text(inr(after), style: theme.titleSmall),
        ],
      ),
    );
  }
}
