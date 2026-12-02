import 'package:drift/drift.dart';
import 'package:finance_core/finance_core.dart';

import '../categories/category_service.dart';
import '../db/database.dart';
import '../import/ledger_links.dart';
import '../import/review_flags.dart';
import '../import/statement_importer.dart';

/// One import as the inbox shows it.
final class InboxBatch {
  const InboxBatch(this.batch, {required this.balance, this.difference});

  final ImportBatch batch;
  final StatementBalance balance;

  /// Closing balance less what the rows explain, when it doesn't add up.
  final Paise? difference;
}

/// Everything the inbox shows.
final class InboxView {
  const InboxView({
    required this.pending,
    required this.duplicateOf,
    required this.batches,
    required this.skipped,
    required this.checks,
    required this.accountNames,
  });

  /// Imported rows waiting for you, oldest first.
  final List<Transaction> pending;

  /// Pending id → the counted transaction it may repeat.
  final Map<String, Transaction> duplicateOf;

  /// Recent imports, newest first.
  final List<InboxBatch> batches;

  /// Rows you skipped, newest first, which can be put back.
  final List<Transaction> skipped;

  /// Questions about records that may be missing, minus dismissed ones.
  final List<RecordCheck> checks;
  final Map<String, String> accountNames;

  bool get isEmpty => pending.isEmpty && checks.isEmpty;

  /// Pending rows with nothing doubtful about them.
  int get clean => pending.where((t) => t.reviewFlags.isEmpty).length;
}

/// What a pasted SMS would add, shown before anything is saved.
final class SmsPreview {
  const SmsPreview({
    required this.sms,
    required this.alreadyAdded,
    this.sameAs,
    this.possibleDuplicate,
    this.accountId,
  });

  final ParsedSms sms;

  /// This exact message was pasted before.
  final bool alreadyAdded;

  /// A transaction with the same UPI reference: the SMS joins it rather
  /// than adding another.
  final Transaction? sameAs;

  /// A transaction with the same amount, direction and account within a
  /// couple of days.
  final Transaction? possibleDuplicate;

  /// The account the SMS seems to be about, from its last digits.
  final String? accountId;
}

/// What reading bank SMS did.
final class SmsImportOutcome {
  const SmsImportOutcome({
    required this.added,
    required this.joined,
    required this.alreadyHere,
    required this.ignored,
    required this.toReview,
  });

  /// New transactions.
  final int added;

  /// Messages joined to a payment a statement or earlier SMS had.
  final int joined;

  /// Messages read before.
  final int alreadyHere;

  /// Messages that weren't bank transactions (OTPs, offers, other senders),
  /// dropped without being stored.
  final int ignored;

  /// New transactions waiting in the inbox as possible repeats.
  final int toReview;
}

/// The record inbox: imported rows waiting for review, imports and whether
/// their money adds up, and questions about records that may be missing.
/// Every action is written to the append-only record history. Nothing here
/// adds a transaction you didn't ask for.
class RecordsRepository {
  RecordsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final FinanceDatabase _db;
  final DateTime Function() _clock;

  /// How far back the regular-payment check looks.
  static const checkMonths = 8;

  Stream<InboxView> watchInbox() async* {
    yield await loadInbox();
    await for (final _ in _db.tableUpdates(
      TableUpdateQuery.onAllTables([
        _db.transactions,
        _db.importBatches,
        _db.goalAdviceStates,
        _db.accounts,
      ]),
    )) {
      yield await loadInbox();
    }
  }

  /// How many rows are waiting, for badges.
  Stream<int> watchPendingCount() {
    final t = _db.transactions;
    final count = t.id.count();
    return (_db.selectOnly(t)
          ..addColumns([count])
          ..where(
            t.deletedAt.isNull() &
                t.reviewState.equals(ReviewState.pending.wire),
          ))
        .map((r) => r.read(count) ?? 0)
        .watchSingle();
  }

