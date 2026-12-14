/// Balances from as-of anchors (P12, P13): the newest confirmed or reported balance wins,
/// and only later postings are added to it, so old SMS never change today's balance.
library;

import 'dart:math' as math;

import '../db/ledger_db.dart';
import 'calendar.dart';
import 'facts.dart';
import 'model.dart';

class _Anchor {
  _Anchor(this.key, this.at, this.value, {this.user = false, this.basis = BalanceBasis.available, this.left = false});
  final String key;
  final DateTime at;
  final int value; // asset convention, or what is left to draw when [left]
  final bool user;
  final BalanceBasis basis;

  /// An overdraft figure of what is left to draw, with no limit to turn it into used.
  final bool left;
}

/// A bill amount at a cutoff: a statement, an estimate on statement day, or a starting balance.
class _Bill {
  _Bill(this.key, this.at, this.cutoff, this.total, {this.estimated = false});
  final String key;
  final DateTime at;
  final String cutoff;
  final int total;
  final bool estimated;
  int? minDue;
  String? dueDate;
}

final _availableLabel = RegExp(r'\b(?:avl|available)\b', caseSensitive: false);

/// The basis of a starting balance taken from a bank SMS: "available" when the SMS says so; else
/// on an overdraft signed below zero and what is left to draw above it, and on savings unknown.
BalanceBasis smsStartBasis(AccountKind kind, int balance, String body) => _availableLabel.hasMatch(body)
    ? BalanceBasis.available
    : kind == AccountKind.od
    ? (balance < 0 ? BalanceBasis.ledger : BalanceBasis.available)
    : BalanceBasis.unknown;

void computeBalances(Facts f, Derived d, DateTime asOf) {
  _holds(d);
  for (final a in f.accounts) {
    final s = d.states[a.id] = AccountState(a.id, a.kind);
    final own = f.anchors.where((u) => u.accountId == a.id);
    s.fromSms = own.isNotEmpty && own.every((u) => u.provenance == Provenance.bankVerified);
    if (a.kind == AccountKind.card) {
      _card(f, d, a, s, asOf);
    } else {
      _cashLike(f, d, a, s, asOf);
    }
  }
}

List<Post> _postings(Derived d, int accountId) =>
    d.postings.where((p) => p.accountId == accountId).toList()
      ..sort((a, b) => a.at.compareTo(b.at) != 0 ? a.at.compareTo(b.at) : a.key.compareTo(b.key));

/// Running totals of an account's postings: the sum between two instants in O(log n).
class _Sums {
  _Sums(List<Post> posts) : _at = [for (final p in posts) p.at], _prefix = List.filled(posts.length + 1, 0) {
    for (var i = 0; i < posts.length; i++) {
      _prefix[i + 1] = _prefix[i] + posts[i].amount;
    }
  }

  final List<DateTime> _at;
  final List<int> _prefix;

  int _countUpTo(DateTime t) {
    var lo = 0, hi = _at.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_at[mid].isAfter(t)) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo;
  }

  /// Postings after [after] up to and including [upTo].
  int between(DateTime after, DateTime upTo) =>
      upTo.isBefore(after) ? 0 : _prefix[_countUpTo(upTo)] - _prefix[_countUpTo(after)];
}

final _epoch = DateTime.utc(1970);

/// GST on card interest and fees (18%).
const _gstBps = 1800;

_Anchor? _latest(List<_Anchor> anchors, DateTime asOf) {
  _Anchor? best;
  for (final a in anchors) {
    if (a.at.isAfter(asOf)) continue;
    // Newer wins; at the same instant the user's own figure wins.
    if (best == null || a.at.isAfter(best.at) || (a.at == best.at && a.user && !best.user)) best = a;
  }
  return best;
}

/// A starting balance or reported figure in asset convention: debts negative.
int assetValue(BalanceBasis basis, int amount) => switch (basis) {
  BalanceBasis.outstanding ||
  BalanceBasis.billedUnpaid ||
  BalanceBasis.unbilled ||
  BalanceBasis.emiPrincipal => -amount,
  _ => amount,
};

// ---------------------------------------------------------------- savings, OD, cash

