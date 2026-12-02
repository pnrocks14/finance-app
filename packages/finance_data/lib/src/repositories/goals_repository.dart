import 'package:drift/drift.dart';
import 'package:finance_core/finance_core.dart';

import '../db/database.dart';

/// A plan version to save: what the goal maths said when you made a change.
final class PlanDraft {
  const PlanDraft({
    required this.reason,
    required this.monthlyTarget,
    required this.feasibility,
    required this.assumptions,
  });

  final PlanReason reason;
  final Paise monthlyTarget;
  final Feasibility feasibility;

  /// Figures only (income, room, months looked at…), never transactions.
  final Map<String, Object?> assumptions;
}

/// The figures you entered for goal planning.
final class PlanningSettings {
  const PlanningSettings({
    this.enteredIncome,
    this.reserve = Paise.zero,
    this.otherCommitments = Paise.zero,
  });

  /// Monthly income you entered; null to use your records.
  final Paise? enteredIncome;
  final Paise reserve;
  final Paise otherCommitments;
}

/// Goals, the money set aside for them, their plan versions and the advice
/// you dismissed.
///
/// Setting money aside is a note in this app: nothing moves between your
/// accounts. A goal's `savedPaise` is always the sum of its contributions;
/// only this class writes either, inside one transaction.
class GoalsRepository {
  GoalsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final FinanceDatabase _db;
  final DateTime Function() _clock;

  LocalDate get _today => LocalDate.ofInstant(_clock());

  /// Every goal, archived ones too, oldest first.
  Stream<List<Goal>> watchGoals() => (_db.select(
    _db.goals,
  )..orderBy([(g) => OrderingTerm.asc(g.createdAt)])).watch();

  /// Every contribution, oldest first.
  Stream<List<GoalContribution>> watchContributions() =>
      (_db.select(_db.goalContributions)..orderBy([
            (c) => OrderingTerm.asc(c.date),
            (c) => OrderingTerm.asc(c.createdAt),
          ]))
          .watch();

  /// Every plan version, by goal then version.
  Stream<List<GoalPlan>> watchPlans() =>
      (_db.select(_db.goalPlans)..orderBy([
            (p) => OrderingTerm.asc(p.goalId),
            (p) => OrderingTerm.asc(p.planVersion),
          ]))
          .watch();

  Future<Goal?> find(String id) =>
      (_db.select(_db.goals)..where((g) => g.id.equals(id))).getSingleOrNull();

  /// Adds a goal with the money already set aside and its first plan.
  Future<String> create({
    required String name,
    required Paise target,
    required LocalDate deadline,
    GoalKind kind = GoalKind.other,
    int priority = 2,
    String? note,
    Paise alreadySaved = Paise.zero,
    required PlanDraft plan,
  }) {
    _check(name: name, target: target, priority: priority);
    if (alreadySaved.isNegative) {
      throw ArgumentError.value(alreadySaved, 'alreadySaved');
    }
    return _db.transaction(() async {
      final now = _clock().toUtc();
      final id = newId();
      await _db
          .into(_db.goals)
          .insert(
            GoalsCompanion.insert(
              id: id,
              createdAt: now,
              updatedAt: now,
              name: name.trim(),
              targetPaise: target.value,
              savedPaise: Value(alreadySaved.value),
              deadline: deadline,
              status: GoalStatus.active,
              priority: Value(priority),
              kind: Value(kind),
              note: Value(_clean(note)),
            ),
          );
      if (alreadySaved > Paise.zero) {
        await _insertContribution(
          id,
          alreadySaved,
          _today,
          'Already set aside',
        );
      }
      await _insertPlan(id, plan);
      return id;
    });
  }

  /// Changes a goal. With [plan], saves a new plan version too.
  Future<void> update(
    String id, {
    String? name,
    Paise? target,
    LocalDate? deadline,
    GoalKind? kind,
    int? priority,
    String? note,
    bool clearNote = false,
    PlanDraft? plan,
  }) {
    _check(name: name, target: target, priority: priority);
    return _db.transaction(() async {
      final g = await _get(id);
      await (_db.update(_db.goals)..where((r) => r.id.equals(id))).write(
        GoalsCompanion(
          name: name == null ? const Value.absent() : Value(name.trim()),
          targetPaise: target == null
              ? const Value.absent()
              : Value(target.value),
          deadline: deadline == null ? const Value.absent() : Value(deadline),
          kind: kind == null ? const Value.absent() : Value(kind),
          priority: priority == null ? const Value.absent() : Value(priority),
          note: clearNote
              ? const Value(null)
              : note == null
              ? const Value.absent()
              : Value(_clean(note)),
          version: Value(g.version + 1),
          updatedAt: Value(_clock().toUtc()),
        ),
      );
      if (plan != null) await _insertPlan(id, plan);
    });
  }

