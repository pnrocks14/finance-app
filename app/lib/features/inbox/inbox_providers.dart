import 'package:finance_data/finance_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../goals/goal_providers.dart';

final recordsRepositoryProvider = FutureProvider<RecordsRepository>(
  (ref) async => RecordsRepository(
    await ref.watch(databaseProvider.future),
    clock: ref.watch(goalsClockProvider),
  ),
);

/// Rows waiting for review, imports, check-ups and skipped rows.
final inboxProvider = StreamProvider<InboxView>((ref) async* {
  final repo = await ref.watch(recordsRepositoryProvider.future);
  yield* repo.watchInbox();
});

/// How many things the inbox has for you: waiting rows plus check-ups.
final inboxCountProvider = Provider<int>((ref) {
  final view = ref.watch(inboxProvider).value;
  return view == null ? 0 : view.pending.length + view.checks.length;
});
