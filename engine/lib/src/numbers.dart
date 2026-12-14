/// Cash-backed numbers N1–N5 (P20, BR-01–BR-13). Every figure is a list of lines that add
/// up to it, each naming its sources, so the app can answer "How is this worked out?".
library;

import 'dart:convert';
import 'dart:math' as math;

import 'db/ledger_db.dart';
import 'ledger/calendar.dart';
import 'ledger/facts.dart';
import 'ledger/model.dart';
import 'ledger/refunds.dart';

export 'ledger/refunds.dart' show refundsByPurchase;

class Line {
  const Line(this.label, this.amount, [this.sources = const []]);
  final String label;
  final int amount;
  final List<String> sources;
  @override
  String toString() => '$label: $amount';
}

class Figure {
  Figure(this.lines);
  final List<Line> lines;
  int get amount => lines.fold(0, (s, l) => s + l.amount);
}

enum HorizonKind { salary, salaryToday, awaitingSalary, thirtyDays }

enum Confidence { complete, estimated, incomplete }

class Horizon {
  Horizon(
    this.kind,
    this.end, {
    this.salaryDate,
    required this.cycleStart,
    required this.nextStart,
    required this.nextEnd,
  });
  final HorizonKind kind;

  /// Last day whose dues count against today's spendable money (inclusive).
  final String end;
  final String? salaryDate;
  final String cycleStart;
  final String nextStart;
  final String nextEnd;
}

class Numbers {
  Numbers(
    this.horizon,
    this.usable,
    this.free,
    this.safe,
    this.collections,
    this.plan,
    this.ownMinusOwe, {
    required this.daysToSalary,
    required this.perDay,
    required this.confidence,
    required this.reasons,
    required this.odPutBack,
    this.missing = const [],
  });
  final Horizon horizon;
  final Figure usable; // N1
  final Figure free; // N2
  final Figure safe; // N3, the headline
  final Figure collections; // If people pay you back
  final Figure plan; // N4
  final Figure ownMinusOwe; // N5
  final int? daysToSalary;
  final int? perDay;
  final Confidence confidence;
  final List<String> reasons;

  /// Accounts whose figure Spendable needs (a savings balance, what a card owes): while any is
  /// missing the figures are Incomplete.
  final List<int> missing;

  /// Suggested OD put-back from a positive plan only (FR-PLAN-01).
  final int odPutBack;

  static const ownMinusOweLabel = 'Own minus owe (loans not included)';
}

/// Savings accounts the user left out of Spendable (their balance may be unknown), as a JSON
/// list of account ids.
const leftOutSetting = 'left_out_accounts';

Set<int> leftOutAccounts(Facts f) => {...(jsonDecode(f.settings[leftOutSetting] ?? '[]') as List).cast<int>()};

// ---------------------------------------------------------------- horizon

IncomeSourceData? primaryIncome(Facts f) {
  final regular = f.income.where((i) => i.fixed);
  final selected = int.tryParse(f.settings['primary_income_id'] ?? '');
  return regular.where((i) => i.id == selected).firstOrNull ?? regular.firstOrNull;
}

/// A schedule is a forecast, never evidence of receipt or a ledger movement.
String nextExpectedIncomeDate(IncomeSourceData income, String today) {
  for (var offset = 0; offset <= 2; offset++) {
    final date = incomeDate(income.dateRule, addMonths(monthOf(today), offset));
    if (date.compareTo(today) >= 0) return date;
  }
  throw StateError('A monthly income date must occur within three months');
}

bool _received(Facts f, Derived d, IncomeSourceData inc, String from, String to) => d.txns.values.any(
  (t) =>
      t.kind == TxnKind.income &&
      t.date.compareTo(from) >= 0 &&
      t.date.compareTo(to) <= 0 &&
      t.postings.any((p) => p.accountId == inc.accountId && p.amount > 0) &&
      (inc.amountPaise == null || t.amount * 4 >= inc.amountPaise! * 3),
);

