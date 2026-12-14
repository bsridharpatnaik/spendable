/// Rebuilds the derived ledger from stored facts (ADR 0002). Pure and deterministic:
/// the same facts and [asOf] always give the same result.
library;

import 'dart:convert';

import '../db/ledger_db.dart';
import '../parse/classify.dart';
import '../parse/extract.dart';
import '../parse/senders.dart';
import '../teach.dart';
import 'balances.dart';
import 'calendar.dart';
import 'facts.dart';
import 'model.dart';
import 'occurrences.dart';
import 'refunds.dart';

/// Unknown credits at or above this need a question (FR-INC-03).
const largeCreditPaise = 1000000;

const _cardTypes = {
  EventType.cardSpend,
  EventType.cardSpendForeign,
  EventType.cardDeclined,
  EventType.cardRefund,
  EventType.cardCreditBalance,
  EventType.cardEmiConversion,
  EventType.cardStatement,
  EventType.cardDueReminder,
  EventType.cardPaymentReceived,
  EventType.cardCashback,
  EventType.cardStatus,
  EventType.cardAutopaySetup,
};
const _accountTypes = {
  EventType.accountDebit,
  EventType.accountDebitFailed,
  EventType.accountCredit,
  EventType.accountCharge,
  EventType.accountInterest,
  EventType.accountReversal,
  EventType.salaryCredit,
  EventType.holdPlaced,
  EventType.holdReleased,
  EventType.chequePending,
  EventType.chequeCleared,
  EventType.govtCredit,
  EventType.mandateDebit,
  EventType.preDebitNotice,
  EventType.emiDebited,
  EventType.upiFailed,
};
const _odTypes = {EventType.odDrawdown, EventType.odRepayment, EventType.odLimit};
const _emiTypes = {EventType.emiDueReminder, EventType.emiReceived, EventType.emiDebited};
const _billTypes = {EventType.billGenerated, EventType.billPaid, EventType.insuranceDue, EventType.insurancePaid};

/// Event types that move money in the user's own accounts.
const postableTypes = {
  EventType.cardSpend,
  EventType.cardSpendForeign,
  EventType.cardRefund,
  EventType.cardCashback,
  EventType.cardPaymentReceived,
  EventType.cardEmiConversion,
  EventType.accountDebit,
  EventType.accountCredit,
  EventType.accountCharge,
  EventType.accountInterest,
  EventType.accountReversal,
  EventType.salaryCredit,
  EventType.govtCredit,
  EventType.emiDebited,
  EventType.odDrawdown,
  EventType.odRepayment,
};

final _cardPayee = RegExp(r'\bCRED\b|BBPS|Bharat Bill|credit ?card|card ?payment', caseSensitive: false);
final _atm = RegExp(r'\bATM\b|cash withdrawal|cash wdl', caseSensitive: false);

Derived derive(Facts f, DateTime asOf) {
  final d = Derived();
  for (final u in f.anchors.where((u) => !u.effectiveAt.isAfter(asOf))) {
    final s = d.starts[u.accountId];
    if (s == null || u.effectiveAt.isAfter(s)) d.starts[u.accountId] = u.effectiveAt;
  }
  _parse(f, d);
  _resolve(f, d);
  _transactions(f, d);
  _manualEntries(f, d);
  _purpose(f, d);
  computeBalances(f, d, asOf);
  buildOccurrences(f, d, asOf);
  for (final entry in refundAllocation(f, d).excess.entries) {
    final t = d.txns[entry.key]!;
    d.review(
      'txn:${t.key}:refundExcess',
      ReviewKind.refundAllocation,
      {'txn': t.key, 'amount': entry.value},
      exposure: entry.value,
      at: t.at,
      account: t.postings.first.accountId,
    );
  }
  return d;
}

// ---------------------------------------------------------------- parse

DateTime _effectiveAt(Parsed p, DateTime receivedAt) {
  if (p.txnAt != null) return p.txnAt!;
  final received = kolkataDate(receivedAt);
  if (p.txnDate == null || p.txnDate!.compareTo(received) >= 0) return receivedAt;
  // ponytail: an older dated SMS is placed at the start of its day; the order within a day is unknown.
  return startOfDay(p.txnDate!);
}

/// What [classify] made of each sender and text. It is pure, so a rebuild in a long-lived
/// isolate (the app's worker) parses only messages it hasn't seen: parsing every stored SMS was
/// most of each save (25k SMS: ~2.9 s of ~3.7 s). A sender with taught formats is parsed every
/// time, since those change with the user's teaching.
final _parsed = <String, Outcome>{};

