import 'package:finance_core/finance_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'ai_providers.dart';

/// Shows exactly what would be sent, asks, and only then sends. Returns
/// after showing the result.
Future<void> suggestCategoriesWithAi(
  BuildContext context,
  WidgetRef ref,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final keys = ref.read(aiKeysProvider);
  if (!keys.primary && !keys.backup) {
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Add an AI key first.'),
        action: SnackBarAction(
          label: 'Set up',
          onPressed: () => router.push('/ai'),
        ),
      ),
    );
    return;
  }
  final payees = await payeesToSort(ref);
  if (!context.mounted) return;
  if (payees.isEmpty) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Nothing left to ask the AI about.')),
    );
    return;
  }
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (_) => _ConsentSheet(payees),
  );
  if (ok != true || !context.mounted) return;
  messenger.showSnackBar(
    const SnackBar(
      content: Text('Asking the AI…'),
      duration: Duration(seconds: 30),
    ),
  );
  final out = await askForCategories(ref, payees);
  messenger.hideCurrentSnackBar();
  if (out.failure != null) {
    messenger.showSnackBar(
      SnackBar(content: Text(failureMessage(out.failure!))),
    );
  } else if (out.proposed == 0) {
    messenger.showSnackBar(
      const SnackBar(content: Text("The AI wasn't sure about any of them.")),
    );
  } else {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '${out.proposed} suggestions to look at. Nothing changed yet.',
        ),
        action: SnackBarAction(
          label: 'Review',
          onPressed: () => router.push('/ai/proposals'),
        ),
      ),
    );
  }
}

class _ConsentSheet extends StatelessWidget {
  const _ConsentSheet(this.payees);

  final List<PayeeToSort> payees;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        shrinkWrap: true,
        children: [
          Text('Send to the AI?', style: theme.headlineSmall),
          const SizedBox(height: 12),
          Text(
            'This sends ${payees.length} payee names to Anthropic (Claude) to '
            'suggest categories. It is the only thing sent:',
            style: theme.bodyLarge,
          ),
          const SizedBox(height: 8),
          for (final f in categoryAskFields)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('• $f', style: theme.bodyMedium),
            ),
          const SizedBox(height: 8),
          Text(
            'No amounts, dates, accounts, messages or your name. The AI only '
            'suggests: nothing changes until you approve each one.',
            style: theme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Text('Payees', style: theme.titleSmall),
          const SizedBox(height: 4),
          Text(
            [for (final p in payees.take(12)) redactPayee(p.name)].join(', ') +
                (payees.length > 12 ? ' and ${payees.length - 12} more' : ''),
            style: theme.bodySmall,
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