/// Until the next salary, or a labelled 30 days without one (BR-10, contract §7).
Horizon horizonFor(Facts f, Derived d, String today) {
  final inc = primaryIncome(f);
  if (inc == null) {
    return Horizon(
      HorizonKind.thirtyDays,
      addDays(today, 30),
      cycleStart: today,
      nextStart: addDays(today, 31),
      nextEnd: addDays(today, 61),
    );
  }
  String expected(String month) => incomeDate(inc.dateRule, month);
  final thisMonth = monthOf(today);
  final last = expected(thisMonth).compareTo(today) <= 0 ? expected(thisMonth) : expected(addMonths(thisMonth, -1));
  var next = expected(thisMonth).compareTo(today) > 0 ? expected(thisMonth) : expected(addMonths(thisMonth, 1));
  // A salary day before the ledger starts is history: its money is in the starting balance.
  final starts = f.anchors.where((a) => a.accountId == inc.accountId).map((a) => kolkataDate(a.effectiveAt)).toList()
    ..sort();
  final lastReceived =
      (starts.isNotEmpty && last.compareTo(starts.first) <= 0) || _received(f, d, inc, addDays(last, -7), today);
  if (!lastReceived && daysBetween(last, today) <= 20) {
    final after = expected(addMonths(monthOf(last), 1));
    if (last == today) {
      return Horizon(
        HorizonKind.salaryToday,
        today,
        salaryDate: today,
        cycleStart: expected(addMonths(monthOf(last), -1)),
        nextStart: today,
        nextEnd: after,
      );
    }
    // Late salary: overdue dues stay and the horizon rolls a week at a time until it arrives.
    return Horizon(
      HorizonKind.awaitingSalary,
      addDays(today, 7),
      salaryDate: last,
      cycleStart: expected(addMonths(monthOf(last), -1)),
      nextStart: today,
      nextEnd: after,
    );
  }
  if (_received(f, d, inc, addDays(next, -7), today)) next = expected(addMonths(monthOf(next), 1)); // paid early
  final prevOfNext = expected(addMonths(monthOf(next), -1));
  return Horizon(
    HorizonKind.salary,
    next,
    salaryDate: next,
    cycleStart: prevOfNext,
    nextStart: next,
    nextEnd: expected(addMonths(monthOf(next), 1)),
  );
}

// ---------------------------------------------------------------- reserves (FR-REC-03)

