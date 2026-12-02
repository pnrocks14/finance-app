/// Every enum that is stored or sent anywhere implements [WireEnum].
///
/// [wire] is the stable lowercase snake_case name used in the database, in
/// JSON and in AI requests. Dart names may change in a refactor; wire names
/// may not, because stored rows depend on them.
abstract interface class WireEnum {
  String get wire;
}

/// Looks up the value of [values] whose [WireEnum.wire] equals [wire].
T enumFromWire<T extends WireEnum>(List<T> values, String wire) {
  for (final value in values) {
    if (value.wire == wire) return value;
  }
  throw ArgumentError.value(wire, 'wire', 'Unknown value for $T');
}

/// Money in or out of one of your accounts.
enum Direction implements WireEnum {
  debit('debit'),
  credit('credit');

  const Direction(this.wire);
  @override
  final String wire;
}

/// What a transaction means for your finances, after transfer detection.
enum TransactionFlow implements WireEnum {
  /// Counts toward spending.
  spend('spend'),

  /// Counts toward income.
  income('income'),

  /// Money coming back for an earlier spend.
  refund('refund'),

  /// Money moving between your own accounts, wallet top-ups and credit card
  /// bill payments. Never counted as spend or income.
  transfer('transfer');

  const TransactionFlow(this.wire);
  @override
  final String wire;
}

enum Channel implements WireEnum {
  upi('upi'),
  card('card'),
  neft('neft'),
  imps('imps'),
  rtgs('rtgs'),
  atm('atm'),
  netBanking('net_banking'),
  wallet('wallet'),
  cheque('cheque'),
  other('other');

  const Channel(this.wire);
  @override
  final String wire;
}

enum CounterpartyKind implements WireEnum {
  merchant('merchant'),
  person('person'),
  self('self'),
  unknown('unknown');

  const CounterpartyKind(this.wire);
  @override
  final String wire;
}

enum AccountKind implements WireEnum {
  bankAccount('bank_account'),
  creditCard('credit_card'),
  wallet('wallet'),
  cash('cash'),
  investment('investment');

  const AccountKind(this.wire);
  @override
  final String wire;
}

/// How a category behaves in budgets and the goal simulator.
enum SpendClass implements WireEnum {
  /// Non-negotiable: rent, loan EMIs, insurance. Never suggested for cuts.
  fixed('fixed'),

  /// Discretionary: food delivery, entertainment, shopping, subscriptions.
  /// The only class the goal simulator may suggest cutting.
  flexible('flexible'),
  income('income'),
  transfer('transfer');

  const SpendClass(this.wire);
  @override
  final String wire;
}

enum SpendClassSource implements WireEnum {
  auto('auto'),
  user('user');

  const SpendClassSource(this.wire);
  @override
  final String wire;
}

enum SourceKind implements WireEnum {
  sms('sms'),
  statementRow('statement_row'),

  /// A row from a UPI app's statement (PhonePe, Google Pay).
  upiAppRow('upi_app_row');

  const SourceKind(this.wire);
  @override
  final String wire;
}

enum ParseStatus implements WireEnum {
  parsed('parsed'),
  parseFailed('parse_failed'),
  ignored('ignored');

  const ParseStatus(this.wire);
  @override
  final String wire;
}

enum ImportKind implements WireEnum {
  statementCsv('statement_csv'),
  statementPdf('statement_pdf'),
  smsBackfill('sms_backfill'),
  smsLive('sms_live');

  const ImportKind(this.wire);
  @override
  final String wire;
}

enum ImportStatus implements WireEnum {
  running('running'),
  completed('completed'),
  failed('failed'),

  /// You undid the import from the inbox: its new rows were skipped.
  undone('undone');

  const ImportStatus(this.wire);
  @override
  final String wire;
}

enum ReconciliationStatus implements WireEnum {
  /// Seen in one source only so far.
  single('single'),

  /// Linked to records from more than one source.
  matched('matched'),

  /// Waiting for you in the review queue.
  needsReview('needs_review');

  const ReconciliationStatus(this.wire);
  @override
  final String wire;
}

enum ReviewStatus implements WireEnum {
  open('open'),
  merged('merged'),
  keptSeparate('kept_separate');

  const ReviewStatus(this.wire);
  @override
  final String wire;
}

/// Which layer of the categorization ladder decided a category.
enum CategorizationMethod implements WireEnum {
  manual('manual'),
  rule('rule'),
  pattern('pattern'),
  model('model');

  const CategorizationMethod(this.wire);
  @override
  final String wire;
}

enum RuleType implements WireEnum {
  merchantKey('merchant_key'),
  vpa('vpa'),
  keyword('keyword'),
  regex('regex'),
  pattern('pattern');

  const RuleType(this.wire);
  @override
  final String wire;
}

/// Who created something: the seed data, you, or an approved AI proposal.
enum Origin implements WireEnum {
  seed('seed'),
  user('user'),
  aiProposal('ai_proposal');

  const Origin(this.wire);
  @override
  final String wire;
}

enum LabelOrigin implements WireEnum {
  labeling('labeling'),
  correction('correction');

  const LabelOrigin(this.wire);
  @override
  final String wire;
}

enum GoalStatus implements WireEnum {
  active('active'),
  achieved('achieved'),
  paused('paused'),
  archived('archived');

  const GoalStatus(this.wire);
  @override
  final String wire;
}

