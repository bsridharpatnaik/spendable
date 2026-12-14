/// One occurrence per item and period (contract §7): the schedule, reminder, mandate, notice,
/// bill and payment all attach to it, so each due is deducted once and paid once.
library;

import 'dart:math' as math;

import '../db/ledger_db.dart';
import '../parse/extract.dart';
import 'calendar.dart';
import 'facts.dart';
import 'model.dart';

void buildOccurrences(Facts f, Derived d, DateTime asOf) {
  final today = kolkataDate(asOf);
  final until = addDays(today, 75);
  final used = <String>{};
  _manualPayments(f, d, used); // explicit links first
  _emis(f, d, today, until, used);
  _recurring(f, d, today, until, used);
  _notices(f, d, today, used);
  _udhaar(f, d);
  _linkedByAnswer(f, d, used);
  _emiGapQuestions(d);
  _mandateRevocations(f, d);
  for (final o in d.occs.values.where((o) => o.kind != OccurrenceKind.cardBill)) {
    o.state = o.settled
        ? OccurrenceState.paid
        : o.dueDate.compareTo(today) < 0
        ? OccurrenceState.late
        : o.paid > 0
        ? OccurrenceState.partlyPaid
        : o.pendingPayment
        ? OccurrenceState.paymentPending
        : OccurrenceState.open;
  }
}

/// First day the ledger trusts for [accountId]: its earliest starting balance.
String? _ledgerStart(Facts f, int? accountId) {
  final dates = f.anchors.where((u) => u.accountId == accountId).map((u) => kolkataDate(u.effectiveAt)).toList()
    ..sort();
  return dates.firstOrNull;
}

void _pay(Derived d, Set<String> used, Occ o, Txn t) {
  final amount = math.min(o.remaining, t.amount);
  if (amount <= 0) return;
  o.paid += amount;
  used.add(t.key);
  d.allocs.add(Alloc('alloc:${o.key}:${t.key}', t.key, amount, occKey: o.key));
}

/// An unused outflow of [amount] near [due] from [account] (any account if null).
Txn? _findPayment(
  Derived d,
  Set<String> used,
  int amount,
  String due,
  int? account, {
  int before = 5,
  int after = 5,
  bool Function(Txn)? text,
  Set<TxnKind> kinds = const {TxnKind.spend, TxnKind.emiPayment, TxnKind.unclassified},
}) {
  final hits = d.txns.values.where((t) {
    if (used.contains(t.key) || t.amount != amount || !kinds.contains(t.kind)) return false;
    if (!t.postings.any((p) => p.amount < 0 && (account == null || p.accountId == account))) return false;
    final gap = daysBetween(due, t.date);
    return gap >= -before && gap <= after && (text == null || text(t));
  }).toList()..sort((x, y) => daysBetween(due, x.date).abs().compareTo(daysBetween(due, y.date).abs()));
  return hits.firstOrNull;
}

// ---------------------------------------------------------------- EMIs (P15)

