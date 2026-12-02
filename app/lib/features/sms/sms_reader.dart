import 'dart:async';

import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../goals/goal_providers.dart';
import '../inbox/inbox_providers.dart';

/// The phone's SMS inbox. Android only; reads only messages from bank
/// sender ids, and only once you allow it.
abstract interface class SmsSource {
  Future<bool> hasPermission();

  /// Shows Android's permission prompt. True when allowed.
  Future<bool> requestPermission();

  /// Bank messages that arrived after [since], oldest first.
  Future<List<SmsMessage>> readBankMessages(DateTime since);
}

class ChannelSmsSource implements SmsSource {
  static const _channel = MethodChannel('finance/sms');

  @override
  Future<bool> hasPermission() async {
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<List<SmsMessage>> readBankMessages(DateTime since) async {
    final rows =
        await _channel.invokeListMethod<Map<Object?, Object?>>(
          'readBankMessages',
          {
            'sinceMillis': since.millisecondsSinceEpoch,
            'senders': smsSenders.keys.toList(),
          },
        ) ??
        const [];
    return [
      for (final r in rows)
        SmsMessage(
          sender: r['sender']! as String,
          body: r['body']! as String,
          receivedAt: DateTime.fromMillisecondsSinceEpoch(
            r['date']! as int,
            isUtc: true,
          ),
        ),
    ];
  }
}

final smsSourceProvider = Provider<SmsSource>((ref) => ChannelSmsSource());

/// How far back the first read goes.
const smsBackfillDays = 180;

final class SmsReading {
  const SmsReading({
    this.on = false,
    this.allowed = false,
    this.busy = false,
    this.lastChecked,
    this.last,
    this.failed = false,
  });

  /// You turned it on in the app.
  final bool on;

  /// Android's permission is granted right now.
  final bool allowed;
  final bool busy;
  final DateTime? lastChecked;

  /// What the newest check found.
  final SmsImportOutcome? last;

  /// The newest check couldn't read messages.
  final bool failed;

  bool get working => on && allowed;

  SmsReading copyWith({
    bool? on,
    bool? allowed,
    bool? busy,
    DateTime? lastChecked,
    SmsImportOutcome? last,
    bool? failed,
  }) => SmsReading(
    on: on ?? this.on,
    allowed: allowed ?? this.allowed,
    busy: busy ?? this.busy,
    lastChecked: lastChecked ?? this.lastChecked,
    last: last ?? this.last,
    failed: failed ?? this.failed,
  );
}

/// Reads new bank SMS when the app opens and when you tap "Check now".
/// Only on while you've turned it on and Android allows it.
class SmsReadingController extends Notifier<SmsReading> {
  static const _onKey = 'sms_reading';
  static const _sinceKey = 'sms_read_until';

  @override
  SmsReading build() {
    unawaited(_load());
    return const SmsReading();
  }

  SecretStore get _store => ref.read(secretStoreProvider);
  SmsSource get _source => ref.read(smsSourceProvider);

  Future<void> _load() async {
    final on = await _store.read(_onKey) == 'on';
    final until = int.tryParse(await _store.read(_sinceKey) ?? '');
    final allowed = on && await _source.hasPermission();
    if (!ref.mounted) return;
    state = state.copyWith(
      on: on,
      allowed: allowed,
      lastChecked: until == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(until, isUtc: true),
    );
    if (state.working) await check();
  }

  /// Asks Android for permission, then reads the last [smsBackfillDays].
  /// Returns false when permission was refused.
  Future<bool> turnOn() async {
    final ok = await _source.requestPermission();
    if (!ok) {
      if (ref.mounted) state = state.copyWith(allowed: false);
      return false;
    }
    await _store.write(_onKey, 'on');
    if (!ref.mounted) return true;
    state = state.copyWith(on: true, allowed: true);
    await check();
    return true;
  }

  /// Stops reading. What was already added stays.
  Future<void> turnOff() async {
    await _store.write(_onKey, 'off');
    if (ref.mounted) state = state.copyWith(on: false);
  }

  /// Reads messages that arrived since the last check.
  Future<void> check() async {
    if (!state.on || state.busy) return;
    final allowed = await _source.hasPermission();
    if (!ref.mounted) return;
    if (!allowed) {
      state = state.copyWith(allowed: false);
      return;
    }
    state = state.copyWith(allowed: true, busy: true, failed: false);
    final now = ref.read(goalsClockProvider)().toUtc();
    final since =
        state.lastChecked ??
        now.subtract(const Duration(days: smsBackfillDays));
    try {
      final messages = await _source.readBankMessages(since);
      final repo = await ref.read(recordsRepositoryProvider.future);
      final out = await repo.importSms(
        messages,
        kind: state.lastChecked == null
            ? ImportKind.smsBackfill
            : ImportKind.smsLive,
      );
      final until = messages.isEmpty
          ? since
          : messages
                .map((m) => m.receivedAt)
                .reduce((a, b) => a.isAfter(b) ? a : b);
      await _store.write(_sinceKey, '${until.millisecondsSinceEpoch}');
      if (ref.mounted) {
        state = state.copyWith(busy: false, lastChecked: until, last: out);
      }
    } on Object {
      // Never log message contents; just say it didn't work.
      if (ref.mounted) state = state.copyWith(busy: false, failed: true);
    }
  }
}

final smsReadingProvider = NotifierProvider<SmsReadingController, SmsReading>(
  SmsReadingController.new,
);
