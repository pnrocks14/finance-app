import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/data_providers.dart';
import '../../common/format.dart';
import '../../common/widgets.dart';
import '../transactions/transactions_screen.dart' show displayName;
import 'inbox_providers.dart';

/// Paste a bank SMS to add the payment it describes. The app doesn't read
/// your messages: you copy one in, see what it says, and choose to add it.
Future<void> showSmsPasteSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  useRootNavigator: true,
  useSafeArea: true,
  builder: (_) => const _SmsPasteSheet(),
);

class _SmsPasteSheet extends ConsumerStatefulWidget {
  const _SmsPasteSheet();

  @override
  ConsumerState<_SmsPasteSheet> createState() => _SmsPasteSheetState();
}

class _SmsPasteSheetState extends ConsumerState<_SmsPasteSheet> {
  final _text = TextEditingController();
  SmsPreview? _preview;
  bool _notATransaction = false;
  String? _accountId;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final repo = await ref.read(recordsRepositoryProvider.future);
    final p = await repo.previewSms(_text.text);
    if (!mounted) return;
    setState(() {
      _preview = p;
      _notATransaction = p == null;
      _accountId = p?.accountId ?? p?.sameAs?.accountId ?? _accountId;
    });
  }

  Future<void> _add() async {
    final account = _accountId;
    if (account == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final repo = await ref.read(recordsRepositoryProvider.future);
    final p = _preview!;
    await repo.addSms(_text.text, accountId: account);
    navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          p.sameAs != null
              ? 'Joined to the payment you already had.'
              : '${formatInr(p.sms.amount)} added.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final c = context.colors;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final p = _preview;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(Space.screen),
        children: [
          Text('Paste a bank SMS', style: theme.titleLarge),
          const SizedBox(height: Space.xs),
          Text(
            'Copy a transaction message from your SMS app and paste it '
            "here. The app doesn't read your messages; it only sees what "
            'you paste. The message is kept, encrypted, with the payment.',
            style: theme.bodyMedium,
          ),
          const SizedBox(height: Space.m),
          TextField(
            controller: _text,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(labelText: 'The message'),
            onChanged: (_) => setState(() {
              _preview = null;
              _notATransaction = false;
            }),
          ),
          const SizedBox(height: Space.s),
          if (p == null)
            PillButton(
              label: 'Read it',
              expand: true,
              onPressed: _text.text.trim().isEmpty ? null : _read,
            ),
          if (_notATransaction)
            Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: Text(
                "This doesn't look like a payment message. OTPs, offers and "
                'reminders are left out.',
                style: theme.bodyMedium?.copyWith(color: c.caution),
              ),
            ),
          if (p != null) ...[
            AppCard(
              soft: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.sms.counterparty ??
                              p.sms.vpa ??
                              (p.sms.direction == Direction.debit
                                  ? 'Money out'
                                  : 'Money in'),
                          style: theme.titleMedium,
                        ),
                      ),
                      SignedAmount(
                        amount: p.sms.amount,
                        direction: p.sms.direction,
                      ),
                    ],
                  ),
                  const SizedBox(height: Space.xs),
                  Text(
                    [
                      if (p.sms.date case final d?) formatShortDate(d),
                      channelLabel(p.sms.channel),
                      if (p.sms.upiRef case final r?) 'UPI ref $r',
                    ].join(' · '),
                    style: theme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.m),
            DropdownButtonFormField<String>(
              initialValue: _accountId,
              decoration: const InputDecoration(labelText: 'Account'),
              items: [
                for (final a in accounts)
                  DropdownMenuItem(value: a.id, child: Text(a.displayName)),
              ],
              onChanged: p.sameAs != null
                  ? null
                  : (v) => setState(() => _accountId = v),
            ),
            const SizedBox(height: Space.s),
            if (p.alreadyAdded)
              _Note(c.caution, "You've already added this message.")
            else if (p.sameAs case final same?)
              _Note(
                c.primary,
                'This is your ${formatInr(Paise(same.amountPaise))} payment '
                'to ${displayName(same)} on '
                '${formatShortDate(same.localDate)}. It will be joined to '
                'it, not added twice.',
              )
            else if (p.possibleDuplicate case final dup?)
              _Note(
                c.caution,
                'You already have ${formatInr(Paise(dup.amountPaise))} '
                '${dup.direction == Direction.debit ? 'out' : 'in'} on '
                '${formatShortDate(dup.localDate)} (${displayName(dup)}). '
                'Add this only if it is a different payment.',
              ),
            const SizedBox(height: Space.m),
            PillButton(
              label: p.sameAs != null
                  ? 'Join it'
                  : p.possibleDuplicate != null
                  ? 'Add anyway'
                  : 'Add it',
              expand: true,
              onPressed: p.alreadyAdded || _accountId == null ? null : _add,
            ),
          ],
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.color, this.text);

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(Icons.info_outline_rounded, color: color, size: 20),
      const SizedBox(width: Space.s),
      Expanded(
        child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
      ),
    ],
  );
}