/// Money set aside for [r] as of [upTo]: entries in, payments of its bill take it out once.
int reserveFunded(Facts f, Derived d, RecurringItemData r, String upTo) {
  final moves = <(String, int, int)>[]; // date, order (entries before payments), amount
  for (final e in f.reserves.where((e) => e.recurringItemId == r.id && e.effectiveOn.compareTo(upTo) <= 0)) {
    moves.add((e.effectiveOn, 0, e.kind == ReserveEntryKind.release ? -e.amountPaise : e.amountPaise));
  }
  for (final o in d.occs.values.where((o) => o.recurringId == r.id && o.settled)) {
    // Paying the bill uses the earmark on the day the money left, once.
    final paidOn =
        d.allocs
            .where((a) => a.occKey == o.key)
            .map((a) => d.txns[a.txnKey]?.date)
            .whereType<String>()
            .fold<String?>(null, (m, x) => m == null || x.compareTo(m) < 0 ? x : m) ??
        o.dueDate;
    if (paidOn.compareTo(upTo) <= 0) moves.add((paidOn, 1, -(o.paidByReceipt ? o.amount : o.paid)));
  }
  moves.sort((a, b) => a.$1.compareTo(b.$1) != 0 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  var funded = 0;
  for (final (_, _, amount) in moves) {
    funded = math.max(0, funded + amount);
  }
  return funded;
}

int _monthsBetween(String from, String to) {
  final (fy, fm) = yearMonth(monthOf(from));
  final (ty, tm) = yearMonth(monthOf(to));
  return (ty * 12 + tm) - (fy * 12 + fm);
}

/// Contribution periods before [due]: this salary cycle plus every cycle that starts before it.
/// Without a salary, calendar months.
int _periodsLeft(Facts f, String today, String due) {
  final inc = primaryIncome(f);
  if (inc == null) return math.max(1, _monthsBetween(today, due));
  var count = 1;
  for (var m = monthOf(today); m.compareTo(monthOf(due)) <= 0; m = addMonths(m, 1)) {
    final pay = incomeDate(inc.dateRule, m);
    if (pay.compareTo(today) > 0 && pay.compareTo(due) < 0) count++;
  }
  return count;
}

Occ? _nextUnpaid(Derived d, RecurringItemData r) =>
    (d.occs.values.where((o) => o.recurringId == r.id && !o.settled).toList()
          ..sort((a, b) => a.dueDate.compareTo(b.dueDate)))
        .firstOrNull;

// ---------------------------------------------------------------- receivables

/// What a share is still worth: cut in proportion by refunds of its purchase (C22), less
/// what was collected.
int shareOwed(Facts f, Derived d, ShareData s, Map<String, int> refunds) {
  if (s.state != ShareState.open) return 0;
  final purchase = d.txns[s.txnKey];
  var entitled = s.amountPaise;
  final refunded = refunds[s.txnKey] ?? 0;
  if (purchase != null && refunded > 0) {
    entitled = (s.amountPaise * (purchase.amount - refunded) / purchase.amount).round();
  }
  final collected = d.allocs.where((a) => a.shareId == s.id).fold(0, (t, a) => t + a.amount);
  return entitled - collected;
}

int udhaarRemaining(Derived d, UdhaarData u) =>
    math.max(0, u.amountPaise - d.allocs.where((a) => a.udhaarId == u.id).fold(0, (t, a) => t + a.amount));

List<Line> receivables(Facts f, Derived d) {
  final refunds = refundsByPurchase(f, d);
  String who(int id) => f.persons.where((p) => p.id == id).firstOrNull?.name ?? 'Someone';
  return [
    for (final s in f.shares)
      if (shareOwed(f, d, s, refunds) > 0)
        Line('${who(s.personId)} owes for ${s.txnKey}', shareOwed(f, d, s, refunds), ['share:${s.id}']),
    for (final u in f.udhaar.where((u) => u.direction == UdhaarDirection.given))
      if (udhaarRemaining(d, u) > 0) Line('${who(u.personId)} owes you', udhaarRemaining(d, u), ['udhaar:${u.id}']),
  ];
}

// ---------------------------------------------------------------- the numbers

const _commitmentKinds = {
  OccurrenceKind.emi,
  OccurrenceKind.recurring,
  OccurrenceKind.notice,
  OccurrenceKind.udhaarRepayment,
};

String _label(Facts f, Occ o) => switch (o.kind) {
  OccurrenceKind.emi => f.emis.where((e) => e.id == o.emiId).firstOrNull?.name ?? 'EMI',
  OccurrenceKind.recurring => f.recurring.where((r) => r.id == o.recurringId).firstOrNull?.name ?? 'Bill',
  OccurrenceKind.cardBill => '${f.account(o.accountId)?.name ?? 'Card'} bill',
  OccurrenceKind.odInterest => '≈ ${f.account(o.accountId)?.name ?? 'OD'} interest',
  OccurrenceKind.udhaarRepayment => 'Udhaar repayment',
  OccurrenceKind.notice => o.label ?? 'AutoPay',
};

Numbers computeNumbers(Facts f, Derived d, DateTime asOf) {
  final today = kolkataDate(asOf);
  final h = horizonFor(f, d, today);
  final reasons = <String>[];
  var confidence = Confidence.complete;
  void incomplete(String why) {
    confidence = Confidence.incomplete;
    reasons.add(why);
  }

  void estimated(String why) {
    if (confidence == Confidence.complete) confidence = Confidence.estimated;
    reasons.add(why);
  }

  final missing = <int>[];
  final leftOut = leftOutAccounts(f);

  // N1 usable cash
  final n1 = <Line>[];
  for (final a in f.accounts.where((a) => a.kind == AccountKind.savings || a.kind == AccountKind.cash)) {
    final s = d.states[a.id]!;
    if (leftOut.contains(a.id)) {
      n1.add(Line('${a.name} (left out)', 0, ['account:${a.id}']));
      continue;
    }
    if (s.available == null) {
      missing.add(a.id);
      incomplete('Add the balance of ${a.name}, or leave it out');
      n1.add(Line('${a.name} (balance unknown)', 0, ['account:${a.id}']));
      continue;
    }
    n1.add(Line(a.name, s.available! - a.minReservePaise, ['account:${a.id}', ?s.anchorKey]));
    if (s.estimated) estimated('${a.name}: ${s.notes.isEmpty ? 'balance type unknown' : s.notes.join(', ')}');
  }
  final usable = Figure(n1);

  // N2 free right now
  final n2 = <Line>[Line('Usable cash', usable.amount)];
  for (final a in f.accounts.where((a) => a.kind == AccountKind.card)) {
    final s = d.states[a.id]!;
    if (!s.confirmed) {
      missing.add(a.id);
      incomplete('Add what you owe on ${a.name}');
    }
    final owed = s.billedUnpaid + s.unbilled;
    if (owed > 0) n2.add(Line('${a.name}: billed and not billed yet', -owed, ['account:${a.id}', ?s.anchorKey]));
  }
  for (final u in f.udhaar.where((u) => u.direction == UdhaarDirection.taken && u.returnNow)) {
    final left = udhaarRemaining(d, u);
    if (left > 0) n2.add(Line('Udhaar to return now', -left, ['udhaar:${u.id}']));
  }
  final free = Figure(n2);

  // N3 safe to spend: unique dues in the horizon, funded reserves, this cycle's new set-aside
  final n3 = <Line>[Line('Free right now', free.amount)];
  final funded = {for (final r in f.recurring.where((r) => r.setAside)) r.id: reserveFunded(f, d, r, today)};
  final dues =
      d.occs.values
          .where((o) => _commitmentKinds.contains(o.kind) && !o.settled && o.dueDate.compareTo(h.end) <= 0)
          .toList()
        ..sort((a, b) => a.dueDate.compareTo(b.dueDate) != 0 ? a.dueDate.compareTo(b.dueDate) : a.key.compareTo(b.key));
  for (final o in dues) {
    // Money already saved for this bill is deducted below, not twice (contract §2).
    final amount = math.max(0, o.remaining - (o.recurringId != null ? funded[o.recurringId] ?? 0 : 0));
    if (amount > 0) n3.add(Line('${_label(f, o)} due ${o.dueDate}', -amount, [o.key]));
  }
  var reserved = 0;
  final allocatedNow = <int, int>{};
  for (final r in f.recurring.where((r) => r.setAside)) {
    final have = funded[r.id]!;
    if (have > 0) n3.add(Line('Saved for ${r.name}', -have, ['reserve:${r.id}']));
    reserved += have;
    final next = _nextUnpaid(d, r);
    if (next == null || next.dueDate.compareTo(h.end) <= 0) continue;
    // A contribution schedule the user planned replaces the formula (contract §7).
    if (f.reserves.any((e) => e.recurringItemId == r.id && e.effectiveOn.compareTo(today) > 0)) continue;
    final made = f.reserves
        .where(
          (e) =>
              e.recurringItemId == r.id &&
              e.kind == ReserveEntryKind.contribution &&
              e.effectiveOn.compareTo(h.cycleStart) >= 0 &&
              e.effectiveOn.compareTo(today) <= 0,
        )
        .fold(0, (t, e) => t + e.amountPaise);
    final periods = _periodsLeft(f, today, next.dueDate);
    final need = math.max(0, next.amount - (have - made));
    final contribution = periods == 1 ? need : need ~/ periods;
    final newAllocation = math.max(0, contribution - made);
    allocatedNow[r.id] = newAllocation;
    if (newAllocation > 0) n3.add(Line('Set aside for ${r.name} this month', -newAllocation, ['reserve:${r.id}']));
  }
  final cashBacking = math.max(0, usable.amount);
  if (reserved > cashBacking) estimated('Money saved for yearly bills is more than the cash backing it');
  final safe = Figure(n3);

  final collections = Figure([Line('Spendable', safe.amount), ...receivables(f, d)]);

  // N4 next cycle plan
  final plan = _plan(f, d, h, {for (final id in funded.keys) id: funded[id]! + (allocatedNow[id] ?? 0)}, today);

  // N5 own minus owe
  final n5 = <Line>[];
  for (final a in f.accounts) {
    final s = d.states[a.id]!;
    switch (a.kind) {
      case AccountKind.savings || AccountKind.cash:
        if (s.balance != null) n5.add(Line(a.name, s.balance!, [?s.anchorKey]));
      case AccountKind.card:
        if (s.cardCredit > 0) n5.add(Line('${a.name} credit', s.cardCredit));
        if (s.debt > 0) n5.add(Line('${a.name} owed', -s.debt));
        if (s.deferredPrincipal > 0) n5.add(Line('${a.name} EMI principal left', -s.deferredPrincipal));
      case AccountKind.od:
        if (s.balance == null) n5.add(Line('${a.name} used (not known)', 0, ['account:${a.id}']));
        if (s.debt > 0) n5.add(Line('${a.name} used', -s.debt));
    }
  }
  n5.addAll(receivables(f, d));
  for (final u in f.udhaar.where((u) => u.direction == UdhaarDirection.taken)) {
    final left = udhaarRemaining(d, u);
    if (left > 0) n5.add(Line('Udhaar you owe', -left, ['udhaar:${u.id}']));
  }

  // Confidence: unresolved money, unknown funding (contract §8). History from before the
  // starting balances can't change today's numbers, so it doesn't make them estimates (C06).
  final unread = d.events
      .where((e) => e.status == EventStatus.needsReview && e.amount > 0 && !d.history(e.accountId, e.at))
      .length;
  if (unread > 0) estimated('$unread message(s) with money not understood yet');
  final exposed = d.reviews.values.where((r) => r.exposure > 0 && !d.history(r.accountId, r.at)).toList();
  if (exposed.isNotEmpty) estimated('${exposed.length} item(s) to review');
  if (d.txns.values.any((t) => t.fundingUnknown && !d.history(null, t.at))) {
    estimated('A payment whose source is not known yet');
  }
  for (final s in d.states.values.where((s) => s.kind != AccountKind.savings && s.estimated)) {
    estimated(s.notes.join(', '));
  }

  final days = h.kind == HorizonKind.salary ? daysBetween(today, h.end) : null;
  final perDay = days != null && days > 0 && safe.amount >= 0 ? safe.amount ~/ days : null;
  final odUsed = f.accounts.where((a) => a.kind == AccountKind.od).fold(0, (t, a) => t + d.states[a.id]!.debt);
  return Numbers(
    h,
    usable,
    free,
    safe,
    collections,
    plan,
    Figure(n5),
    daysToSalary: days,
    perDay: perDay,
    confidence: confidence,
    reasons: reasons,
    odPutBack: plan.amount > 0 ? math.min(plan.amount, odUsed) : 0,
    missing: missing,
  );
}

Figure _plan(Facts f, Derived d, Horizon h, Map<int, int> funded, String today) {
  // Dues on salary day belong to the cycle before it (they're paid before salary lands);
  // contributions are made from the salary, at the cycle's start.
  bool dueInNext(String date) => date.compareTo(h.nextStart) > 0 && date.compareTo(h.nextEnd) <= 0;
  bool inNext(String date) => date.compareTo(h.nextStart) >= 0 && date.compareTo(h.nextEnd) < 0;
  final lines = <Line>[];
  final inc = primaryIncome(f);
  if (inc != null && h.kind != HorizonKind.thirtyDays) {
    lines.add(Line(inc.name, inc.amountPaise!, ['income:${inc.id}']));
  }
  // Other regular monthly sources belong only to the forecast, on their dates.
  for (final other in f.income.where((i) => i.fixed && i.id != inc?.id)) {
    for (var month = monthOf(h.nextStart); month.compareTo(monthOf(h.nextEnd)) <= 0; month = addMonths(month, 1)) {
      final date = incomeDate(other.dateRule, month);
      if (inNext(date)) lines.add(Line('${other.name} expected $date', other.amountPaise!, ['income:${other.id}']));
    }
  }
  final setAside = {for (final r in f.recurring.where((r) => r.setAside)) r.id: r};
  final occs = d.occs.values.where((o) => dueInNext(o.dueDate) && o.remaining > 0).toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  for (final o in occs) {
    if (o.recurringId != null && setAside.containsKey(o.recurringId)) continue; // via reserve lines
    lines.add(Line('${_label(f, o)} due ${o.dueDate}', -o.remaining, [o.key]));
  }
  for (final r in setAside.values) {
    final next = _nextUnpaid(d, r);
    if (next == null) continue;
    final have = funded[r.id]!;
    final planned = f.reserves
        .where((e) => e.recurringItemId == r.id && e.kind == ReserveEntryKind.contribution && inNext(e.effectiveOn))
        .fold(0, (t, e) => t + e.amountPaise);
    if (dueInNext(next.dueDate)) {
      if (planned > 0) lines.add(Line('Set aside for ${r.name}', -planned, ['reserve:${r.id}']));
      final shortfall = math.max(0, next.amount - have - planned);
      if (shortfall > 0) lines.add(Line('${r.name} still to fund', -shortfall, [next.key]));
    } else if (next.dueDate.compareTo(h.nextEnd) > 0) {
      final periods = math.max(1, _monthsBetween(h.nextStart, next.dueDate));
      final contribution = planned > 0 ? planned : math.max(0, next.amount - have) ~/ periods;
      if (contribution > 0) lines.add(Line('Set aside for ${r.name}', -contribution, ['reserve:${r.id}']));
    }
  }
  final putBack = int.tryParse(f.settings['od_put_back_paise'] ?? '') ?? 0;
  if (putBack > 0) lines.add(Line('Put back into OD', -putBack));
  return Figure(lines);
}
