/// Review queue (P22): one-tap answers with undo. Identity is remembered by default; transaction
/// purpose is automated only by an explicit, contextual rule (FR-REV-02, FR-UDH-02).
/// Callers rebuild the ledger after answering.
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import 'config.dart';
import 'db/ledger_db.dart';
import 'ledger/calendar.dart';
import 'ledger/derive.dart' show sameKey, sameMoney;
import 'ledger/model.dart';

/// Records an answer. Returns its id for undo.
Future<int> answerReview(LedgerDb db, String subjectKey, Object? answer, DateTime now) => db
    .into(db.userAnswer)
    .insert(UserAnswerCompanion.insert(subjectKey: subjectKey, answer: jsonEncode(answer), answeredAt: now));

/// Undo keeps the audit trail: the answer is marked undone, the previous one applies again.
Future<void> undoAnswer(LedgerDb db, int answerId, DateTime now) =>
    (db.update(db.userAnswer)..where((a) => a.id.equals(answerId))).write(UserAnswerCompanion(undoneAt: Value(now)));

/// Remember who a UPI ID or printed name belongs to (identity only, never purpose).
Future<int> rememberPerson(LedgerDb db, int personId, AliasKind kind, String value) => addConfig(
  db,
  db.personAlias,
  PersonAliasCompanion.insert(
    personId: personId,
    kind: kind,
    value: kind == AliasKind.vpa ? value.toLowerCase() : value,
  ),
);

/// Explicit opt-in: payments matching this context get [purpose] without asking.
Future<int> addPurposeRule(
  LedgerDb db, {
  String? vpa,
  String? merchant,
  int? maxAmount,
  required TxnKind purpose,
  required DateTime now,
}) {
  if (vpa == null && merchant == null) throw ConfigError('A rule needs a UPI ID or merchant');
  return db
      .into(db.learnedRule)
      .insert(
        LearnedRuleCompanion.insert(
          kind: RuleKind.purpose,
          matchJson: jsonEncode({'vpa': ?vpa?.toLowerCase(), 'merchant': ?merchant, 'maxAmount': ?maxAmount}),
          actionJson: jsonEncode({'purpose': purpose.name}),
          createdAt: now,
        ),
      );
}

/// Answers a "who was this for?" question. Lending and borrowing become udhaar records tied to
/// the money movement, so the cash moves once and the debt is tracked once.
Future<void> classifyTxn(
  LedgerDb db,
  Txn t,
  TxnKind purpose,
  DateTime now, {
  int? personId,
  UdhaarTerm term = UdhaarTerm.short,
  String? expectedDate,
}) async {
  if (purpose == TxnKind.lending || purpose == TxnKind.borrowing) {
    if (personId == null) throw ConfigError('Pick the person');
    await addConfig(
      db,
      db.udhaar,
      UdhaarCompanion.insert(
        personId: personId,
        direction: purpose == TxnKind.lending ? UdhaarDirection.given : UdhaarDirection.taken,
        amountPaise: t.amount,
        term: term,
        expectedDate: Value(expectedDate),
        openedOn: t.date,
        fundingTxnKey: Value(t.key),
        createdAt: now,
      ),
    );
    return;
  }
  await answerReview(db, 'txn:${t.key}:purpose', {'purpose': purpose.name, 'person': ?personId}, now);
}

bool _byUser(String key) => key.startsWith('manual:');

/// Which of two transactions is the repeat: the SMS one, when the other is a hand entry.
(String repeat, String other) _repeat(String a, String b) => _byUser(a) ? (b, a) : (a, b);

/// What [t] can be marked "Same as …" (M4): the same amount on the same account and direction
/// within a week, from an SMS or a hand entry, nearest first. Two hand entries are never paired:
/// one of them is deleted instead.
List<Txn> sameCandidates(Derived d, Txn t) {
  bool fromSms(Txn x) => x.eventKeys.any((k) => d.eventByKey[k]?.smsId != null);
  return [
    for (final o in d.txns.values)
      if (o != t && !(_byUser(o.key) && _byUser(t.key)) && daysBetween(t.date, o.date).abs() <= 7)
        if (_repeat(t.key, o.key) case (final r, final x))
          if (!_byUser(r) &&
              fromSms(d.txns[r]!) &&
              (fromSms(d.txns[x]!) || _byUser(x)) &&
              sameMoney(d.txns[r]!, d.txns[x]!))
            o,
  ]..sort((a, b) => daysBetween(t.date, a.date).abs().compareTo(daysBetween(t.date, b.date).abs()));
}

/// "Same as …": the SMS one of the two counts in the other from the next rebuild on; undo the
/// answer under [sameKey] to count it again. Returns the answer id.
Future<int> markSame(LedgerDb db, String a, String b, DateTime now) {
  final (repeat, other) = _repeat(a, b);
  return answerReview(db, sameKey(repeat), other, now);
}

/// Questions that affect money first, then the rest. Questions about money from before the
/// starting balances are kept apart ([history]): answering them never changes today's numbers.
List<Review> reviewQueue(Derived d, {bool history = false}) =>
    d.reviews.values.where((r) => d.history(r.accountId, r.at) == history).toList()..sort(
      (a, b) => b.exposure.compareTo(a.exposure) != 0
          ? b.exposure.compareTo(a.exposure)
          : a.subjectKey.compareTo(b.subjectKey),
    );

/// "Decided by itself": automatic links and dropped-message counts, so nothing is silent (FR-REV-03).
Future<List<String>> decidedByItself(LedgerDb db, Derived d) async => [
  ...d.decided,
  for (final t in d.txns.values.where((t) => t.kind == TxnKind.transfer)) 'Own transfer: ${t.key}',
  for (final c in await db.select(db.ignoredCount).get()) 'Ignored ${c.messageCount} ${c.reason.name} message(s)',
];