void _cashLike(Facts f, Derived d, AccountData a, AccountState s, DateTime asOf) {
  final sums = _Sums(_postings(d, a.id));
  final od = a.kind == AccountKind.od;
  // The lender's own "limit X, available Y" SMS (Bajaj Flexi) gives used without a limit typed.
  final limits =
      d.events
          .where(
            (e) =>
                od &&
                e.accountId == a.id &&
                e.type == EventType.odLimit &&
                e.parsed.availableLimitPaise != null &&
                e.status != EventStatus.needsReview,
          )
          .toList()
        ..sort((x, y) => x.at.compareTo(y.at));
  // A limit of 0 is "not known": the database needs one on every overdraft (schema v1).
  final limit = (a.limitPaise ?? 0) > 0 ? a.limitPaise : limits.lastOrNull?.amount;
  // An overdraft's "available" is what is left to draw (limit − used), not money held. Without a
  // limit it stays a figure of what is left; used is then unknown.
  _Anchor anchor(String key, DateTime at, BalanceBasis basis, int amount, {bool user = false}) =>
      od && basis == BalanceBasis.available
      ? (limit == null
            ? _Anchor(key, at, amount, user: user, basis: basis, left: true)
            : _Anchor(key, at, amount - limit, user: user, basis: basis))
      : _Anchor(key, at, assetValue(basis, amount), user: user, basis: basis);
  final anchors = <_Anchor>[
    for (final u in f.anchors.where((u) => u.accountId == a.id))
      anchor('anchor:${u.id}', u.effectiveAt, u.basis, u.amountPaise, user: true),
  ];
  for (final e in d.events.where(
    (e) => e.accountId == a.id && e.parsed.balancePaise != null && e.status != EventStatus.needsReview,
  )) {
    final balance = e.parsed.balancePaise!;
    // An overdraft's unlabelled balance below zero is signed: minus what is used.
    final basis = _availableLabel.hasMatch(e.body)
        ? BalanceBasis.available
        : (a.balanceBasis ?? (od && balance < 0 ? BalanceBasis.ledger : BalanceBasis.available));
    final snap = Snap('snap:${e.key}', a.id, e.key, basis, balance, e.at);
    d.snaps.add(snap);
    anchors.add(anchor(snap.key, snap.at, basis, balance));
    if (!od && a.balanceBasis == null && basis != BalanceBasis.available) s.estimated = true;
  }
  for (final e in limits) {
    final snap = Snap(
      'snap:${e.key}',
      a.id,
      e.key,
      BalanceBasis.outstanding,
      e.amount - e.parsed.availableLimitPaise!,
      e.at,
    );
    d.snaps.add(snap);
    anchors.add(_Anchor(snap.key, snap.at, -snap.amount, basis: BalanceBasis.outstanding));
  }
  // A starting balance or a fix (M5): the user's own figure, or one taken from a bank SMS.
  s.confirmed = a.kind == AccountKind.cash || f.anchors.any((u) => u.accountId == a.id);
  s.limit = od ? limit : null;
  s.balanceAt = (t) {
    final x = _latest(anchors, t);
    if (x != null) return x.left ? null : x.value + sums.between(x.at, t);
    return a.kind == AccountKind.cash ? sums.between(_epoch, t) : null;
  };
  final latest = _latest(anchors, asOf);
  if (latest == null) {
    if (a.kind == AccountKind.cash) s.balance = s.available = s.balanceAt(asOf);
    _gaps(d, a, anchors, sums);
    return;
  }
  s
    ..anchorKey = latest.key
    ..verifiedAt = latest.at;
  final now = latest.value + sums.between(latest.at, asOf);
  if (latest.left) {
    s.leftToDraw = now;
    _gaps(d, a, anchors, sums);
    return;
  }
  s.balance = now;
  if (od && limit != null) s.leftToDraw = limit + now;
  if (a.kind == AccountKind.savings) {
    final holds = d.holds.where((h) => h.accountId == a.id && !h.placedAt.isAfter(asOf));
    bool active(HoldRec h) => h.releasedAt == null || h.releasedAt!.isAfter(asOf);
    var available = s.balance!;
    if (latest.basis == BalanceBasis.ledger) {
      // A ledger balance still includes held money and uncleared cheques.
      available -= holds.where(active).fold(0, (t, h) => t + h.amount);
    } else {
      // An available balance already excludes holds placed before it; never subtract twice (C07).
      available -= holds
          .where((h) => active(h) && h.placedAt.isAfter(latest.at) && h.kind == HoldKind.hold)
          .fold(0, (t, h) => t + h.amount);
      available += holds
          .where(
            (h) =>
                !active(h) &&
                !h.placedAt.isAfter(latest.at) &&
                h.releasedAt!.isAfter(latest.at) &&
                h.kind == HoldKind.hold,
          )
          .fold(0, (t, h) => t + h.amount);
    }
    s.available = available;
  } else {
    s.available = s.balance;
  }
  _gaps(d, a, anchors, sums);
}