void _parse(Facts f, Derived d) {
  final unknownSenders = <String, List<Ev>>{};
  final taught = taughtBySender(f);
  final counts = couldCount(f);
  // ponytail: whole-cache reset at 200k entries; an LRU if one phone ever holds more SMS.
  if (_parsed.length > 200000) _parsed.clear();
  for (final s in f.sms) {
    final inst = institutionFor(s.sender);
    final formats = f.answers[notThisOneKey(s)] == 'no'
        ? const <Taught>[]
        : taught[senderHeader(s.sender)] ?? const <Taught>[];
    final out = formats.isEmpty
        ? _parsed['${s.sender}\n${s.body}'] ??= classify(s.sender, s.body)
        : classify(s.sender, s.body, taught: formats);
    final source = 'sms:${s.fingerprint}';
    if (out.unknownFormat && counts(s)) {
      d.review('$source:format', ReviewKind.unknownFormat, {
        'sms': source,
        'sender': senderHeader(s.sender),
      }, at: s.receivedAt);
    }
    for (final (i, p) in out.events.indexed) {
      final ev = Ev(
        key: '$source:$i',
        sourceKey: source,
        parsed: p,
        receivedAt: s.receivedAt,
        institution: inst,
        body: s.body,
        smsId: s.id,
      )..at = _effectiveAt(p, s.receivedAt);
      ev.date = kolkataDate(ev.at);
      if (p.needsReview) {
        ev.status = EventStatus.needsReview;
        if (inst == null && counts(s, p)) (unknownSenders[senderHeader(s.sender)] ??= []).add(ev);
      }
      d.events.add(ev);
      d.eventByKey[ev.key] = ev;
    }
  }
  // "Which bank is ABCDEF?" once a header has sent 3 money-looking messages (P06).
  for (final MapEntry(key: header, value: evs) in unknownSenders.entries) {
    if (evs.length >= 3) {
      d.review(
        'sender:$header',
        ReviewKind.unknownSender,
        {'sender': header, 'count': evs.length},
        exposure: evs.fold(0, (a, e) => a + e.amount),
        at: evs.map((e) => e.at).reduce((a, b) => a.isAfter(b) ? a : b),
      );
    }
  }
}

// ---------------------------------------------------------------- resolve

bool _validOn(String? from, String? to, String date) =>
    (from == null || from.compareTo(date) <= 0) && (to == null || date.compareTo(to) <= 0);

void _resolve(Facts f, Derived d) {
  final senders = {for (final s in f.sms) s.id: senderHeader(s.sender)};
  final smsById = {for (final s in f.sms) s.id: s};
  final counts = couldCount(f);
  for (final e in d.events) {
    final p = e.parsed;
    final moneyType = postableTypes.contains(e.type);
    if (p.taughtAccountId != null) {
      // The user chose the account when teaching the format (teach.dart).
      e.accountId = p.taughtAccountId;
      e.cardId = f.cards
          .where((c) => c.accountId == e.accountId && c.last4 != null && masksMatch(c.last4!, p.cardMask ?? ''))
          .singleOrNull
          ?.id;
    } else if (_cardTypes.contains(e.type)) {
      _resolveCard(f, d, e, moneyType && !p.needsReview);
    } else if (_odTypes.contains(e.type)) {
      e.accountId = _resolveAccount(f, d, e, {AccountKind.od}, p.loanRef, review: e.type != EventType.odLimit);
    } else if (_accountTypes.contains(e.type)) {
      // A lender's view of a bank debit (F43) names an account at another bank: EMI evidence only.
      final ownBank = e.institution?.channel == Channel.bank;
      // An AutoPay app's notice (Paytm) names the paying bank account by its last digits.
      final relay = e.type == EventType.preDebitNotice && e.institution?.channel == Channel.aggregator;
      if (ownBank || (relay && p.accountMask != null)) {
        e.accountId = _resolveAccount(
          f,
          d,
          e,
          {AccountKind.savings, AccountKind.od},
          p.accountMask ?? ({'debitCardWithdrawal', 'debitCard'}.contains(p.detail) ? p.cardMask : null),
          review: moneyType && !p.needsReview,
          anyBank: relay,
        );
      }
    }
    if (_emiTypes.contains(e.type) && p.loanRef != null) {
      e.emiId = f.emis.where((m) => m.loanRef != null && _refsMatch(m.loanRef!, p.loanRef!)).singleOrNull?.id;
    }
    if (_billTypes.contains(e.type) && p.billerRef != null) {
      e.recurringId = f.recurring
          .where((r) => r.billerRef != null && r.billerRef!.trim().toLowerCase() == p.billerRef!.trim().toLowerCase())
          .singleOrNull
          ?.id;
    }
    e.personId = _resolvePerson(f, p);
    if (p.needsReview && (smsById[e.smsId] == null || counts(smsById[e.smsId]!, p))) {
      d.review(
        '${e.sourceKey}:confidence',
        ReviewKind.lowConfidence,
        {'sms': e.sourceKey, 'sender': senders[e.smsId], 'type': p.type.name, 'amount': e.amount},
        exposure: e.amount,
        at: e.at,
        account: e.accountId,
      );
    }
  }
}

