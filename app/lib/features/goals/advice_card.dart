import 'package:finance_core/finance_core.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/data_providers.dart';
import '../../common/amount_sheet.dart';
import 'goal_providers.dart';
import 'goal_sheets.dart';

/// One piece of goal advice: the facts behind it, what it means, and what
/// you can do. Nothing changes until you confirm on the screen it opens.
class AdviceCard extends ConsumerWidget {
  const AdviceCard(this.advice, {super.key});

  final GoalAdvice advice;

  String? get _actionLabel => switch (advice.action) {
    AdviceAction.tryWhatIf => 'Try a what-if',
    AdviceAction.setBudget => 'Set a budget',
    AdviceAction.improveData => 'See the numbers',
    AdviceAction.addMoney => 'Add money',
    AdviceAction.reviewGoals => null,
  };

  Future<void> _act(BuildContext context, WidgetRef ref) async {
    switch (advice.action) {
      case AdviceAction.tryWhatIf:
        if (advice.goalId case final id?) {
          await context.push('/goals/$id?whatif=1');
        }
      case AdviceAction.improveData:
        await context.push('/goals/numbers');
      case AdviceAction.addMoney:
        if (advice.goalId case final id?) {
          await showGoalMoneySheet(context, ref, goalId: id, takeBack: false);
        }
      case AdviceAction.setBudget:
        final id = advice.categoryId;
        final cat = id == null
            ? null
            : ref.read(goalsViewProvider)?.categories[id];
        if (cat == null) return;
        final r = await showAmountSheet(
          context,
          title: 'Monthly budget for ${cat.name}',
          message: 'The same limit applies every month until you change it.',
          initial: ref.read(budgetLimitsProvider).value?[cat.id],
        );
        if (r?.amount case final a?) {
          final repo = await ref.read(budgetsRepositoryProvider.future);
          await repo.setLimit(cat.id, a);
        }
      case AdviceAction.reviewGoals:
        break;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final attention = advice.severity == AdviceSeverity.attention;
    final label = _actionLabel;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: AppCard(
        soft: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  attention
                      ? Icons.priority_high_rounded
                      : Icons.lightbulb_outline_rounded,
                  color: attention ? c.caution : c.primary,
                  semanticLabel: attention ? 'Needs attention' : 'Tip',
                ),
                const SizedBox(width: Space.s),
                Expanded(child: Text(advice.title, style: theme.titleMedium)),
              ],
            ),
            const SizedBox(height: Space.s),
            Text(advice.evidence, style: theme.bodyMedium),
            const SizedBox(height: Space.xs),
            Text(advice.why, style: theme.bodyMedium),
            const SizedBox(height: Space.xs),
            Text(adviceLimitation, style: theme.bodySmall),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.s,
              children: [
                if (label != null)
                  FilledButton.tonal(
                    onPressed: () => _act(context, ref),
                    child: Text(label),
                  ),
                TextButton(
                  onPressed: () async =>
                      (await ref.read(goalsRepositoryProvider.future))
                          .snoozeAdvice(advice.key),
                  child: const Text('Not now'),
                ),
                TextButton(
                  onPressed: () async =>
                      (await ref.read(goalsRepositoryProvider.future))
                          .dismissAdvice(advice.key),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
