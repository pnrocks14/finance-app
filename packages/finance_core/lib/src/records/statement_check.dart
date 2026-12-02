import '../import/statement_csv.dart';
import '../models/enums.dart';
import '../money/paise.dart';
import '../time/local_date.dart';

/// Whether a statement's money adds up.
enum StatementBalance implements WireEnum {
  /// Opening + money in − money out = closing.
  balanced('balanced'),

  /// It doesn't: something is missing, extra, or misread.
  mismatch('mismatch'),

  /// The statement has no balances to check against.
  unknown('unknown');

  const StatementBalance(this.wire);
  @override
  final String wire;
}

/// A break in the running balance between two rows: money the statement
/// shows moving that no row explains.
final class BalanceBreak {
  const BalanceBreak({
    required this.after,
    required this.before,
    required this.amount,
  });

  /// The last row that agreed, and the first row that didn't.
  final LocalDate? after;
  final LocalDate before;

  /// Positive: the balance went up by this much more than the rows explain.
  final Paise amount;
}

/// The arithmetic check of one statement:
/// opening + money in − money out = closing.
final class StatementCheck {
  const StatementCheck({
    required this.opening,
    required this.closing,
    required this.moneyIn,
    required this.moneyOut,
    required this.breaks,
  });

  /// Null when the statement shows no balances.
  final Paise? opening;
  final Paise? closing;
  final Paise moneyIn;
  final Paise moneyOut;
  final List<BalanceBreak> breaks;

  /// What the closing balance should be from the rows.
  Paise? get expectedClosing =>
      opening == null ? null : opening! + moneyIn - moneyOut;

  /// Closing less expected closing; zero when it adds up.
  Paise? get difference {
    final e = expectedClosing;
    final c = closing;
    return e == null || c == null ? null : c - e;
  }

  StatementBalance get state {
    final d = difference;
    if (d == null) return StatementBalance.unknown;
    return d.isZero && breaks.isEmpty
        ? StatementBalance.balanced
        : StatementBalance.mismatch;
  }

  Map<String, Object?> toJson() => {
    'state': state.wire,
    'openingPaise': opening?.value,
    'closingPaise': closing?.value,
    'inPaise': moneyIn.value,
    'outPaise': moneyOut.value,
    'differencePaise': difference?.value,
    'breaks': [
      for (final b in breaks)
        {
          'after': b.after?.toIso(),
          'before': b.before.toIso(),
          'amountPaise': b.amount.value,
        },
    ],
  };
}

/// Checks a statement's rows against its balances. Rows may be newest or
/// oldest first. Never changes or adds a row: a mismatch is only reported.
///
/// The opening balance is the one printed on the statement, or else worked
/// back from the first row's balance; the closing balance is the printed one
/// or the last row's balance.
StatementCheck checkStatement(
  List<StatementRow> rows, {
  Paise? statedOpening,
  Paise? statedClosing,
}) {
  // Oldest first, keeping the file's order within a day.
  final ordered = [...rows];
  if (ordered.length > 1 && ordered.first.date.isAfter(ordered.last.date)) {
    final reversed = ordered.reversed.toList();
    ordered
      ..clear()
      ..addAll(reversed);
  }
  int signed(StatementRow r) =>
      r.direction == Direction.debit ? -r.amount.value : r.amount.value;

  var moneyIn = 0;
  var moneyOut = 0;
  for (final r in ordered) {
    r.direction == Direction.credit
        ? moneyIn += r.amount.value
        : moneyOut += r.amount.value;
  }

  Paise? opening = statedOpening;
  final first = ordered.isEmpty ? null : ordered.first;
  if (opening == null && first?.balance != null) {
    opening = Paise(first!.balance!.value - signed(first));
  }
  Paise? closing = statedClosing;
  if (closing == null) {
    for (final r in ordered.reversed) {
      if (r.balance != null) {
        closing = r.balance;
        break;
      }
    }
    // A statement with balances on only some rows can't be closed this way.
    if (ordered.isNotEmpty && ordered.last.balance == null) closing = null;
  }

  final breaks = <BalanceBreak>[];
  var running = opening?.value;
  LocalDate? lastGood;
  for (final r in ordered) {
    if (running != null) running += signed(r);
    final b = r.balance;
    if (b != null) {
      if (running != null && running != b.value) {
        breaks.add(
          BalanceBreak(
            after: lastGood,
            before: r.date,
            amount: Paise(b.value - running),
          ),
        );
      }
      running = b.value;
      lastGood = r.date;
    }
  }

  return StatementCheck(
    opening: opening,
    closing: closing,
    moneyIn: Paise(moneyIn),
    moneyOut: Paise(moneyOut),
    breaks: breaks,
  );
}
