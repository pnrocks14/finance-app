import 'package:drift/drift.dart';
import 'package:finance_core/finance_core.dart';

import '../categories/category_service.dart';
import 'converters.dart';
import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    UserProfiles,
    Accounts,
    ImportBatches,
    SourceRecords,
    Transactions,
    TransactionSources,
    RecordEvents,
    ReconciliationReviews,
    Categories,
    CategoryRules,
    TrainingLabels,
    Budgets,
    Goals,
    GoalContributions,
    GoalPlans,
    GoalAdviceStates,
    RecurringSeries,
    Insights,
    Proposals,
    PlanExtensions,
    AuditLog,
    AiRequests,
  ],
)
class FinanceDatabase extends _$FinanceDatabase {
  FinanceDatabase(super.executor);

  /// Bump this and add a step in [migration] whenever a table changes. Run
  /// `dart run drift_dev make-migrations` (from packages/finance_data) to
  /// snapshot the schema and generate a migration test.
  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createAuditLogGuards();
      await _createRecordEventGuards();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(transactions, transactions.flowReason);
        await m.addColumn(transactions, transactions.transferPairId);
        await m.create(transactionsAccountDate);
      }
      if (from < 3 && to >= 3) {
        await m.addColumn(accounts, accounts.openingBalancePaise);
      }
      if (from < 4 && to >= 4) {
        await m.addColumn(goals, goals.priority);
        await m.addColumn(goals, goals.kind);
        await m.addColumn(goals, goals.note);
        await m.addColumn(userProfiles, userProfiles.goalReservePaise);
        await m.addColumn(userProfiles, userProfiles.otherCommitmentsPaise);
        await m.create(goalContributions);
        await m.create(goalPlans);
        await m.create(goalAdviceStates);
      }
      if (from < 5 && to >= 5) {
        await m.addColumn(importBatches, importBatches.balanceCheck);
        await m.addColumn(transactions, transactions.reviewState);
        await m.addColumn(transactions, transactions.reviewFlags);
        await m.addColumn(transactions, transactions.possibleDuplicateOf);
        await m.create(transactionsReviewState);
        await m.create(recordEvents);
        await _createRecordEventGuards();
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await seedCategoryRows(this, DateTime.now().toUtc());
    },
  );

  /// Record history is append-only too.
  Future<void> _createRecordEventGuards() async {
    await customStatement('''
      CREATE TRIGGER record_events_no_update BEFORE UPDATE ON record_events
      BEGIN SELECT RAISE(ABORT, 'record_events is append-only'); END;
    ''');
    await customStatement('''
      CREATE TRIGGER record_events_no_delete BEFORE DELETE ON record_events
      BEGIN SELECT RAISE(ABORT, 'record_events is append-only'); END;
    ''');
  }

  /// The audit log is append-only: these triggers make any UPDATE or DELETE
  /// on it fail, whatever code path tries it.
  Future<void> _createAuditLogGuards() async {
    await customStatement('''
      CREATE TRIGGER audit_log_no_update BEFORE UPDATE ON audit_log
      BEGIN SELECT RAISE(ABORT, 'audit_log is append-only'); END;
    ''');
    await customStatement('''
      CREATE TRIGGER audit_log_no_delete BEFORE DELETE ON audit_log
      BEGIN SELECT RAISE(ABORT, 'audit_log is append-only'); END;
    ''');
  }
}

extension LiveTransactions on $TransactionsTable {
  /// Transactions that count in totals, balances, budgets and goals: not
  /// deleted, and confirmed rather than waiting in the inbox or skipped.
  Expression<bool> get counts =>
      deletedAt.isNull() & reviewState.equals(ReviewState.confirmed.wire);
}
