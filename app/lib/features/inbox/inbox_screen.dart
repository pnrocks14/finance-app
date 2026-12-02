import 'dart:async';

import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../common/format.dart';
import '../../common/widgets.dart';
import '../sms/sms_reader.dart';
import '../transactions/transactions_screen.dart' show displayName;
import 'inbox_providers.dart';
import 'sms_paste_sheet.dart';

/// The record inbox. Imported rows that might be repeats, or that sit where
/// a statement's balance stops adding up, wait here and count nowhere until
/// you add them. Also: whether each import adds up, questions about records
/// that may be missing, and rows you skipped.
class InboxScreen extends ConsumerWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inbox = ref.watch(inboxProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        actions: [
          IconButton(
            tooltip: 'Paste a bank SMS',
            icon: const Icon(Icons.sms_outlined),
            onPressed: () => showSmsPasteSheet(context),
          ),
          IconButton(
            tooltip: 'Import a statement',
            icon: const Icon(Icons.upload_file_rounded),
            onPressed: () => context.push('/import'),
          ),
        ],
      ),
      body: SafeArea(
        child: inbox.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) =>
              const Center(child: Text("Couldn't load your inbox.")),
          data: (view) => _Inbox(view),
        ),
      ),
    );
  }
}

class _Inbox extends ConsumerWidget {
  const _Inbox(this.view);

  final InboxView view;

  Future<RecordsRepository> _repo(WidgetRef ref) =>
      ref.read(recordsRepositoryProvider.future);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final clean = view.clean;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.screen,
        0,
        Space.screen,
        Space.xl,
      ),
      children: [
        const _SmsRow(),
        if (view.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: Space.xl),
            child: EmptyState(
              title: 'All caught up',
              message:
                  'Nothing is waiting. Imports that look like repeats or '
                  "don't add up will show here before they count.",
            ),
          ),
        if (view.pending.isNotEmpty) ...[
          SectionHeader('Waiting for you (${view.pending.length})'),
          Text(
            "These aren't counted in your totals, budgets or goals until you "
            'add them.',
            style: theme.bodyMedium,
          ),
          const SizedBox(height: Space.m),
          if (clean > 0) ...[
            PillButton(
              label: clean == 1
                  ? 'Add the 1 that looks fine'
                  : 'Add the $clean that look fine',
              expand: true,
              onPressed: () async => (await _repo(ref)).confirmClean(),
            ),
            const SizedBox(height: Space.m),
          ],
          for (final t in view.pending)
            _PendingCard(
              t,
              duplicateOf: view.duplicateOf[t.id],
              account: view.accountNames[t.accountId],
            ),
        ],
        if (view.checks.isNotEmpty) ...[
          const SectionHeader('Check-ups'),
          for (final c in view.checks) _CheckCard(c),
        ],
        if (view.batches.isNotEmpty) ...[
          const SectionHeader('Your imports'),
          for (final b in view.batches)
            _BatchRow(b, account: view.accountNames[b.batch.accountId]),
        ],
        if (view.skipped.isNotEmpty) ...[
          const SectionHeader('Skipped'),
          Text(
            "You chose not to add these. They don't count; put one back "
            'if you change your mind.',
            style: theme.bodyMedium,
          ),
          const SizedBox(height: Space.s),
          for (final t in view.skipped)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(displayName(t)),
              subtitle: Text(formatShortDate(t.localDate)),
              leading: SignedAmount(
                amount: Paise(t.amountPaise),
                direction: t.direction,
                muted: true,
              ),
              trailing: TextButton(
                onPressed: () async => (await _repo(ref)).restore([t.id]),
                child: const Text('Put back'),
              ),
            ),
        ],
      ],
    );
  }
}

class _PendingCard extends ConsumerWidget {
  const _PendingCard(this.t, {this.duplicateOf, this.account});

  final Transaction t;
  final Transaction? duplicateOf;
  final String? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final flags = t.reviewFlags.map((f) => f.toString()).toSet();
    final dup = duplicateOf;
    final isDup =
        dup != null && flags.contains(ReviewFlag.possibleDuplicate.wire);
    Future<RecordsRepository> repo() =>
        ref.read(recordsRepositoryProvider.future);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(displayName(t), style: theme.titleMedium)),
                SignedAmount(
                  amount: Paise(t.amountPaise),
                  direction: t.direction,
                ),
              ],
            ),
            Text(
              [formatShortDate(t.localDate), ?account].join(' · '),
              style: theme.bodySmall,
            ),
            const SizedBox(height: Space.s),
            if (isDup)
              _Flag(
                color: c.caution,
                icon: Icons.content_copy_rounded,
                text:
                    'Might be the same as ${displayName(dup)}, '
                    '${formatInr(Paise(dup.amountPaise))} on '
                    '${formatShortDate(dup.localDate)}, already in your '
                    'records.',
              ),
            if (flags.contains(ReviewFlag.balanceBreak.wire))
              _Flag(
                color: c.caution,
                icon: Icons.balance_rounded,
                text:
                    "The statement's balance stops adding up around here. "
                    'Check it against your bank before adding.',
              ),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.s,
              children: isDup
                  ? [
                      FilledButton.tonal(
                        onPressed: () async =>
                            (await repo()).merge(t.id, dup.id),
                        child: const Text('Same one'),
                      ),
                      TextButton(
                        onPressed: () async =>
                            (await repo()).keepSeparate(t.id),
                        child: const Text('Keep both'),
                      ),
                    ]
                  : [
                      FilledButton.tonal(
                        onPressed: () async => (await repo()).confirm([t.id]),
                        child: const Text('Add'),
                      ),
                      TextButton(
                        onPressed: () async => (await repo()).skip([t.id]),
                        child: const Text('Skip'),
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Flag extends StatelessWidget {
  const _Flag({required this.color, required this.icon, required this.text});

  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: Space.s),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    ),
  );
}

