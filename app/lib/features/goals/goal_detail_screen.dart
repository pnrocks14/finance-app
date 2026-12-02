import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/data_providers.dart';
import '../../common/amount_sheet.dart';
import '../../common/format.dart';
import 'advice_card.dart';
import 'goal_providers.dart';
import 'goal_sheets.dart';
import 'goal_visuals.dart';

/// One goal: can you make it, what to set aside, how you're doing, and
/// ways to close a gap.
class GoalDetailScreen extends ConsumerStatefulWidget {
  const GoalDetailScreen({
    super.key,
    required this.id,
    this.openWhatIf = false,
  });

  final String id;

  /// Opens the what-if sheet straight away, from a piece of advice.
  final bool openWhatIf;

  @override
  ConsumerState<GoalDetailScreen> createState() => _GoalDetailScreenState();
}

class _GoalDetailScreenState extends ConsumerState<GoalDetailScreen> {
  bool _openedWhatIf = false;

  Future<GoalsRepository> get _repo => ref.read(goalsRepositoryProvider.future);

  Future<void> _menu(String v, GoalsView view, Goal g) async {
    switch (v) {
      case 'edit':
        await context.push('/goals/${g.id}/edit');
      case 'pause':
        await (await _repo).setStatus(g.id, GoalStatus.paused);
      case 'resume':
        final a = view.assess(
          goalInputOf(g).copyWith().withStatus(GoalStatus.active),
        );
        await (await _repo).setStatus(
          g.id,
          GoalStatus.active,
          plan: view.draftFor(a, PlanReason.resumed),
        );
      case 'reached':
        await (await _repo).setStatus(g.id, GoalStatus.achieved);
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          useRootNavigator: true,
          builder: (context) => AlertDialog(
            title: Text('Delete ${g.name}?'),
            content: const Text(
              'Its plan and the money set aside for it in this app go too. '
              'Your transactions and accounts are not touched.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (ok != true || !mounted) return;
        final router = GoRouter.of(context);
        await (await _repo).delete(g.id);
        router.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final view = ref.watch(goalsViewProvider);
    final g = view?.goals[widget.id];
    if (view == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (g == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This goal has been removed.')),
      );
    }
    if (widget.openWhatIf && !_openedWhatIf) {
      _openedWhatIf = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => showWhatIfSheet(context, g.id),
      );
    }
    final a = view.plan.assessments[g.id]!;
    final advice = [
      for (final x in view.advice)
        if (x.goalId == g.id) x,
    ];
    final active = g.status == GoalStatus.active;
    return Scaffold(
      appBar: AppBar(
        title: Text(g.name),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Goal options',
            onSelected: (v) => _menu(v, view, g),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'edit', child: Text('Edit')),
              if (active)
                const PopupMenuItem(value: 'pause', child: Text('Pause'))
              else
                const PopupMenuItem(value: 'resume', child: Text('Resume')),
              if (g.status != GoalStatus.achieved)
                const PopupMenuItem(
                  value: 'reached',
                  child: Text('Mark as reached'),
                ),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          Space.s,
          Space.screen,
          Space.xxl,
        ),
        children: [
          _Header(g, a),
          const SizedBox(height: Space.m),
          _Feasibility(view, a),
          if (active && a.gap > Paise.zero) ...[
            const SectionHeader('Ways to close the gap'),
            _Options(view, a),
          ],
          if (active) ...[
            const SizedBox(height: Space.m),
            PillButton(
              label: 'Try a what-if',
              icon: Icons.tune_rounded,
              kind: PillButtonKind.secondary,
              expand: true,
              onPressed: () => showWhatIfSheet(context, g.id),
            ),
          ],
          if (advice.isNotEmpty) ...[
            const SectionHeader('Worth a look'),
            for (final x in advice) AdviceCard(x, key: ValueKey(x.key)),
          ],
          if (active && view.latestPlan(g.id) != null) ...[
            const SectionHeader('Plan and progress'),
            _PlanCard(view, a),
          ],
          _History(view, g),
          const SizedBox(height: Space.l),
          Text(adviceLimitation, style: theme.bodySmall),
        ],
      ),
    );
  }
}

extension on GoalInput {
  GoalInput withStatus(GoalStatus s) => GoalInput(
    id: id,
    name: name,
    target: target,
    saved: saved,
    deadline: deadline,
    priority: priority,
    status: s,
    createdOn: createdOn,
  );
}

class _Header extends ConsumerWidget {
  const _Header(this.g, this.a);