bool _refsMatch(String a, String b) => a.toLowerCase() == b.toLowerCase() || masksMatch(a, b);

void _resolveCard(Facts f, Derived d, Ev e, bool moneyType) {
  final p = e.parsed;
  final aggregator = e.institution?.channel == Channel.aggregator;
  final accounts = f.accounts
      .where((a) => a.kind == AccountKind.card && (aggregator || a.institution == e.institution?.id))
      .map((a) => a.id)
      .toSet();
  final cards = f.cards.where((c) => accounts.contains(c.accountId) && _validOn(c.validFrom, c.validTo, e.date));
  if (p.cardMask != null) {
    final hits = cards.where((c) => c.last4 != null && masksMatch(c.last4!, p.cardMask!)).toList();
    final owners = hits.map((c) => c.accountId).toSet();
    if (owners.length == 1) {
      e.accountId = owners.single;
      e.cardId = hits.length == 1 ? hits.single.id : null;
    } else if (moneyType || e.type == EventType.cardStatement) {
      d.review(
        'card:${e.institution?.id}:${p.cardMask}',
        owners.isEmpty ? ReviewKind.newCard : ReviewKind.ambiguousCard,
        {'institution': e.institution?.id, 'mask': p.cardMask, 'event': e.key},
        exposure: e.amount,
        at: e.at,
      );
    }
    return;
  }
  if (accounts.length == 1 && !aggregator) {
    e.accountId = accounts.single;
    final own = cards.where((c) => c.accountId == e.accountId).toList();
    final holder = p.holderName?.toLowerCase();
    final pick = holder != null
        ? own.where((c) => c.kind == CardKind.addon && (c.holderName?.toLowerCase() ?? '') == holder)
        : p.cardVariant?.toLowerCase() == 'rupay'
        ? own.where((c) => c.kind == CardKind.rupay)
        : own;
    e.cardId = pick.length == 1 ? pick.single.id : null;
  } else if (moneyType) {
    d.review(
      'card:${e.institution?.id}:none',
      accounts.isEmpty ? ReviewKind.newCard : ReviewKind.ambiguousCard,
      {'institution': e.institution?.id, 'event': e.key},
      exposure: e.amount,
      at: e.at,
    );
  }
}

int? _resolveAccount(
  Facts f,
  Derived d,
  Ev e,
  Set<AccountKind> kinds,
  String? mask, {
  required bool review,
  bool anyBank = false,
}) {
  final accounts = f.accounts
      .where((a) => kinds.contains(a.kind) && (anyBank || a.institution == e.institution?.id))
      .toList();
  List<AccountData> hits;
  if (mask != null) {
    final ids = f.aliases
        .where((al) => masksMatch(al.mask, mask) && _validOn(al.validFrom, al.validTo, e.date))
        .map((al) => al.accountId)
        .toSet();
    hits = accounts.where((a) => ids.contains(a.id)).toList();
  } else {
    hits = accounts;
  }
  if (hits.length == 1) return hits.single.id;
  if (review) {
    d.review(
      'acct:${e.institution?.id}:${mask ?? 'none'}',
      hits.isEmpty ? ReviewKind.newAccount : ReviewKind.ambiguousCard,
      {'institution': e.institution?.id, 'mask': mask, 'event': e.key},
      exposure: e.amount,
      at: e.at,
    );
  }
  return null;
}

int? _resolvePerson(Facts f, Parsed p) {
  Iterable<int> ids(AliasKind kind, String? value) => value == null
      ? const []
      : f.personAliases
            .where((a) => a.kind == kind && a.value.toLowerCase() == value.toLowerCase())
            .map((a) => a.personId);
  final byVpa = ids(AliasKind.vpa, p.counterpartyVpa).toSet();
  if (byVpa.length == 1) return byVpa.single;
  final byName = {...ids(AliasKind.name, p.counterpartyRaw), ...ids(AliasKind.accountName, p.counterpartyRaw)};
  return byName.length == 1 ? byName.single : null;
}

// ---------------------------------------------------------------- transactions