  Future<InboxView> loadInbox() async {
    final now = _clock().toUtc();
    final today = LocalDate.ofInstant(now);
    final t = _db.transactions;
    final pending =
        await (_db.select(t)
              ..where(
                (t) =>
                    t.deletedAt.isNull() &
                    t.reviewState.equals(ReviewState.pending.wire),
              )
              ..orderBy([
                (t) => OrderingTerm.asc(t.localDate),
                (t) => OrderingTerm.asc(t.createdAt),
              ]))
            .get();
    final dupIds = {for (final p in pending) ?p.possibleDuplicateOf};
    final dups = dupIds.isEmpty
        ? const <Transaction>[]
        : await (_db.select(t)..where((t) => t.id.isIn(dupIds))).get();
    final dupById = {for (final d in dups) d.id: d};
    final skipped =
        await (_db.select(t)
              ..where(
                (t) =>
                    t.deletedAt.isNull() &
                    t.reviewState.equals(ReviewState.rejected.wire),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
              ..limit(50))
            .get();
    final accounts = await _db.select(_db.accounts).get();
    final names = {for (final a in accounts) a.id: a.displayName};

    final allBatches =
        await (_db.select(_db.importBatches)
              ..where((b) => b.status.equals(ImportStatus.completed.wire))
              ..orderBy([(b) => OrderingTerm.desc(b.createdAt)]))
            .get();
    final batches = [
      for (final b in allBatches.take(10))
        InboxBatch(
          b,
          balance: _balanceOf(b),
          difference: switch (b.balanceCheck?['differencePaise']) {
            final int d when d != 0 => Paise(d),
            _ => null,
          },
        ),
    ];

    final since = addMonths(monthOf(today), -checkMonths);
    final counted =
        await (_db.select(t)..where(
              (t) => t.counts & t.localDate.isBiggerOrEqualValue(since.toIso()),
            ))
            .get();
    final checks = checkRecords(
      coverage: [
        for (final b in allBatches)
          if (b.accountId != null && b.periodFrom != null && b.periodTo != null)
            Coverage(b.accountId!, b.periodFrom!, b.periodTo!),
      ],
      entries: [
        for (final x in counted)
          LedgerEntry(
            accountId: x.accountId,
            date: x.localDate,
            amount: Paise(x.amountPaise),
            direction: x.direction,
            flow: x.flow,
            categoryId: x.categoryId,
            merchantKey: x.merchantKey,
            label: x.counterpartyName ?? x.merchantKey,
          ),
      ],
      issues: [
        for (final b in allBatches)
          if (_balanceOf(b) == StatementBalance.mismatch &&
              b.balanceCheck?['differencePaise'] is int &&
              b.balanceCheck!['differencePaise'] != 0 &&
              b.periodFrom != null &&
              b.periodTo != null)
            StatementIssue(
              batchId: b.id,
              accountId: b.accountId,
              from: b.periodFrom!,
              to: b.periodTo!,
              difference: Paise(b.balanceCheck!['differencePaise']! as int),
            ),
      ],
      accountNames: names,
      today: today,
    );
    final hidden = {
      for (final r in await _db.select(_db.goalAdviceStates).get())
        if (r.state == AdviceState.dismissed ||
            (r.until != null && r.until!.isAfter(now)))
          r.adviceKey,
    };

    return InboxView(
      pending: pending,
      duplicateOf: {
        for (final p in pending) p.id: ?dupById[p.possibleDuplicateOf],
      },
      batches: batches,
      skipped: skipped,
      checks: [
        for (final c in checks)
          if (!hidden.contains(c.key)) c,
      ],
      accountNames: names,
    );
  }

  static StatementBalance _balanceOf(ImportBatch b) =>
      switch (b.balanceCheck?['state']) {
        'balanced' => StatementBalance.balanced,
        'mismatch' => StatementBalance.mismatch,
        _ => StatementBalance.unknown,
      };

  /// Counts these rows from now on.
  Future<void> confirm(Iterable<String> ids) =>
      _setState(ids, ReviewState.confirmed, RecordAction.confirmed);

  /// Every pending row with nothing doubtful about it. Returns how many.
  Future<int> confirmClean() => _db.transaction(() async {
    final ids = [
      for (final t in (await loadInbox()).pending)
        if (t.reviewFlags.isEmpty) t.id,
    ];
    await confirm(ids);
    return ids.length;
  });

  /// Leaves these rows out. They stay in Skipped and can be put back.
  Future<void> skip(Iterable<String> ids) =>
      _setState(ids, ReviewState.rejected, RecordAction.rejected);

  /// Puts skipped rows back in the inbox.
  Future<void> restore(Iterable<String> ids) =>
      _setState(ids, ReviewState.pending, RecordAction.restored);

  /// A possible duplicate you said is a different transaction: it counts,
  /// and isn't asked about again.
  Future<void> keepSeparate(String id) => _db.transaction(() async {
    final tx = await _get(id);
    await _write(
      tx,
      TransactionsCompanion(
        reviewState: const Value(ReviewState.confirmed),
        reviewFlags: Value([
          for (final f in tx.reviewFlags)
            if (f != ReviewFlag.possibleDuplicate.wire) f,
        ]),
        possibleDuplicateOf: const Value(null),
      ),
    );
    await _event(
      RecordAction.keptSeparate,
      id,
      detail: {'other': tx.possibleDuplicateOf},
    );
    await _afterConfirm([tx]);
  });

  /// A possible duplicate you said is the same as [intoId]: its evidence
  /// joins that transaction where it holds none of the same kind, and the
  /// duplicate is removed. [intoId] keeps its own details.
  Future<void> merge(String id, String intoId) => _db.transaction(() async {
    final dup = await _get(id);
    final into = await _get(intoId);
    final now = _clock().toUtc();
    final intoKinds = {
      for (final s in await (_db.select(
        _db.transactionSources,
      )..where((s) => s.transactionId.equals(intoId))).get())
        s.kind,
    };
    final moved = <String>[];
    for (final s in await (_db.select(
      _db.transactionSources,
    )..where((s) => s.transactionId.equals(id))).get()) {
      if (intoKinds.add(s.kind)) {
        await (_db.update(
          _db.transactionSources,
        )..where((x) => x.id.equals(s.id))).write(
          TransactionSourcesCompanion(
            transactionId: Value(intoId),
            updatedAt: Value(now),
            version: Value(s.version + 1),
          ),
        );
        moved.add(s.id);
      }
    }
    if (moved.isNotEmpty) {
      await _write(
        into,
        TransactionsCompanion(
          upiRef: Value(into.upiRef ?? dup.upiRef),
          bankRef: Value(into.bankRef ?? dup.bankRef),
          vpa: Value(into.vpa ?? dup.vpa),
          reconciliationStatus: const Value(ReconciliationStatus.matched),
        ),
      );
    }
    await _write(
      dup,
      TransactionsCompanion(
        reviewState: const Value(ReviewState.rejected),
        deletedAt: Value(now),
      ),
    );
    await _event(RecordAction.merged, id, detail: {'into': intoId});
  });

  /// Skips every row an import added that you haven't confirmed since, and
  /// marks the import undone. Rows it joined to existing transactions stay.
  Future<int> undoImport(String batchId) => _db.transaction(() async {
    final ids =
        await (_db.selectOnly(_db.transactions).join([
                innerJoin(
                  _db.transactionSources,
                  _db.transactionSources.transactionId.equalsExp(
                    _db.transactions.id,
                  ),
                ),
                innerJoin(
                  _db.sourceRecords,
                  _db.sourceRecords.id.equalsExp(
                    _db.transactionSources.sourceRecordId,
                  ),
                ),
              ])
              ..addColumns([_db.transactions.id])
              ..where(
                _db.sourceRecords.batchId.equals(batchId) &
                    _db.transactions.deletedAt.isNull() &
                    _db.transactions.reviewState
                        .equals(ReviewState.rejected.wire)
                        .not() &
                    _db.transactions.createdAt.equalsExp(
                      _db.sourceRecords.createdAt,
                    ),
              ))
            .map((r) => r.read(_db.transactions.id)!)
            .get();
    await skip(ids);
    await (_db.update(
      _db.importBatches,
    )..where((b) => b.id.equals(batchId))).write(
      ImportBatchesCompanion(
        status: const Value(ImportStatus.undone),
        updatedAt: Value(_clock().toUtc()),
      ),
    );
    await _event(
      RecordAction.rejected,
      null,
      batchId: batchId,
      detail: {'rows': ids.length},
    );
    return ids.length;
  });

  /// Hides a check-up question until its facts change.
  Future<void> dismissCheck(String key) => _db.transaction(() async {
    final now = _clock().toUtc();
    await _db
        .into(_db.goalAdviceStates)
        .insert(
          GoalAdviceStatesCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            adviceKey: key,
            state: AdviceState.dismissed,
          ),
          onConflict: DoUpdate(
            (_) => GoalAdviceStatesCompanion(
              state: const Value(AdviceState.dismissed),
              until: const Value(null),
              updatedAt: Value(now),
            ),
            target: [_db.goalAdviceStates.adviceKey],
          ),
        );
  });

