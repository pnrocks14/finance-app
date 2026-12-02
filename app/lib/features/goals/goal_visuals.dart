import 'package:finance_core/finance_core.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';

IconData goalKindIcon(GoalKind k) => switch (k) {
  GoalKind.purchase => Icons.shopping_bag_outlined,
  GoalKind.emergency => Icons.health_and_safety_outlined,
  GoalKind.travel => Icons.flight_takeoff_rounded,
  GoalKind.education => Icons.school_outlined,
  GoalKind.home => Icons.home_outlined,
  GoalKind.other => Icons.flag_outlined,
};

String goalKindLabel(GoalKind k) => switch (k) {
  GoalKind.purchase => 'Something to buy',
  GoalKind.emergency => 'Emergency fund',
  GoalKind.travel => 'Travel',
  GoalKind.education => 'Education',
  GoalKind.home => 'Home',
  GoalKind.other => 'Other',
};

String priorityLabel(int p) => switch (p) {
  1 => 'High',
  3 => 'Low',
  _ => 'Medium',
};

/// A short status in words, never colour alone.
String feasibilityLabel(Feasibility f) => switch (f) {
  Feasibility.achievable => 'On course',
  Feasibility.needsAdjustment => 'Needs a small change',
  Feasibility.unrealistic => 'Out of reach as planned',
  Feasibility.reached => 'Reached',
  Feasibility.pastDue => 'Date has passed',
  Feasibility.needsInfo => 'Needs your income',
  Feasibility.notPlanned => 'Paused',
};

IconData feasibilityIcon(Feasibility f) => switch (f) {
  Feasibility.achievable => Icons.check_circle_outline_rounded,
  Feasibility.needsAdjustment => Icons.tune_rounded,
  Feasibility.unrealistic => Icons.error_outline_rounded,
  Feasibility.reached => Icons.emoji_events_outlined,
  Feasibility.pastDue => Icons.event_busy_outlined,
  Feasibility.needsInfo => Icons.help_outline_rounded,
  Feasibility.notPlanned => Icons.pause_circle_outline_rounded,
};

Color feasibilityColor(Feasibility f, FinanceColors c) => switch (f) {
  Feasibility.achievable || Feasibility.reached => c.good,
  Feasibility.needsAdjustment || Feasibility.needsInfo => c.caution,
  Feasibility.unrealistic || Feasibility.pastDue => c.over,
  Feasibility.notPlanned => c.textSecondary,
};

/// An icon and a word for a goal's status.
class FeasibilityChip extends StatelessWidget {
  const FeasibilityChip(this.feasibility, {super.key});

  final Feasibility feasibility;

  @override
  Widget build(BuildContext context) {
    final color = feasibilityColor(feasibility, context.colors);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(feasibilityIcon(feasibility), size: 18, color: color),
        const SizedBox(width: Space.xs),
        Flexible(
          child: Text(
            feasibilityLabel(feasibility),
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

String inr(Paise p) => formatInr(p, paise: PaiseDisplay.never);

/// `12 months`, `1 month`.
String monthsText(int n) => '$n ${n == 1 ? 'month' : 'months'}';

/// `October 2026`, or `June to November 2026`, or `Nov 2025 to Apr 2026`.
String monthsSpan(LocalDate from, LocalDate to) {
  if (from == to) return monthYear(from);
  if (from.year == to.year) {
    return '${monthYear(from).split(' ').first} to ${monthYear(to)}';
  }
  return '${monthYear(from)} to ${monthYear(to)}';
}