enum Cadence implements WireEnum {
  weekly('weekly'),
  monthly('monthly'),
  quarterly('quarterly'),
  yearly('yearly');

  const Cadence(this.wire);
  @override
  final String wire;
}

enum SeriesUserState implements WireEnum {
  unknown('unknown'),
  keep('keep'),
  cancel('cancel');

  const SeriesUserState(this.wire);
  @override
  final String wire;
}

enum InsightType implements WireEnum {
  forgottenSubscription('forgotten_subscription'),
  categoryCreep('category_creep'),
  savingsTarget('savings_target'),
  unusualSpike('unusual_spike'),
  burnRate('burn_rate');

  const InsightType(this.wire);
  @override
  final String wire;
}

enum InsightStatus implements WireEnum {
  fresh('new'),
  seen('seen'),
  dismissed('dismissed');

  const InsightStatus(this.wire);
  @override
  final String wire;
}

enum ProposalStatus implements WireEnum {
  proposed('proposed'),
  approved('approved'),
  rejected('rejected'),
  expired('expired'),
  stale('stale'),
  applied('applied'),
  failed('failed');

  const ProposalStatus(this.wire);
  @override
  final String wire;
}

enum ExtensionStatus implements WireEnum {
  active('active'),
  archived('archived');

  const ExtensionStatus(this.wire);
  @override
  final String wire;
}

enum AuditEvent implements WireEnum {
  proposalCreated('proposal_created'),
  proposalApproved('proposal_approved'),
  proposalRejected('proposal_rejected'),
  proposalExpired('proposal_expired'),
  proposalStale('proposal_stale'),
  proposalApplied('proposal_applied'),
  proposalFailed('proposal_failed');

  const AuditEvent(this.wire);
  @override
  final String wire;
}

/// Why a transaction has its [TransactionFlow], for "see why".
enum FlowReason implements WireEnum {
  /// Debit means spend, credit means income.
  direction('direction'),

  /// A credit whose description reads like a refund or reversal.
  refundKeyword('refund_keyword'),

  /// A debit in one of your accounts matched a same-amount credit in another.
  transferPair('transfer_pair'),

  /// A credit card bill payment.
  cardBill('card_bill'),

  /// Paid to one of your own UPI handles.
  ownVpa('own_vpa'),

  /// A payment app's statement called it a self transfer.
  selfTransfer('self_transfer'),

  /// You set it by hand. Never overwritten.
  user('user');

  const FlowReason(this.wire);
  @override
  final String wire;
}

/// What a goal is for. Only changes the icon and wording.
enum GoalKind implements WireEnum {
  purchase('purchase'),
  emergency('emergency'),
  travel('travel'),
  education('education'),
  home('home'),
  other('other');

  const GoalKind(this.wire);
  @override
  final String wire;
}

/// Whether a goal fits the money you have room to save each month.
enum Feasibility implements WireEnum {
  /// The room you have meets or beats what the goal needs.
  achievable('achievable'),

  /// A small shortfall: a later date, a smaller amount or a trimmed budget
  /// closes it.
  needsAdjustment('needs_adjustment'),

  /// The plan needs a big change.
  unrealistic('unrealistic'),

  /// Already fully set aside.
  reached('reached'),

  /// The date has passed and the goal isn't reached.
  pastDue('past_due'),

  /// Not enough records to tell; income is unknown.
  needsInfo('needs_info'),

  /// Paused or archived goals aren't planned.
  notPlanned('not_planned');

  const Feasibility(this.wire);
  @override
  final String wire;
}

/// Why a new version of a goal's plan was saved.
enum PlanReason implements WireEnum {
  created('created'),
  edited('edited'),
  whatIfApplied('what_if_applied'),
  recalculated('recalculated'),
  resumed('resumed');

  const PlanReason(this.wire);
  @override
  final String wire;
}

/// What you did with a piece of goal advice.
enum AdviceState implements WireEnum {
  dismissed('dismissed'),
  snoozed('snoozed');

  const AdviceState(this.wire);
  @override
  final String wire;
}

/// Where an imported transaction is in review. Only confirmed ones count in
/// totals, balances, budgets and goals.
enum ReviewState implements WireEnum {
  /// Imported, waiting for you in the inbox.
  pending('pending'),
  confirmed('confirmed'),

  /// You chose not to add it. Kept so it can be restored.
  rejected('rejected');

  const ReviewState(this.wire);
  @override
  final String wire;
}

/// Something you did to a record in the inbox, for its history.
enum RecordAction implements WireEnum {
  confirmed('confirmed'),
  rejected('rejected'),
  restored('restored'),
  edited('edited'),

  /// A possible duplicate you said was the same as an existing record: its
  /// evidence moved to that record and it was removed.
  merged('merged'),

  /// A possible duplicate you said was a separate transaction.
  keptSeparate('kept_separate');

  const RecordAction(this.wire);
  @override
  final String wire;
}

/// Why an imported transaction is waiting in the inbox instead of counting
/// straight away.
enum ReviewFlag implements WireEnum {
  /// An existing transaction has the same account, direction and amount
  /// within a couple of days.
  possibleDuplicate('possible_duplicate'),

  /// It sits where the statement's running balance stops adding up.
  balanceBreak('balance_break');

  const ReviewFlag(this.wire);
  @override
  final String wire;
}
