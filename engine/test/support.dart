// Test helpers: build a synthetic user through the engine's own config and intake functions.
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:pfm_engine/pfm_engine.dart';

export 'package:drift/drift.dart' show Value;

LedgerDb openDb() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return LedgerDb(NativeDatabase.memory());
}

/// An instant on a Kolkata calendar date ("2026-10-13", hour 10 by default).
DateTime ist(String date, [int hour = 10, int minute = 0]) =>
    DateTime.parse('${date}T${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}:00+05:30').toUtc();

final setupAt = ist('2026-09-01', 9);

Future<int> savings(LedgerDb db, String name, String inst, String mask, {int reserve = 0, BalanceBasis? basis}) async {
  final id = await addConfig(
    db,
    db.account,
    AccountCompanion.insert(
      kind: AccountKind.savings,
      name: name,
      institution: Value(inst),
      minReservePaise: Value(reserve),
      balanceBasis: Value(basis),
      createdAt: setupAt,
    ),
  );
  await addConfig(db, db.accountAlias, AccountAliasCompanion.insert(accountId: id, mask: mask));
  return id;
}

Future<int> cash(LedgerDb db) =>
    addConfig(db, db.account, AccountCompanion.insert(kind: AccountKind.cash, name: 'Cash', createdAt: setupAt));

Future<int> creditCard(
  LedgerDb db,
  String name,
  String inst, {
  required int statementDay,
  int? dueDay,
  int? dueGap,
  int? payFrom,
  List<(CardKind, String?, String?)> cards = const [],
  LimitMode limitMode = LimitMode.shared,
}) async {
  final id = await addConfig(
    db,
    db.account,
    AccountCompanion.insert(
      kind: AccountKind.card,
      name: name,
      institution: Value(inst),
      statementDay: Value(statementDay),
      dueDay: Value(dueDay),
      dueGapDays: Value(dueDay == null ? (dueGap ?? 20) : null),
      payFromAccountId: Value(payFrom),
      limitMode: Value(limitMode),
      createdAt: setupAt,
    ),
  );
  for (final (kind, last4, holder) in cards) {
    await addConfig(
      db,
      db.card,
      CardCompanion.insert(
        accountId: id,
        kind: kind,
        last4: Value(last4),
        holderName: Value(holder),
        createdAt: setupAt,
      ),
    );
  }
  return id;
}

Future<int> overdraft(
  LedgerDb db,
  String name,
  String inst,
  String ref, {
  int limit = 0,
  int? rateBps,
  int? interestDay,
  int? interestTo,
}) async {
  final id = await addConfig(
    db,
    db.account,
    AccountCompanion.insert(
      kind: AccountKind.od,
      name: name,
      institution: Value(inst),
      limitPaise: Value(limit),
      interestRateBps: Value(rateBps),
      interestDay: Value(interestDay),
      interestToAccountId: Value(interestTo),
      createdAt: setupAt,
    ),
  );
  await addConfig(db, db.accountAlias, AccountAliasCompanion.insert(accountId: id, mask: ref));
  return id;
}

Future<int> anchor(
  LedgerDb db,
  int account,
  BalanceBasis basis,
  int paise,
  DateTime at, {
  AnchorKind kind = AnchorKind.opening,
}) => addConfig(
  db,
  db.balanceAnchor,
  BalanceAnchorCompanion.insert(
    accountId: account,
    kind: kind,
    basis: basis,
    amountPaise: paise,
    effectiveAt: at,
    provenance: Provenance.userVerified,
    createdAt: at,
  ),
);

Future<int> person(LedgerDb db, String name, {String? vpa}) async {
  final id = await addConfig(db, db.person, PersonCompanion.insert(name: name, createdAt: setupAt));
  if (vpa != null) {
    await addConfig(db, db.personAlias, PersonAliasCompanion.insert(personId: id, kind: AliasKind.vpa, value: vpa));
  }
  return id;
}

Future<int> answer(LedgerDb db, String subject, Object? value, {DateTime? at}) => db
    .into(db.userAnswer)
    .insert(UserAnswerCompanion.insert(subjectKey: subject, answer: jsonEncode(value), answeredAt: at ?? setupAt));

var _record = 0;

IncomingSms sms(String sender, String body, DateTime at) =>
    IncomingSms(sender: sender, receivedAt: at, body: body, sourceRecordId: '${_record++}');

Future<IngestResult> read(LedgerDb db, List<IncomingSms> messages, DateTime now, {String source = 'inbox'}) =>
    ingest(db, kind: SourceKind.inbox, sourceId: source, messages: messages, now: now);

/// All derived tables as plain rows, for "same final state" comparisons.
Future<Map<String, List<Map<String, Object?>>>> dumpDerived(LedgerDb db) async => {
  for (final t in db.derivedTables)
    t.actualTableName:
        (await db
                .customSelect('SELECT * FROM ${t.actualTableName} ORDER BY effect_key')
                .get()
                .catchError((_) => db.customSelect('SELECT * FROM ${t.actualTableName} ORDER BY subject_key').get()))
            .map(
              (r) => {...r.data}
                ..removeWhere(
                  (k, _) => const {'id', 'sms_id', 'txn_id', 'event_id', 'occurrence_id', 'reverses_id'}.contains(k),
                ),
            )
            .toList(),
};