void _holds(Derived d) {
  final events = d.events.where((e) => e.accountId != null && e.status == EventStatus.active).toList()
    ..sort((a, b) => a.at.compareTo(b.at) != 0 ? a.at.compareTo(b.at) : a.key.compareTo(b.key));
  for (final e in events) {
    switch (e.type) {
      case EventType.holdPlaced:
        d.holds.add(HoldRec('hold:${e.key}', e.accountId!, HoldKind.hold, e.amount, e.at));
      case EventType.chequePending:
        d.holds.add(HoldRec('hold:${e.key}', e.accountId!, HoldKind.pendingCredit, e.amount, e.at));
      case EventType.holdReleased:
        final h = d.holds
            .where(
              (h) =>
                  h.accountId == e.accountId && h.kind == HoldKind.hold && h.releasedAt == null && h.amount == e.amount,
            )
            .firstOrNull;
        h?.releasedAt = e.at; // a release is not income: no posting
      default:
    }
  }
  // An uncleared cheque clears when a credit of the same amount lands later.
  for (final h in d.holds.where((h) => h.kind == HoldKind.pendingCredit)) {
    final credit = d.postings
        .where((p) => p.accountId == h.accountId && p.amount == h.amount && p.at.isAfter(h.placedAt))
        .firstOrNull;
    h.releasedAt = credit?.at;
  }
}

/// Unexplained differences between consecutive reported balances (FR-GAP-01): a residual
/// to explain, never an invented expense, and never deducted again (C09).
void _gaps(Derived d, AccountData a, List<_Anchor> anchors, _Sums sums) {
  final chain = [...anchors]..sort((x, y) => x.at.compareTo(y.at) != 0 ? x.at.compareTo(y.at) : x.key.compareTo(y.key));
  final firstUser = chain.where((x) => x.user).firstOrNull;
  for (var i = 1; i < chain.length; i++) {
    final prev = chain[i - 1], cur = chain[i];
    // A figure the user gave is never a missing transaction: a fix explains the gap (contract §3).
    if (cur.user || (firstUser != null && prev.at.isBefore(firstUser.at))) continue;
    if ((prev.basis == BalanceBasis.ledger) != (cur.basis == BalanceBasis.ledger) || prev.left != cur.left) continue;
    final residual = cur.value - (prev.value + sums.between(prev.at, cur.at));
    if (residual.abs() >= 100) {
      d.review(
        'gap:${a.id}:${cur.key}',
        ReviewKind.missingTxn,
        {
          'account': a.id,
          'amount': residual,
          'from': prev.at.toIso8601String(),
          'to': cur.at.toIso8601String(),
          'sourceSmsIds': [
            for (final x in [prev, cur])
              if (x.key.startsWith('snap:') && d.eventByKey[x.key.substring(5)]?.smsId != null)
                d.eventByKey[x.key.substring(5)]!.smsId!,
          ],
        },
        exposure: residual.abs(),
        at: cur.at,
        account: a.id,
      );
    }
  }
}

// ---------------------------------------------------------------- cards

/// Latest statement-day date on or before [ref].
String cutoffOnOrBefore(int statementDay, String ref) {
  final m = monthOf(ref);
  final (y, mo) = yearMonth(m);
  final here = dayOfMonth(y, mo, statementDay);
  if (here.compareTo(ref) <= 0) return here;
  final (py, pm) = yearMonth(addMonths(m, -1));
  return dayOfMonth(py, pm, statementDay);
}

