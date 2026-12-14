// Correctness-contract probes (C01–C29, engine side). C06, C07, C09, C10, C13, C15, C27 are in
// ledger_test.dart; C28 and G1–G3 in golden_test.dart. C29's backup file, C30's restore and
// C31–C32 belong to the Android app (phase 2, P02).
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'support.dart';

final start = ist('2026-10-01', 9);
final now = ist('2026-10-13', 12);

void main() {
  late LedgerDb db;
  setUp(() => db = openDb());
  tearDown(() => db.close());

  Future<(Facts, Derived, Numbers)> state([DateTime? at]) async {
    final (f, d) = await rebuild(db, at ?? now);
    return (f, d, computeNumbers(f, d, at ?? now));
  }

  Future<int> iciciWith(int paise, {int reserve = 0}) async {
    final id = await savings(db, 'ICICI', 'icici', '512', reserve: reserve);
    await anchor(db, id, BalanceBasis.available, paise, start);
    return id;
  }

  Future<int> iciciCard({int? payFrom}) async {
    final id = await creditCard(
      db,
      'ICICI card',
      'icici',
      statementDay: 30,
      dueDay: 18,
      payFrom: payFrom,
      cards: [(CardKind.main, '6610', null)],
    );
    await anchor(db, id, BalanceBasis.billedUnpaid, 0, ist('2026-09-15'));
    return id;
  }

  String spend(int rupees, String on, {String merchant = 'SHOP'}) =>
      'INR $rupees.00 spent using ICICI Bank Card XX6610 on $on on $merchant. Avl Limit: INR 2,00,000.00';

  group('C01–C02 shared spending', () {
    late int ravi;
    late String dinner;
    setUp(() async {
      await iciciWith(3000000);
      await savings(db, 'Kotak', 'kotak', '918').then((k) => anchor(db, k, BalanceBasis.available, 0, start));
      await iciciCard();
      ravi = await person(db, 'Ravi', vpa: 'ravi.k@ybl');
      await read(db, [sms('ICICIT', spend(40000, '05-Oct-26'), ist('2026-10-05'))], now);
      dinner = (await db.select(db.economicTxn).get()).single.effectKey;
    });

    test('C01 tagging ₹20k for Ravi leaves N2 at −₹10k; collections are separate', () async {
      final share = await addConfig(
        db,
        db.share,
        ShareCompanion.insert(
          txnKey: dinner,
          personId: ravi,
          amountPaise: 2000000,
          state: ShareState.open,
          createdAt: now,
        ),
      );
      final (_, _, n) = await state();
      expect(n.free.amount, -1000000);
      expect(n.collections.amount, n.safe.amount + 2000000);
      expect(share, isPositive);
    });

    test('C02 collecting ₹5k: N2 −₹5k, receivable ₹15k, no income; a retry is neutral', () async {
      final share = await addConfig(
        db,
        db.share,
        ShareCompanion.insert(
          txnKey: dinner,
          personId: ravi,
          amountPaise: 2000000,
          state: ShareState.open,
          createdAt: now,
        ),
      );
      final msg = sms(
        'KOTAKB',
        'Received Rs.5000.00 in your Kotak Bank AC X918 from ravi.k@ybl on 13-10-26.UPI Ref:628012345601.',
        ist('2026-10-13', 11),
      );
      await read(db, [msg], now);
      final key = (await db.select(db.economicTxn).get()).singleWhere((t) => t.amountPaise == 500000).effectKey;
      await answer(db, 'txn:$key:purpose', {'purpose': 'collection'});
      await answer(db, 'txn:$key:allocations', [
        {'share': share, 'amount': 500000},
      ]);
      var (f, d, n) = await state();
      expect(n.free.amount, -500000);
      expect(receivables(f, d).single.amount, 1500000);
      expect(d.txns.values.where((t) => t.kind == TxnKind.income), isEmpty);
      final before = await dumpDerived(db);
      await read(db, [msg], now);
      expect(await dumpDerived(db), before);
    });
  });

  group('C03–C05 reading', () {
    final t = ist('2026-10-10', 10);
    IncomingSms debit(String ref, int rupees, DateTime at) => sms(
      'ICICIT',
      'ICICI Bank Acct XX512 debited for Rs $rupees.00 on ${kolkataDate(at).substring(8)}-Oct-26; SHOP credited. UPI:$ref. Call 1800XXXXXXX for dispute.',
      at,
    );

    test('C03 a different unseen message at the same timestamp is accepted', () async {
      await iciciWith(10000000);
      await ingest(
        db,
        kind: SourceKind.inbox,
        sourceId: 'inbox',
        messages: [debit('900000000001', 100, t)],
        now: now,
        position: 50,
      );
      final r = await ingest(
        db,
        kind: SourceKind.inbox,
        sourceId: 'inbox',
        messages: [debit('900000000002', 200, t)],
        now: now,
        position: 10,
      );
      expect(r.accepted, 1);
      expect(r.fingerprints, [(await db.select(db.sms).get()).last.fingerprint]);
      expect(await db.select(db.posting).get(), hasLength(2));
      expect((await db.select(db.readPosition).getSingle()).position, 50);
    });

    test('C04 descending file, newer inbox and an overlap re-read equal one clean read', () async {
      final all = [for (var i = 0; i < 6; i++) debit('90000000001$i', 100 + i, t.add(Duration(hours: i)))];
      await iciciWith(10000000);
      await ingest(
        db,
        kind: SourceKind.xmlFile,
        sourceId: 'xml:a',
        messages: all.sublist(0, 5).reversed.toList(),
        now: now,
      );
      await ingest(db, kind: SourceKind.inbox, sourceId: 'inbox', messages: all.sublist(3), now: now); // overlap 3..4
      final clean = openDb();
      addTearDown(clean.close);
      final id = await savings(clean, 'ICICI', 'icici', '512');
      await anchor(clean, id, BalanceBasis.available, 10000000, start);
      await ingest(clean, kind: SourceKind.inbox, sourceId: 'inbox', messages: all, now: now);
      expect(await dumpDerived(db), await dumpDerived(clean));
    });

    test('C05 a read killed before commit leaves nothing; after commit a repeat adds nothing', () async {
      await iciciWith(10000000);
      final batch = [debit('900000000021', 100, t), debit('900000000022', 200, t)];
      await expectLater(
        db.transaction(() async {
          await ingest(db, kind: SourceKind.inbox, sourceId: 'inbox', messages: batch, now: now, position: 2);
          throw StateError('killed');
        }),
        throwsStateError,
      );
      expect(await db.select(db.sms).get(), isEmpty);
      expect(await db.select(db.readPosition).get(), isEmpty);
      await ingest(db, kind: SourceKind.inbox, sourceId: 'inbox', messages: batch, now: now, position: 2);
      final once = await dumpDerived(db);
      final r = await ingest(db, kind: SourceKind.inbox, sourceId: 'inbox', messages: batch, now: now, position: 2);
      expect((r.accepted, r.duplicates), (0, 2));
      expect(r.fingerprints, isEmpty);
      expect(await dumpDerived(db), once);
    });
  });

  test('C08 a falling available limit is capacity, not debt', () async {
    final card = await iciciCard();
    await read(db, [
      sms(
        'ICICIT',
        'INR 1,000.00 spent using ICICI Bank Card XX6610 on 05-Oct-26 on SHOP. Avl Limit: INR 49,000.00',
        ist('2026-10-05'),
      ),
      sms(
        'ICICIT',
        'Your transaction of INR 35,000.00 on ICICI Bank Credit Card XX6610 is declined due to insufficient limit. Limit available: INR 29,000.00',
        ist('2026-10-06'),
      ),
    ], now);
    final (_, d, _) = await state();
    expect(d.states[card]!.debt, 100000);
    final gap = d.reviews.values.singleWhere((r) => r.kind == ReviewKind.missingTxn);
    expect((gap.payload['amount'], gap.exposure), (-2000000, 0));
  });

  test('C11 a minimum payment covers the minimum; full-balance reminders continue', () async {
    final icici = await iciciWith(10000000);
    await iciciCard(payFrom: icici);
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Credit Card XX6610 Statement is sent to a***@example.com. Total of Rs 20,000.00 or minimum of Rs 500.00 is due by 18-OCT-26.',
        ist('2026-10-01'),
      ),
      sms(
        'ICICIT',
        'Payment of Rs 500.00 has been received on your ICICI Bank Credit Card XX6610 through Bharat Bill Payment System on 12-OCT-26',
        ist('2026-10-12'),
      ),
    ], now);
    final (f, d, n) = await state(ist('2026-10-14', 12));
    final bill = d.occs.values.singleWhere((o) => o.kind == OccurrenceKind.cardBill && o.statementDate == '2026-09-30');
    expect(bill.remaining, 1950000);
    expect(bill.minCovered, isTrue);
    final alerts = computeAlerts(f, d, n, ist('2026-10-14', 12)).map((a) => a.type);
    expect(alerts, contains('cardBillDue'));
    expect(alerts, isNot(contains('minimumDue')));
  });

  test('C12 a failed card payment: debit pending, reversal restores cash, bill still due', () async {
    final icici = await iciciWith(10000000);
    final card = await iciciCard(payFrom: icici);
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Credit Card XX6610 Statement is sent to a***@example.com. Total of Rs 10,000.00 or minimum of Rs 500.00 is due by 18-OCT-26.',
        ist('2026-10-01'),
      ),
      sms(
        'ICICIT',
        'ICICI Bank Acct XX512 debited for Rs 10,000.00 on 10-Oct-26; CRED credited. UPI:628300000001. Call 1800XXXXXXX for dispute.',
        ist('2026-10-10'),
      ),
    ], now);
    var (_, d, _) = await state();
    expect(d.txns.values.single.status, TxnStatus.pending);
    expect(d.states[icici]!.balance, 9000000);
    await read(db, [
      sms(
        'ICICIT',
        'Dear Customer, your ICICI Bank Account XXX512 has been credited with Rs 10,000.00 on 11-Oct-26 as reversal of transaction with UPI: 628300000001',
        ist('2026-10-11'),
      ),
    ], now);
    (_, d, _) = await state();
    expect(d.states[icici]!.balance, 10000000);
    expect(d.txns.values.where((t) => t.status == TxnStatus.reversed), hasLength(1));
    expect(d.occs.values.singleWhere((o) => o.statementDate == '2026-09-30').remaining, 1000000);
    expect(d.states[card]!.debt, 1000000);
  });

  test('C14 schedule, mandate, notice, card purchase and statement are one obligation', () async {
    final icici = await iciciWith(10000000);
    final card = await iciciCard(payFrom: icici);
    final item = await addConfig(
      db,
      db.recurringItem,
      RecurringItemCompanion.insert(
        name: 'Example Streaming',
        kind: RecurringKind.subscription,
        amountPaise: 100000,
        frequency: Frequency.monthly,
        nextDue: '2026-10-20',
        payFromAccountId: Value(card),
        createdAt: setupAt,
      ),
    );
    await addConfig(
      db,
      db.mandate,
      MandateCompanion.insert(
        merchant: 'EXAMPLE STREAMING',
        rail: PaymentRail.card,
        maxAmountPaise: const Value(100000),
        accountId: Value(card),
        recurringItemId: Value(item),
        createdAt: setupAt,
      ),
    );
    await read(db, [
      sms(
        'ICICIT',
        'Your account will be debited with Rs 1000 on 20-Oct-26 towards EXAMPLE STREAMING, RRN 628800000001-ICICI Bank.',
        ist('2026-10-17'),
      ),
      sms('ICICIT', spend(1000, '20-Oct-26', merchant: 'EXAMPLE STREAMING'), ist('2026-10-20')),
    ], ist('2026-10-21'));
    final (f, d, n) = await state(ist('2026-10-21'));
    final occs = d.occs.values.where((o) => o.recurringId == item && o.dueDate.startsWith('2026-10')).toList();
    expect(occs.single.settled, isTrue);
    expect(d.occs.values.where((o) => o.kind == OccurrenceKind.notice), isEmpty);
    expect(d.states[card]!.debt, 100000);
    expect(n.safe.lines.where((l) => l.sources.contains(occs.single.key)), isEmpty);
    expect(f, isNotNull);
  });

  group('C16–C18 reserves', () {
    late int item;
    setUp(() async {
      await iciciWith(50000000);
      item = await addConfig(
        db,
        db.recurringItem,
        RecurringItemCompanion.insert(
          name: 'Health insurance',
          kind: RecurringKind.insurance,
          amountPaise: 12000000,
          frequency: Frequency.yearly,
          nextDue: '2027-04-10',
          setAside: const Value(true),
          createdAt: setupAt,
        ),
      );
      await addConfig(
        db,
        db.reserveEntry,
        ReserveEntryCompanion.insert(
          recurringItemId: item,
          kind: ReserveEntryKind.opening,
          amountPaise: 6000000,
          effectiveOn: '2026-09-01',
          createdAt: setupAt,
        ),
      );
    });

    Line? line(Numbers n, String prefix) => n.safe.lines.where((l) => l.label.startsWith(prefix)).firstOrNull;

    test('C16 a funded reserve stays excluded in the next cycle', () async {
      expect(line((await state()).$3, 'Saved for')!.amount, -6000000);
      expect(line((await state(ist('2026-11-13'))).$3, 'Saved for')!.amount, -6000000);
    });

    test('C17 contribution ₹10k; funded ₹70k; paying uses the reserve once', () async {
      expect(line((await state()).$3, 'Set aside for')!.amount, -1000000);
      await addConfig(
        db,
        db.reserveEntry,
        ReserveEntryCompanion.insert(
          recurringItemId: item,
          kind: ReserveEntryKind.contribution,
          amountPaise: 1000000,
          effectiveOn: '2026-10-13',
          createdAt: now,
        ),
      );
      var n = (await state()).$3;
      expect(line(n, 'Saved for')!.amount, -7000000);
      expect(line(n, 'Set aside for'), isNull);
      final due = ist('2027-04-09', 12);
      final before = (await state(due)).$3.safe.amount;
      await read(db, [
        sms(
          'ICICIT',
          'ICICI Bank Acc XX512 debited Rs. 1,20,000.00 on 09-Apr-27 InfoBIL*HEALTH INSURANCE PREMIUM.Avl Bal Rs. 3,80,000.00',
          ist('2027-04-09', 11),
        ),
      ], due);
      n = (await state(due)).$3;
      // The earmark is used once; the only new deduction is next year's first contribution.
      expect(n.safe.amount - line(n, 'Set aside for')!.amount, before, reason: 'no duplicated premium');
      expect(line(n, 'Saved for'), isNull);
    });

    test('C18 a renewal just after payday is reserved once across this month and the plan', () async {
      await addConfig(
        db,
        db.incomeSource,
        IncomeSourceCompanion.insert(
          name: 'Salary',
          fixed: true,
          amountPaise: const Value(17200000),
          dateRule: 'last_working_day',
          accountId: 1,
          createdAt: setupAt,
        ),
      );
      final renewal = await addConfig(
        db,
        db.recurringItem,
        RecurringItemCompanion.insert(
          name: 'Car insurance',
          kind: RecurringKind.insurance,
          amountPaise: 3800000,
          frequency: Frequency.yearly,
          nextDue: '2026-11-12',
          setAside: const Value(true),
          createdAt: setupAt,
        ),
      );
      await addConfig(
        db,
        db.reserveEntry,
        ReserveEntryCompanion.insert(
          recurringItemId: renewal,
          kind: ReserveEntryKind.opening,
          amountPaise: 670800,
          effectiveOn: '2026-10-01',
          createdAt: setupAt,
        ),
      );
      final n = (await state()).$3;
      final now = n.safe.lines.where((l) => l.label == 'Set aside for Car insurance this month').single.amount;
      final later = n.plan.lines.where((l) => l.label.startsWith('Car insurance')).single.amount;
      expect(now + later, -(3800000 - 670800), reason: 'the ₹31,292 gap is reserved once, split over two cycles');
      expect(now, -1564600);
    });
  });

  test('C19 card EMI conversion without tenor keeps principal and invents nothing', () async {
    final card = await iciciCard();
    await read(db, [
      sms('ICICIT', fixture('F22').body, ist('2026-10-01')),
      sms('ICICIT', fixture('F21').body, ist('2026-10-05')),
    ], now);
    final (_, d, n) = await state();
    expect(d.states[card]!.deferredPrincipal, 2499900);
    expect(d.states[card]!.debt, 0);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.emiSchedule), hasLength(1));
    expect(d.txns.keys.where((k) => k.startsWith('cardemi:')), isEmpty);
    expect(n.ownMinusOwe.lines.where((l) => l.label.contains('EMI principal')).single.amount, -2499900);
  });

  test('C19 a card EMI plan bills instalment, fee and GST on statement day; principal leaves deferred', () async {
    final card = await iciciCard();
    await read(db, [
      sms('ICICIT', fixture('F22').body, ist('2026-10-01')),
      sms('ICICIT', fixture('F21').body, ist('2026-10-05')),
    ], now);
    await addConfig(
      db,
      db.cardEmiPlan,
      CardEmiPlanCompanion.insert(
        accountId: card,
        principalPaise: 2499900,
        instalmentPaise: const Value(854230),
        monthsTotal: const Value(3),
        firstPeriod: const Value('2026-10'),
        rateBps: const Value(1500),
        feePaise: const Value(19900),
        createdAt: setupAt,
      ),
    );
    final at = ist('2026-10-30', 9);
    final (_, d, _) = await state(at);
    // Interest ₹312.49 on ₹24,999 at 15%; GST 18% on interest and the ₹199 fee.
    expect(d.states[card]!.debt, 854230 + 19900 + 5625 + 3582);
    expect(d.states[card]!.deferredPrincipal, 2499900 - (854230 - 31249));
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.emiSchedule), isEmpty);
    expect(
      d.occs['cardbill:$card:2026-10-30']!.amount,
      854230 + 19900 + 5625 + 3582,
      reason: 'the bill closing tonight',
    );
  });

  test('on statement day the bill closing tonight is the next bill', () async {
    final card = await iciciCard();
    await read(db, [
      sms('ICICIT', fixture('F01').body.replaceFirst('12-Oct-26', '20-Sep-26'), ist('2026-09-20')),
    ], ist('2026-09-30', 21));
    final (_, d, _) = await state(ist('2026-09-30', 21));
    final o = d.occs['cardbill:$card:2026-09-30']!;
    expect((o.amount, o.dueDate), (125000, '2026-10-18'));
  });

  test('C19 an EMI conversion from before the starting balance adds no principal', () async {
    final card = await iciciCard();
    await read(db, [sms('ICICIT', fixture('F21').body.replaceFirst('05-10-26', '05-08-26'), ist('2026-08-05'))], now);
    final (_, d, _) = await state();
    expect(d.states[card]!.deferredPrincipal, 0);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.emiSchedule), isEmpty);
  });

  test('C20 a balance gap equal to the EMI asks; the EMI stays unpaid', () async {
    final icici = await iciciWith(5000000);
    await addConfig(
      db,
      db.emi,
      EmiCompanion.insert(
        name: 'Car EMI',
        amountPaise: 500000,
        dayOfMonth: 5,
        debitAccountId: icici,
        createdAt: setupAt,
      ),
    );
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Acc XX512 debited Rs. 100.00 on 06-Oct-26 InfoUPI.Avl Bal Rs. 44,900.00',
        ist('2026-10-06'),
      ),
    ], now);
    final (_, d, _) = await state();
    expect(d.occs['emi:1:2026-10']!.settled, isFalse);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.emiMatch), hasLength(1));
  });

  test('C21 one UPI ID, three purposes: identity reused, purposes separate', () async {
    final kotak = await savings(db, 'Kotak', 'kotak', '918');
    await anchor(db, kotak, BalanceBasis.available, 10000000, start);
    final ravi = await person(db, 'Ravi', vpa: 'ravi.k@ybl');
    await read(db, [
      sms(
        'KOTAKB',
        'Sent Rs.5000.00 from Kotak Bank AC X918 to ravi.k@ybl on 02-10-26.UPI Ref 628100000001. Not you, example.link',
        ist('2026-10-02'),
      ),
      sms(
        'KOTAKB',
        'Received Rs.2000.00 in your Kotak Bank AC X918 from ravi.k@ybl on 05-10-26.UPI Ref:628100000002.',
        ist('2026-10-05'),
      ),
      sms(
        'KOTAKB',
        'Sent Rs.500.00 from Kotak Bank AC X918 to ravi.k@ybl on 07-10-26.UPI Ref 628100000003. Not you, example.link',
        ist('2026-10-07'),
      ),
    ], now);
    var (_, d, _) = await state();
    Txn txn(int paise) => d.txns.values.singleWhere((t) => t.amount == paise);
    expect(d.txns.values.map((t) => t.personId).toSet(), {ravi});
    await classifyTxn(db, txn(500000), TxnKind.lending, now, personId: ravi);
    final loan = (await db.select(db.udhaar).get()).single.id;
    await answer(db, 'txn:${txn(200000).key}:purpose', {'purpose': 'repayment'});
    await answer(db, 'txn:${txn(200000).key}:allocations', [
      {'udhaar': loan, 'amount': 200000},
    ]);
    await classifyTxn(db, txn(50000), TxnKind.spend, now, personId: ravi);
    (_, d, _) = await state();
    expect([txn(500000).kind, txn(200000).kind, txn(50000).kind], [TxnKind.lending, TxnKind.repayment, TxnKind.spend]);
    expect(await db.select(db.learnedRule).get(), isEmpty, reason: 'no permanent purpose for the payee');
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.payeeType), isEmpty);
  });

  test('C22 refund on a shared purchase cuts both shares in proportion', () async {
    final card = await iciciCard();
    final ravi = await person(db, 'Ravi');
    await read(db, [sms('ICICIT', spend(3000, '05-Oct-26', merchant: 'PHARMACY'), ist('2026-10-05'))], now);
    final key = (await db.select(db.economicTxn).get()).single.effectKey;
    await addConfig(
      db,
      db.share,
      ShareCompanion.insert(txnKey: key, personId: ravi, amountPaise: 200000, state: ShareState.open, createdAt: now),
    );
    await read(db, [
      sms(
        'ICICIT',
        'Dear Customer, a refund of Rs 1,000.00 from PHARMACY is credited to ICICI Bank Credit Card XX6610',
        ist('2026-10-08'),
      ),
    ], now);
    // No reviewed ICICI card-refund template: the generic guess waits for review. Record the refund by hand.
    await addConfig(
      db,
      db.manualEntry,
      ManualEntryCompanion.insert(
        kind: ManualKind.txn,
        accountId: card,
        direction: const Value(Direction.inflow),
        amountPaise: 100000,
        eventOn: '2026-10-08',
        counterparty: const Value('PHARMACY'),
        createdAt: ist('2026-10-08'),
      ),
    );
    final refundKey = (await db.select(db.manualEntry).get()).single.id;
    await answer(db, 'txn:manual:$refundKey:purpose', {'purpose': 'refund'});
    await answer(db, 'txn:manual:$refundKey:refundOf', key);
    final (f, d, _) = await state();
    expect(d.states[card]!.debt, 200000);
    expect(receivables(f, d).single.amount, 133333);
    expect(expenses(f, d, '2026-10-01', '2026-10-31').single.personal, 66667);
  });

  test('C23 an allocation beyond the receipt is refused; the receipt applies once', () async {
    final kotak = await savings(db, 'Kotak', 'kotak', '918');
    await anchor(db, kotak, BalanceBasis.available, 0, start);
    final anil = await person(db, 'Anil', vpa: 'anil.k@okaxis');
    final a = await addConfig(
      db,
      db.udhaar,
      UdhaarCompanion.insert(
        personId: anil,
        direction: UdhaarDirection.given,
        amountPaise: 300000,
        term: UdhaarTerm.short,
        openedOn: '2026-09-01',
        createdAt: setupAt,
      ),
    );
    final b = await addConfig(
      db,
      db.udhaar,
      UdhaarCompanion.insert(
        personId: anil,
        direction: UdhaarDirection.given,
        amountPaise: 300000,
        term: UdhaarTerm.short,
        openedOn: '2026-09-02',
        createdAt: setupAt,
      ),
    );
    await read(db, [sms('KOTAKB', fixture('F29').body.replaceAll('2500.00', '5000.00'), ist('2026-10-11'))], now);
    final key = (await db.select(db.economicTxn).get()).single.effectKey;
    await answer(db, 'txn:$key:purpose', {'purpose': 'repayment'});
    await answer(db, 'txn:$key:allocations', [
      {'udhaar': a, 'amount': 300000},
      {'udhaar': b, 'amount': 200000},
      {'udhaar': b, 'amount': 100},
    ]);
    final (_, d, _) = await state();
    expect(d.allocs.fold(0, (s, x) => s + x.amount), 500000);
    expect(d.reviews.containsKey('txn:$key:allocations'), isTrue);
    expect(d.states[kotak]!.balance, 500000);
  });

  test('C24 converting a share keeps one asset; writing it off changes position once', () async {
    await iciciWith(1000000);
    await iciciCard();
    final ravi = await person(db, 'Ravi');
    await read(db, [sms('ICICIT', spend(3000, '05-Oct-26'), ist('2026-10-05'))], now);
    final key = (await db.select(db.economicTxn).get()).single.effectKey;
    final share = await addConfig(
      db,
      db.share,
      ShareCompanion.insert(txnKey: key, personId: ravi, amountPaise: 200000, state: ShareState.open, createdAt: now),
    );
    final before = (await state()).$3;
    await editConfig(db, db.share, share, const ShareCompanion(state: Value(ShareState.converted)), now);
    await addConfig(
      db,
      db.udhaar,
      UdhaarCompanion.insert(
        personId: ravi,
        direction: UdhaarDirection.given,
        amountPaise: 200000,
        term: UdhaarTerm.long,
        openedOn: '2026-10-13',
        shareId: Value(share),
        createdAt: now,
      ),
    );
    var n = (await state()).$3;
    expect(
      (n.safe.amount, n.collections.amount, n.ownMinusOwe.amount),
      (before.safe.amount, before.collections.amount, before.ownMinusOwe.amount),
    );
    final loan = (await db.select(db.udhaar).get()).single.id;
    await deleteConfig(db, db.udhaar, loan, now);
    await editConfig(db, db.share, share, const ShareCompanion(state: Value(ShareState.writtenOff)), now);
    n = (await state()).$3;
    expect(n.safe.amount, before.safe.amount);
    expect(n.ownMinusOwe.amount, before.ownMinusOwe.amount - 200000);
    final (f, d, _) = await state();
    expect(expenses(f, d, '2026-10-01', '2026-10-31').single.personal, 300000);
  });

  group('C25 who paid the card', () {
    late int icici, card;
    setUp(() async {
      icici = await iciciWith(10000000);
      card = await iciciCard(payFrom: icici);
      await read(db, [sms('ICICIT', spend(5000, '05-Oct-26'), ist('2026-10-05'))], now);
    });

    test('another card moves the liability', () async {
      final hdfc = await creditCard(
        db,
        'HDFC card',
        'hdfc',
        statementDay: 20,
        dueDay: 10,
        cards: [(CardKind.main, '3815', null)],
      );
      await anchor(db, hdfc, BalanceBasis.billedUnpaid, 0, start);
      await addConfig(
        db,
        db.manualEntry,
        ManualEntryCompanion.insert(
          kind: ManualKind.txn,
          accountId: card,
          direction: const Value(Direction.inflow),
          amountPaise: 500000,
          counterAccountId: Value(hdfc),
          eventOn: '2026-10-10',
          createdAt: ist('2026-10-10'),
        ),
      );
      final (_, d, _) = await state();
      expect((d.states[card]!.debt, d.states[hdfc]!.debt), (0, 500000));
    });

    test('a friend paying asks gift or debt; a debt is recorded once', () async {
      final ravi = await person(db, 'Ravi');
      await addConfig(
        db,
        db.manualEntry,
        ManualEntryCompanion.insert(
          kind: ManualKind.txn,
          accountId: card,
          direction: const Value(Direction.inflow),
          amountPaise: 500000,
          personId: Value(ravi),
          eventOn: '2026-10-10',
          createdAt: ist('2026-10-10'),
        ),
      );
      var (_, d, n) = await state();
      expect(d.reviews.values.where((r) => r.kind == ReviewKind.paymentSource), hasLength(1));
      expect(n.confidence, Confidence.estimated);
      await classifyTxn(
        db,
        d.txns.values.singleWhere((t) => t.key.startsWith('manual:')),
        TxnKind.borrowing,
        now,
        personId: ravi,
      );
      await answer(db, 'txn:${d.txns.values.singleWhere((t) => t.key.startsWith('manual:')).key}:thirdParty', 'debt');
      (_, d, n) = await state();
      expect(d.states[card]!.debt, 0);
      expect(n.ownMinusOwe.lines.where((l) => l.label == 'Udhaar you owe').single.amount, -500000);
    });

    test('a receipt with no source is not guessed', () async {
      await read(db, [
        sms(
          'ICICIT',
          'Payment of Rs 5,000.00 has been received on your ICICI Bank Credit Card XX6610 through Bharat Bill Payment System on 10-OCT-26',
          ist('2026-10-10'),
        ),
      ], now);
      final (_, d, n) = await state();
      expect(d.states[icici]!.balance, 10000000, reason: 'no invented source debit');
      expect(d.reviews.values.where((r) => r.kind == ReviewKind.paymentSource), hasLength(1));
      expect(n.confidence, Confidence.estimated);
    });
  });

  group('C26 salary timing', () {
    Future<void> setUpSalary() async {
      final icici = await iciciWith(10000000);
      await addConfig(
        db,
        db.incomeSource,
        IncomeSourceCompanion.insert(
          name: 'Salary',
          fixed: true,
          amountPaise: const Value(17200000),
          dateRule: 'last_working_day',
          accountId: icici,
          createdAt: setupAt,
        ),
      );
    }

    test('no salary configured: a labelled 30-day horizon and no daily figure', () async {
      await iciciWith(10000000);
      final n = (await state()).$3;
      expect((n.horizon.kind, n.horizon.end, n.perDay), (HorizonKind.thirtyDays, '2026-11-12', null));
    });

    test('overdue salary: waiting, rolling horizon, no daily figure', () async {
      await setUpSalary();
      final n = (await state(ist('2026-11-02', 12))).$3;
      expect(n.horizon.kind, HorizonKind.awaitingSalary);
      expect(n.perDay, isNull);
      expect(n.horizon.end, '2026-11-09');
    });

    test('salary day before it lands: no early cash, no division by zero', () async {
      await setUpSalary();
      final n = (await state(ist('2026-10-30', 8))).$3;
      expect(n.horizon.kind, HorizonKind.salaryToday);
      expect(n.perDay, isNull);
      expect(n.usable.amount, 10000000);
    });
  });

  test('C29 secrets never reach storage; a spoofed sender stays unconfirmed', () async {
    await iciciWith(10000000);
    final messages = [
      for (final f in fixtures)
        IncomingSms(sender: f.sender, receivedAt: ist('2026-10-10'), body: f.body, sourceRecordId: f.id, sent: f.sent),
      sms(
        'AD-1CICIT',
        'ICICI Bank Acct XX512 debited for Rs 9,999.00 on 10-Oct-26; SCAM credited. UPI:666666666666.',
        ist('2026-10-10'),
      ),
    ];
    final r = await read(db, messages, now);
    expect(r.ignored[IgnoreReason.otp], fixtures.where((f) => f.drop == IgnoreReason.otp).length);
    expect(r.ignored[IgnoreReason.personal], 1);
    expect(r.ignored[IgnoreReason.sent], 1);
    final dump =
        (await db.customSelect("SELECT group_concat(body, ' ') AS b FROM sms").getSingle()).data['b'] as String;
    const secrets = ['code 123456', '123456 is the OTP', 'DAC 4321', 'Cardless', 'sending ₹500', '482913'];
    for (final secret in secrets) {
      expect(dump, isNot(contains(secret)));
    }
    for (final t in [...db.allTables]) {
      final rows = (await db.customSelect('SELECT * FROM ${t.actualTableName}').get())
          .map((x) => x.data.values.join(' '))
          .join(' ');
      for (final secret in secrets) {
        expect(rows, isNot(contains(secret)), reason: t.actualTableName);
      }
    }
    final (_, d, n) = await state();
    expect(n.confidence, isNot(Confidence.complete), reason: 'unreviewed money keeps the headline an estimate');
    final spoof = d.events.singleWhere((e) => e.body.contains('SCAM'));
    expect(spoof.status, EventStatus.needsReview);
    expect(d.txns.values.where((t) => t.amount == 999900), isEmpty);
    expect(
      () => db
          .into(db.sms)
          .insert(
            SmsCompanion.insert(
              fingerprint: 'x',
              sender: 'X',
              receivedAt: now,
              body: 'ok',
              sourceId: 's',
              sourceRecordId: 'r',
              readAt: now,
            ),
          ),
      returnsNormally,
    );
  });

  test('C30 (phase 1) rebuild after answers is identical and keeps them', () async {
    await iciciWith(10000000);
    final kotak = await savings(db, 'Kotak', 'kotak', '918');
    await anchor(db, kotak, BalanceBasis.available, 0, start);
    await read(db, [sms('KOTAKB', fixture('F30').body, ist('2026-10-11'))], now);
    final key = (await db.select(db.economicTxn).get()).single.effectKey;
    await answer(db, 'txn:$key:purpose', {'purpose': 'income'});
    await rebuild(db, now);
    final first = await dumpDerived(db);
    await rebuild(db, now);
    expect(await dumpDerived(db), first);
    expect((await state()).$2.txns[key]!.kind, TxnKind.income);
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    expect(NativeDatabase.memory, isNotNull);
  });
}
