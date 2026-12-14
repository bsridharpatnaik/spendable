import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

// Synthetic data only (NFR-SEC-04).
final t0 = DateTime.utc(2026, 10, 12, 8);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true; // two in-memory DBs on purpose
  late LedgerDb db;
  setUp(() => db = LedgerDb(NativeDatabase.memory()));
  tearDown(() => db.close());

  final rejected = throwsA(isA<SqliteException>());

  test('foreign keys are enforced', () async {
    await expectLater(
      db.into(db.card).insert(CardCompanion.insert(accountId: 99, kind: CardKind.main, createdAt: t0)),
      rejected,
    );

    final account = await addSavings(db);
    await db.into(db.card).insert(CardCompanion.insert(accountId: account, kind: CardKind.main, createdAt: t0));
    // Config is soft-deleted; a hard delete of a referenced row fails.
    await expectLater(db.delete(db.account).go(), rejected);

    await expectLater(
      db
          .into(db.posting)
          .insert(
            PostingCompanion.insert(
              effectKey: 'k',
              txnId: 42,
              accountId: account,
              amountPaise: -100,
              eventAt: t0,
              localDate: '2026-10-12',
            ),
          ),
      rejected,
    );
  });

  test('fingerprints and effect keys are unique', () async {
    await addSms(db, 'fp1', 'Rs 500.00 debited from A/c XX1234 at SWIGGY', t0);
    await expectLater(addSms(db, 'fp1', 'Rs 500.00 debited from A/c XX1234 at SWIGGY', t0), rejected);

    final txn = EconomicTxnCompanion.insert(
      effectKey: 'sms:fp1',
      kind: TxnKind.spend,
      status: TxnStatus.confirmed,
      amountPaise: 50000,
      eventAt: t0,
      localDate: '2026-10-12',
    );
    await db.into(db.economicTxn).insert(txn);
    await expectLater(db.into(db.economicTxn).insert(txn), rejected);
  });

  test('an occurrence belongs to exactly one item', () async {
    final account = await addSavings(db);
    final emi = await db
        .into(db.emi)
        .insert(
          EmiCompanion.insert(
            name: 'Home EMI',
            amountPaise: 500000,
            dayOfMonth: 5,
            debitAccountId: account,
            createdAt: t0,
          ),
        );
    OccurrenceCompanion occurrence({int? emiId, int? accountId}) => OccurrenceCompanion.insert(
      effectKey: 'emi:$emiId:$accountId',
      kind: OccurrenceKind.emi,
      emiId: Value(emiId),
      accountId: Value(accountId),
      period: '2026-10',
      amountPaise: 500000,
      estimated: false,
      dueDate: '2026-10-05',
      state: OccurrenceState.open,
    );

    await expectLater(db.into(db.occurrence).insert(occurrence()), rejected);
    await expectLater(db.into(db.occurrence).insert(occurrence(emiId: emi, accountId: account)), rejected);
    await db.into(db.occurrence).insert(occurrence(emiId: emi));
  });

  test('a card account needs a statement day, limit mode and due rule', () async {
    AccountCompanion card({int? dueDay}) => AccountCompanion.insert(
      kind: AccountKind.card,
      name: 'Card',
      statementDay: const Value(25),
      limitMode: const Value(LimitMode.shared),
      dueDay: Value(dueDay),
      createdAt: t0,
    );
    await expectLater(db.into(db.account).insert(card()), rejected);
    await db.into(db.account).insert(card(dueDay: 13));
  });

  test('settings fall back to the §7.18 defaults', () async {
    expect(await db.settingValue('stale_balance_days'), '7');
    expect(await db.settingValue('foreign_markup_bps'), '350');
    await db.into(db.setting).insert(SettingCompanion.insert(key: 'stale_balance_days', value: '3'));
    expect(await db.settingValue('stale_balance_days'), '3');
  });

  test('the latest answer that is not undone wins', () async {
    final food = await answer(db, 'sms:fp1:category', 'Food');
    final travel = await answer(db, 'sms:fp1:category', 'Travel');
    expect(await db.answerFor('sms:fp1:category'), '"Travel"');
    await (db.update(db.userAnswer)..where((a) => a.id.equals(travel))).write(UserAnswerCompanion(undoneAt: Value(t0)));
    expect(await db.answerFor('sms:fp1:category'), '"Food"');
    expect(food, lessThan(travel));
  });

  test('kolkataDate uses the Asia/Kolkata calendar', () {
    expect(kolkataDate(DateTime.utc(2026, 10, 12, 18, 29, 59)), '2026-10-12');
    expect(kolkataDate(DateTime.utc(2026, 10, 12, 18, 30)), '2026-10-13');
  });

  group('rebuild from stored facts', () {
    setUp(() => seedFacts(db));

    test('gives identical derived tables every time', () async {
      await db.rebuildDerived(() => derive(db, parserVersion: 1));
      final first = await dumpDerived(db);
      expect(first['posting'], hasLength(2));
      expect(first['review_item'], hasLength(1));

      await db.rebuildDerived(() => derive(db, parserVersion: 1));
      expect(await dumpDerived(db), first);

      final fresh = LedgerDb(NativeDatabase.memory());
      addTearDown(fresh.close);
      await seedFacts(fresh);
      await fresh.rebuildDerived(() => derive(fresh, parserVersion: 1));
      expect(await dumpDerived(fresh), first);
    });

    test('C30 parser replay replaces effects and keeps user answers', () async {
      await db.rebuildDerived(() => derive(db, parserVersion: 1));
      var swiggy = await txn(db, 'sms:fp1');
      expect(swiggy.merchant, isNull);
      expect(swiggy.category, 'Food');

      await db.rebuildDerived(() => derive(db, parserVersion: 2));
      swiggy = await txn(db, 'sms:fp1');
      expect(swiggy.merchant, 'SWIGGY');
      expect(swiggy.category, 'Food', reason: 'user answer survives the replay');
      expect(await db.select(db.posting).get(), hasLength(2), reason: 'replaced, not added');
      expect((await db.select(db.event).get()).map((e) => e.parserVersion).toSet(), {2});
      expect(await db.select(db.userAnswer).get(), hasLength(1));
    });

    test('a failed rebuild leaves the previous derived tables', () async {
      await db.rebuildDerived(() => derive(db, parserVersion: 1));
      final before = await dumpDerived(db);
      await expectLater(
        db.rebuildDerived(() async {
          await derive(db, parserVersion: 2);
          throw StateError('killed mid-rebuild');
        }),
        throwsStateError,
      );
      expect(await dumpDerived(db), before);
    });
  });
}

