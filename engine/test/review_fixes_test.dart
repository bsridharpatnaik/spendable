import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late LedgerDb db;
  late int bank;
  final now = ist('2026-10-16', 12);
  setUp(() async {
    db = openDb();
    bank = await savings(db, 'Test Bank', 'icici', '512');
    await anchor(db, bank, BalanceBasis.available, 1000000, ist('2026-10-01'));
  });
  tearDown(() => db.close());

  Future<int> manual(int amount, Direction direction, String date, String merchant) => addConfig(
    db,
    db.manualEntry,
    ManualEntryCompanion.insert(
      kind: ManualKind.txn,
      accountId: bank,
      amountPaise: amount,
      direction: Value(direction),
      eventOn: date,
      counterparty: Value(merchant),
      createdAt: ist(date),
    ),
  );

  test('cumulative refunds cap expense and shared entitlement without losing real credits', () async {
    final buy = await manual(100000, Direction.outflow, '2026-10-11', 'Example Store');
    await rebuild(db, now);
    final person = await addConfig(db, db.person, PersonCompanion.insert(name: 'Example Person', createdAt: now));
    await addConfig(
      db,
      db.share,
      ShareCompanion.insert(
        txnKey: 'manual:$buy',
        personId: person,
        amountPaise: 50000,
        state: ShareState.open,
        createdAt: now,
      ),
    );
    for (final date in ['2026-10-12', '2026-10-13']) {
      final id = await manual(70000, Direction.inflow, date, 'Example Store');
      await answer(db, 'txn:manual:$id:purpose', {'purpose': 'refund'});
      await answer(db, 'txn:manual:$id:refundOf', 'manual:$buy');
    }
    final (f, d) = await rebuild(db, now);
    expect(refundsByPurchase(f, d)['manual:$buy'], 100000);
    expect(expenses(f, d, '2026-10-01', '2026-10-31').single.personal, 0);
    expect(shareOwed(f, d, f.shares.single, refundsByPurchase(f, d)), 0);
    expect(d.states[bank]!.available, 1040000, reason: 'both real credits remain in the bank');
    expect(d.reviews.values.singleWhere((r) => r.kind == ReviewKind.refundAllocation).exposure, 40000);
    final again = (await rebuild(db, now)).$2;
    expect(again.states[bank]!.available, 1040000);
  });

  test('ATM withdrawal without a cash pocket is one Cash expense', () async {
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Acct XX512 debited for Rs 2000.00 on 12-Oct-26; ATM credited. UPI:987654321002. Call 1800XXXXXXX for dispute.',
        ist('2026-10-12'),
      ),
    ], now);
    final (f, d) = await rebuild(db, now);
    expect(d.txns.values.single.kind, TxnKind.cashWithdrawal);
    final list = expenses(f, d, '2026-10-01', '2026-10-31');
    expect(list.single.personal, 200000);
    expect(byCategory(list), {'Cash': 200000});
    expect(d.states[bank]!.available, 800000);
  });

  test('incoming hand credit waits for confirmation instead of doubling usable cash', () async {
    final entry = await manual(50000, Direction.inflow, '2026-10-12', 'Example');
    // A known bank credit template, with no balance snapshot to mask the duplicate.
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Account XX512 is credited with Rs 500.00 on 12-Oct-26 by Account linked to mobile number XXXXX00000. IMPS Ref. no. 623298765432.',
        ist('2026-10-12', 11),
      ),
    ], now);
    final (f, d) = await rebuild(db, now);
    // If this message shape changes, this assertion catches a parser-coverage gap.
    expect(d.txns.values.where((t) => t.eventKeys.isNotEmpty), isNotEmpty);
    expect(d.reviews['manual:$entry:sms']?.payload['manualPending'], true);
    expect(d.txns.containsKey('manual:$entry'), isFalse);
    expect(computeNumbers(f, d, now).usable.amount, 1050000);
  });

  test('CSV quotes labels, blocks formulas, preserves paise and marks pre-opening history', () async {
    await manual(12345, Direction.outflow, '2026-10-12', '=SUM(1,2)');
    await manual(500, Direction.outflow, '2026-09-20', 'Earlier history');
    final (f, d) = await rebuild(db, now);
    final csv = transactionsCsv(f, d, account: bank);
    expect(csv, startsWith('\uFEFFtransaction_id,'));
    expect(csv, contains('-123.45'));
    expect(csv, contains('"\'=SUM(1,2)"'));
    expect(csv, contains('true,"Added by you"'));
    expect(csv, contains('false,"Added by you"'));
    expect(transactionsCsv(f, d, from: '2026-10-13'), isNot(contains('-123.45')));
    final noAccount = transactionsCsv(f, d, account: -1);
    expect(noAccount.split('\r\n'), hasLength(2));
  });
  test('CSV keeps both transfer legs and escapes commas, quotes and line breaks', () async {
    final other = await savings(db, 'Other Example', 'kotak', '918');
    await anchor(db, other, BalanceBasis.available, 0, ist('2026-10-01'));
    await addConfig(
      db,
      db.manualEntry,
      ManualEntryCompanion.insert(
        kind: ManualKind.txn,
        accountId: bank,
        direction: const Value(Direction.outflow),
        counterAccountId: Value(other),
        amountPaise: 10000,
        eventOn: '2026-10-12',
        counterparty: const Value('Example "Cafe",\nNorth'),
        createdAt: ist('2026-10-12'),
      ),
    );
    final (f, d) = await rebuild(db, now);
    final csv = transactionsCsv(f, d);
    expect(csv, contains('-100.00'));
    expect(csv, contains(',100.00,'));
    expect(csv, contains('"Example ""Cafe"",\nNorth"'));
    expect(transactionsCsv(f, d, account: bank), isNot(contains(',100.00,')));
  });
}
