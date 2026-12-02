import 'package:finance_core/finance_core.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'advice_card.dart';
import 'goal_providers.dart';
import 'goal_visuals.dart';

/// Your goals: how much room you have each month, how each goal fits it,
/// and anything that needs a look.
class GoalsScreen extends ConsumerWidget {
  const GoalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(goalsViewProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Goals'),
        actions: [
          IconButton(
            tooltip: 'How plans are worked out',
            icon: const Icon(Icons.calculate_outlined),
            onPressed: () => context.push('/goals/numbers'),
          ),
        ],
      ),
      floatingActionButton: view == null || view.goals.isEmpty
          ? null
          : FloatingActionButton.extended(
              heroTag: 'add-goal',
              onPressed: () => context.push('/goals/new'),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New goal'),
            ),
      body: view == null
          ? const Center(child: CircularProgressIndicator())
          : view.goals.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(Space.screen),
              children: [
                _RoomCard(view),
                EmptyState(
                  title: 'No goals yet',
                  message:
                      'Name something you are saving for, how much and by '
                      'when. You\'ll see whether it fits and what to set '
                      'aside each month.',
                  actionLabel: 'Add a goal',
                  onAction: () => context.push('/goals/new'),
                ),
              ],
            )
          : _GoalsList(view),
    );
  }
}

class _GoalsList extends StatelessWidget {
  const _GoalsList(this.view);

  final GoalsView view;

  @override
  Widget build(BuildContext context) {
    final active = [
      for (final a in view.plan.assessments.values)
        if (a.goal.status == GoalStatus.active) a,
    ];
    final others = [
      for (final a in view.plan.assessments.values)
        if (a.goal.status != GoalStatus.active &&
            a.goal.status != GoalStatus.archived)
          a,
    ];
    final general = [
      for (final a in view.advice)
        if (a.goalId == null) a,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.screen,
        Space.s,
        Space.screen,
        96,
      ),
      children: [
        _RoomCard(view),
        if (general.isNotEmpty) ...[
          const SizedBox(height: Space.m),
          for (final a in general) AdviceCard(a, key: ValueKey(a.key)),
        ],
        if (active.isNotEmpty) ...[
          const SectionHeader('Saving for'),
          for (final a in active) _GoalCard(view, a),
        ],
        if (others.isNotEmpty) ...[
          const SectionHeader('Paused and reached'),
          for (final a in others) _GoalCard(view, a),
        ],
      ],
    );
  }
}

/// How much is free for goals each month, and how much is handed out.
class _RoomCard extends StatelessWidget {
  const _RoomCard(this.view);

  final GoalsView view;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final p = view.profile;
    final room = p.capacity;
    final from = p.observedFrom;
    final to = p.observedTo;
    return AppCard(
      onTap: () => context.push('/goals/numbers'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Room for goals each month', style: theme.titleMedium),
          const SizedBox(height: Space.xs),
          if (room == null)
            Text(
              'Not known yet. Import statements with your income, or enter '
              'your monthly income.',
              style: theme.bodyMedium,
            )
          else ...[
            MoneyText(
              room,
              style: theme.headlineMedium,
              paise: PaiseDisplay.never,
            ),
            const SizedBox(height: Space.xs),
            Text(
              'After typical spending, commitments'
              '${p.reserve > Paise.zero ? ' and a ${inr(p.reserve)} reserve' : ''}'
              '${from == null || to == null ? '' : ', from ${monthsSpan(from, to)}'}.',
              style: theme.bodySmall,
            ),
            if (view.goals.isNotEmpty) ...[
              const SizedBox(height: Space.s),
              Text(
                view.plan.conflict > Paise.zero &&
                        view.plan.assessments.values
                                    .where((a) => a.allocated < a.required)
                                    .length +
                                view.plan.assessments.values
                                    .where(
                                      (a) =>
                                          a.allocated > Paise.zero &&
                                          a.allocated >= a.required,
                                    )
                                    .length >
                            1
                    ? 'Your goals ask for ${inr(view.plan.totalRequired)}: '
                          '${inr(view.plan.conflict)} more than there is.'
                    : '${inr(view.plan.totalAllocated)} of it goes to your '
                          'goals.',
                style: theme.bodyMedium,
              ),
            ],
          ],
          const SizedBox(height: Space.s),
          Text(
            'See how it\'s worked out',
            style: theme.labelLarge?.copyWith(color: context.colors.primary),
          ),
        ],
      ),
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard(this.view, this.a);

  final GoalsView view;
  final GoalAssessment a;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final g = view.goals[a.goal.id]!;
    final share = g.targetPaise == 0 ? 0.0 : g.savedPaise / g.targetPaise;
    final progress = view.progress[g.id];
    final plan = view.latestPlan(g.id);
    final behind =
        progress != null &&
        plan != null &&
        !progress.onTrack(Paise(plan.monthlyTargetPaise));
    final percent = (share * 100).clamp(0, 100).floor();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: AppCard(
        onTap: () => context.push('/goals/${g.id}'),
        child: Row(
          children: [
            ProgressRing(
              progress: share.clamp(0, 1),
              color: feasibilityColor(a.feasibility, c),
              size: 64,
              thickness: 7,
              semanticLabel: '$percent% set aside',
              child: Icon(goalKindIcon(g.kind), size: 24),
            ),
            const SizedBox(width: Space.l),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(g.name, style: theme.titleMedium),
                  Text(
                    '${inr(Paise(g.savedPaise))} of '
                    '${inr(Paise(g.targetPaise))} · $percent%',
                    style: theme.bodyMedium,
                  ),
                  const SizedBox(height: Space.xs),
                  FeasibilityChip(a.feasibility),
                  if (g.status == GoalStatus.active &&
                      a.required > Paise.zero &&
                      a.monthsLeft > 0)
                    Text(
                      '${inr(a.required)} a month until '
                      '${monthYear(g.deadline)}',
                      style: theme.bodySmall,
                    ),
                  if (behind)
                    Text(
                      'Behind plan by ${inr(progress.behindBy)}',
                      style: theme.bodySmall?.copyWith(color: c.caution),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}