class _CheckCard extends ConsumerWidget {
  const _CheckCard(this.check);

  final RecordCheck check;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final canImport = switch (check.kind) {
      RecordCheckKind.periodGap ||
      RecordCheckKind.staleAccount ||
      RecordCheckKind.balanceMismatch => true,
      RecordCheckKind.regularMissing => false,
    };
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
                Icon(Icons.help_outline_rounded, color: c.primary),
                const SizedBox(width: Space.s),
                Expanded(child: Text(check.title, style: theme.titleMedium)),
              ],
            ),
            const SizedBox(height: Space.s),
            Text(check.evidence, style: theme.bodyMedium),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.s,
              children: [
                if (canImport)
                  FilledButton.tonal(
                    onPressed: () => context.push('/import'),
                    child: const Text('Import a statement'),
                  ),
                if (check.kind == RecordCheckKind.regularMissing)
                  FilledButton.tonal(
                    onPressed: () => context.push('/add'),
                    child: const Text('Add it myself'),
                  ),
                TextButton(
                  onPressed: () async =>
                      (await ref.read(recordsRepositoryProvider.future))
                          .dismissCheck(check.key),
                  child: const Text("It's fine"),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BatchRow extends ConsumerWidget {
  const _BatchRow(this.b, {this.account});

  final InboxBatch b;
  final String? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final batch = b.batch;
    final (label, color) = switch (b.balance) {
      StatementBalance.balanced => ('Adds up', c.good),
      StatementBalance.mismatch => (
        b.difference == null
            ? "Doesn't add up"
            : '${formatInr(b.difference!.abs())} off',
        c.caution,
      ),
      StatementBalance.unknown => ('No balances to check', c.textSecondary),
    };
    final period = batch.periodFrom == null || batch.periodTo == null
        ? null
        : formatPeriod(batch.periodFrom!, batch.periodTo!);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(account ?? 'Payment app statement'),
      subtitle: Text(
        [
          ?period,
          '${batch.createdCount} added, ${batch.matchedCount} joined',
        ].join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: theme.labelMedium?.copyWith(color: color)),
          PopupMenuButton<String>(
            tooltip: 'Import options',
            onSelected: (_) => unawaited(_undo(context, ref)),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'undo', child: Text('Undo this import')),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _undo(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        title: const Text('Undo this import?'),
        content: const Text(
          'Rows it added move to Skipped and stop counting. Payments it '
          'joined to ones you already had stay. You can put rows back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Undo import'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final n = await (await ref.read(recordsRepositoryProvider.future))
        .undoImport(b.batch.id);
    messenger.showSnackBar(
      SnackBar(
        content: Text('$n ${n == 1 ? 'row' : 'rows'} moved to Skipped.'),
      ),
    );
  }
}

/// Whether bank SMS are being read, and the way in to turn it on.
class _SmsRow extends ConsumerWidget {
  const _SmsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(smsReadingProvider);
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: AppCard(
        soft: true,
        onTap: () => context.push('/sms'),
        child: Row(
          children: [
            Icon(
              s.working ? Icons.mark_chat_read_outlined : Icons.sms_outlined,
              color: s.on && !s.allowed ? c.caution : c.primary,
            ),
            const SizedBox(width: Space.m),
            Expanded(
              child: Text(
                s.working
                    ? (s.busy
                          ? 'Checking your bank SMS…'
                          : 'Reading your bank SMS')
                    : s.on
                    ? 'SMS access is off in Android'
                    : 'Add payments from bank SMS automatically',
                style: theme.bodyLarge,
              ),
            ),
            Text(
              s.working ? 'Manage' : 'Set up',
              style: theme.labelLarge?.copyWith(color: c.primary),
            ),
          ],
        ),
      ),
    );
  }
}

/// An inbox button for app bars, with a badge when something is waiting.
class InboxButton extends ConsumerWidget {
  const InboxButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(inboxCountProvider);
    return IconButton(
      tooltip: n == 0 ? 'Inbox' : 'Inbox, $n waiting',
      onPressed: () => context.push('/inbox'),
      icon: Badge(
        isLabelVisible: n > 0,
        label: Text('$n'),
        child: const Icon(Icons.inbox_outlined),
      ),
    );
  }
}