bool _postable(Facts f, Ev e) {
  if (e.status != EventStatus.active || e.accountId == null || !postableTypes.contains(e.type)) return false;
  if (e.type == EventType.cardCashback && e.parsed.detail != 'credited') return false;
  // Only the institution that holds the account moves its money; aggregators only support.
  // A taught format moves money in the account the user chose for it.
  return e.parsed.taughtAccountId != null || f.account(e.accountId)?.institution == e.institution?.id;
}

String? _dedupeKey(Ev e) {
  final p = e.parsed;
  // The lender sends two differently worded SMS for one drawdown or repayment, a day or two
  // apart and not always with the same reference (see _sameMovement).
  if (_odTypes.contains(e.type)) return 'od:${e.accountId}:${e.type.name}:${e.amount}';
  if (p.refNo != null) return 'ref:${e.accountId}:${e.type.name}:${e.amount}:${p.refNo}';
  if (p.balancePaise != null || p.availableLimitPaise != null) {
    return 'body:${e.institution?.id}:${e.body.replaceAll(RegExp(r'\s+'), ' ')}';
  }
  return null;
}

/// True when [e] repeats the movement [first] already posted.
bool _sameMovement(Derived d, Ev first, Ev e, String dk) {
  final days = e.receivedAt.difference(first.receivedAt).inDays.abs();
  if (!dk.startsWith('od:')) return days <= 1;
  // Two real equal drawdowns each send both SMS: only a shape the movement lacks is a repeat.
  final shapes = d.txns[first.txnKey]!.eventKeys.map((k) => d.eventByKey[k]!.parsed.templateId);
  return days <= 3 && !shapes.contains(e.parsed.templateId);
}

void _transactions(Facts f, Derived d) {
  final seen = <String, List<Ev>>{};
  final candidates = d.events.where((e) => _postable(f, e)).toList()..sort(_byTime);
  for (final e in candidates) {
    final dk = _dedupeKey(e);
    final first = dk == null ? null : seen[dk]?.where((s) => _sameMovement(d, s, e, dk)).firstOrNull;
    if (first != null) {
      e
        ..status = EventStatus.merged
        ..txnKey = first.txnKey;
      d.txns[first.txnKey]!.eventKeys.add(e.key);
      continue;
    }
    if (dk != null) (seen[dk] ??= []).add(e);
    _post(f, d, e);
  }
  _sameAs(f, d);
  _pairByReference(f, d);
  _links(f, d);
  _reversals(d);
}

/// Where the user's "Same as …" answer for a repeat is stored (M4).
String sameKey(String repeatKey) => 'txn:$repeatKey:same';

/// Same amount, and [repeat]'s money moved on an account and in a direction [other] has too.
bool sameMoney(Txn repeat, Txn other) =>
    repeat != other &&
    repeat.amount == other.amount &&
    other.postings.any(
      (p) => p.accountId == repeat.postings.first.accountId && p.amount == repeat.postings.first.amount,
    ) &&
    (repeat.postings.length == 1 ||
        other.postings.length == 1 ||
        repeat.postings.length == other.postings.length &&
            repeat.postings.every(
              (p) => other.postings.any((x) => x.accountId == p.accountId && x.amount == p.amount),
            ));

/// Two SMS for one payment counted twice: the user said "Same as …" (M4). The repeat becomes
/// evidence of the other and counts once; undoing the answer counts it again. Runs before
/// pairing, so the repeat never takes part in a link. A repeat of a hand entry is handled there.
void _sameAs(Facts f, Derived d) {
  for (final repeat in d.txns.values.toList()) {
    final other = d.txns[f.answers[sameKey(repeat.key)]];
    if (other == null || !d.txns.containsKey(repeat.key) || !sameMoney(repeat, other)) continue;
    other.eventKeys.addAll(repeat.eventKeys);
    for (final k in repeat.eventKeys) {
      d.eventByKey[k]
        ?..txnKey = other.key
        ..status = EventStatus.merged;
    }
    d.txns.remove(repeat.key);
    d.sameAs[repeat.key] = other.key;
  }
}

Set<Object?> _linkCandidates(Derived d) => d.reviews.values
    .where((r) => r.kind == ReviewKind.matchPayment)
    .expand((r) => r.payload['candidates'] as List)
    .toSet();