void _emis(Facts f, Derived d, String today, String until, Set<String> used) {
  for (final emi in f.emis) {
    final start = _ledgerStart(f, emi.debitAccountId) ?? kolkataDate(emi.createdAt);
    for (var month = monthOf(start); month.compareTo(monthOf(until)) <= 0; month = addMonths(month, 1)) {
      if (emi.lastMonth != null && month.compareTo(emi.lastMonth!) > 0) break;
      final (y, m) = yearMonth(month);
      final due = dayOfMonth(y, m, emi.dayOfMonth);
      if (due.compareTo(start) < 0 || due.compareTo(until) > 0) continue;
      final o = d.occs['emi:${emi.id}:$month'] = Occ(
        key: 'emi:${emi.id}:$month',
        kind: OccurrenceKind.emi,
        period: month,
        amount: emi.amountPaise,
        dueDate: due,
        emiId: emi.id,
        payFrom: emi.debitAccountId,
      );
      for (final r in d.events.where(
        (e) =>
            e.type == EventType.emiDueReminder &&
            e.emiId == emi.id &&
            e.parsed.dueDate != null &&
            monthOf(e.parsed.dueDate!) == month,
      )) {
        o.dueDate = r.parsed.dueDate!;
        if (r.amount > 0 && r.amount != emi.amountPaise) {
          o.amount = r.amount; // the lender's figure replaces the configured one, and we ask (FR-EMI-01)
          d.review(
            'emi:${emi.id}:$month:amount',
            ReviewKind.emiChanged,
            {
              'emi': emi.id,
              'configured': emi.amountPaise,
              'reminder': r.amount,
              'sourceSmsIds': [if (r.smsId != null) r.smsId!],
            },
            at: r.at,
            account: emi.debitAccountId,
          );
        }
      }
      if (o.settled) continue;
      final t = _findPayment(d, used, o.amount, o.dueDate, emi.debitAccountId);
      if (t != null) {
        _pay(d, used, o, t);
        t.kind = TxnKind.emiPayment;
        continue;
      }
      final receipt = d.events.where(
        (e) =>
            (e.type == EventType.emiReceived || (e.type == EventType.emiDebited && e.accountId == null)) &&
            e.emiId == emi.id &&
            (e.parsed.period == month || daysBetween(o.dueDate, e.date).abs() <= 7),
      );
      if (receipt.isNotEmpty) {
        o.paidByReceipt = true; // the lender confirms; the bank debit wasn't seen
        d.review(
          'occ:${o.key}:source',
          ReviewKind.paymentSource,
          {
            'occurrence': o.key,
            'amount': o.amount,
            'sourceSmsIds': receipt.map((e) => e.smsId).whereType<int>().toList(),
          },
          exposure: o.amount,
          at: receipt.last.at,
          account: o.payFrom,
        );
      }
    }
  }
  // A lender reminder for an EMI not set up yet still is a dated debit (FR-REC-05).
  for (final e in d.events.where(
    (e) => e.type == EventType.emiDueReminder && e.emiId == null && e.parsed.dueDate != null && e.amount > 0,
  )) {
    if (e.parsed.dueDate!.compareTo(addDays(today, -31)) < 0) continue;
    final payFrom = e.parsed.accountMask == null
        ? null
        : f.aliases
              .where((a) => masksMatch(a.mask, e.parsed.accountMask!))
              .map((a) => a.accountId)
              .toSet()
              .singleOrNull;
    _addNotice(d, used, e, e.institution?.name ?? 'EMI', payFrom);
  }
}

// ---------------------------------------------------------------- recurring (P16)

String _nextDue(RecurringItemData r, String due, int originDay) => switch (r.frequency) {
  Frequency.monthly || Frequency.quarterly || Frequency.yearly => () {
    final (y, m) = yearMonth(
      addMonths(
        monthOf(due),
        r.frequency == Frequency.monthly
            ? 1
            : r.frequency == Frequency.quarterly
            ? 3
            : 12,
      ),
    );
    return dayOfMonth(y, m, originDay);
  }(),
  Frequency.customDays => addDays(due, r.everyDays!),
};

bool Function(Txn) _mentions(Facts f, Derived d, RecurringItemData r) {
  final words = [
    ...r.name.split(RegExp(r'[^A-Za-z]+')),
    for (final m in f.mandates.where((m) => m.recurringItemId == r.id)) ...m.merchant.split(RegExp(r'[^A-Za-z]+')),
  ].where((w) => w.length >= 4).map((w) => w.toUpperCase()).toSet();
  return (t) {
    final text = [t.merchant ?? '', for (final k in t.eventKeys) d.eventByKey[k]?.body ?? ''].join(' ').toUpperCase();
    return words.any(text.contains) || (r.billerRef != null && text.contains(r.billerRef!.toUpperCase()));
  };
}