  final Goal g;
  final GoalAssessment a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final share = g.targetPaise == 0 ? 0.0 : g.savedPaise / g.targetPaise;
    final percent = (share * 100).clamp(0, 100).floor();
    return AppCard(
      child: Column(
        children: [
          Row(
            children: [
              ProgressRing(
                progress: share.clamp(0, 1),
                color: feasibilityColor(a.feasibility, c),
                size: 96,
                semanticLabel: '$percent% set aside',
                child: Text('$percent%', style: theme.titleMedium),
              ),
              const SizedBox(width: Space.l),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MoneyText(
                      Paise(g.savedPaise),
                      style: theme.headlineSmall,
                      paise: PaiseDisplay.never,
                    ),
                    Text(
                      'set aside of ${inr(Paise(g.targetPaise))}',
                      style: theme.bodyMedium,
                    ),
                    const SizedBox(height: Space.xs),
                    Text(
                      'By ${formatShortDate(g.deadline)} · '
                      '${priorityLabel(g.priority)} priority',
                      style: theme.bodySmall,
                    ),
                    Text(goalKindLabel(g.kind), style: theme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          if (g.note case final n?) ...[
            const SizedBox(height: Space.s),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(n, style: theme.bodyMedium),
            ),
          ],
          const SizedBox(height: Space.m),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  label: 'Add money',
                  icon: Icons.add_rounded,
                  onPressed: () => showGoalMoneySheet(
                    context,
                    ref,
                    goalId: g.id,
                    takeBack: false,
                  ),
                ),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: PillButton(
                  label: 'Take back',
                  kind: PillButtonKind.quiet,
                  onPressed: g.savedPaise == 0
                      ? null
                      : () => showGoalMoneySheet(
                          context,
                          ref,
                          goalId: g.id,
                          takeBack: true,
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Can you make it: the status, the numbers behind it and what they assume.
class _Feasibility extends StatelessWidget {
  const _Feasibility(this.view, this.a);

  final GoalsView view;
  final GoalAssessment a;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final p = view.profile;
    final when = a.projectedCompletion;
    final explain = switch (a.feasibility) {
      Feasibility.achievable =>
        'You have room for it: set aside ${inr(a.required)} each month.',
      Feasibility.needsAdjustment || Feasibility.unrealistic =>
        'It needs ${inr(a.required)} a month and ${inr(a.allocated)} is free '
            'for it, ${inr(a.gap)} short.'
            '${when == null ? '' : ' At ${inr(a.allocated)} a month it would be ready around ${monthYear(when)}.'}',
      Feasibility.reached => 'Everything is set aside. Well done.',
      Feasibility.pastDue =>
        'The date has passed with ${inr(a.goal.remaining)} still to go. '
            'Pick a new date to plan again.',
      Feasibility.needsInfo =>
        'Your records don\'t show an income yet. Enter your monthly income '
            'to see whether this fits.',
      Feasibility.notPlanned =>
        'Paused goals don\'t take any room. Resume it to plan again.',
    };
    final from = p.observedFrom;
    final to = p.observedTo;
    final through = p.dataThrough;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Can I make it?', style: theme.titleMedium),
          const SizedBox(height: Space.s),
          FeasibilityChip(a.feasibility),
          const SizedBox(height: Space.s),
          Text(explain, style: theme.bodyMedium),
          if (a.goal.status == GoalStatus.active && a.monthsLeft > 0) ...[
            const SizedBox(height: Space.m),
            _Row('Still to set aside', inr(a.goal.remaining)),
            _Row('Time left', monthsText(a.monthsLeft)),
            _Row('Needs each month', inr(a.required)),
            if (p.capacity != null) ...[
              _Row('Free for it each month', inr(a.allocated)),
              if (a.gap > Paise.zero) _Row('Short each month', inr(a.gap)),
            ],
          ],
          const SizedBox(height: Space.m),
          Text(
            [
                  if (from != null && to != null)
                    'Based on ${p.months.length} '
                        '${p.months.length == 1 ? 'month' : 'months'}, '
                        '${monthsSpan(from, to)}',
                  if (through != null)
                    'records up to ${formatShortDate(through)}',
                  'confidence ${p.confidence.name}',
                ]
                .join('; ')
                .replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase()),
            style: theme.bodySmall,
          ),
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => context.push('/goals/numbers'),
            child: const Text('See the numbers'),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.bodyMedium)),
          Text(value, style: theme.titleSmall),
        ],
      ),
    );
  }
}

/// Later date, smaller amount, or trimmed budgets. Each opens a preview or
/// a budget sheet; nothing changes on its own.
class _Options extends ConsumerWidget {
  const _Options(this.view, this.a);

  final GoalsView view;
  final GoalAssessment a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final g = a.goal;
    final when = a.projectedCompletion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (when != null)
          _OptionTile(
            icon: Icons.event_outlined,
            title: 'Move the date to ${monthYear(when)}',
            body: 'Keeps ${inr(g.target)} at the room you have now.',
          ),
        if (a.reachableByDeadline > g.saved)
          _OptionTile(
            icon: Icons.savings_outlined,
            title: 'Aim for ${inr(a.reachableByDeadline)}',
            body: 'What you can reach by ${monthYear(g.deadline)}.',
          ),
        _OptionTile(
          icon: Icons.trending_up_rounded,
          title: 'Find ${inr(a.gap)} more a month',
          body: 'From spending less, or by lowering another goal\'s priority.',
        ),
        for (final l in a.levers)
          if (view.categories[l.categoryId] case final cat?)
            _OptionTile(
              icon: Icons.content_cut_rounded,
              title: 'Spend ${inr(l.cut)} less on ${cat.name}',
              body:
                  'It\'s usually ${inr(l.typical)} a month. A '
                  '${inr(l.limit)} budget keeps it in check.',
              action: TextButton(
                onPressed: () async {
                  final r = await showAmountSheet(
                    context,
                    title: 'Monthly budget for ${cat.name}',
                    message:
                        'The same limit applies every month until you '
                        'change it.',
                    initial: l.limit,
                  );
                  if (r?.amount case final amount?) {
                    final repo = await ref.read(
                      budgetsRepositoryProvider.future,
                    );
                    await repo.setLimit(cat.id, amount);
                  }
                },
                child: const Text('Set budget'),
              ),
            ),
        Text(
          'Emergency savings and loans are never suggested to fill the gap.',
          style: theme.bodySmall,
        ),
      ],
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(body),
    trailing: action,
  );
}

