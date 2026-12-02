import 'package:finance_core/finance_core.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/format.dart';
import 'sms_reader.dart';

/// Explains SMS reading before Android asks for the permission, and lets
/// you check now or turn it off.
class SmsScreen extends ConsumerWidget {
  const SmsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final s = ref.watch(smsReadingProvider);
    final controller = ref.read(smsReadingProvider.notifier);
    final out = s.last;
    return Scaffold(
      appBar: AppBar(title: const Text('Bank SMS')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Space.screen),
          children: [
            Text(
              s.working
                  ? 'Reading your bank SMS'
                  : 'Add payments from your bank SMS',
              style: theme.headlineSmall,
            ),
            const SizedBox(height: Space.m),
            for (final (icon, text) in const [
              (
                Icons.sms_outlined,
                'Your bank texts you for every payment. The app can read '
                    'those messages so payments show up without importing a '
                    'statement.',
              ),
              (
                Icons.filter_alt_outlined,
                'Only messages from bank sender ids (like VM-HDFCBK) are '
                    'read. Personal chats, OTPs and offers are skipped and '
                    'never stored.',
              ),
              (
                Icons.lock_outline_rounded,
                'Bank messages stay on this phone, in the encrypted '
                    'database. Nothing is sent anywhere, and the app never '
                    'sends SMS.',
              ),
              (
                Icons.link_rounded,
                'A message for a payment a statement already has is joined '
                    'to it, not added twice. Ones that might be repeats wait '
                    'in your inbox.',
              ),
              (
                Icons.history_rounded,
                'The first read goes back 6 months. After that the app '
                    'checks for new messages each time you open it.',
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
            const SizedBox(height: Space.m),
            if (s.on && !s.allowed)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: Text(
                  "Android isn't letting the app read SMS. Allow it again, "
                  'or turn it on in Settings > Apps > Finance > Permissions.',
                  style: theme.bodyMedium?.copyWith(color: c.caution),
                ),
              ),
            if (s.working) ...[
              AppCard(
                soft: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.busy
                          ? 'Checking your messages…'
                          : s.failed
                          ? "Couldn't read your messages this time."
                          : s.lastChecked == null
                          ? 'No bank messages yet.'
                          : 'Read up to '
                                '${formatShortDate(LocalDate.ofInstant(s.lastChecked!))}.',
                      style: theme.titleMedium,
                    ),
                    if (out != null && !s.busy) ...[
                      const SizedBox(height: Space.xs),
                      Text(
                        '${out.added} added, ${out.joined} joined to '
                        'payments you had, ${out.toReview} waiting in your '
                        'inbox.',
                        style: theme.bodyMedium,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: Space.l),
              PillButton(
                label: 'Check now',
                expand: true,
                onPressed: s.busy ? null : controller.check,
              ),
              const SizedBox(height: Space.s),
              PillButton(
                label: 'Stop reading SMS',
                kind: PillButtonKind.quiet,
                expand: true,
                onPressed: controller.turnOff,
              ),
              const SizedBox(height: Space.s),
              Text(
                'Stopping keeps what was already added. To remove the '
                'permission too, use Android Settings.',
                style: theme.bodySmall,
              ),
            ] else
              PillButton(
                label: 'Allow SMS access',
                expand: true,
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final ok = await controller.turnOn();
                  if (!ok) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'SMS access was not allowed. You can still paste '
                          'messages in the inbox.',
                        ),
                      ),
                    );
                  }
                },
              ),
          ],
        ),
      ),
    );
  }
}