/// Bank debit ↔ card receipt, OD drawdown ↔ bank credit: amount and timing alone only make a
/// candidate (contract §4). The user links them; an unanswered pair still posts both legs.
void _links(Facts f, Derived d) {
  bool single(Txn t, int sign) => t.postings.length == 1 && t.postings.single.amount.sign == sign;
  final pairs = [
    (TxnKind.cardPayment, 1, TxnKind.cardPayment, -1, -1, 4), // receipt, then debit 1 day before .. 4 after
    (TxnKind.odDrawdown, -1, TxnKind.unclassified, 1, 0, 2),
  ];
  for (final (kind, sign, otherKind, otherSign, from, to) in pairs) {
    final anchors = d.txns.values.where((t) => t.kind == kind && single(t, sign)).toList();
    for (final t in anchors) {
      if (!d.txns.containsKey(t.key)) continue;
      final answer = f.answers['match:${t.key}'];
      final other = answer is String ? d.txns[answer] : null;
      if (other != null && other.kind == otherKind && single(other, otherSign)) {
        sign > 0 ? _merge(f, d, other, t) : _merge(f, d, t, other);
        continue;
      }
      final source = f.answers['txn:${t.key}:source'];
      if (source is Map && source['account'] is int && kind == TxnKind.cardPayment) {
        t.postings.add(Post('${t.key}:src', t.key, source['account'] as int, -t.amount, t.at, t.date));
        t.fundingUnknown = false;
        continue;
      }
      if (answer == 'none' || source != null) {
        t.fundingUnknown = false;
        continue;
      }
      final candidates = d.txns.values
          .where((o) => o.kind == otherKind && single(o, otherSign) && o.amount == t.amount)
          .where((o) {
            final gap = daysBetween(sign > 0 ? o.date : t.date, sign > 0 ? t.date : o.date);
            return gap >= from && gap <= to;
          })
          .map((o) => o.key)
          .toList();
      if (candidates.isNotEmpty) {
        t.fundingUnknown = false;
        d.review('match:${t.key}', ReviewKind.matchPayment, {'txn': t.key, 'candidates': candidates}, at: t.at);
      } else if (kind == TxnKind.cardPayment) {
        d.review(
          'txn:${t.key}:source',
          ReviewKind.paymentSource,
          {'txn': t.key, 'amount': t.amount},
          exposure: t.amount,
          at: t.at,
        );
      }
    }
  }
  // A bank debit to a card with no receipt yet: the cash has left, the card isn't credited.
  // Destination pending; never applied to a guessed card (contract §6).
  final receipts = d.reviews.values
      .where((r) => r.kind == ReviewKind.matchPayment)
      .expand((r) => r.payload['candidates'] as List)
      .toSet();
  for (final t in d.txns.values.where(
    (t) => t.kind == TxnKind.cardPayment && single(t, -1) && !receipts.contains(t.key),
  )) {
    t.status = TxnStatus.pending;
  }
}

int _byTime(Ev a, Ev b) {
  final c = a.at.compareTo(b.at);
  return c != 0 ? c : a.key.compareTo(b.key);
}

void _post(Facts f, Derived d, Ev e) {
  final p = e.parsed;
  var amount = e.amount;
  if (e.type == EventType.cardSpendForeign) {
    final inr = f.answers['txn:${e.sourceKey}:inr'];
    if (inr is! int) {
      d.review(
        'txn:${e.sourceKey}:inr',
        ReviewKind.foreignAmount,
        {'event': e.key, 'currency': p.fxCurrency, 'amountMinor': p.fxAmountMinor},
        at: e.at,
        account: e.accountId,
      );
      e.status = EventStatus.needsReview;
      return;
    }
    amount = inr;
  }
  if (amount <= 0) return;
  final (sign, kind) = switch (e.type) {
    EventType.cardSpend || EventType.cardSpendForeign => (-1, TxnKind.spend),
    EventType.cardRefund => (1, TxnKind.refund),
    EventType.cardCashback => (1, TxnKind.cashback),
    EventType.cardPaymentReceived => (1, TxnKind.cardPayment),
    EventType.cardEmiConversion => (1, TxnKind.emiConversion),
    EventType.accountCharge => (-1, TxnKind.fee),
    EventType.emiDebited => (-1, TxnKind.emiPayment),
    EventType.accountDebit => (-1, _debitKind(e)),
    EventType.salaryCredit || EventType.govtCredit => (1, TxnKind.income),
    EventType.accountInterest => (1, TxnKind.interest),
    EventType.accountReversal => (1, TxnKind.reversal),
    EventType.accountCredit => (1, TxnKind.unclassified),
    EventType.odDrawdown => (-1, TxnKind.odDrawdown),
    EventType.odRepayment => (1, TxnKind.odRepayment),
    _ => (0, TxnKind.unclassified),
  };
  if (sign == 0) return;
  var key = e.sourceKey;
  while (d.txns.containsKey(key)) {
    key = '$key+';
  }
  final t =
      Txn(
          key: key,
          kind: kind,
          amount: amount,
          at: e.at,
          date: e.date,
          merchant: p.merchant ?? p.counterpartyRaw,
          personId: e.personId,
        )
        ..eventKeys.add(e.key)
        ..fundingUnknown = e.type == EventType.cardPaymentReceived;
  t.postings.add(Post('$key:0', key, e.accountId!, sign * amount, e.at, e.date, cardId: e.cardId));
  if (kind == TxnKind.cashWithdrawal) {
    final cash = f.accounts.where((a) => a.kind == AccountKind.cash).firstOrNull;
    if (cash != null) t.postings.add(Post('$key:1', key, cash.id, amount, e.at, e.date));
  }
  e.txnKey = key;
  d.txns[key] = t;
}