void _recurring(Facts f, Derived d, String today, String until, Set<String> used) {
  for (final r in f.recurring) {
    final originDay = int.parse(r.nextDue.substring(8, 10));
    final occs = <Occ>[];
    // Through the planning window, plus two still ahead: once the next one is paid, the
    // renewal after it is the new target to save for.
    for (
      var due = r.nextDue;
      due.compareTo(until) <= 0 || occs.where((o) => o.dueDate.compareTo(today) > 0).length < 2;
      due = _nextDue(r, due, originDay)
    ) {
      occs.add(
        d.occs['rec:${r.id}:$due'] = Occ(
          key: 'rec:${r.id}:$due',
          kind: OccurrenceKind.recurring,
          period: due,
          amount: r.amountPaise,
          dueDate: due,
          estimated: true,
          recurringId: r.id,
          payFrom: r.payFromAccountId,
        ),
      );
    }
    Occ? nearest(String date, int window) {
      final hits = occs.where((o) => daysBetween(o.dueDate, date).abs() <= window).toList()
        ..sort((x, y) => daysBetween(x.dueDate, date).abs().compareTo(daysBetween(y.dueDate, date).abs()));
      return hits.firstOrNull;
    }

    // A generated bill or renewal notice is the actual amount (actual replaces estimate).
    for (final e in d.events.where(
      (e) => e.recurringId == r.id && (e.type == EventType.billGenerated || e.type == EventType.insuranceDue),
    )) {
      final o = nearest(e.parsed.dueDate ?? e.date, 25);
      if (o == null || e.amount <= 0) continue;
      o
        ..amount = e.amount
        ..dueDate = e.parsed.dueDate ?? o.dueDate
        ..estimated = false;
    }
    final mentions = _mentions(f, d, r);
    for (final o in occs) {
      final t = _findPayment(d, used, o.amount, o.dueDate, null, before: 25, after: 5, text: mentions);
      if (t != null &&
          (r.payFromAccountId == null ||
              t.postings.any(
                (p) => p.accountId == r.payFromAccountId || f.account(p.accountId)?.kind == AccountKind.card,
              ))) {
        _pay(d, used, o, t);
      }
    }
    for (final e in d.events.where(
      (e) => e.recurringId == r.id && (e.type == EventType.billPaid || e.type == EventType.insurancePaid),
    )) {
      final o = nearest(e.date, 30);
      if (o == null || o.settled) continue;
      o.paidByReceipt = true; // the biller confirms (FR-BILL-01); funding may be a debit not linked yet
    }
  }
}

// ---------------------------------------------------------------- pre-debit notices

void _addNotice(Derived d, Set<String> used, Ev e, String label, int? payFrom) {
  final due = e.parsed.dueDate!;
  final o = d.occs['notice:${e.key}'] = Occ(
    key: 'notice:${e.key}',
    kind: OccurrenceKind.notice,
    period: due,
    amount: e.amount,
    dueDate: due,
    label: label,
    payFrom: payFrom,
  );
  final t = _findPayment(d, used, o.amount, due, payFrom, before: 2, after: 5);
  if (t != null) _pay(d, used, o, t);
}

int _gap(Occ o, Ev e) => daysBetween(o.dueDate, e.parsed.dueDate!).abs();

void _notices(Facts f, Derived d, String today, Set<String> used) {
  final firstStart = (f.anchors.map((u) => kolkataDate(u.effectiveAt)).toList()..sort()).firstOrNull;
  for (final e in d.events.where(
    (e) => e.type == EventType.preDebitNotice && e.parsed.dueDate != null && e.amount > 0,
  )) {
    // A starting balance already reflects whatever fell due before it (contract §3).
    final start = _ledgerStart(f, e.accountId) ?? firstStart;
    if (start != null && e.parsed.dueDate!.compareTo(start) < 0) continue;
    final merchant = (e.parsed.merchant ?? '').toUpperCase();
    // A notice for a configured payment updates that occurrence instead of adding one.
    final linked = d.occs.values.where(
      (o) =>
          o.kind == OccurrenceKind.recurring &&
          daysBetween(o.dueDate, e.parsed.dueDate!).abs() <= 10 &&
          [
            ...f.recurring.where((r) => r.id == o.recurringId).expand((r) => r.name.split(' ')),
            ...f.mandates.where((m) => m.recurringItemId == o.recurringId).expand((m) => m.merchant.split(' ')),
          ].where((w) => w.length >= 4).any((w) => merchant.contains(w.toUpperCase())),
    );
    // Two bills can share a mandate name ("AutoPay Bharat"): the one due nearest is meant.
    final o = (linked.toList()..sort((a, b) => _gap(a, e).compareTo(_gap(b, e)))).firstOrNull;
    if (o != null) {
      o
        ..dueDate = e.parsed.dueDate!
        ..amount = e.amount
        ..estimated = false;
      // The amount just changed: its debit can now be recognised.
      final t = o.paid > 0 ? null : _findPayment(d, used, o.amount, o.dueDate, o.payFrom, before: 2, after: 5);
      if (t != null) _pay(d, used, o, t);
      continue;
    }
    if (_paidBill(d, e)) continue;
    // The bank and the app that set up the AutoPay (Paytm) can both announce one debit.
    // ponytail: two different AutoPays of the same amount due the same day merge too; add the
    // merchant to the match if that shows up.
    final twin = d.occs.values
        .where((o) => o.kind == OccurrenceKind.notice && o.amount == e.amount && _gap(o, e) <= 1)
        .firstOrNull;
    if (twin != null) {
      if (twin.payFrom == null && e.accountId != null && twin.paid == 0) {
        twin.payFrom = e.accountId;
        final t = _findPayment(d, used, twin.amount, twin.dueDate, twin.payFrom, before: 2, after: 5);
        if (t != null) _pay(d, used, twin, t);
      }
      continue;
    }
    _addNotice(d, used, e, e.parsed.merchant ?? 'AutoPay', e.accountId);
  }
}