class _PlanCard extends ConsumerWidget {
  const _PlanCard(this.view, this.a);

  final GoalsView view;
  final GoalAssessment a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final g = view.goals[a.goal.id]!;
    final plan = view.latestPlan(g.id)!;
    final progress = view.progress[g.id];
    final monthly = Paise(plan.monthlyTargetPaise);
    // Adding money changes the monthly need on its own; only a change in
    // your figures (or in whether it fits) makes the saved plan stale.
    final changed =
        a.feasibility != Feasibility.reached &&
        a.monthsLeft > 0 &&
        (a.feasibility != plan.feasibility ||
            plan.assumptions['capacity'] != view.profile.capacity?.value);
    final status = progress == null
        ? null
        : progress.onTrack(monthly)
        ? progress.aheadBy > Paise.zero
              ? 'Ahead of plan by ${inr(progress.aheadBy)}'
              : 'On track'
        : 'Behind plan by ${inr(progress.behindBy)}';
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Set aside ${inr(monthly)} a month', style: theme.titleMedium),
          Text(
            'Plan ${plan.planVersion}, made ${formatShortDate(plan.madeOn)} '
            '(${_reason(plan.reason)}), to reach '
            '${inr(Paise(plan.targetPaise))} by '
            '${formatShortDate(plan.deadline)}.',
            style: theme.bodySmall,
          ),
          if (progress != null && progress.series.length >= 2) ...[
            const SizedBox(height: Space.m),
            GoalTrack(
              planned: [for (final s in progress.series) s.$2],
              actual: [for (final s in progress.series) s.$3],
              startLabel: formatShortDate(progress.series.first.$1),
              endLabel: 'Today',
              semanticLabel:
                  'Set aside ${inr(progress.actual)}; the plan expected '
                  '${inr(progress.expected)} by now.',
            ),
          ],
          if (status != null && progress != null) ...[
            const SizedBox(height: Space.s),
            Text(
              status,
              style: theme.titleSmall?.copyWith(
                color: progress.onTrack(monthly) ? c.good : c.caution,
              ),
            ),
            Text(
              'The plan expected ${inr(progress.expected)} by now; '
              '${inr(progress.actual)} is set aside.',
              style: theme.bodySmall,
            ),
          ],
          if (changed) ...[
            const SizedBox(height: Space.m),
            Text(
              'Your income or spending figures have changed since this '
              'plan was made. Today it needs ${inr(a.required)} a month, '
              'with ${inr(a.allocated)} free for it.',
              style: theme.bodyMedium,
            ),
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () async {
                final repo = await ref.read(goalsRepositoryProvider.future);
                await repo.recordPlan(
                  g.id,
                  view.draftFor(a, PlanReason.recalculated),
                );
              },
              child: const Text('Update the plan'),
            ),
          ],
        ],
      ),
    );
  }
}

String _reason(PlanReason r) => switch (r) {
  PlanReason.created => 'when you added the goal',
  PlanReason.edited => 'after you edited it',
  PlanReason.whatIfApplied => 'from a what-if',
  PlanReason.recalculated => 'after your figures changed',
  PlanReason.resumed => 'when you resumed it',
};

class _History extends StatelessWidget {
  const _History(this.view, this.g);

  final GoalsView view;
  final Goal g;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final money = (view.contributions[g.id] ?? const []).reversed.toList();
    final plans = (view.plans[g.id] ?? const []).reversed.toList();
    if (money.isEmpty && plans.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (money.isNotEmpty) ...[
          const SectionHeader('Money set aside'),
          for (final m in money.take(12))
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${m.amountPaise < 0 ? '−' : '+'}'
                '${inr(Paise(m.amountPaise.abs()))}',
              ),
              subtitle: Text([formatShortDate(m.date), ?m.note].join(' · ')),
            ),
        ],
        if (plans.length > 1) ...[
          const SectionHeader('Earlier plans'),
          for (final p in plans.skip(1))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Text(
                'Plan ${p.planVersion}, ${formatShortDate(p.madeOn)}: '
                '${inr(Paise(p.monthlyTargetPaise))} a month for '
                '${inr(Paise(p.targetPaise))} by '
                '${formatShortDate(p.deadline)} '
                '(${_reason(p.reason)}).',
                style: theme.bodySmall,
              ),
            ),
        ],
      ],
    );
  }
}
