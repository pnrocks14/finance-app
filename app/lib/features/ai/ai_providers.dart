import 'dart:async';

import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/data_providers.dart';
import '../../app/providers.dart';
import '../goals/goal_providers.dart';
import '../transactions/transactions_screen.dart';

/// How requests reach the provider. Replaced in tests.
final aiTransportProvider = Provider<AiTransport>((_) => sendOverHttp);

final aiProviderProvider = Provider<AiProvider>(
  (ref) => AnthropicProvider(ref.watch(aiTransportProvider)),
);

final aiRepositoryProvider = FutureProvider<AiRepository>(
  (ref) async => AiRepository(
    await ref.watch(databaseProvider.future),
    clock: ref.watch(goalsClockProvider),
  ),
);

/// Suggestions waiting for your yes or no.
final waitingProposalsProvider = FutureProvider.autoDispose<List<Proposal>>(
  (ref) async => (await ref.watch(aiRepositoryProvider.future)).waiting(),
);

final aiActivityProvider = FutureProvider.autoDispose<List<AiRequest>>(
  (ref) async => (await ref.watch(aiRepositoryProvider.future)).requests(),
);

/// Which keys are saved. The keys themselves are never read back into the
/// screen, only stored and sent.
final class AiKeys {
  const AiKeys({this.primary = false, this.backup = false});

  final bool primary;
  final bool backup;
}

class AiKeysController extends Notifier<AiKeys> {
  @override
  AiKeys build() {
    unawaited(_load());
    return const AiKeys();
  }

  SecretStore get _store => ref.read(secretStoreProvider);

  Future<void> _load() async {
    final p = await _store.read(SecretKeys.aiPrimaryKey);
    final b = await _store.read(SecretKeys.aiBackupKey);
    if (!ref.mounted) return;
    state = AiKeys(
      primary: p?.isNotEmpty ?? false,
      backup: b?.isNotEmpty ?? false,
    );
  }

  Future<void> save({required bool backup, required String key}) async {
    final name = backup ? SecretKeys.aiBackupKey : SecretKeys.aiPrimaryKey;
    await _store.write(name, key.trim());
    await _load();
  }

  Future<void> remove({required bool backup}) async {
    await _store.delete(
      backup ? SecretKeys.aiBackupKey : SecretKeys.aiPrimaryKey,
    );
    await _load();
  }

  Future<List<String>> readAll() async => [
    await _store.read(SecretKeys.aiPrimaryKey) ?? '',
    await _store.read(SecretKeys.aiBackupKey) ?? '',
  ];
}

final aiKeysProvider = NotifierProvider<AiKeysController, AiKeys>(
  AiKeysController.new,
);

/// How asking the AI for categories ended.
final class SuggestOutcome {
  const SuggestOutcome({this.proposed = 0, this.asked = 0, this.failure});

  final int proposed;
  final int asked;
  final AiFailure? failure;
}

/// Up to this many payees go in one question.
const maxPayeesPerAsk = 40;

/// The payees whose transactions still need a category, most transactions
/// first, leaving out ones already waiting for your answer.
Future<List<PayeeToSort>> payeesToSort(WidgetRef ref) async {
  final repo = await ref.read(transactionsRepositoryProvider.future);
  final txs = await repo
      .watchFiltered(const TransactionFilter(needsCategory: true))
      .first;
  final ai = await ref.read(aiRepositoryProvider.future);
  final waiting = {
    for (final p in await ai.waiting()) p.target['key'] as String?,
  };
  final groups = <String, List<Transaction>>{};
  for (final t in txs) {
    final key = t.merchantKey ?? t.vpa ?? t.counterpartyName;
    if (key == null || key.isEmpty || waiting.contains(key)) continue;
    groups.putIfAbsent(key, () => []).add(t);
  }
  final list = [
    for (final e in groups.entries)
      PayeeToSort(
        key: e.key,
        name: displayName(e.value.first),
        direction: e.value.first.direction,
        transactionIds: [for (final t in e.value) t.id],
      ),
  ]..sort((a, b) => b.transactionIds.length.compareTo(a.transactionIds.length));
  return list.take(maxPayeesPerAsk).toList();
}