Future<int> addSavings(LedgerDb db) => db
    .into(db.account)
    .insert(
      AccountCompanion.insert(
        kind: AccountKind.savings,
        name: 'Savings',
        institution: const Value('demo_bank'),
        minReservePaise: const Value(1000000),
        balanceBasis: const Value(BalanceBasis.available),
        createdAt: t0,
      ),
    );

Future<int> addSms(LedgerDb db, String fingerprint, String body, DateTime receivedAt) => db
    .into(db.sms)
    .insert(
      SmsCompanion.insert(
        fingerprint: fingerprint,
        sender: 'AD-DEMOBK',
        receivedAt: receivedAt,
        body: body,
        sourceId: 'inbox',
        sourceRecordId: fingerprint,
        readAt: receivedAt,
      ),
    );

Future<int> answer(LedgerDb db, String subjectKey, String value) => db
    .into(db.userAnswer)
    .insert(UserAnswerCompanion.insert(subjectKey: subjectKey, answer: jsonEncode(value), answeredAt: t0));

Future<EconomicTxnData> txn(LedgerDb db, String key) =>
    (db.select(db.economicTxn)..where((t) => t.effectKey.equals(key))).getSingle();

Future<void> seedFacts(LedgerDb db) async {
  final account = await addSavings(db);
  await db.into(db.accountAlias).insert(AccountAliasCompanion.insert(accountId: account, mask: '1234'));
  // Inserted out of time order on purpose; derive must sort.
  await addSms(db, 'fp2', 'Rs 1,200.50 debited from A/c XX1234 at AMAZON', t0.add(const Duration(days: 1)));
  await addSms(db, 'fp1', 'Rs 500.00 debited from A/c XX1234 at SWIGGY', t0);
  await addSms(db, 'fp3', 'Your A/c XX9999 has an update', t0.add(const Duration(hours: 1)));
  await answer(db, 'sms:fp1:category', 'Food');
}

/// Stand-in for the real parser and ledger (P07–P20): just enough to exercise
/// rebuild and replay. Template v2 also reads the merchant.
Future<void> derive(LedgerDb db, {required int parserVersion}) async {
  final debit = RegExp(r'Rs ([\d,]+\.\d\d) debited from A/c XX(\d{4})');
  final messages = await (db.select(
    db.sms,
  )..orderBy([(s) => OrderingTerm(expression: s.receivedAt), (s) => OrderingTerm(expression: s.fingerprint)])).get();
  for (final m in messages) {
    final key = 'sms:${m.fingerprint}';
    final match = debit.firstMatch(m.body);
    if (match == null) {
      await db
          .into(db.reviewItem)
          .insert(ReviewItemCompanion.insert(subjectKey: key, kind: ReviewKind.unknownSender, payload: '{}'));
      continue;
    }
    final paise = int.parse(match[1]!.replaceAll(RegExp('[,.]'), ''));
    final merchant = parserVersion >= 2 ? (RegExp(r' at ([A-Z]+)').firstMatch(m.body)?[1]) : null;
    final category = await db.answerFor('$key:category');
    final alias = await (db.select(db.accountAlias)..where((a) => a.mask.equals(match[2]!))).getSingle();

    final txnId = await db
        .into(db.economicTxn)
        .insert(
          EconomicTxnCompanion.insert(
            effectKey: key,
            kind: TxnKind.spend,
            status: TxnStatus.confirmed,
            amountPaise: paise,
            eventAt: m.receivedAt,
            localDate: kolkataDate(m.receivedAt),
            merchant: Value(merchant),
            category: Value(category == null ? null : jsonDecode(category) as String),
          ),
        );
    await db
        .into(db.event)
        .insert(
          EventCompanion.insert(
            effectKey: key,
            smsId: Value(m.id),
            txnId: Value(txnId),
            type: EventType.accountDebit,
            status: EventStatus.active,
            parserVersion: parserVersion,
            amountPaise: Value(paise),
            accountMask: Value(match[2]),
            merchant: Value(merchant),
          ),
        );
    await db
        .into(db.posting)
        .insert(
          PostingCompanion.insert(
            effectKey: '$key:0',
            txnId: txnId,
            accountId: alias.accountId,
            amountPaise: -paise,
            eventAt: m.receivedAt,
            localDate: kolkataDate(m.receivedAt),
          ),
        );
  }
}

Future<Map<String, List<Map<String, Object?>>>> dumpDerived(LedgerDb db) async => {
  for (final t in db.derivedTables)
    t.actualTableName: (await db.customSelect('SELECT * FROM ${t.actualTableName} ORDER BY id').get())
        .map((r) => r.data)
        .toList(),
};