TxnKind _debitKind(Ev e) {
  final who = '${e.parsed.merchant ?? ''} ${e.parsed.counterpartyRaw ?? ''}';
  if (e.parsed.detail == 'debitCardWithdrawal' || _atm.hasMatch(who)) return TxnKind.cashWithdrawal;
  if (_cardPayee.hasMatch(who)) return TxnKind.cardPayment;
  return TxnKind.spend;
}

Ev? _event(Derived d, Txn t) => t.eventKeys.isEmpty ? null : d.eventByKey[t.eventKeys.first];

String? _ref(Derived d, Txn t) => t.eventKeys.map((k) => d.eventByKey[k]?.parsed.refNo).nonNulls.firstOrNull;

/// Two legs with the same strong reference on two own accounts are one movement (contract §1).
void _pairByReference(Facts f, Derived d) {
  final byRef = <String, List<Txn>>{};
  for (final t in d.txns.values) {
    final ref = _ref(d, t);
    if (ref != null && t.postings.length == 1) (byRef['$ref:${t.amount}'] ??= []).add(t);
  }
  for (final legs in byRef.values) {
    if (legs.length != 2) continue;
    final out = legs.where((t) => t.postings.single.amount < 0).singleOrNull;
    final into = legs.where((t) => t.postings.single.amount > 0).singleOrNull;
    if (out == null || into == null || out.postings.single.accountId == into.postings.single.accountId) continue;
    _merge(f, d, out, into);
  }
}

/// Folds [into]'s posting and evidence into [out] and names the movement by its accounts.
void _merge(Facts f, Derived d, Txn out, Txn into) {
  final post = into.postings.single;
  out.postings.add(
    Post(
      '${out.key}:${out.postings.length}',
      out.key,
      post.accountId,
      post.amount,
      post.at,
      post.date,
      cardId: post.cardId,
    ),
  );
  out.eventKeys.addAll(into.eventKeys);
  for (final k in into.eventKeys) {
    d.eventByKey[k]?.txnKey = out.key;
  }
  d.txns.remove(into.key);
  final kinds = out.postings.map((p) => f.account(p.accountId)!.kind).toSet();
  out
    ..fundingUnknown = false
    ..kind = kinds.contains(AccountKind.card)
        ? TxnKind.cardPayment
        : kinds.contains(AccountKind.od)
        ? (f.account(out.postings.first.accountId)!.kind == AccountKind.od ? TxnKind.odDrawdown : TxnKind.odRepayment)
        : kinds.contains(AccountKind.cash)
        ? TxnKind.cashWithdrawal
        : TxnKind.transfer;
}

/// A settled reversal credit keeps the original debit and links to it (F37, contract §5).
void _reversals(Derived d) {
  for (final t in d.txns.values.where((t) => t.kind == TxnKind.reversal)) {
    final ref = _event(d, t)?.parsed.refNo;
    final acct = t.postings.first.accountId;
    final original = d.txns.values
        .where(
          (o) =>
              o != t && o.postings.any((p) => p.accountId == acct && p.amount < 0) && _event(d, o)?.parsed.refNo == ref,
        )
        .firstOrNull;
    t.reversesKey = original?.key;
    original?.status = TxnStatus.reversed; // the debit stays; the reversal credit restores the cash
  }
}

// ---------------------------------------------------------------- manual entries