  /// The record history, newest first.
  Future<List<RecordEvent>> history({int limit = 200}) =>
      (_db.select(_db.recordEvents)
            ..orderBy([(e) => OrderingTerm.desc(e.createdAt)])
            ..limit(limit))
          .get();

  /// Reads a pasted bank SMS without saving anything. Null when it isn't a
  /// transaction message.
  Future<SmsPreview?> previewSms(
    String body, {
    String sender = '',
    DateTime? receivedAt,
  }) async {
    final sms = parseTransactionSms(sender, body);
    if (sms == null) return null;
    final already = await (_db.select(
      _db.sourceRecords,
    )..where((s) => s.dedupeHash.equals(smsHash(body)))).getSingleOrNull();
    final accounts = await _db.select(_db.accounts).get();
    final digits = sms.cardLast4 ?? sms.accountLast4;
    final matches = digits == null
        ? const <Account>[]
        : [
            for (final a in accounts)
              if (a.last4 != null &&
                  a.last4!.endsWith(
                    digits.length > 4
                        ? digits.substring(digits.length - 4)
                        : digits,
                  ))
                a,
          ];
    final byBank = [
      for (final a in accounts)
        if (!a.isArchived && a.institution == sms.institution) a,
    ];
    final accountId = matches.length == 1
        ? matches.single.id
        : matches.isEmpty && byBank.length == 1
        ? byBank.single.id
        : null;
    final date =
        sms.date ?? LocalDate.ofInstant(receivedAt ?? _clock().toUtc());
    final sameAs = sms.upiRef == null
        ? null
        : await findByUpiRef(
            _db,
            upiRef: sms.upiRef!,
            direction: sms.direction,
            amount: sms.amount,
            kind: SourceKind.sms,
          );
    final dup = sameAs != null
        ? null
        : await findPossibleDuplicate(
            _db,
            accountId: accountId,
            direction: sms.direction,
            amount: sms.amount,
            date: date,
            upiRef: sms.upiRef,
          );
    return SmsPreview(
      sms: sms,
      alreadyAdded: already != null,
      sameAs: sameAs,
      possibleDuplicate: dup,
      accountId: accountId,
    );
  }

