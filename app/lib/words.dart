/// Plain screen words (FR-UX-09): amounts, dates and what engine items mean. Internal terms
/// (read position, posting, occurrence, receivable) never reach the screen.
library;

import 'package:pfm_engine/pfm_engine.dart';
import 'package:pfm_tools/report.dart' show inr;

export 'package:pfm_tools/report.dart' show inr;

import 'store.dart';

/// Signed rupees with a real minus sign: −₹1,23,456.
String money(int paise) => paise < 0 ? '−${inr(-paise)}' : inr(paise);

/// Exact amount for checking a message or bank balance; summaries may round.
String moneyExact(int paise) {
  final fraction = paise.abs() % 100;
  return '${paise < 0 ? '−' : ''}${inr(paise.abs() ~/ 100 * 100)}${fraction == 0 ? '' : '.${fraction.toString().padLeft(2, '0')}'}';
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// '2026-10-30' → '30 Oct'.
String day(String iso) =>
    '${int.parse(iso.substring(8, 10))} ${_months[int.parse(iso.substring(5, 7)) - 1]}';

/// Kolkata clock time or date of an instant: '10:42' today, else '14 Oct'.
String when(DateTime at, String today) {
  final local = at.toUtc().add(const Duration(hours: 5, minutes: 30));
  final date = kolkataDate(at);
  if (date != today) return day(date);
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

String confidenceWord(Confidence c) => switch (c) {
  Confidence.complete => 'Worked out',
  Confidence.estimated => 'Estimate',
  Confidence.incomplete => 'Incomplete',
};

String accountName(Facts f, int? id) =>
    f.account(id)?.name ?? 'Unknown account';

String personName(Facts f, int? id) =>
    f.persons.where((p) => p.id == id).firstOrNull?.name ?? 'Someone';

/// What a bill or due is called on screen.
String dueLabel(Facts f, Occ o) => switch (o.kind) {
  OccurrenceKind.cardBill => accountName(f, o.accountId),
  OccurrenceKind.emi =>
    f.emis.where((e) => e.id == o.emiId).firstOrNull?.name ?? 'EMI',
  OccurrenceKind.recurring =>
    f.recurring.where((r) => r.id == o.recurringId).firstOrNull?.name ??
        o.label ??
        'Bill',
  OccurrenceKind.odInterest => 'Interest on ${accountName(f, o.accountId)}',
  OccurrenceKind.udhaarRepayment =>
    'Pay back ${personName(f, f.udhaar.where((u) => u.id == o.udhaarId).firstOrNull?.personId)}',
  OccurrenceKind.notice => o.label ?? 'Upcoming debit',
};

/// Card bill status words.
String billStatus(Occ o, String today) {
  if (o.settled) return 'Paid';
  if (o.dueDate.compareTo(today) < 0) return 'Overdue';
  if (o.paid > 0) return 'Part paid';
  if (o.estimated) return 'Estimated bill';
  return 'Due';
}

/// One line for an in-app alert (FR-ALR). Returns null for alerts shown elsewhere.
String? alertText(Snapshot s, Alert a) {
  final f = s.f;
  final data = a.data;
  int amount(String k) => data[k] as int? ?? 0;
  Occ? occ() => s.d.occs[data['occurrence']];
  return switch (a.type) {
    'belowMinimum' =>
      'Top up ${accountName(f, data['account'] as int?)} · ${money(amount('amount'))}'
          '${data['date'] == null ? '' : ' by ${day(data['date'] as String)}'}',
    'cardBillDue' =>
      '${occ() == null ? 'Card bill' : dueLabel(f, occ()!)} bill · ${money(amount('remaining'))} due ${day(data['due'] as String)}',
    'latePayment' =>
      '${occ() == null ? 'Card bill' : dueLabel(f, occ()!)} bill is overdue · ${money(amount('remaining'))}',
    'minimumDue' => null, // the full bill reminder already covers it
    'checkPayment' => 'Card payment sent but not confirmed by the card yet',
    'emiNotSeen' =>
      '${occ() == null ? 'EMI' : dueLabel(f, occ()!)} not seen yet · ${money(amount('amount'))}',
    'salaryNotReceived' =>
      'Salary expected ${day(data['expected'] as String)} not seen yet',
    'udhaarOverdue' =>
      'Money someone owes you is overdue · ${money(amount('amount'))}',
    'collectBack' =>
      'Ask ${personName(f, data['person'] as int?)} for ${money(amount('amount'))}',
    'convertOrWriteOff' => null,
    'uncollectedBillDue' =>
      'Card bill due before a shared purchase is paid back · ${money(amount('amount'))}',
    'yearlyDue' =>
      '${occ() == null ? 'Yearly bill' : dueLabel(f, occ()!)} due soon · ${money(amount('amount'))}',
    'staleBalance' =>
      '${accountName(f, data['account'] as int?)}: no balance in SMS for a while',
    'nextMonthShortfall' =>
      'Next month needs ${money(amount('amount'))} more than salary',
    'newCard' || 'newAccount' => 'A new card or account appeared in your SMS',
    'unknownSender' => null, // listed in To review
    'cardStatus' =>
      '${accountName(f, data['account'] as int?)}: card status changed',
    'kycAction' => 'An investment was refunded: check your KYC',
    'backupOld' => null, // shown as the backup banner
    _ => null,
  };
}

/// Days since the last backup, or null if never.
int? backupAgeDays(Snapshot s) {
  final last = s.f.settings['last_backup_at'];
  return last == null ? null : s.asOf.difference(DateTime.parse(last)).inDays;
}

// ---------------------------------------------------------------- accounts and transactions (M3–M5)

/// An account's balance in one phrase: '₹12,500', 'Owed ₹3,400', 'Used ₹5,000'.
String balanceWords(Snapshot s, AccountData a) {
  final st = s.d.states[a.id]!;
  return switch (a.kind) {
    AccountKind.savings ||
    AccountKind.cash => st.available == null ? 'Unknown' : money(st.available!),
    AccountKind.card => 'Owed ${money(st.debt)}',
    // A bank that prints only what is left, with no limit set: used isn't known.
    AccountKind.od =>
      st.balance != null
          ? 'Used ${money(st.debt)}'
          : st.leftToDraw != null
          ? '${money(st.leftToDraw!)} left to draw'
          : 'Used: not known',
  };
}

/// A starting balance or fix, in asset convention, as that account shows it; [left] is an
/// overdraft figure of what is left to draw.
String anchorWords(AccountKind kind, int amount, {bool left = false}) =>
    switch (kind) {
      AccountKind.card => 'Owed ${money(-amount)}',
      AccountKind.od when left => '${money(amount)} left to draw',
      AccountKind.od => 'Used ${money(-amount)}',
      _ => money(amount),
    };

/// Where an account's balance comes from and whether it is sure.
String accountStatus(Snapshot s, AccountData a) {
  final st = s.d.states[a.id]!;
  final start =
      (s.f.anchors
              .where((x) => x.accountId == a.id && x.kind == AnchorKind.opening)
              .toList()
            ..sort((x, y) => x.effectiveAt.compareTo(y.effectiveAt)))
          .lastOrNull;
  // Spendable needs a card's starting figure; a balance an SMS printed is enough elsewhere.
  final known = a.kind == AccountKind.card
      ? st.confirmed
      : st.balance != null || st.leftToDraw != null;
  return [
    if (start == null)
      'Starting balance not entered'
    else if (start.provenance == Provenance.bankVerified)
      'Starting balance from SMS of ${day(kolkataDate(start.effectiveAt))}'
    else
      'Starting balance on ${day(kolkataDate(start.effectiveAt))}',
    st.estimated ? 'Estimate' : (known ? 'Worked out' : 'Not known yet'),
    if (leftOutAccounts(s.f).contains(a.id)) 'Left out of Spendable',
    if (st.verifiedAt != null) 'confirmed ${when(st.verifiedAt!, s.today)}',
    if (a.minReservePaise > 0) 'minimum to keep ${money(a.minReservePaise)}',
  ].join(' · ');
}

/// What a movement was, when no merchant or category names it.
String kindWord(TxnKind k, {required bool inflow}) => switch (k) {
  TxnKind.spend => 'Spending',
  TxnKind.fee => 'Bank charges',
  TxnKind.refund => 'Refund',
  TxnKind.cashback => 'Cashback',
  TxnKind.income => 'Income',
  TxnKind.interest => 'Interest',
  TxnKind.cardPayment => 'Card bill payment',
  TxnKind.emiPayment => 'EMI',
  TxnKind.transfer => 'Between your accounts',
  TxnKind.cashWithdrawal => 'Cash withdrawal',
  TxnKind.lending => 'Money lent',
  TxnKind.borrowing => 'Money borrowed',
  TxnKind.repayment => 'Paid back',
  TxnKind.collection => 'Paid back to you',
  TxnKind.odDrawdown => 'Overdraft used',
  TxnKind.odRepayment => 'Overdraft paid back',
  TxnKind.reversal => 'Money returned',
  TxnKind.emiConversion => 'Card EMI',
  TxnKind.adjustment => 'Adjustment',
  TxnKind.unclassified => inflow ? 'Money in' : 'Money out',
};

/// Money in, when every change it made to the user's accounts was money in.
bool inflow(Txn t) => t.postings.every((p) => p.amount > 0);

/// The category on screen: spending without one is "Other"; anything else says what it was.
String categoryWord(Txn t) =>
    t.category ??
    (t.kind == TxnKind.spend || t.kind == TxnKind.fee
        ? 'Other'
        : kindWord(t.kind, inflow: inflow(t)));

/// Categories a hand entry can have.
const categories = [
  'Food',
  'Groceries',
  'Fuel',
  'Shopping',
  'Bills',
  'Travel',
  'Health',
  'Entertainment',
  'Rent',
  'Bank charges',
  'Other',
];

/// Where a movement came from: 'from your bank SMS of 14 Oct', 'added by you'.
String txnSource(Derived d, Txn t) {
  final sms = smsOf(d, t);
  final seen = sms.isEmpty ? null : day(kolkataDate(sms.first.receivedAt));
  if (t.key.startsWith('manual:')) {
    return seen == null
        ? 'added by you'
        : 'added by you, confirmed by SMS of $seen';
  }
  if (seen != null) return 'from your bank SMS of $seen';
  if (t.kind == TxnKind.emiConversion || t.kind == TxnKind.fee) {
    return 'from your card EMI plan';
  }
  return 'worked out by the app';
}

/// The accounts a movement touched: 'ICICI Savings', or 'ICICI Savings → ICICI card'.
String accountsWords(Facts f, Txn t) {
  final out = t.postings
      .where((p) => p.amount < 0)
      .map((p) => accountName(f, p.accountId));
  final into = t.postings
      .where((p) => p.amount > 0)
      .map((p) => accountName(f, p.accountId));
  return out.isEmpty || into.isEmpty
      ? [...out, ...into].join(', ')
      : '${out.join(', ')} → ${into.join(', ')}';
}
