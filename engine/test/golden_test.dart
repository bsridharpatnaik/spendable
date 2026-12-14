// Requirements §12 golden scenarios G1–G3 (synthetic), executed through config, intake,
// review answers and payments; numbers read back from a rebuilt ledger.
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'support.dart';

final now = ist('2026-10-13', 12);
final opening = ist('2026-10-13', 9);

Future<Numbers> numbers(LedgerDb db, [DateTime? at]) async {
  final (f, d) = await rebuild(db, at ?? now);
  return computeNumbers(f, d, at ?? now);
}

Future<int> recurring(
  LedgerDb db,
  String name,
  int paise,
  String nextDue, {
  Frequency frequency = Frequency.monthly,
  int? payFrom,
  bool setAside = false,
  RecurringKind kind = RecurringKind.bill,
}) => addConfig(
  db,
  db.recurringItem,
  RecurringItemCompanion.insert(
    name: name,
    kind: kind,
    amountPaise: paise,
    frequency: frequency,
    nextDue: nextDue,
    payFromAccountId: Value(payFrom),
    setAside: Value(setAside),
    createdAt: setupAt,
  ),
);

Future<int> income(LedgerDb db, int account) => addConfig(
  db,
  db.incomeSource,
  IncomeSourceCompanion.insert(
    name: 'Salary',
    fixed: true,
    amountPaise: const Value(17200000),
    dateRule: 'last_working_day',
    accountId: account,
    createdAt: setupAt,
  ),
);

Future<int> reserve(LedgerDb db, int item, ReserveEntryKind kind, int paise, String on) => addConfig(
  db,
  db.reserveEntry,
  ReserveEntryCompanion.insert(
    recurringItemId: item,
    kind: kind,
    amountPaise: paise,
    effectiveOn: on,
    createdAt: setupAt,
  ),
);

