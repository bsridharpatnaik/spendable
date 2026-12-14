/// In-memory derived ledger. Built from facts by derive(), persisted by persist().
/// Everything refers to everything else by stable keys, never database ids.
library;

import 'dart:math' as math;

import '../db/types.dart';
import '../parse/classify.dart';
import '../parse/senders.dart';

/// Parsed evidence from one SMS (or a manual entry), resolved to the user's items.
class Ev {
  Ev({
    required this.key,
    required this.sourceKey,
    required this.parsed,
    required this.receivedAt,
    required this.institution,
    required this.body,
    this.smsId,
    this.manualId,
  });

  final String key;

  /// `sms:<fingerprint>` or `manual:<id>`: the stable key of the source.
  final String sourceKey;
  final Parsed parsed;
  final DateTime receivedAt;
  final Institution? institution;
  final String body;
  final int? smsId;
  final int? manualId;

  /// When the money moved: the stated time, else the SMS time, else the start of an
  /// earlier stated date (an older SMS arriving late).
  late DateTime at;
  late String date;
  int? accountId, cardId, personId, emiId, recurringId;
  String? txnKey;
  EventStatus status = EventStatus.active;

  EventType get type => parsed.type;
  int get amount => parsed.amountPaise ?? 0;
}

class Txn {
  Txn({
    required this.key,
    required this.kind,
    required this.amount,
    required this.at,
    required this.date,
    this.status = TxnStatus.confirmed,
    this.merchant,
    this.personId,
  });

  final String key;
  TxnKind kind;
  TxnStatus status;
  final int amount;
  final DateTime at;
  final String date;
  String? merchant;
  String? category;
  int? personId;
  String? reversesKey;
  String currency = 'INR';
  final List<String> eventKeys = [];
  final List<Post> postings = [];

  /// Destination confirmed but the money's source was never seen (contract §6).
  bool fundingUnknown = false;
}

/// Signed change to one account, asset convention (debt is negative).
class Post {
  Post(this.key, this.txnKey, this.accountId, this.amount, this.at, this.date, {this.cardId});
  final String key;
  final String txnKey;
  final int accountId;
  final int? cardId;
  final int amount;
  final DateTime at;
  final String date;
}

/// A reported balance at an instant, asset convention.
class Snap {
  Snap(this.key, this.accountId, this.eventKey, this.basis, this.amount, this.at);
  final String key;
  final int accountId;
  final String eventKey;
  final BalanceBasis basis;
  final int amount;
  final DateTime at;
}

class HoldRec {
  HoldRec(this.key, this.accountId, this.kind, this.amount, this.placedAt);
  final String key;
  final int accountId;
  final HoldKind kind;
  final int amount;
  final DateTime placedAt;
  DateTime? releasedAt;
}

class Occ {
  Occ({
    required this.key,
    required this.kind,
    required this.period,
    required this.amount,
    required this.dueDate,
    this.estimated = false,
    this.emiId,
    this.recurringId,
    this.accountId,
    this.udhaarId,
    this.label,
    this.payFrom,
  });

  final String key;
  final OccurrenceKind kind;
  final String period;
  int amount;
  String dueDate;
  bool estimated;
  final int? emiId, recurringId, accountId, udhaarId;
  String? label;
  int? payFrom;
  int? minDue;
  String? statementDate;
  int paid = 0;

  /// Paid per a receipt only; the source debit wasn't seen.
  bool paidByReceipt = false;
  bool pendingPayment = false;

  /// An older card bill whose unpaid balance rolled into a newer statement (C15).
  bool superseded = false;
  OccurrenceState state = OccurrenceState.open;

  int get remaining => paidByReceipt || superseded ? 0 : math.max(0, amount - paid);
  bool get settled => remaining == 0;
  bool get minCovered => minDue != null && paid >= minDue!;
}

class Alloc {
  Alloc(this.key, this.txnKey, this.amount, {this.occKey, this.shareId, this.udhaarId});
  final String key;
  final String txnKey;
  final int amount;
  final String? occKey;
  final int? shareId;
  final int? udhaarId;
}

class Review {
  Review(this.subjectKey, this.kind, this.payload, {this.exposure = 0, this.at, this.accountId});
  final String subjectKey;
  final ReviewKind kind;
  final Map<String, Object?> payload;

