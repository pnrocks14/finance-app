import 'package:drift/drift.dart';
import 'package:finance_core/finance_core.dart';

import '../db/database.dart';

/// Days either side of a new row searched for a transaction it may repeat.
const duplicateWindowDays = 2;

/// A counted transaction that a new row may repeat: same account, direction
/// and amount within [duplicateWindowDays]. Rows with different UPI
/// references are different payments. [exclude] holds rows from the same
/// import, since one statement can list two identical payments.
Future<Transaction?> findPossibleDuplicate(
  FinanceDatabase db, {
  required String? accountId,
  required Direction direction,
  required Paise amount,
  required LocalDate date,
  required String? upiRef,
  Set<String> exclude = const {},
}) async {
  final candidates =
      await (db.select(db.transactions)
            ..where(
              (t) =>
                  t.counts &
                  t.direction.equals(direction.wire) &
                  t.amountPaise.equals(amount.value) &
                  t.localDate.isBetweenValues(
                    date.addDays(-duplicateWindowDays).toIso(),
                    date.addDays(duplicateWindowDays).toIso(),
                  ) &
                  (accountId == null
                      ? const Constant(true)
                      : t.accountId.equals(accountId)),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.localDate)]))
          .get();
  for (final t in candidates) {
    if (exclude.contains(t.id)) continue;
    if (upiRef != null && t.upiRef != null && upiRef != t.upiRef) continue;
    return t;
  }
  return null;
}

/// Whether [date] falls where a statement's running balance broke.
bool inBalanceBreak(StatementCheck check, LocalDate date) => check.breaks.any(
  (b) =>
      !date.isAfter(b.before) && (b.after == null || !date.isBefore(b.after!)),
);

/// Flags a just-created transaction and leaves it pending when anything
/// about it is doubtful. Returns true when it was left pending.
Future<bool> flagForReview(
  FinanceDatabase db, {
  required String id,
  required String? accountId,
  required Direction direction,
  required Paise amount,
  required LocalDate date,
  required String? upiRef,
  required Set<String> batchIds,
  bool balanceBreak = false,
}) async {
  final dup = await findPossibleDuplicate(
    db,
    accountId: accountId,
    direction: direction,
    amount: amount,
    date: date,
    upiRef: upiRef,
    exclude: {...batchIds, id},
  );
  final flags = [
    if (dup != null) ReviewFlag.possibleDuplicate.wire,
    if (balanceBreak) ReviewFlag.balanceBreak.wire,
  ];
  if (flags.isEmpty) return false;
  await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(
    TransactionsCompanion(
      reviewState: const Value(ReviewState.pending),
      reviewFlags: Value(flags),
      possibleDuplicateOf: Value(dup?.id),
    ),
  );
  return true;
}