String _dueFor(AccountData a, String cutoff) {
  if (a.dueDay != null) {
    final (y, m) = yearMonth(monthOf(cutoff));
    final same = dayOfMonth(y, m, a.dueDay!);
    if (same.compareTo(cutoff) > 0) return same;
    final (ny, nm) = yearMonth(addMonths(monthOf(cutoff), 1));
    return dayOfMonth(ny, nm, a.dueDay!);
  }
  return addDays(cutoff, a.dueGapDays ?? 20);
}

void _card(Facts f, Derived d, AccountData a, AccountState s, DateTime asOf) {
  final today = kolkataDate(asOf);
  final statementDay = a.statementDay!;
  final anchors = <_Anchor>[];
  final bills = <_Bill>[];

  // Starting balances, grouped by their as-of instant.
  final userAnchors = f.anchors.where((u) => u.accountId == a.id).toList();
  for (final at in userAnchors.map((u) => u.effectiveAt).toSet().toList()..sort()) {
    final parts = userAnchors.where((u) => u.effectiveAt == at);
    final key = 'anchor:${parts.first.id}';
    final current = parts.where((u) => u.basis != BalanceBasis.emiPrincipal);
    if (current.isNotEmpty) {
      anchors.add(_Anchor(key, at, current.fold(0, (t, u) => t + assetValue(u.basis, u.amountPaise)), user: true));
    }
    final billed = parts.where((u) => u.basis == BalanceBasis.billedUnpaid).fold(0, (t, u) => t + u.amountPaise);
    if (parts.any((u) => u.basis == BalanceBasis.billedUnpaid)) {
      final cutoff = cutoffOnOrBefore(statementDay, kolkataDate(at));
      bills.add(_Bill(key, at, cutoff, billed)..dueDate = _dueFor(a, cutoff));
    }
  }
  s.confirmed = userAnchors.isNotEmpty;

  // Statements and reminders: one bill per cycle; the user's actual bill wins (FR-CARD-06).
  final evidence = <String, List<(int rank, int total, int? min, String? due, String key)>>{};
  for (final e in d.events.where(
    (e) =>
        e.accountId == a.id &&
        e.status != EventStatus.needsReview &&
        (e.type == EventType.cardStatement || e.type == EventType.cardDueReminder) &&
        e.parsed.totalDuePaise != null,
  )) {
    final p = e.parsed;
    final ref = p.dueDate == null ? kolkataDate(e.receivedAt) : addDays(p.dueDate!, -1);
    final received = kolkataDate(e.receivedAt);
    final cutoff = cutoffOnOrBefore(statementDay, ref.compareTo(received) < 0 ? ref : received);
    final rank = e.type == EventType.cardDueReminder ? 1 : (e.institution?.id == a.institution ? 3 : 2);
    (evidence[cutoff] ??= []).add((rank, p.totalDuePaise!, p.minDuePaise, p.dueDate, e.key));
  }
  for (final m in f.manual.where((m) => m.accountId == a.id && m.kind == ManualKind.cardBill)) {
    final cutoff = m.statementDate ?? cutoffOnOrBefore(statementDay, m.eventOn);
    final sms = evidence[cutoff]?.where((x) => x.$1 > 1).toList() ?? [];
    final choice = f.answers['bill:${a.id}:$cutoff'];
    if (sms.isNotEmpty && sms.any((x) => x.$2 != m.amountPaise) && choice == null) {
      d.review(
        'bill:${a.id}:$cutoff',
        ReviewKind.snapshotConflict,
        {
          'account': a.id,
          'cutoff': cutoff,
          'entered': m.amountPaise,
          'sms': sms.first.$2,
          'sourceSmsIds': [
            for (final x in sms)
              if (d.eventByKey[x.$5]?.smsId != null) d.eventByKey[x.$5]!.smsId!,
          ],
        },
        at: endOfDay(cutoff),
        account: a.id,
      );
    }
    if (choice != 'sms') (evidence[cutoff] ??= []).add((9, m.amountPaise, m.minDuePaise, m.dueDate, 'manual:${m.id}'));
  }
  for (final cutoff in evidence.keys.toList()..sort()) {
    final best = (evidence[cutoff]!..sort((x, y) => y.$1.compareTo(x.$1))).first;
    final at = endOfDay(cutoff);
    final bill = _Bill('bill:${best.$5}', at, cutoff, best.$2)
      ..minDue = best.$3
      ..dueDate = best.$4 ?? _dueFor(a, cutoff);
    bills.add(bill);
    // A statement total is the whole current debt at its cutoff: later bills supersede
    // earlier ones, they are never added together (C15).
    anchors.add(_Anchor(bill.key, at, -bill.total, basis: BalanceBasis.billedUnpaid));
  }

  // Reported outstanding or credit balances (F06, F24).
  for (final e in d.events.where(
    (e) => e.accountId == a.id && e.parsed.balancePaise != null && e.status != EventStatus.needsReview,
  )) {
    final snap = Snap('snap:${e.key}', a.id, e.key, BalanceBasis.outstanding, e.parsed.balancePaise!, e.at);
    d.snaps.add(snap);
    anchors.add(_Anchor(snap.key, snap.at, snap.amount, basis: BalanceBasis.outstanding));
  }

  _cardEmis(f, d, a, s, asOf, statementDay);
  final posts = _postings(d, a.id);
  final sums = _Sums(posts);
  bool inflow(Post p) => p.amount > 0 && d.txns[p.txnKey]?.kind != TxnKind.emiConversion;
  final inflows = _Sums(posts.where(inflow).toList());
  int balanceAt(DateTime t) {
    final anchor = _latest(anchors, t);
    return anchor == null ? sums.between(_epoch, t) : anchor.value + sums.between(anchor.at, t);
  }

  int billedUnpaidAt(DateTime t) {
    final bill = bills
        .where((b) => !b.at.isAfter(t))
        .fold<_Bill?>(null, (x, b) => x == null || b.at.isAfter(x.at) ? b : x);
    if (bill == null) return 0;
    return math.max(0, bill.total - inflows.between(bill.at, t));
  }

  // Edited unbilled total: an anchor so later spends still add on top (FR-MAN-02).
  for (final m in f.manual.where((m) => m.accountId == a.id && m.kind == ManualKind.unbilledAdjustment)) {
    final at = m.eventOn == kolkataDate(m.createdAt) ? m.createdAt : endOfDay(m.eventOn);
    anchors.add(_Anchor('manual:${m.id}', at, -(billedUnpaidAt(at) + m.amountPaise), user: true));
  }

  // On statement day without a statement: a provisional bill (FR-CARD-03, D14).
  final lastActual = bills
      .where((b) => !b.estimated)
      .fold<String?>(null, (x, b) => x == null || b.cutoff.compareTo(x) > 0 ? b.cutoff : x);
  final cutoff = cutoffOnOrBefore(statementDay, today);
  final opened = userAnchors.isEmpty
      ? null
      : kolkataDate(userAnchors.map((u) => u.effectiveAt).reduce((x, y) => x.isBefore(y) ? x : y));
  if ((lastActual == null || cutoff.compareTo(lastActual) > 0) && (opened == null || cutoff.compareTo(opened) >= 0)) {
    final at = endOfDay(cutoff);
    bills.add(
      _Bill('bill:est:${a.id}:$cutoff', at, cutoff, math.max(0, -balanceAt(at)), estimated: true)
        ..dueDate = _dueFor(a, cutoff),
    );
  }

  s.balanceAt = (t) => anchors.isEmpty && posts.isEmpty ? null : balanceAt(t);
  s.balance = s.balanceAt(asOf);
  final latest = _latest(anchors, asOf);
  s
    ..anchorKey = latest?.key
    ..verifiedAt = latest?.at;
  final debt = math.max(0, -(s.balance ?? 0));
  s
    ..cardCredit = math.max(0, s.balance ?? 0)
    ..billedUnpaid = math.min(debt, billedUnpaidAt(asOf))
    ..unbilled = debt - math.min(debt, billedUnpaidAt(asOf));
  bills.sort((x, y) => x.at.compareTo(y.at));
  s.billEstimated = bills.isNotEmpty && bills.last.estimated;
  if (s.billEstimated && bills.last.total > 0) {
    // Cards that never send a statement stay "Estimated bill" until the actual is entered (FR-CARD-07).
    d.review(
      'bill:${a.id}:${bills.last.cutoff}:confirm',
      ReviewKind.confirmEstimatedBill,
      {'account': a.id, 'cutoff': bills.last.cutoff, 'estimate': bills.last.total},
      at: bills.last.at,
      account: a.id,
    );
  }

  // One occurrence per cycle. A statement and a starting balance in the same cycle are one
  // bill: the statement gives total, minimum and due date; what is still unpaid comes from
  // the newest of them.
  final cutoffs = bills.where((b) => !b.at.isAfter(asOf)).map((b) => b.cutoff).toSet().toList()..sort();
  for (final (i, cut) in cutoffs.indexed) {
    final same = bills.where((b) => b.cutoff == cut).toList();
    final primary = same.firstWhere((b) => b.key.startsWith('bill:') && !b.estimated, orElse: () => same.first);
    final latestAt = same.map((b) => b.at).reduce((x, y) => x.isAfter(y) ? x : y);
    final last = i == cutoffs.length - 1;
    final nextAt = last
        ? asOf
        : bills.where((b) => b.cutoff == cutoffs[i + 1]).map((b) => b.at).reduce((x, y) => x.isBefore(y) ? x : y);
    final unpaid = last
        ? billedUnpaidAt(asOf)
        : math.max(0, same.firstWhere((b) => b.at == latestAt).total - inflows.between(latestAt, nextAt));
    final occ =
        Occ(
            key: 'cardbill:${a.id}:$cut',
            kind: OccurrenceKind.cardBill,
            period: cut,
            amount: primary.total,
            dueDate: primary.dueDate!,
            estimated: primary.estimated,
            accountId: a.id,
            payFrom: a.payFromAccountId,
          )
          ..minDue = primary.minDue
          ..statementDate = cut
          ..paid = math.max(0, math.min(primary.total, primary.total - unpaid));
    occ.state = occ.settled
        ? OccurrenceState.paid
        : occ.dueDate.compareTo(today) < 0
        ? OccurrenceState.late
        : occ.paid > 0
        ? OccurrenceState.partlyPaid
        : OccurrenceState.open;
    occ.superseded = !last;
    d.occs[occ.key] = occ;
  }
  // The next bill, estimated from what is not billed yet (for the plan and timeline). On
  // statement day itself that is the bill closing tonight.
  final closingToday = cutoff == today && !cutoffs.contains(cutoff);
  final nextCutoff = closingToday ? cutoff : cutoffOnOrBefore(statementDay, addDays(cutoff, 40));
  d.occs['cardbill:${a.id}:$nextCutoff'] = Occ(
    key: 'cardbill:${a.id}:$nextCutoff',
    kind: OccurrenceKind.cardBill,
    period: nextCutoff,
    amount: s.unbilled,
    dueDate: _dueFor(a, nextCutoff),
    estimated: true,
    accountId: a.id,
    payFrom: a.payFromAccountId,
  )..statementDate = nextCutoff;

  _capacityGaps(d, a, posts, sums);
}