  /// Saves a new plan version without changing the goal.
  Future<void> recordPlan(String goalId, PlanDraft plan) =>
      _db.transaction(() async {
        await _get(goalId);
        await _insertPlan(goalId, plan);
      });

  /// Pauses, resumes, marks reached or archives a goal. Resuming with
  /// [plan] saves a fresh plan from today.
  Future<void> setStatus(String id, GoalStatus status, {PlanDraft? plan}) =>
      _db.transaction(() async {
        final g = await _get(id);
        await (_db.update(_db.goals)..where((r) => r.id.equals(id))).write(
          GoalsCompanion(
            status: Value(status),
            version: Value(g.version + 1),
            updatedAt: Value(_clock().toUtc()),
          ),
        );
        if (plan != null) await _insertPlan(id, plan);
      });

  /// Sets money aside for a goal, or takes it back with a negative
  /// [amount]. You can't take back more than is set aside.
  Future<void> addMoney(
    String goalId,
    Paise amount, {
    LocalDate? date,
    String? note,
  }) {
    if (amount.isZero) throw ArgumentError.value(amount, 'amount');
    return _db.transaction(() async {
      final g = await _get(goalId);
      final saved = g.savedPaise + amount.value;
      if (saved < 0) {
        throw StateError('Only ${g.savedPaise} paise is set aside');
      }
      await _insertContribution(goalId, amount, date ?? _today, note);
      await (_db.update(_db.goals)..where((r) => r.id.equals(goalId))).write(
        GoalsCompanion(
          savedPaise: Value(saved),
          version: Value(g.version + 1),
          updatedAt: Value(_clock().toUtc()),
        ),
      );
    });
  }

  /// Removes a goal with its contributions, plans and dismissed advice.
  /// Your transactions are not touched.
  Future<void> delete(String id) => _db.transaction(() async {
    await (_db.delete(
      _db.goalContributions,
    )..where((c) => c.goalId.equals(id))).go();
    await (_db.delete(_db.goalPlans)..where((p) => p.goalId.equals(id))).go();
    await (_db.delete(
      _db.goalAdviceStates,
    )..where((a) => a.adviceKey.like('%|$id|%'))).go();
    await (_db.delete(_db.goals)..where((g) => g.id.equals(id))).go();
  });

  /// Advice key to what you did with it, leaving out snoozes that ended.
  Stream<Set<String>> watchHiddenAdvice() =>
      _db.select(_db.goalAdviceStates).watch().map((rows) {
        final now = _clock().toUtc();
        return {
          for (final r in rows)
            if (r.state == AdviceState.dismissed ||
                (r.until != null && r.until!.isAfter(now)))
              r.adviceKey,
        };
      });

  /// Hides a piece of advice until its facts change.
  Future<void> dismissAdvice(String key) =>
      _setAdvice(key, AdviceState.dismissed, null);

  /// Hides a piece of advice for [days].
  Future<void> snoozeAdvice(String key, {int days = 7}) => _setAdvice(
    key,
    AdviceState.snoozed,
    _clock().toUtc().add(Duration(days: days)),
  );

  Stream<PlanningSettings> watchSettings() =>
      (_db.select(_db.userProfiles)..limit(1)).watchSingleOrNull().map(
        (p) => p == null
            ? const PlanningSettings()
            : PlanningSettings(
                enteredIncome: p.monthlyNetIncomePaise == null
                    ? null
                    : Paise(p.monthlyNetIncomePaise!),
                reserve: Paise(p.goalReservePaise),
                otherCommitments: Paise(p.otherCommitmentsPaise),
              ),
      );

