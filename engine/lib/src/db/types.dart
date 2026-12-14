import 'package:drift/drift.dart';

// Enums are stored by name (ENUMNAME in schema.drift), so adding a value needs
// no migration. Never rename a value: stored rows would stop reading.

enum SourceKind { inbox, xmlFile }

/// Why a message was dropped before storage. Only counts are kept.
enum IgnoreReason { otp, promo, collectRequest, info, personal, sent, nonFinance }

/// Savings account, card account (one bill), overdraft / credit line, cash pocket.
enum AccountKind { savings, card, od, cash }

/// What a balance figure means (contract §5).
enum BalanceBasis {
  available,
  ledger,
  unknown,
  outstanding,
  capacity,
  billedUnpaid,
  unbilled,
  cardCredit,
  emiPrincipal,
}

enum LimitMode { shared, perCard }

enum CardKind { main, rupay, addon, virtual }

enum RecurringKind { bill, subscription, insurance, sip, rent, other }

enum Frequency { monthly, quarterly, yearly, customDays }

enum PaymentRail { upi, card, nach, bbps }

enum AliasKind { name, vpa, accountName }

enum UdhaarDirection { given, taken }

enum UdhaarTerm { short, long }

enum ShareState { open, converted, writtenOff }

enum ReserveEntryKind { opening, contribution, release }

enum AnchorKind { opening, correction }

enum Provenance { userVerified, bankVerified, estimated }

enum ManualKind { txn, unbilledAdjustment, cardBill }

enum Direction { inflow, outflow }

/// [taughtFormat]: a message format the user taught from one example (teach.dart, roadmap §5a).
enum RuleKind { category, purpose, spentForOther, taughtFormat }

/// What one SMS can say. Investment and wallet types are information-only in v1 (D17).
/// Ignored kinds never become events; see [IgnoreReason].
enum EventType {
  // card
  cardSpend,
  cardSpendForeign,
  cardDeclined,
  cardRefund,
  cardCreditBalance,
  cardEmiConversion,
  cardStatement,
  cardDueReminder,
  cardPaymentReceived,
  cardCashback,
  cardStatus,
  cardAutopaySetup,
  // account
  accountDebit,
  accountDebitFailed,
  accountCredit,
  accountCharge,
  accountInterest,
  accountReversal,
  upiFailed,
  salaryCredit,
  holdPlaced,
  holdReleased,
  chequePending,
  chequeCleared,
  govtCredit,
  ownTransfer,
  // EMIs and OD
  emiDueReminder,
  emiDebited,
  emiReceived,
  odDrawdown,
  odRepayment,

  /// A lender's limit and what is left to draw on an overdraft (information: no money moves).
  odLimit,
  // bills and mandates
  billGenerated,
  billPaid,
  mandateCreated,
  mandateRevoked,
  mandateDebit,
  preDebitNotice,
  insuranceDue,
  insurancePaid,
  // investments (deferred, information only)
  sipProcessed,
  sipRejectedRefund,
  tradeConfirmation,
  brokerBalance,
  epfBalance,
  // wallets (deferred, information only) and cash
  walletDebit,
  walletCredit,
  walletTopup,
  giftCardPayment,
  fastagToll,
  fastagRecharge,
  cashWithdrawal,
  // merge-only and derived
  merchantReceipt,
  gap,
  adjustment,
  manualTxn,
}

enum EventStatus { active, merged, cancelled, needsReview, ignored }

/// What a money movement is. Purchases, fees and withdrawals without a cash pocket count as personal expense (FR-EXP-02).
enum TxnKind {
  spend,
  fee,
  refund,
  cashback,
  income,
  interest,
  cardPayment,
  emiPayment,
  transfer,
  cashWithdrawal,
  lending,
  borrowing,
  repayment,
  collection,
  odDrawdown,
  odRepayment,
  reversal,
  emiConversion,
  adjustment,
  unclassified,
}

enum TxnStatus { pending, confirmed, failed, reversed, needsReview }

enum HoldKind { hold, pendingCredit }

enum OccurrenceKind { emi, recurring, cardBill, odInterest, udhaarRepayment, notice }

enum OccurrenceState { open, partlyPaid, paymentPending, paid, late, failed, creditBalance }

/// FR-REV-01.
enum ReviewKind {
  missingTxn,
  payeeType,
  matchCollection,
  matchPayment,
  paymentSource,
  newCard,
  newAccount,
  unknownSender,
  unknownFormat,
  lowConfidence,
  ambiguousCard,
  emiChanged,
  emiMatch,
  emiSchedule,
  largeCredit,
  foreignAmount,
  confirmEstimatedBill,
  smsManualDiff,
  snapshotConflict,
  mandateRevoked,
  odRate,
  refundAllocation,
}

/// Instants are stored as UTC milliseconds; SMS times need sub-second order.
class UtcMs extends TypeConverter<DateTime, int> {
  const UtcMs();

  @override
  DateTime fromSql(int fromDb) => DateTime.fromMillisecondsSinceEpoch(fromDb, isUtc: true);

  @override
  int toSql(DateTime value) => value.millisecondsSinceEpoch;
}

/// Calendar date the user sees for [instant]: Asia/Kolkata, UTC+05:30, no DST.
String kolkataDate(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 10);