/// Card EMI conversions keep outstanding principal as deferred debt (FR-CARD-09). Each billed
/// instalment moves its principal share into the bill; a missing schedule is asked, never guessed.
void _cardEmis(Facts f, Derived d, AccountData a, AccountState s, DateTime asOf, int statementDay) {
  // Principal still deferred at the starting balance is entered with it (emiPrincipal), so an
  // older conversion SMS adds nothing (contract §1).
  final start = f.anchors
      .where((u) => u.accountId == a.id && u.basis != BalanceBasis.emiPrincipal)
      .map((u) => u.effectiveAt)
      .fold<DateTime?>(null, (x, y) => x == null || y.isBefore(x) ? y : x);
  final sources = <(String key, int principal, String date)>[
    for (final t in d.txns.values.where(
      (t) =>
          t.kind == TxnKind.emiConversion &&
          t.postings.any((p) => p.accountId == a.id) &&
          (start == null || !t.at.isBefore(start)),
    ))
      (t.key, t.amount, t.date),
    for (final u in f.anchors.where((u) => u.accountId == a.id && u.basis == BalanceBasis.emiPrincipal))
      ('anchor:${u.id}', u.amountPaise, kolkataDate(u.effectiveAt)),
  ];
  final plans = f.cardEmiPlans.where((p) => p.accountId == a.id).toList();
  final used = <int>{};
  for (final p in plans) {
    if (!sources.any((x) => x.$2 == p.principalPaise)) {
      sources.add(('plan:${p.id}', p.principalPaise, kolkataDate(p.createdAt)));
    }
  }
  final today = kolkataDate(asOf);
  for (final (key, principal, _) in sources) {
    final plan = plans.where((p) => !used.contains(p.id) && p.principalPaise == principal).firstOrNull;
    if (plan != null) used.add(plan.id);
    var deferred = principal;
    if (plan == null || plan.instalmentPaise == null || plan.monthsTotal == null || plan.firstPeriod == null) {
      d.review('cardemi:$key', ReviewKind.emiSchedule, {'account': a.id, 'principal': principal}, exposure: 0);
    } else {
      final n = plan.monthsTotal!;
      final rate = plan.rateBps;
      for (var k = 0; k < n; k++) {
        final (y, m) = yearMonth(addMonths(plan.firstPeriod!, k));
        final cutoff = dayOfMonth(y, m, statementDay);
        if (cutoff.compareTo(today) > 0) break;
        // With a rate the bank's own split is known: interest on what is left, the rest is
        // principal, and the last instalment clears the remainder. Without one, equal shares.
        final interest = rate == null ? 0 : (deferred * rate + 60000) ~/ 120000;
        final share = k == n - 1
            ? deferred
            : rate == null
            ? principal ~/ n
            : plan.instalmentPaise! - interest;
        final instalment = rate != null && k == n - 1 ? deferred + interest : plan.instalmentPaise!;
        deferred -= share;
        // Posted from the start of statement day, so it shows on that day and a starting
        // balance entered from that statement already includes it.
        final at = startOfDay(cutoff);
        void post(String tkey, TxnKind kind, int amount) {
          if (amount == 0) return;
          d.txns[tkey] = Txn(key: tkey, kind: kind, amount: amount, at: at, date: cutoff)
            ..postings.add(Post('$tkey:0', tkey, a.id, -amount, at, cutoff));
        }

        // The whole instalment joins the bill; only its principal share leaves deferred debt.
        post('cardemi:$key:$k', TxnKind.emiConversion, instalment);
        final fee = k == 0 ? plan.feePaise ?? 0 : 0;
        post('cardemi:$key:$k:fee', TxnKind.fee, fee + ((interest + fee) * _gstBps + 5000) ~/ 10000);
      }
    }
    s.deferredPrincipal += deferred;
  }
}