/// The notice's own debit already paid a configured bill: the notice was for that bill.
bool _paidBill(Derived d, Ev e) => d.allocs.any((x) {
  final t = d.txns[x.txnKey];
  if (!(x.occKey?.startsWith('rec:') ?? false) || t == null || t.amount != e.amount) return false;
  final gap = daysBetween(e.parsed.dueDate!, t.date);
  return gap >= -2 && gap <= 5 && (e.accountId == null || t.postings.any((p) => p.accountId == e.accountId));
});

// ---------------------------------------------------------------- udhaar (P18)

int _repaid(Derived d, int udhaarId) => d.allocs.where((a) => a.udhaarId == udhaarId).fold(0, (s, a) => s + a.amount);

void _udhaar(Facts f, Derived d) {
  for (final u in f.udhaar.where(
    (u) => u.direction == UdhaarDirection.taken && !u.returnNow && u.expectedDate != null,
  )) {
    final remaining = math.max(0, u.amountPaise - _repaid(d, u.id));
    d.occs['udhaar:${u.id}'] = Occ(
      key: 'udhaar:${u.id}',
      kind: OccurrenceKind.udhaarRepayment,
      period: u.expectedDate!,
      amount: remaining,
      dueDate: u.expectedDate!,
      udhaarId: u.id,
    );
  }
}

// ---------------------------------------------------------------- explicit links

/// Manual payments name the bill they pay (FR-BILL-03).
void _manualPayments(Facts f, Derived d, Set<String> used) {
  // Occurrences don't exist yet; remember the wish and apply after they are built.
  for (final m in f.manual.where((m) => m.kind == ManualKind.txn && m.occurrenceKey != null)) {
    used.add('manual:${m.id}');
  }
}

void _linkedByAnswer(Facts f, Derived d, Set<String> used) {
  for (final m in f.manual.where((m) => m.kind == ManualKind.txn && m.occurrenceKey != null)) {
    final o = d.occs[m.occurrenceKey], t = d.txns['manual:${m.id}'];
    if (o != null && t != null) {
      used.remove(t.key);
      _pay(d, used, o, t);
      if (o.kind == OccurrenceKind.emi) t.kind = TxnKind.emiPayment;
    }
  }
  for (final o in d.occs.values) {
    final link = f.answers['occ:${o.key}:txn'];
    final t = link is String ? d.txns[link] : null;
    if (t != null && !used.contains(t.key)) _pay(d, used, o, t);
  }
}

/// A balance gap the size of an unpaid EMI only raises a question; the EMI stays unpaid (C20).
void _emiGapQuestions(Derived d) {
  for (final g
      in d.reviews.values.where((r) => r.kind == ReviewKind.missingTxn && r.payload['capacity'] != true).toList()) {
    final amount = g.payload['amount'] as int;
    final emi = d.occs.values.where(
      (o) => o.kind == OccurrenceKind.emi && !o.settled && o.payFrom == g.payload['account'] && o.remaining == -amount,
    );
    if (emi.isNotEmpty) {
      d.review('emimatch:${g.subjectKey}', ReviewKind.emiMatch, {
        'gap': g.subjectKey,
        'occurrence': emi.first.key,
      }, exposure: -amount);
    }
  }
}

/// Revoking a mandate stops the payment rail, not necessarily the bill: ask (FR-REC-04).
void _mandateRevocations(Facts f, Derived d) {
  for (final e in d.events.where((e) => e.type == EventType.mandateRevoked && e.parsed.merchant != null)) {
    for (final m in f.mandates.where(
      (m) => m.merchant.toLowerCase() == e.parsed.merchant!.toLowerCase() && m.revokedOn == null,
    )) {
      d.review('mandate:${m.id}:revoked', ReviewKind.mandateRevoked, {
        'mandate': m.id,
        'recurring': m.recurringItemId,
        'sourceSmsIds': [if (e.smsId != null) e.smsId!],
      });
    }
  }
}
