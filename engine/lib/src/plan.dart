/// Per-account projection (FR-TL-02), the payday checklist (FR-PLAN-02, P21b) and
/// personal spending (FR-EXP).
library;

import 'dart:math' as math;

import 'db/ledger_db.dart';
import 'ledger/facts.dart';
import 'ledger/model.dart';
import 'numbers.dart';

class Step {
  const Step(this.date, this.key, this.amount, this.balance);
  final String date;
  final String key;
  final int amount;
  final int balance;
}

class Projection {
  Projection(this.accountId, this.start, this.steps);
  final int accountId;

  /// Available minus the minimum to keep, today.
  final int start;
  final List<Step> steps;
  int get lowest => steps.fold(start, (m, s) => math.min(m, s.balance));
  String? get lowestDate => steps.isEmpty || lowest == start ? null : steps.firstWhere((s) => s.balance == lowest).date;

  /// How far the account would fall below its minimum before salary.
  int get shortfall => math.max(0, -lowest);
}

/// Dated dues from each savings account until the horizon end. Overdue items count today;
/// salary is never assumed to arrive before a same-day debit.
List<Projection> projections(Facts f, Derived d, Numbers n, DateTime asOf) {
  final today = kolkataDate(asOf);
  return [
    for (final a in f.accounts.where((a) => a.kind == AccountKind.savings))
      () {
        final dues =
            d.occs.values
                .where((o) => o.payFrom == a.id && o.remaining > 0 && o.dueDate.compareTo(n.horizon.end) <= 0)
                .toList()
              ..sort(
                (x, y) => x.dueDate.compareTo(y.dueDate) != 0 ? x.dueDate.compareTo(y.dueDate) : x.key.compareTo(y.key),
              );
        final start = (d.states[a.id]!.available ?? 0) - a.minReservePaise;
        var running = start;
        final steps = <Step>[];
        for (final o in dues) {
          running -= o.remaining;
          steps.add(Step(o.dueDate.compareTo(today) < 0 ? today : o.dueDate, o.key, -o.remaining, running));
        }
        return Projection(a.id, start, steps);
      }(),
  ];
}

class Transfer {
  Transfer(this.to, this.need, {this.from, this.amount = 0});
  final int to;
  final int need;
  final int? from;
  final int amount;

  /// Money nobody can move: shown as a shortage, never as an impossible instruction.
  int get shortage => need - amount;
  bool get covered => need == 0;
}

/// One line per account with dues before salary: top up the shortfall from the account with the
/// most room, keeping that account covered too. Confirmed transfers are postings, so a partial
/// transfer simply lowers the remaining need until the line ticks itself (C28).
List<Transfer> paydayChecklist(Facts f, Derived d, Numbers n, DateTime asOf) {
  final all = projections(f, d, n, asOf);
  final room = {for (final p in all) p.accountId: math.max(0, p.lowest)};
  return [
    for (final p in all.where((p) => p.steps.isNotEmpty || p.shortfall > 0))
      () {
        if (p.shortfall == 0) return Transfer(p.accountId, 0);
        final sources = room.entries.where((e) => e.key != p.accountId && e.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        if (sources.isEmpty) return Transfer(p.accountId, p.shortfall);
        final from = sources.first.key;
        final amount = math.min(p.shortfall, sources.first.value);
        room[from] = room[from]! - amount;
        return Transfer(p.accountId, p.shortfall, from: from, amount: amount);
      }(),
  ];
}

class Expense {
  Expense(this.txn, this.gross, this.personal, {required this.needsReview});
  final Txn txn;
  final int gross;

  /// The user's own part: less other people's shares and linked refunds (FR-EXP-03).
  final int personal;
  final bool needsReview;
}

/// Purchases, fees and withdrawals without a cash pocket in [from, to], counted once. Card payments, transfers, EMIs, lending and
/// collections are not spending (FR-EXP-02).
List<Expense> expenses(Facts f, Derived d, String from, String to) {
  final refunds = refundsByPurchase(f, d);
  final open = d.reviews.keys.toSet();
  return [
    for (final t in d.txns.values.toList()..sort((a, b) => a.at.compareTo(b.at)))
      if ((t.kind == TxnKind.spend ||
              t.kind == TxnKind.fee ||
              (t.kind == TxnKind.cashWithdrawal &&
                  !t.postings.any((p) => f.account(p.accountId)?.kind == AccountKind.cash))) &&
          t.date.compareTo(from) >= 0 &&
          t.date.compareTo(to) <= 0)
        () {
          final refunded = refunds[t.key] ?? 0;
          final net = t.amount - refunded;
          final shares = f.shares
              .where((s) => s.txnKey == t.key && s.state != ShareState.writtenOff)
              .fold(0, (s, x) => s + x.amountPaise);
          final othersNow = t.amount == 0 ? 0 : (shares * net / t.amount).round();
          return Expense(t, net, net - othersNow, needsReview: open.contains('txn:${t.key}:purpose'));
        }(),
  ];
}

/// Personal spending by category; uncategorised spending is under "Other".
Map<String, int> byCategory(List<Expense> list) {
  final out = <String, int>{};
  for (final e in list) {
    out.update(
      e.txn.category ?? (e.txn.kind == TxnKind.cashWithdrawal ? 'Cash' : 'Other'),
      (v) => v + e.personal,
      ifAbsent: () => e.personal,
    );
  }
  return out;
}