/// Available-limit chain: a capacity discrepancy to explain, not debt (FR-GAP-02, C08).
void _capacityGaps(Derived d, AccountData a, List<Post> posts, _Sums all) {
  final events =
      d.events
          .where((e) => e.accountId == a.id && e.parsed.availableLimitPaise != null && e.status == EventStatus.active)
          .toList()
        ..sort((x, y) => x.at.compareTo(y.at) != 0 ? x.at.compareTo(y.at) : x.key.compareTo(y.key));
  final perCard = a.limitMode == LimitMode.perCard;
  final chains = <int?, List<Ev>>{};
  for (final e in events) {
    (chains[perCard ? e.cardId : null] ??= []).add(e);
  }
  for (final MapEntry(key: card, value: chain) in chains.entries) {
    final sums = perCard ? _Sums(posts.where((p) => p.cardId == card).toList()) : all;
    for (var i = 1; i < chain.length; i++) {
      final prev = chain[i - 1], cur = chain[i];
      final moved = sums.between(prev.at, cur.at);
      final residual = cur.parsed.availableLimitPaise! - (prev.parsed.availableLimitPaise! + moved);
      if (residual.abs() >= 100) {
        d.review(
          'capgap:${a.id}:${cur.key}',
          ReviewKind.missingTxn,
          {'account': a.id, 'amount': residual, 'capacity': true, 'from': prev.key, 'to': cur.key},
          at: cur.at,
          account: a.id,
        );
      }
    }
  }
}
