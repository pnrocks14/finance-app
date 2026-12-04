import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'ai_flow.dart';
import 'ai_providers.dart';

/// Where you add your AI key, see what has been sent, and review
/// suggestions. The AI is only asked when you tap a button for it.
class AiScreen extends ConsumerWidget {
  const AiScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final keys = ref.watch(aiKeysProvider);
    final waiting = ref.watch(waitingProposalsProvider).value?.length ?? 0;
    final activity = ref.watch(aiActivityProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('AI helper')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Space.screen),
          children: [
            for (final (icon, text) in const [
              (
                Icons.touch_app_outlined,
                'The AI is only asked when you tap a button for it. Nothing '
                    'is sent in the background.',
              ),
              (
                Icons.fact_check_outlined,
                'It only suggests. Nothing changes until you approve each '
                    'suggestion, and every step is written to a log that '
                    "can't be edited.",
              ),
              (
                Icons.key_outlined,
                'Your key stays in secure storage on this phone. It is '
                    'never put in the database or backups.',
              ),
              (
                Icons.cloud_outlined,
                'Needs internet, and uses your own Anthropic account. Before '
                    'each request you see exactly what will be sent.',
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: c.primary),
                    const SizedBox(width: Space.m),
                    Expanded(child: Text(text, style: theme.bodyLarge)),
                  ],
                ),
              ),
            _KeyField(label: 'AI key', saved: keys.primary, backup: false),
            _KeyField(
              label: 'Backup AI key (optional)',
              saved: keys.backup,
              backup: true,
            ),
            const SizedBox(height: Space.s),
            PillButton(
              label: 'Test the key',
              kind: PillButtonKind.quiet,
              expand: true,
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final f = await testAiKeys(ref);
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      f == null ? 'The key works.' : failureMessage(f),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: Space.s),
            PillButton(
              label: 'Suggest categories',
              expand: true,
              onPressed: () => suggestCategoriesWithAi(context, ref),
            ),
            const SizedBox(height: Space.s),
            PillButton(
              label: waiting == 0
                  ? 'Suggestions to review'
                  : 'Suggestions to review ($waiting)',
              kind: PillButtonKind.quiet,
              expand: true,
              onPressed: () => context.push('/ai/proposals'),
            ),
            const SizedBox(height: Space.l),
            Text('What has been sent', style: theme.titleMedium),
            const SizedBox(height: Space.xs),
            if (activity.isEmpty)
              Text('Nothing yet.', style: theme.bodyMedium)
            else
              for (final r in activity)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Text(
                    '${r.createdAt.toLocal().toString().substring(0, 16)} · '
                    '${r.feature} · ${r.outcome}'
                    '${r.tokenCount == null ? '' : ' · ${r.tokenCount} tokens'}'
                    '${r.fieldsSent.isEmpty ? ' · no data sent' : ''}',
                    style: theme.bodySmall,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _KeyField extends ConsumerStatefulWidget {
  const _KeyField({
    required this.label,
    required this.saved,
    required this.backup,
  });

  final String label;
  final bool saved;
  final bool backup;

  @override
  ConsumerState<_KeyField> createState() => _KeyFieldState();
}

class _KeyFieldState extends ConsumerState<_KeyField> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keys = ref.read(aiKeysProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: TextField(
        controller: _controller,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: widget.saved ? 'Saved on this phone' : null,
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.saved)
                IconButton(
                  tooltip: 'Remove ${widget.label}',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => keys.remove(backup: widget.backup),
                ),
              IconButton(
                tooltip: 'Save ${widget.label}',
                icon: const Icon(Icons.check_rounded),
                onPressed: () async {
                  if (_controller.text.trim().isEmpty) return;
                  await keys.save(backup: widget.backup, key: _controller.text);
                  _controller.clear();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