/// Asks the AI for categories for [payees]. Only called after you've seen
/// what is sent and tapped to send it. Stores suggestions as proposals;
/// nothing is applied.
Future<SuggestOutcome> askForCategories(
  WidgetRef ref,
  List<PayeeToSort> payees,
) async {
  final ai = await ref.read(aiRepositoryProvider.future);
  final provider = ref.read(aiProviderProvider);
  final categories = [
    for (final c in ref.read(categoriesProvider).value ?? const <Category>[])
      CategoryChoice(c.id, c.name),
  ];
  final ask = buildCategoryAsk(payees, categories);
  try {
    final reply = await askWithKeys(
      provider,
      keys: await ref.read(aiKeysProvider.notifier).readAll(),
      system: ask.system,
      prompt: ask.prompt,
      schema: ask.schema,
      maxTokens: 6000,
    );
    final suggestions = readCategorySuggestions(reply.json, payees, categories);
    final stored = await ai.proposeCategories(
      suggestions,
      categoryNames: {for (final c in categories) c.id: c.name},
      proposer: '${reply.provider}:${reply.model}',
    );
    await ai.logRequest(
      feature: 'categories',
      provider: reply.provider,
      model: reply.model,
      fieldsSent: categoryAskFields,
      outcome: 'ok',
      tokens: reply.tokens,
    );
    ref.invalidate(waitingProposalsProvider);
    ref.invalidate(aiActivityProvider);
    return SuggestOutcome(proposed: stored, asked: payees.length);
  } on AiException catch (e) {
    await ai.logRequest(
      feature: 'categories',
      provider: provider.id,
      model: provider.model,
      fieldsSent: e.failure == AiFailure.noKey ? const [] : categoryAskFields,
      outcome: e.failure.name,
    );
    ref.invalidate(aiActivityProvider);
    return SuggestOutcome(asked: payees.length, failure: e.failure);
  }
}

/// A one-word question that sends none of your data, to check a key works.
Future<AiFailure?> testAiKeys(WidgetRef ref) async {
  final ai = await ref.read(aiRepositoryProvider.future);
  final provider = ref.read(aiProviderProvider);
  try {
    final r = await askWithKeys(
      provider,
      keys: await ref.read(aiKeysProvider.notifier).readAll(),
      system: 'Answer with the JSON requested.',
      prompt: 'Set ok to true.',
      schema: const {
        'type': 'object',
        'properties': {
          'ok': {'type': 'boolean'},
        },
        'required': ['ok'],
        'additionalProperties': false,
      },
      maxTokens: 200,
    );
    await ai.logRequest(
      feature: 'key_test',
      provider: r.provider,
      model: r.model,
      fieldsSent: const [],
      outcome: 'ok',
      tokens: r.tokens,
    );
    ref.invalidate(aiActivityProvider);
    return null;
  } on AiException catch (e) {
    await ai.logRequest(
      feature: 'key_test',
      provider: provider.id,
      model: provider.model,
      fieldsSent: const [],
      outcome: e.failure.name,
    );
    ref.invalidate(aiActivityProvider);
    return e.failure;
  }
}

String failureMessage(AiFailure f) => switch (f) {
  AiFailure.noKey => 'Add an AI key first.',
  AiFailure.badKey => 'The provider did not accept the key.',
  AiFailure.rateLimited =>
    'The provider says too many requests, or the account is out of credit.',
  AiFailure.unavailable => 'The AI service is busy. Try again in a bit.',
  AiFailure.network => "Couldn't reach the AI service. Check your connection.",
  AiFailure.refused => 'The AI declined to answer that.',
  AiFailure.badReply => "The AI's answer wasn't usable. Try again.",
};
