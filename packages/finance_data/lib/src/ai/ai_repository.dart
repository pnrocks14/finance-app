import 'package:drift/drift.dart';
import 'package:finance_core/finance_core.dart';

import '../categories/category_service.dart';
import '../db/database.dart';

/// How long a proposal waits for your answer.
const proposalLifetime = Duration(days: 14);

/// What approving a proposal did.
enum ApplyResult { applied, stale, expired, notWaiting }

/// Everything an AI suggestion goes through: it is stored as a proposal,
/// nothing changes until you approve it, and each step is written to the
/// tamper-evident audit log. Requests are logged without their content.
class AiRepository {
  AiRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final FinanceDatabase _db;
  final DateTime Function() _clock;

  static const _actorAi = 'ai';
  static const _actorUser = 'user';

  /// Records that a request was made: which feature, which provider, the
  /// names of the fields sent and how it ended. Never what was sent.
  Future<void> logRequest({
    required String feature,
    required String provider,
    required String model,
    required List<String> fieldsSent,
    required String outcome,
    int? tokens,
  }) async {
    final now = _clock().toUtc();
    await _db
        .into(_db.aiRequests)
        .insert(
          AiRequestsCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            feature: feature,
            provider: provider,
            model: model,
            fieldsSent: fieldsSent,
            tokenCount: Value(tokens),
            outcome: outcome,
          ),
        );
  }

  Future<List<AiRequest>> requests({int limit = 30}) =>
      (_db.select(_db.aiRequests)
            ..orderBy([(r) => OrderingTerm.desc(r.createdAt)])
            ..limit(limit))
          .get();

  /// Stores category suggestions as proposals, one per payee. Nothing is
  /// applied. Returns how many were stored.
  Future<int> proposeCategories(
    List<CategorySuggestion> suggestions, {
    required Map<String, String> categoryNames,
    required String proposer,
  }) => _db.transaction(() async {
    final now = _clock().toUtc();
    var stored = 0;
    for (final s in suggestions) {
      final txs = await (_db.select(
        _db.transactions,
      )..where((t) => t.id.isIn(s.payee.transactionIds))).get();
      if (txs.isEmpty) continue;
      final id = newId();
      final target = {
        'type': 'payee_category',
        'key': s.payee.key,
        'name': s.payee.name,
      };
      final after = {
        'category_id': s.categoryId,
        'category_name': categoryNames[s.categoryId] ?? '',
        'transactions': txs.length,
      };
      await _db
          .into(_db.proposals)
          .insert(
            ProposalsCompanion.insert(
              id: id,
              createdAt: now,
              updatedAt: now,
              target: target,
              patch: [
                {'op': 'add', 'path': '/category_id', 'value': s.categoryId},
              ],
              before: {'category_id': null},
              after: after,
              rationale: s.reason,
              proposer: proposer,
              baseVersions: {for (final t in txs) t.id: t.version},
              status: ProposalStatus.proposed,
              expiresAt: now.add(proposalLifetime),
            ),
          );
      await _audit(AuditEvent.proposalCreated, _actorAi, id, {
        'target': target,
        'after': after,
      });
      stored++;
    }
    return stored;
  });

  /// Proposals waiting for you, oldest first. Ones past their date are
  /// marked expired first.
  Future<List<Proposal>> waiting() async {
    await _expireOld();
    return (_db.select(_db.proposals)
          ..where((p) => p.status.equals(ProposalStatus.proposed.wire))
          ..orderBy([(p) => OrderingTerm.asc(p.createdAt)]))
        .get();
  }

  Stream<int> watchWaitingCount() =>
      (_db.select(_db.proposals)
            ..where((p) => p.status.equals(ProposalStatus.proposed.wire)))
          .watch()
          .map((l) => l.length);

  Future<void> _expireOld() => _db.transaction(() async {
    final now = _clock().toUtc();
    final old =
        await (_db.select(_db.proposals)..where(
              (p) =>
                  p.status.equals(ProposalStatus.proposed.wire) &
                  p.expiresAt.isSmallerThanValue(now),
            ))
            .get();
    for (final p in old) {
      await _setStatus(p, ProposalStatus.expired, now);
      await _audit(AuditEvent.proposalExpired, 'system', p.id, null);
    }
  });

  Future<void> reject(String proposalId) => _db.transaction(() async {
    final p = await _get(proposalId);
    if (p.status != ProposalStatus.proposed) return;
    await _setStatus(p, ProposalStatus.rejected, _clock().toUtc());
    await _audit(AuditEvent.proposalRejected, _actorUser, p.id, null);
  });

  /// Applies a proposal you approved, in one transaction. If any of the
  /// transactions it was made for changed since (edited, categorised by
  /// hand, deleted), nothing is applied and it is marked stale.
  Future<ApplyResult> approve(String proposalId) => _db.transaction(() async {
    final now = _clock().toUtc();
    final p = await _get(proposalId);
    if (p.status != ProposalStatus.proposed) return ApplyResult.notWaiting;
    if (!p.expiresAt.isAfter(now)) {
      await _setStatus(p, ProposalStatus.expired, now);
      await _audit(AuditEvent.proposalExpired, 'system', p.id, null);
      return ApplyResult.expired;
    }
    await _audit(AuditEvent.proposalApproved, _actorUser, p.id, null);

    final ids = p.baseVersions.keys.toList();
    final rows = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.isIn(ids))).get();
    final unchanged =
        rows.length == ids.length &&
        rows.every(
          (t) =>
              t.version == p.baseVersions[t.id] &&
              t.deletedAt == null &&
              t.categoryId == null,
        );
    if (!unchanged) {
      await _setStatus(p, ProposalStatus.stale, now);
      await _audit(AuditEvent.proposalStale, 'system', p.id, null);
      return ApplyResult.stale;
    }
    final categoryId = p.after['category_id']! as String;
    final service = CategoryService(_db, clock: _clock);
    for (final id in ids) {
      await service.setCategory(
        id,
        categoryId,
        always: false,
        origin: Origin.aiProposal,
      );
    }
    await _setStatus(p, ProposalStatus.applied, now);
    await _audit(AuditEvent.proposalApplied, 'system', p.id, {
      'transactions': ids.length,
    });
    return ApplyResult.applied;
  });

  /// The audit log, newest first.
  Future<List<AuditEntry>> auditEntries({int limit = 50}) =>
      (_db.select(_db.auditLog)
            ..orderBy([(a) => OrderingTerm.desc(a.sequence)])
            ..limit(limit))
          .get();

  /// True when every entry's hash matches its content and the entry before.
  Future<bool> auditIntact() async {
    final all = await (_db.select(
      _db.auditLog,
    )..orderBy([(a) => OrderingTerm.asc(a.sequence)])).get();
    var prev = '';
    for (final e in all) {
      final h = auditHash(
        sequence: e.sequence,
        event: e.event.wire,
        actor: e.actor,
        proposalId: e.proposalId,
        diff: e.diff,
        prevHash: prev,
        at: e.createdAt,
      );
      if (e.prevHash != prev || e.hash != h) return false;
      prev = e.hash;
    }
    return true;
  }

  Future<Proposal> _get(String id) =>
      (_db.select(_db.proposals)..where((p) => p.id.equals(id))).getSingle();

  Future<void> _setStatus(Proposal p, ProposalStatus s, DateTime now) =>
      (_db.update(_db.proposals)..where((x) => x.id.equals(p.id))).write(
        ProposalsCompanion(
          status: Value(s),
          decidedAt: Value(now),
          updatedAt: Value(now),
          version: Value(p.version + 1),
        ),
      );

  Future<void> _audit(
    AuditEvent event,
    String actor,
    String proposalId,
    Map<String, Object?>? diff,
  ) async {
    final now = _clock().toUtc();
    final last =
        await (_db.select(_db.auditLog)
              ..orderBy([(a) => OrderingTerm.desc(a.sequence)])
              ..limit(1))
            .getSingleOrNull();
    final sequence = (last?.sequence ?? 0) + 1;
    final prev = last?.hash ?? '';
    await _db
        .into(_db.auditLog)
        .insert(
          AuditLogCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            sequence: sequence,
            event: event,
            actor: actor,
            proposalId: Value(proposalId),
            diff: Value(diff),
            prevHash: prev,
            hash: auditHash(
              sequence: sequence,
              event: event.wire,
              actor: actor,
              proposalId: proposalId,
              diff: diff,
              prevHash: prev,
              at: now,
            ),
          ),
        );
  }
}
