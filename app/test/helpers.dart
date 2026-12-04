import 'package:finance_app/app/data_providers.dart';
import 'package:finance_app/app/finance_app.dart';
import 'package:finance_app/app/providers.dart';
import 'package:finance_app/features/ai/ai_providers.dart';
import 'package:finance_app/features/goals/goal_providers.dart';
import 'package:finance_app/features/import/pdf_text.dart';
import 'package:finance_app/features/import/statement_file_picker.dart';
import 'package:finance_app/features/lock/biometric_auth.dart';
import 'package:finance_app/features/sms/sms_reader.dart';
import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shared setup for widget tests: in-memory secrets and database, fast PIN
/// hashing, and fakes for biometrics and the file picker.
class FakeBiometric implements BiometricAuth {
  FakeBiometric({this.available = false, this.succeeds = true});

  final bool available;
  final bool succeeds;
  int prompts = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate() async {
    prompts++;
    return succeeds;
  }
}

/// The phone's SMS inbox, with what Android would answer.
class FakeSmsSource implements SmsSource {
  FakeSmsSource({this.messages = const [], this.allows = true});

  final List<SmsMessage> messages;
  final bool allows;
  bool allowed = false;
  final reads = <DateTime>[];

  @override
  Future<bool> hasPermission() async => allowed;

  @override
  Future<bool> requestPermission() async => allowed = allows;

  @override
  Future<List<SmsMessage>> readBankMessages(DateTime since) async {
    reads.add(since);
    return [
      for (final m in messages)
        if (m.receivedAt.isAfter(since)) m,
    ];
  }
}

ProviderContainer testContainer(
  MemorySecretStore store, {
  BiometricAuth? biometric,
  StatementFilePicker? picker,
  PdfTextExtractor? pdfText,
  DateTime? now,
  SmsSource? sms,
  AiTransport? ai,
}) => ProviderContainer(
  overrides: [
    if (ai != null) aiTransportProvider.overrideWithValue(ai),
    smsSourceProvider.overrideWithValue(sms ?? FakeSmsSource()),
    if (now != null) goalsClockProvider.overrideWithValue(() => now),
    if (picker != null) statementFilePickerProvider.overrideWithValue(picker),
    if (pdfText != null) pdfTextExtractorProvider.overrideWithValue(pdfText),
    secretStoreProvider.overrideWithValue(store),
    pinLockProvider.overrideWithValue(PinLock(store, iterations: 1000)),
    biometricAuthProvider.overrideWithValue(biometric ?? FakeBiometric()),
    databaseProvider.overrideWith((ref) async {
      final db = openInMemoryFinanceDatabase();
      ref.onDispose(db.close);
      return db;
    }),
  ],
);

Future<void> typePin(WidgetTester tester, String pin) async {
  for (final ch in pin.split('')) {
    await tester.tap(find.text(ch));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> pumpApp(WidgetTester tester, ProviderContainer container) async {
  // A typical phone, so the whole PIN pad is on screen.
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const FinanceApp()),
  );
  await tester.pumpAndSettle();
}