  /// Money at stake; non-zero exposure keeps the headline from looking certain.
  final int exposure;

  /// When the money it asks about moved (the latest, if asked about several), and in which
  /// account. Null: it can matter whatever the date.
  DateTime? at;
  final int? accountId;
}

/// Where an account stands at the rebuild instant.
class AccountState {
  AccountState(this.accountId, this.kind);
  final int accountId;
  final AccountKind kind;

  /// Asset convention: savings positive; card/OD debt negative. Null = unknown.
  int? balance;

  /// Savings: available to withdraw after holds.
  int? available;

  /// Overdraft: what is left to draw, and its limit (set, or from the lender's SMS). Known when
  /// [balance] (used) is not: a bank that prints only what is left, with no limit set.
  int? leftToDraw;
  int? limit;

  /// A starting balance or correction exists: the user's, or taken from a bank SMS.
  bool confirmed = false;

  /// Every starting balance it has was taken from a bank SMS; the user gave none.
  bool fromSms = false;
  DateTime? verifiedAt;
  String? anchorKey;

  // Cards
  int billedUnpaid = 0;
  int unbilled = 0;
  int cardCredit = 0;
  int deferredPrincipal = 0;
  bool billEstimated = false;

  /// Something about this balance is uncertain (unknown basis, foreign amount, missing rate).
  bool estimated = false;
  final List<String> notes = [];

  /// Balance at any instant from the same anchors and postings (projections).
  int? Function(DateTime at) balanceAt = (_) => null;

  int get debt => balance == null ? 0 : math.max(0, -balance!);
}

class Derived {
  final events = <Ev>[];
  final eventByKey = <String, Ev>{};
  final txns = <String, Txn>{};
  final snaps = <Snap>[];
  final holds = <HoldRec>[];
  final occs = <String, Occ>{};
  final allocs = <Alloc>[];
  final reviews = <String, Review>{};
  final states = <int, AccountState>{};

  /// When each account's latest confirmed starting balance or correction took effect.
  final starts = <int, DateTime>{};

  /// Decided automatically: shown so nothing is silent (FR-REV-03).
  final decided = <String>[];

  /// Repeats the user marked "Same as …" (M4): the repeat's key → the transaction it counts in.
  final sameAs = <String, String>{};

  Iterable<Post> get postings => txns.values.expand((t) => t.postings);

  /// Before its account's starting balance, or before the earliest one when there's no account
  /// yet: history, kept but never changing today's numbers (contract §1, C06).
  bool history(int? accountId, DateTime? at) {
    final start =
        starts[accountId] ?? starts.values.fold<DateTime?>(null, (m, s) => m == null || s.isBefore(m) ? s : m);
    return at != null && start != null && at.isBefore(start);
  }

  void review(
    String subjectKey,
    ReviewKind kind,
    Map<String, Object?> payload, {
    int exposure = 0,
    DateTime? at,
    int? account,
  }) {
    final sourceIds = <int>{...((payload['sourceSmsIds'] as List?) ?? const []).whereType<int>()};
    for (final ref in [subjectKey, ...payload.values.whereType<String>()]) {
      final e = eventByKey[ref];
      if (e != null && e.smsId != null) sourceIds.add(e.smsId!);
      final txn = txns[ref];
      if (txn != null) {
        for (final key in txn.eventKeys) {
          final id = eventByKey[key]?.smsId;
          if (id != null) sourceIds.add(id);
        }
      }
    }
    final existing = reviews[subjectKey];
    sourceIds.addAll(((existing?.payload['sourceSmsIds'] as List?) ?? const []).whereType<int>());
    final evidence = <String, Object?>{...payload, 'sourceSmsIds': sourceIds.toList()..sort()};
    if (existing != null) existing.payload['sourceSmsIds'] = evidence['sourceSmsIds'];
    final r = reviews.putIfAbsent(
      subjectKey,
      () => Review(subjectKey, kind, evidence, exposure: exposure, at: at, accountId: account),
    );
    if (at != null && r.at != null && at.isAfter(r.at!)) r.at = at; // newer evidence for the same question
  }
}
