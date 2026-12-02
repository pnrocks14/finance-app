import 'package:finance_core/finance_core.dart';
import 'package:test/test.dart';

LocalDate d(String iso) => LocalDate.parse(iso);
Paise r(int rupees) => Paise.rupees(rupees);

var _line = 0;
StatementRow row(String date, int rupees, Direction dir, int? balance) =>
    StatementRow(
      lineNumber: ++_line,
      date: d(date),
      description: 'row',
      direction: dir,
      amount: r(rupees),
      balance: balance == null ? null : r(balance),
      rawCells: const [],
    );

const debit = Direction.debit;
const credit = Direction.credit;

void main() {
  group('statement check', () {
    test('the spec example: ₹500 off is flagged, not fixed', () {
      final rows = [
        row('2026-10-02', 10000, credit, 30000),
        row('2026-10-05', 7000, debit, 23000),
      ];
      final ok = checkStatement(rows, statedOpening: r(20000));
      expect(ok.expectedClosing, r(23000));
      expect(ok.state, StatementBalance.balanced);

      final off = checkStatement(
        rows,
        statedOpening: r(20000),
        statedClosing: r(22500),
      );
      expect(off.state, StatementBalance.mismatch);
      expect(off.difference, r(-500));
      expect(rows, hasLength(2));
    });

    test('works out the opening from the first row, newest-first too', () {
      final rows = [
        row('2026-10-05', 7000, debit, 23000),
        row('2026-10-02', 10000, credit, 30000),
      ];
      final c = checkStatement(rows);
      expect(c.opening, r(20000));
      expect(c.closing, r(23000));
      expect(c.moneyIn, r(10000));
      expect(c.moneyOut, r(7000));
      expect(c.state, StatementBalance.balanced);
    });

    test('a missing row shows as a break with its amount and dates', () {
      final c = checkStatement([
        row('2026-10-02', 10000, credit, 30000),
        // A ₹1,200 debit on the 4th is missing from the file.
        row('2026-10-05', 7000, debit, 21800),
      ]);
      expect(c.state, StatementBalance.mismatch);
      expect(c.difference, r(-1200));
      expect(c.breaks.single.after, d('2026-10-02'));
      expect(c.breaks.single.before, d('2026-10-05'));
      expect(c.breaks.single.amount, r(-1200));
    });

    test('no balances: unknown, never a guess', () {
      final c = checkStatement([row('2026-10-02', 100, debit, null)]);
      expect(c.state, StatementBalance.unknown);
      expect(c.toJson()['state'], 'unknown');
    });
  });

  group('record checks', () {
    final today = d('2026-12-02');
    const names = {'hdfc': 'HDFC Savings'};

    LedgerEntry salary(String date, int rupees) => LedgerEntry(
      accountId: 'hdfc',
      date: d(date),
      amount: r(rupees),
      direction: credit,
      flow: TransactionFlow.income,
      categoryId: Cat.salary,
      merchantKey: 'acme',
      label: 'Salary from Acme',
    );

    test('a gap between statements is asked about', () {
      final checks = checkRecords(
        coverage: [
          Coverage('hdfc', d('2026-08-01'), d('2026-08-31')),
          Coverage('hdfc', d('2026-10-01'), d('2026-11-28')),
        ],
        entries: const [],
        issues: const [],
        accountNames: names,
        today: today,
      );
      final gap = checks.single;
      expect(gap.kind, RecordCheckKind.periodGap);
      expect(gap.from, d('2026-09-01'));
      expect(gap.to, d('2026-09-30'));
      expect(gap.title, 'Nothing from HDFC Savings for 30 days');
    });

    test('a few quiet days are not a gap; old records are', () {
      final checks = checkRecords(
        coverage: [
          Coverage('hdfc', d('2026-08-01'), d('2026-08-25')),
          Coverage('hdfc', d('2026-09-02'), d('2026-09-30')),
        ],
        entries: const [],
        issues: const [],
        accountNames: names,
        today: today,
      );
      expect(checks.single.kind, RecordCheckKind.staleAccount);
      expect(checks.single.title, 'HDFC Savings is 63 days behind');
    });

    test('usual salary not seen: asks, never adds it', () {
      final entries = [
        salary('2026-08-01', 85000),
        salary('2026-09-02', 85000),
        salary('2026-10-01', 86000),
      ];
      List<RecordCheck> run(
        LocalDate through, {
        List<LedgerEntry> more = const [],
      }) => checkRecords(
        coverage: [Coverage('hdfc', d('2026-08-01'), through)],
        entries: [...entries, ...more],
        issues: const [],
        accountNames: names,
        today: today,
      );
      final c = run(d('2026-11-30')).single;
      expect(c.kind, RecordCheckKind.regularMissing);
      expect(c.title, 'We haven\'t seen Salary from Acme in November 2026 yet');
      expect(c.evidence, contains('around the 1st'));
      expect(c.evidence, contains('₹85,000'));
      // Records don't reach past the usual window yet: no question.
      expect(run(d('2026-11-04')), isEmpty);
      // It came: no question.
      expect(
        run(d('2026-11-30'), more: [salary('2026-11-03', 85000)]),
        isEmpty,
      );
    });

    test('irregular amounts and transfers are not expectations', () {
      final checks = checkRecords(
        coverage: [Coverage('hdfc', d('2026-08-01'), d('2026-11-30'))],
        entries: [
          salary('2026-08-01', 20000),
          salary('2026-09-02', 85000),
          salary('2026-10-01', 40000),
          for (final m in ['08', '09', '10'])
            LedgerEntry(
              accountId: 'hdfc',
              date: d('2026-$m-10'),
              amount: r(5000),
              direction: debit,
              flow: TransactionFlow.transfer,
              merchantKey: 'self',
            ),
        ],
        issues: const [],
        accountNames: names,
        today: today,
      );
      expect(checks, isEmpty);
    });

    test('a statement that does not add up', () {
      final c = checkRecords(
        coverage: const [],
        entries: const [],
        issues: [
          StatementIssue(
            batchId: 'b1',
            accountId: 'hdfc',
            from: d('2026-10-01'),
            to: d('2026-10-31'),
            difference: r(-500),
          ),
        ],
        accountNames: names,
        today: today,
      ).single;
      expect(c.title, 'HDFC Savings\'s statement is ₹500 off');
      expect(c.evidence, contains('₹500 less than its rows explain'));
      expect(c.key, 'records.balance|b1');
    });
  });
}