void main() {
  late LedgerDb db;
  setUp(() => db = openDb());
  tearDown(() => db.close());

  group('G1 baseline 13 Oct, salary 30 Oct', () {
    late int icici, kotak, iciciCard, ravi;
    setUp(() async {
      icici = await savings(db, 'ICICI Savings', 'icici', '512', reserve: 1000000);
      kotak = await savings(db, 'Kotak Savings', 'kotak', '918', reserve: 500000);
      await anchor(db, icici, BalanceBasis.available, 15000000, opening);
      await anchor(db, kotak, BalanceBasis.available, 5800000, opening);
      iciciCard = await creditCard(
        db,
        'ICICI card',
        'icici',
        statementDay: 30,
        dueDay: 18,
        payFrom: icici,
        cards: [(CardKind.main, '6610', null)],
      );
      final hdfcCard = await creditCard(
        db,
        'HDFC card',
        'hdfc',
        statementDay: 20,
        dueDay: 10,
        payFrom: icici,
        cards: [(CardKind.main, '3815', null)],
      );
      await anchor(db, iciciCard, BalanceBasis.billedUnpaid, 4218000, opening);
      await anchor(db, iciciCard, BalanceBasis.unbilled, 2000000, opening);
      await anchor(db, hdfcCard, BalanceBasis.billedUnpaid, 2469000, opening);
      await anchor(db, hdfcCard, BalanceBasis.unbilled, 1443500, opening);
      final anil = await person(db, 'Anil');
      ravi = await person(db, 'Ravi', vpa: 'ravi.k@ybl');
      await addConfig(
        db,
        db.udhaar,
        UdhaarCompanion.insert(
          personId: anil,
          direction: UdhaarDirection.taken,
          amountPaise: 1500000,
          term: UdhaarTerm.short,
          returnNow: const Value(true),
          openedOn: '2026-10-01',
          createdAt: setupAt,
        ),
      );
      await recurring(db, 'Electricity', 234000, '2026-10-22', payFrom: icici);
      await recurring(db, 'Airtel', 117800, '2026-10-26', payFrom: icici);
      await recurring(db, 'Maid', 490500, '2026-10-25');
      final insurance = await recurring(
        db,
        'Health insurance',
        8049600,
        '2027-10-01',
        frequency: Frequency.yearly,
        setAside: true,
        kind: RecurringKind.insurance,
      );
      await reserve(db, insurance, ReserveEntryKind.contribution, 670800, '2026-10-01');
      await income(db, icici);
    });

    test('N1, N2, N3 and the daily figure', () async {
      final n = await numbers(db);
      expect(n.usable.amount, 19300000);
      expect(n.free.amount, 7669500);
      expect(n.safe.amount, 6156400);
      expect(n.daysToSalary, 17);
      expect(n.perDay! ~/ 100, 3621);
      expect(n.confidence, Confidence.complete, reason: n.reasons.join('; '));
    });

    test('shared spend, collection, card payment and borrowing', () async {
      await read(db, [
        sms(
          'ICICIT',
          'INR 3,000.00 spent using ICICI Bank Card XX6610 on 13-Oct-26 on DINNER PLACE. Avl Limit: INR 50,000.00',
          ist('2026-10-13', 10),
        ),
      ], now);
      final before = await numbers(db);
      final dinner = (await db.select(db.economicTxn).get()).single.effectKey;

      // Mark ₹2,000 of the already recorded ₹3,000 for Ravi.
      final share = await addConfig(
        db,
        db.share,
        ShareCompanion.insert(
          txnKey: dinner,
          personId: ravi,
          amountPaise: 200000,
          state: ShareState.open,
          createdAt: now,
        ),
      );
      var n = await numbers(db);
      expect(n.safe.amount, before.safe.amount);
      expect(n.collections.amount - n.safe.amount, 200000);
      var (f, d) = await rebuild(db, now);
      expect(expenses(f, d, '2026-10-01', '2026-10-31').single.personal, 100000);

      // Ravi pays back ₹2,000 into Kotak.
      final later = ist('2026-10-13', 15);
      await read(db, [
        sms(
          'KOTAKB',
          'Received Rs.2000.00 in your Kotak Bank AC X918 from ravi.k@ybl on 13-10-26.UPI Ref:628012345699.',
          ist('2026-10-13', 14),
        ),
      ], later);
      final credit = (await db.select(db.economicTxn).get()).where((t) => t.amountPaise == 200000).single.effectKey;
      await answer(db, 'txn:$credit:purpose', {'purpose': 'collection'});
      await answer(db, 'txn:$credit:allocations', [
        {'share': share, 'amount': 200000},
      ]);
      n = await numbers(db, later);
      expect(n.safe.amount, before.safe.amount + 200000);
      expect(n.collections.amount - n.safe.amount, 0);
      (f, d) = await rebuild(db, later);
      expect(d.txns.values.where((t) => t.kind == TxnKind.income), isEmpty);
      final beforePayment = n.safe.amount;

      // Pay the ICICI card bill from ICICI savings; both legs seen and linked.
      final paid = ist('2026-10-14', 11);
      await read(db, [
        sms(
          'ICICIT',
          'ICICI Bank Acc XX512 debited Rs. 42,180.00 on 14-Oct-26 InfoBIL*CRED CARD PAYMENT.Avl Bal Rs. 1,07,820.00',
          ist('2026-10-14', 9),
        ),
        sms(
          'ICICIT',
          'Payment of Rs 42,180.00 has been received on your ICICI Bank Credit Card XX6610 through Bharat Bill Payment System on 14-OCT-26',
          ist('2026-10-14', 10),
        ),
      ], paid);
      (f, d) = await rebuild(db, paid);
      final receipt = d.txns.values.singleWhere((t) => t.kind == TxnKind.cardPayment && t.postings.single.amount > 0);
      final debit = d.txns.values.singleWhere((t) => t.kind == TxnKind.cardPayment && t.postings.single.amount < 0);
      await answer(db, 'match:${receipt.key}', debit.key);
      n = await numbers(db, paid);
      expect(n.safe.amount, beforePayment);
      (f, d) = await rebuild(db, paid);
      expect(d.txns.values.where((t) => t.kind == TxnKind.cardPayment).single.postings, hasLength(2));
      expect(d.states[iciciCard]!.billedUnpaid, 0);

      // An old long-term debt recorded without cash moving.
      final mother = await person(db, 'Mother');
      final n5 = n.ownMinusOwe.amount;
      await addConfig(
        db,
        db.udhaar,
        UdhaarCompanion.insert(
          personId: mother,
          direction: UdhaarDirection.taken,
          amountPaise: 100000000,
          term: UdhaarTerm.long,
          openedOn: '2025-01-01',
          createdAt: paid,
        ),
      );
      n = await numbers(db, paid);
      expect(n.safe.amount, beforePayment);
      expect(n.ownMinusOwe.amount, n5 - 100000000);

      // New borrowing actually received.
      final borrowed = ist('2026-10-15', 11);
      await read(db, [
        sms(
          'KOTAKB',
          'Rs. 1000000.00 credited to your Kotak Bank a/c XX918 via NEFT from beneficiary SOME LENDER. UTR Ref. HDFCH00999999999',
          ist('2026-10-15', 10),
        ),
      ], borrowed);
      final loanKey = (await db.select(db.economicTxn).get()).singleWhere((t) => t.amountPaise == 100000000).effectKey;
      await addConfig(
        db,
        db.udhaar,
        UdhaarCompanion.insert(
          personId: mother,
          direction: UdhaarDirection.taken,
          amountPaise: 100000000,
          term: UdhaarTerm.long,
          openedOn: '2026-10-15',
          fundingTxnKey: Value(loanKey),
          createdAt: borrowed,
        ),
      );
      final n2 = await numbers(db, borrowed);
      expect(n2.usable.amount - n.usable.amount, 100000000);
      expect(n2.ownMinusOwe.amount, n.ownMinusOwe.amount, reason: 'cash and liability both +₹10L');
      (f, d) = await rebuild(db, borrowed);
      expect(d.txns[loanKey]!.kind, TxnKind.borrowing);
    });
  });

  test('G2 next-cycle plan is −₹10,210 because the renewal is not fully funded', () async {
    final start = ist('2026-09-30', 0);
    final icici = await savings(db, 'ICICI Savings', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 30000000, start);
    final iciciCard = await creditCard(
      db,
      'ICICI card',
      'icici',
      statementDay: 30,
      dueDay: 18,
      payFrom: icici,
      cards: [(CardKind.main, '6610', null)],
    );
    final hdfcCard = await creditCard(
      db,
      'HDFC card',
      'hdfc',
      statementDay: 20,
      dueDay: 10,
      payFrom: icici,
      cards: [(CardKind.main, '3815', null)],
    );
    await anchor(db, iciciCard, BalanceBasis.unbilled, 2000000, opening);
    await anchor(db, hdfcCard, BalanceBasis.unbilled, 1443500, opening);
    for (final (name, paise, day) in [
      ('Home loan', 6430000, 5),
      ('Housing loan', 2000000, 11),
      ('PNB loan', 1570000, 10),
    ]) {
      await addConfig(
        db,
        db.emi,
        EmiCompanion.insert(name: name, amountPaise: paise, dayOfMonth: day, debitAccountId: icici, createdAt: setupAt),
      );
    }
    await recurring(db, 'Electricity', 234000, '2026-10-22', payFrom: icici);
    await recurring(db, 'Airtel', 117800, '2026-10-26', payFrom: icici);
    await recurring(db, 'Rent', 1296500, '2026-11-01', payFrom: icici);
    // ₹48,352 used. Its interest is the lender's to charge, not estimated here (it was ≈ ₹616,
    // −₹10,826, until 2026-10-24).
    final od = await overdraft(db, 'Bajaj flexi', 'bajaj_finance', 'P400PSP0123456', limit: 50000000);
    await anchor(db, od, BalanceBasis.outstanding, 4835200, start);
    final insurance = await recurring(
      db,
      'Health insurance',
      3800000,
      '2026-11-12',
      frequency: Frequency.yearly,
      setAside: true,
      kind: RecurringKind.insurance,
    );
    await reserve(db, insurance, ReserveEntryKind.opening, 670800, '2026-09-01');
    await reserve(db, insurance, ReserveEntryKind.contribution, 670800, '2026-10-30');
    await income(db, icici);

    final n = await numbers(db);
    expect((n.plan.amount / 100).round(), -10210, reason: n.plan.lines.join('\n'));
    expect(n.plan.lines.where((l) => l.label.contains('still to fund')).single.amount, -2458400);
    expect(n.odPutBack, 0, reason: 'no OD put-back from a deficit');
  });

  test('G3 Kotak floor shortfall ₹2,440; a transfer restores it and leaves N3 unchanged', () async {
    final icici = await savings(db, 'ICICI Savings', 'icici', '512');
    final kotak = await savings(db, 'Kotak Savings', 'kotak', '918', reserve: 500000);
    await anchor(db, icici, BalanceBasis.available, 10000000, opening);
    await anchor(db, kotak, BalanceBasis.available, 2120000, opening);
    final scapia = await creditCard(
      db,
      'Scapia',
      'federal',
      statementDay: 1,
      dueDay: 21,
      payFrom: kotak,
      cards: [(CardKind.main, null, null)],
    );
    await anchor(db, scapia, BalanceBasis.billedUnpaid, 1864000, opening);
    await income(db, icici);
    var n = await numbers(db);
    var (f, d) = await rebuild(db, now);
    final p = projections(f, d, n, now).singleWhere((p) => p.accountId == kotak);
    expect(p.shortfall, 244000);
    expect(p.lowestDate, '2026-10-21');
    final plan = paydayChecklist(f, d, n, now).singleWhere((t) => t.to == kotak);
    expect((plan.from, plan.amount), (icici, 244000));
    final safe = n.safe.amount;

    // C28: two partial transfers tick the line only once coverage is real.
    Future<void> move(int paise, String day) => addConfig(
      db,
      db.manualEntry,
      ManualEntryCompanion.insert(
        kind: ManualKind.txn,
        accountId: icici,
        direction: const Value(Direction.outflow),
        amountPaise: paise,
        counterAccountId: Value(kotak),
        eventOn: day,
        createdAt: ist(day, 11),
      ),
    );
    await move(100000, '2026-10-13');
    n = await numbers(db);
    (f, d) = await rebuild(db, now);
    expect(paydayChecklist(f, d, n, now).singleWhere((t) => t.to == kotak).need, 144000);
    await move(144000, '2026-10-13');
    n = await numbers(db);
    (f, d) = await rebuild(db, now);
    expect(paydayChecklist(f, d, n, now).singleWhere((t) => t.to == kotak).covered, isTrue);
    expect(n.safe.amount, safe);
  });

  test('C28 a source that cannot fund shows a shortage, not an instruction', () async {
    final icici = await savings(db, 'ICICI Savings', 'icici', '512');
    final kotak = await savings(db, 'Kotak Savings', 'kotak', '918', reserve: 500000);
    await anchor(db, icici, BalanceBasis.available, 100000, opening);
    await anchor(db, kotak, BalanceBasis.available, 2120000, opening);
    final scapia = await creditCard(
      db,
      'Scapia',
      'federal',
      statementDay: 1,
      dueDay: 21,
      payFrom: kotak,
      cards: [(CardKind.main, null, null)],
    );
    await anchor(db, scapia, BalanceBasis.billedUnpaid, 1864000, opening);
    final (f, d) = await rebuild(db, now);
    final n = computeNumbers(f, d, now);
    final t = paydayChecklist(f, d, n, now).singleWhere((t) => t.to == kotak);
    expect((t.amount, t.shortage), (100000, 144000));
  });
}