  /// Adds a pasted SMS you checked: it joins the transaction with the same
  /// UPI reference, or becomes a new confirmed transaction in [accountId].
  /// The message stays in the encrypted database as evidence. Returns the
  /// transaction's id, or null if this message was already added.
  Future<String?> addSms(
    String body, {
    required String accountId,
    String sender = '',
  }) => _db.transaction(() async {
    final preview = await previewSms(body, sender: sender);
    if (preview == null) {
      throw ArgumentError.value('SMS', 'body', 'Not a transaction message');
    }
    if (preview.alreadyAdded) return null;
    final (id, _) = await _storeSms(
      preview,
      body: body,
      sender: sender,
      accountId: accountId,
      receivedAt: _clock().toUtc(),
      checked: true,
    );
    return id;
  });

  /// Reads bank messages the phone handed over (phase 5): each one from a
  /// bank sender that is a transaction joins the payment with its UPI
  /// reference or becomes a new transaction. A new one that may repeat
  /// something you have waits in the inbox. Other messages are dropped
  /// without being stored. Safe to run again over the same messages.
  Future<SmsImportOutcome> importSms(
    List<SmsMessage> messages, {
    ImportKind kind = ImportKind.smsBackfill,
  }) => _db.transaction(() async {
    final now = _clock().toUtc();
    final batchId = newId();
    await _db
        .into(_db.importBatches)
        .insert(
          ImportBatchesCompanion.insert(
            id: batchId,
            createdAt: now,
            updatedAt: now,
            kind: kind,
            status: ImportStatus.running,
            adapter: const Value('sms'),
          ),
        );
    var added = 0, joined = 0, already = 0, ignored = 0, toReview = 0;
    final batchIds = <String>{};
    final sorted = [...messages]
      ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
    LocalDate? from, to;
    for (final m in sorted) {
      if (institutionForSender(m.sender) == null) {
        ignored++;
        continue;
      }
      final preview = await previewSms(
        m.body,
        sender: m.sender,
        receivedAt: m.receivedAt,
      );
      if (preview == null) {
        ignored++;
        continue;
      }
      if (preview.alreadyAdded) {
        already++;
        continue;
      }
      final (id, pending) = await _storeSms(
        preview,
        body: m.body,
        sender: m.sender,
        accountId: preview.accountId,
        receivedAt: m.receivedAt,
        checked: false,
        batchId: batchId,
        batchIds: batchIds,
      );
      if (preview.sameAs != null) {
        joined++;
      } else {
        added++;
        batchIds.add(id);
      }
      if (pending) toReview++;
      final day = preview.sms.date ?? LocalDate.ofInstant(m.receivedAt);
      if (from == null || day.isBefore(from)) from = day;
      if (to == null || day.isAfter(to)) to = day;
    }
    if (from != null && to != null) {
      final a = from.addDays(-StatementImporter.transferSearchDays);
      final b = to.addDays(StatementImporter.transferSearchDays);
      await markTransfers(_db, a, b, now);
      await CategoryService(_db, clock: _clock).recategorize(from: a, to: b);
    }
    await (_db.update(
      _db.importBatches,
    )..where((b) => b.id.equals(batchId))).write(
      ImportBatchesCompanion(
        status: const Value(ImportStatus.completed),
        periodFrom: Value(from),
        periodTo: Value(to),
        parsedCount: Value(added + joined + already),
        duplicateCount: Value(already),
        matchedCount: Value(joined),
        createdCount: Value(added),
        updatedAt: Value(now),
      ),
    );
    return SmsImportOutcome(
      added: added,
      joined: joined,
      alreadyHere: already,
      ignored: ignored,
      toReview: toReview,
    );
  });