  /// Saves the figures you entered. A null [enteredIncome] goes back to
  /// using your records.
  Future<void> saveSettings(PlanningSettings s) {
    for (final v in [s.reserve, s.otherCommitments, ?s.enteredIncome]) {
      if (v.isNegative) throw ArgumentError.value(v, 'settings');
    }
    return _db.transaction(() async {
      final now = _clock().toUtc();
      final existing = await (_db.select(
        _db.userProfiles,
      )..limit(1)).getSingleOrNull();
      final values = UserProfilesCompanion(
        monthlyNetIncomePaise: Value(s.enteredIncome?.value),
        goalReservePaise: Value(s.reserve.value),
        otherCommitmentsPaise: Value(s.otherCommitments.value),
        updatedAt: Value(now),
      );
      if (existing == null) {
        await _db
            .into(_db.userProfiles)
            .insert(values.copyWith(id: Value(newId()), createdAt: Value(now)));
      } else {
        await (_db.update(_db.userProfiles)
              ..where((p) => p.id.equals(existing.id)))
            .write(values.copyWith(version: Value(existing.version + 1)));
      }
    });
  }

  Future<void> _setAdvice(String key, AdviceState state, DateTime? until) {
    final now = _clock().toUtc();
    return _db
        .into(_db.goalAdviceStates)
        .insert(
          GoalAdviceStatesCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            adviceKey: key,
            state: state,
            until: Value(until),
          ),
          onConflict: DoUpdate(
            (_) => GoalAdviceStatesCompanion(
              state: Value(state),
              until: Value(until),
              updatedAt: Value(now),
            ),
            target: [_db.goalAdviceStates.adviceKey],
          ),
        );
  }

  Future<Goal> _get(String id) async {
    final g = await find(id);
    if (g == null) throw StateError('No goal $id');
    return g;
  }

  Future<void> _insertContribution(
    String goalId,
    Paise amount,
    LocalDate date,
    String? note,
  ) {
    final now = _clock().toUtc();
    return _db
        .into(_db.goalContributions)
        .insert(
          GoalContributionsCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            goalId: goalId,
            date: date,
            amountPaise: amount.value,
            note: Value(_clean(note)),
          ),
        );
  }

  Future<void> _insertPlan(String goalId, PlanDraft plan) async {
    final g = await _get(goalId);
    final last =
        await (_db.selectOnly(_db.goalPlans)
              ..addColumns([_db.goalPlans.planVersion.max()])
              ..where(_db.goalPlans.goalId.equals(goalId)))
            .map((r) => r.read(_db.goalPlans.planVersion.max()))
            .getSingle();
    final now = _clock().toUtc();
    await _db
        .into(_db.goalPlans)
        .insert(
          GoalPlansCompanion.insert(
            id: newId(),
            createdAt: now,
            updatedAt: now,
            goalId: goalId,
            planVersion: (last ?? 0) + 1,
            calcVersion: goalCalculationVersion,
            reason: plan.reason,
            madeOn: _today,
            targetPaise: g.targetPaise,
            deadline: g.deadline,
            startSavedPaise: g.savedPaise,
            monthlyTargetPaise: plan.monthlyTarget.value,
            feasibility: plan.feasibility,
            assumptions: plan.assumptions,
          ),
        );
  }

  static void _check({String? name, Paise? target, int? priority}) {
    if (name != null && name.trim().isEmpty) {
      throw ArgumentError.value(name, 'name', 'Give the goal a name');
    }
    if (target != null && target <= Paise.zero) {
      throw ArgumentError.value(target, 'target', 'Must be more than zero');
    }
    if (priority != null && (priority < 1 || priority > 3)) {
      throw ArgumentError.value(priority, 'priority', 'Must be 1, 2 or 3');
    }
  }

  static String? _clean(String? s) {
    final t = s?.trim();
    return t == null || t.isEmpty ? null : t;
  }
}

/// What [GoalInput] the goal maths needs from a stored goal.
GoalInput goalInputOf(Goal g) => GoalInput(
  id: g.id,
  name: g.name,
  target: Paise(g.targetPaise),
  saved: Paise(g.savedPaise),
  deadline: g.deadline,
  priority: g.priority,
  status: g.status,
  createdOn: LocalDate.ofInstant(g.createdAt),
);

/// The plan snapshot the goal maths compares progress against.
PlanSnapshot planSnapshotOf(GoalPlan p) => PlanSnapshot(
  version: p.planVersion,
  madeOn: p.madeOn,
  startSaved: Paise(p.startSavedPaise),
  monthlyTarget: Paise(p.monthlyTargetPaise),
  target: Paise(p.targetPaise),
  deadline: p.deadline,
);
