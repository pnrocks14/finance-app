import 'package:finance_data/finance_data.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ai_providers.dart';

/// AI suggestions waiting for you. Each one says what would change and why;
/// nothing is applied until you tap Approve.
class ProposalsScreen extends ConsumerWidget {
  const ProposalsScreen({super.key});

  Future<void> _decide(
    BuildContext context,
    WidgetRef ref,
    Proposal p, {
    required bool approve,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final repo = await ref.read(aiRepositoryProvider.future);
    String? note;
    if (approve) {
      note = switch (await repo.approve(p.id)) {
        ApplyResult.applied => null,
        ApplyResult.stale =>
          'These transactions changed since the AI looked, so nothing was '
              'applied.',
        ApplyResult.expired => 'That suggestion had expired.',
        ApplyResult.notWaiting => 'Already dealt with.',
      };
    } else {
      await repo.reject(p.id);
    }
    ref.invalidate(waitingProposalsProvider);
    ref.invalidate(aiActivityProvider);
    if (note != null) messenger.showSnackBar(SnackBar(content: Text(note)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final list = ref.watch(waitingProposalsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('AI suggestions')),
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text("Couldn't load them.")),
        data: (items) => items.isEmpty
            ? const Center(
                child: EmptyState(
                  title: 'Nothing waiting',
                  message:
                      'Suggestions from the AI show up here for you to '
                      'approve or reject.',
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(Space.screen),
                children: [
                  for (final p in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.m),
                      child: AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${p.target['name']}',
                              style: theme.titleMedium,
                            ),
                            const SizedBox(height: Space.xs),
                            Text(
                              'Put ${p.after['transactions']} '
                              '${p.after['transactions'] == 1 ? 'transaction' : 'transactions'}'
                              ' in ${p.after['category_name']}',
                              style: theme.bodyLarge,
                            ),
                            if (p.rationale.isNotEmpty) ...[
                              const SizedBox(height: Space.xs),
                              Text(
                                'Why: ${p.rationale}',
                                style: theme.bodySmall,
                              ),
                            ],
                            const SizedBox(height: Space.s),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      _decide(context, ref, p, approve: false),
                                  child: const Text('Reject'),
                                ),
                                FilledButton(
                                  onPressed: () =>
                                      _decide(context, ref, p, approve: true),
                                  child: const Text('Approve'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