  /// Saves one SMS as evidence and joins or creates its transaction.
  /// [checked] is true when you looked at it first (a paste); otherwise a
  /// new transaction that may repeat another waits in the inbox. Returns
  /// the transaction id and whether it was left pending.
  Future<(String, bool)> _storeSms(
    SmsPreview preview, {
    required String body,
    required String sender,
    required String? accountId,
    required DateTime receivedAt,
    required bool checked,
    String? batchId,
    Set<String> batchIds = const {},
  }) async {
    final sms = preview.sms;
    final now = _clock().toUtc();
    final date = sms.date ?? LocalDate.ofInstant(receivedAt);
    final recordId = newId();
    await _db
        .into(_db.sourceRecords)
        .insert(
          SourceRecordsCompanion.insert(
            id: recordId,
            createdAt: now,
            updatedAt: now,
            kind: SourceKind.sms,
            batchId: Value(batchId),
            dedupeHash: smsHash(body),
            parseStatus: ParseStatus.parsed,
            parsed: Value(sms.toJson()),
            rawText: Value(body),
            sender: Value(sender.isEmpty ? null : sender),
            receivedAt: receivedAt,
          ),
        );
    final String txId;
    var pending = false;
    if (preview.sameAs case final same?) {
      txId = same.id;
      await _write(
        same,
        TransactionsCompanion(
          vpa: Value(same.vpa ?? sms.vpa),
          accountId: Value(same.accountId ?? accountId),
          reconciliationStatus: const Value(ReconciliationStatus.matched),
        ),
      );
    } else {
      txId = newId();
      final payee = sms.counterparty == null
          ? null
          : parsePayee(sms.counterparty!, upiRef: sms.upiRef);
      final description = [
        sms.direction == Direction.debit ? 'Paid' : 'Received',
        ?sms.counterparty,
        ?sms.vpa,
      ].join(' ');
      final (flow, reason) = defaultFlow(sms.direction, description);
      await _db
          .into(_db.transactions)
          .insert(
            TransactionsCompanion.insert(
              id: txId,
              createdAt: now,
              updatedAt: now,
              accountId: Value(accountId),
              direction: sms.direction,
              amountPaise: sms.amount.value,
              // The time the message arrived, when it is that day.
              occurredAt: LocalDate.ofInstant(receivedAt) == date
                  ? receivedAt
                  : date.startInstant,
              localDate: date,
              channel: sms.channel,
              counterpartyName: Value(
                payee?.counterpartyName ?? sms.counterparty,
              ),
              merchantKey: Value(payee?.merchantKey),
              vpa: Value(sms.vpa),
              counterpartyKind: Value(
                payee?.counterpartyKind ?? CounterpartyKind.unknown,
              ),
              upiRef: Value(sms.upiRef),
              cardLast4: Value(sms.cardLast4),
              descriptionRaw: Value(description),
              flow: flow,
              flowReason: Value(reason),
              reconciliationStatus: ReconciliationStatus.single,
            ),
          );
      if (!checked) {
        pending = await flagForReview(
          _db,
          id: txId,
          accountId: accountId,
          direction: sms.direction,
          amount: sms.amount,
          date: date,
          upiRef: sms.upiRef,
          batchIds: batchIds,
        );
      }
    }
    await _db
        .into(_db.transactionSources)
        .insert(
          TransactionSourcesCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            transactionId: txId,
            sourceRecordId: recordId,
            kind: SourceKind.sms,
          ),
        );
    if (checked) {
      await _event(RecordAction.confirmed, txId, detail: {'from': 'sms'});
      await _afterConfirm([await _get(txId)]);
    }
    return (txId, pending);
  }

  Future<void> _setState(
    Iterable<String> ids,
    ReviewState state,
    RecordAction action,
  ) => _db.transaction(() async {
    final list = ids.toList();
    if (list.isEmpty) return;
    final txs = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.isIn(list))).get();
    for (final tx in txs) {
      if (tx.reviewState == state) continue;
      await _write(tx, TransactionsCompanion(reviewState: Value(state)));
      await _event(action, tx.id);
    }
    // Skipping one side of a transfer unpairs the other on the next run.
    await _afterConfirm(txs);
  });

  /// Re-runs transfer pairing and categories around rows whose state
  /// changed, since only counted rows pair with each other.
  Future<void> _afterConfirm(List<Transaction> txs) async {
    if (txs.isEmpty) return;
    final dates = [for (final t in txs) t.localDate]..sort();
    final from = dates.first.addDays(-StatementImporter.transferSearchDays);
    final to = dates.last.addDays(StatementImporter.transferSearchDays);
    await markTransfers(_db, from, to, _clock().toUtc());
    await CategoryService(_db, clock: _clock).recategorize(from: from, to: to);
  }

  Future<Transaction> _get(String id) =>
      (_db.select(_db.transactions)..where((t) => t.id.equals(id))).getSingle();

  Future<void> _write(Transaction tx, TransactionsCompanion change) =>
      (_db.update(_db.transactions)..where((t) => t.id.equals(tx.id))).write(
        change.copyWith(
          updatedAt: Value(_clock().toUtc()),
          version: Value(tx.version + 1),
        ),
      );

  Future<void> _event(
    RecordAction action,
    String? transactionId, {
    String? batchId,
    Map<String, Object?>? detail,
  }) {
    final now = _clock().toUtc();
    return _db
        .into(_db.recordEvents)
        .insert(
          RecordEventsCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            action: action,
            transactionId: Value(transactionId),
            batchId: Value(batchId),
            detail: Value(detail),
          ),
        );
  }
}