void _manualEntries(Facts f, Derived d) {
  final claimed = <String>{};
  for (final m in f.manual.where((m) => m.kind == ManualKind.txn)) {
    final key = 'manual:${m.id}';
    final at = m.eventOn == kolkataDate(m.createdAt) ? m.createdAt : startOfDay(m.eventOn);
    final sign = m.direction == Direction.inflow ? 1 : -1;
    bool fits(Txn t) =>
        !claimed.contains(t.key) &&
        !t.key.startsWith('manual:') &&
        t.amount == m.amountPaise &&
        t.postings.any((p) => p.accountId == m.accountId && p.amount == sign * m.amountPaise) &&
        (m.counterAccountId == null ||
            t.postings.length == 1 ||
            t.postings.length == 2 &&
                t.postings.any((p) => p.accountId == m.counterAccountId && p.amount == -sign * m.amountPaise));
    // A later SMS for the same money confirms the entry instead of adding to it (FR-MAN-04): the
    // SMS the user explicitly linked (M4), otherwise ask about nearby candidates.
    final said = d.txns.values.where((t) => f.answers[sameKey(t.key)] == key && fits(t)).toList();
    final matches = said.isNotEmpty
        ? said
        : f.answers['$key:sms'] == 'none'
        ? <Txn>[]
        : d.txns.values.where((t) => fits(t) && daysBetween(m.eventOn, t.date).abs() <= 3).toList();
    final confirmed = said.firstOrNull;
    final bankPost = confirmed?.postings.where((p) => p.accountId == m.accountId).firstOrNull;
    final t = Txn(
      key: key,
      kind: TxnKind.unclassified,
      amount: m.amountPaise,
      at: confirmed?.at ?? at,
      date: confirmed?.date ?? m.eventOn,
      merchant: m.counterparty,
      personId: m.personId,
    )..category = m.category;
    t.postings.add(
      Post(
        '$key:0',
        key,
        m.accountId,
        sign * m.amountPaise,
        bankPost?.at ?? at,
        bankPost?.date ?? m.eventOn,
        cardId: bankPost?.cardId ?? m.cardId,
      ),
    );
    if (m.counterAccountId != null) {
      final counterpart = confirmed?.postings.where((p) => p.accountId == m.counterAccountId).firstOrNull;
      t.postings.add(
        Post(
          '$key:1',
          key,
          m.counterAccountId!,
          -sign * m.amountPaise,
          counterpart?.at ?? t.at,
          counterpart?.date ?? t.date,
        ),
      );
    }
    if (said.isNotEmpty) {
      for (final sms in matches) {
        claimed.add(sms.key);
        t.eventKeys.addAll(sms.eventKeys);
        for (final k in sms.eventKeys) {
          d.eventByKey[k]?.txnKey = key;
        }
        // A confirmed bank transfer may contain another account leg. Preserve it.
        for (final p in sms.postings) {
          if (!t.postings.any((x) => x.accountId == p.accountId && x.amount == p.amount)) {
            t.postings.add(Post('$key:linked:${p.key}', key, p.accountId, p.amount, p.at, p.date, cardId: p.cardId));
          }
        }
        d.txns.remove(sms.key);
        d.sameAs[sms.key] = key;
      }
    } else if (matches.isNotEmpty) {
      d.review(
        '$key:sms',
        ReviewKind.smsManualDiff,
        {
          'manual': key,
          'amount': m.amountPaise,
          'candidates': [for (final s in matches) s.key],
          'dates': [for (final s in matches) s.date],
          'manualPending': sign > 0,
        },
        exposure: m.amountPaise,
        at: at,
        account: m.accountId,
      );
      // Keep every established bank movement and the manual entry until the user
      // confirms a match. Amount/date similarity cannot prove identity.
      // An uncertain incoming manual credit must not inflate spendable cash.
      if (sign > 0) continue;
    }
    final kinds = t.postings.map((p) => f.account(p.accountId)!.kind).toSet();
    t.kind = switch (kinds) {
      _ when m.counterAccountId == null => sign < 0 ? TxnKind.spend : TxnKind.unclassified,
      _ when kinds.contains(AccountKind.card) => TxnKind.cardPayment,
      _ when kinds.contains(AccountKind.od) =>
        sign < 0 && f.account(m.accountId)!.kind == AccountKind.od ? TxnKind.odDrawdown : TxnKind.odRepayment,
      _ when kinds.contains(AccountKind.cash) => TxnKind.cashWithdrawal,
      _ => TxnKind.transfer,
    };
    if (said.isNotEmpty && (m.counterAccountId == null || said.first.postings.length > 1)) t.kind = said.first.kind;
    if (m.personId != null &&
        m.counterAccountId == null &&
        f.account(m.accountId)!.kind == AccountKind.card &&
        sign > 0) {
      t.kind = TxnKind.cardPayment; // someone else paid my card: gift, debt or settlement?
      t.fundingUnknown = f.answers['txn:$key:thirdParty'] == null;
    }
    d.txns[key] = t;
  }
}

// ---------------------------------------------------------------- purpose and allocations

void _purpose(Facts f, Derived d) {
  final linkCandidates = _linkCandidates(d);
  for (final t in d.txns.values.toList()) {
    final ev = _event(d, t);
    final answer = f.answers['txn:${t.key}:purpose'];
    final category = f.answers['txn:${t.key}:category'];
    if (category is String) t.category = category;
    final funded = f.udhaar.where((u) => u.fundingTxnKey == t.key).firstOrNull;
    if (funded != null) {
      t
        ..kind = funded.direction == UdhaarDirection.given ? TxnKind.lending : TxnKind.borrowing
        ..personId = funded.personId;
    } else if (answer is Map && answer['purpose'] is String) {
      t.kind = TxnKind.values.byName(answer['purpose'] as String);
      if (answer['person'] is int) t.personId = answer['person'] as int;
    } else if (_ruleKind(f, t, ev) case final kind?) {
      t.kind = kind;
      d.decided.add('Rule applied to ${t.key}');
    } else if (t.kind == TxnKind.spend || t.kind == TxnKind.unclassified) {
      // A person's name or UPI ID needs a purpose; own name alone never proves an own transfer (FR-PARSE-07).
      final personLike = t.personId != null || ev?.parsed.counterpartyVpa != null;
      if (t.postings.length == 1 && personLike) {
        d.review(
          'txn:${t.key}:purpose',
          ReviewKind.payeeType,
          {
            'txn': t.key,
            'amount': t.amount,
            'person': t.personId,
            'vpa': ev?.parsed.counterpartyVpa,
            'direction': t.postings.first.amount < 0 ? 'out' : 'in',
          },
          at: t.at,
          account: t.postings.first.accountId,
        );
      } else if (t.postings.length == 1 &&
          t.kind == TxnKind.unclassified &&
          t.amount >= largeCreditPaise &&
          !linkCandidates.contains(t.key)) {
        d.review(
          'txn:${t.key}:purpose',
          ReviewKind.largeCredit,
          {'txn': t.key, 'amount': t.amount, 'from': t.merchant},
          at: t.at,
          account: t.postings.first.accountId,
        );
      }
    }
    if (t.kind == TxnKind.cardPayment && t.fundingUnknown && t.key.startsWith('manual:')) {
      d.review(
        'txn:${t.key}:thirdParty',
        ReviewKind.paymentSource,
        {'txn': t.key, 'amount': t.amount},
        exposure: t.amount,
        at: t.at,
        account: t.postings.first.accountId,
      );
    }
    _allocations(f, d, t);
  }
}

TxnKind? _ruleKind(Facts f, Txn t, Ev? ev) {
  for (final r in f.rules.where((r) => r.kind == RuleKind.purpose)) {
    final match = jsonMap(r.matchJson), action = jsonMap(r.actionJson);
    final vpa = match['vpa'], merchant = match['merchant'], max = match['maxAmount'];
    if (vpa != null && vpa != ev?.parsed.counterpartyVpa) continue;
    if (merchant != null && !(t.merchant ?? '').toLowerCase().contains((merchant as String).toLowerCase())) continue;
    if (max is int && t.amount > max) continue;
    if (vpa == null && merchant == null) continue;
    return TxnKind.values.byName(action['purpose'] as String);
  }
  return null;
}

/// Collections and repayments the user allocated: capped to the receipt and to what
/// is still owed; overflow is refused, never applied (C23).
void _allocations(Facts f, Derived d, Txn t) {
  final list = f.answers['txn:${t.key}:allocations'];
  if (list is! List) return;
  var left = t.amount;
  for (final (i, a) in list.indexed) {
    if (a is! Map || a['amount'] is! int) continue;
    final amount = a['amount'] as int;
    final shareId = a['share'] as int?, udhaarId = a['udhaar'] as int?;
    final owed = shareId != null
        ? (f.shares.where((s) => s.id == shareId).firstOrNull?.amountPaise ?? 0) - _allocated(d, shareId: shareId)
        : (f.udhaar.where((u) => u.id == udhaarId).firstOrNull?.amountPaise ?? 0) - _allocated(d, udhaarId: udhaarId);
    if (amount <= 0 || amount > left || amount > owed) {
      d.review('txn:${t.key}:allocations', ReviewKind.matchCollection, {
        'txn': t.key,
        'refused': amount,
      }, exposure: amount);
      continue;
    }
    left -= amount;
    d.allocs.add(Alloc('alloc:${t.key}:$i', t.key, amount, shareId: shareId, udhaarId: udhaarId));
  }
}

int _allocated(Derived d, {int? shareId, int? udhaarId}) => d.allocs
    .where((a) => (shareId != null && a.shareId == shareId) || (udhaarId != null && a.udhaarId == udhaarId))
    .fold(0, (s, a) => s + a.amount);

Map<String, Object?> jsonMap(String json) => (jsonDecode(json) as Map).cast<String, Object?>();
