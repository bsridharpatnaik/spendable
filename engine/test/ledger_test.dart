import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'support.dart';

void main() {
  late LedgerDb db;
  setUp(() => db = openDb());
  tearDown(() => db.close());

  Future<Derived> state(DateTime now) async => (await rebuild(db, now)).$2;

  test('C06 a starting balance stops old SMS changing today', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 5000000, ist('2026-10-13', 9));
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Acc XX512 debited Rs. 10,000.00 on 13-Oct-25 InfoUPI.Avl Bal Rs. 60,000.00',
        ist('2025-10-13'),
      ),
    ], ist('2026-10-13', 12));
    final d = await state(ist('2026-10-13', 12));
    expect(d.states[icici]!.balance, 5000000);
    expect(await db.select(db.posting).get(), hasLength(1), reason: 'history kept');
  });

  test('C06 history before the starting balances never makes today an estimate (contract §8)', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 5000000, ist('2026-10-01', 9));
    final now = ist('2026-10-13', 12);
    // A money SMS no template understood, and a spend on a card that isn't set up.
    List<IncomingSms> evidence(String date, String printed) => [
      sms('AD-1CICIT', 'ICICI Bank Acct XX512 debited for Rs 45.00 on $printed; SHOP credited.', ist(date)),
      sms('ICICIT', fixture('F01').body.replaceAll('12-Oct-26', printed), ist(date)),
    ];
    await read(db, evidence('2025-10-12', '12-Oct-25'), now);
    var (f, d) = await rebuild(db, now);
    var n = computeNumbers(f, d, now);
    expect(n.reasons, isEmpty);
    expect(n.confidence, Confidence.complete);
    expect(d.events.where((e) => e.status == EventStatus.needsReview), hasLength(1), reason: 'history kept');
    expect(reviewQueue(d), isEmpty);
    expect(reviewQueue(d, history: true).map((r) => r.kind), [
      ReviewKind.newCard,
    ], reason: 'a message no format reads from before the starting balance never asks');
    expect(notUnderstood(f, d), isEmpty);

    await read(db, evidence('2026-10-12', '12-Oct-26'), now);
    (f, d) = await rebuild(db, now);
    n = computeNumbers(f, d, now);
    expect(n.confidence, Confidence.estimated);
    expect(n.reasons, ['1 message(s) with money not understood yet', '2 item(s) to review']);
    expect(reviewQueue(d).map((r) => r.kind), [
      ReviewKind.newCard,
      ReviewKind.lowConfidence,
    ], reason: 'the same card spent again since; unfamiliar sender now has a review suggestion');
    expect(reviewQueue(d, history: true), isEmpty, reason: 'the old unfamiliar message stays stored, unasked');
    expect(notUnderstood(f, d), hasLength(1));
  });

  test('C07 holds are excluded once; a release is not income', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512', reserve: 1000000, basis: BalanceBasis.ledger);
    await anchor(db, icici, BalanceBasis.ledger, 10000000, ist('2026-10-10', 9));
    await read(db, [
      sms('ICICIT', fixture('F61b').body.replaceAll('15,000', '20,000'), ist('2026-10-11')),
    ], ist('2026-10-11', 12));
    var d = await state(ist('2026-10-11', 12));
    expect(d.states[icici]!.available, 8000000);
    await anchor(db, icici, BalanceBasis.available, 8000000, ist('2026-10-12'), kind: AnchorKind.correction);
    d = await state(ist('2026-10-12', 12));
    expect(d.states[icici]!.available! - 1000000, 7000000, reason: 'usable ₹70k, not ₹50k');
    await read(db, [
      sms('ICICIT', fixture('F61a').body.replaceAll('15,000', '20,000'), ist('2026-10-13')),
    ], ist('2026-10-13', 12));
    d = await state(ist('2026-10-13', 12));
    expect(d.states[icici]!.available, 10000000);
    expect(d.txns, isEmpty, reason: 'hold and release move no money');
  });

  test('C09 a late missing debit consumes the gap and is not deducted twice', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 15000, ist('2026-10-12', 9));
    await read(db, [
      sms('ICICIT', fixture('F96a').body, ist('2026-10-13')),
      sms('ICICIT', fixture('F96b').body, ist('2026-10-14')),
    ], ist('2026-10-14', 12));
    var d = await state(ist('2026-10-14', 12));
    expect(d.states[icici]!.balance, 8000);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.missingTxn).single.payload['amount'], -1000);
    await read(db, [
      sms('ICICIT', 'ICICI Bank Acc XX512 debited Rs. 10.00 on 14-Oct-26 InfoUPI.Avl Bal Rs. 90.00', ist('2026-10-15')),
    ], ist('2026-10-15', 12));
    d = await state(ist('2026-10-15', 12));
    expect(d.states[icici]!.balance, 8000, reason: 'anchor ₹80 stays');
  });

  test('C10/F93 two real purchases survive; repeated evidence counts once', () async {
    await savings(db, 'ICICI', 'icici', '512');
    String debit(String ref) =>
        'ICICI Bank Acct XX512 debited for Rs 500.00 on 13-Oct-26; SHOP credited. UPI:$ref. Call 1800XXXXXXX for dispute.';
    await read(db, [
      sms('AD-ICICIT', debit('111111111111'), ist('2026-10-13', 10, 0)),
      sms('AD-ICICIT', debit('222222222222'), ist('2026-10-13', 10, 1)),
      sms('AX-ICICIT', debit('111111111111'), ist('2026-10-13', 10, 2)),
    ], ist('2026-10-13', 12));
    final d = await state(ist('2026-10-13', 12));
    expect(d.txns, hasLength(2));
    expect(d.events.where((e) => e.status == EventStatus.merged), hasLength(1));
  });

  test('F31/F32 own transfer is one movement with two postings', () async {
    final pnb = await savings(db, 'PNB', 'pnb', '771');
    final au = await savings(db, 'AU', 'au', '203');
    await read(db, [
      sms('PNBSMS', fixture('F32').body, ist('2026-10-10')),
      sms('AUBANK', fixture('F31').body, ist('2026-10-10', 10, 5)),
    ], ist('2026-10-10', 12));
    final d = await state(ist('2026-10-10', 12));
    final t = d.txns.values.single;
    expect(t.kind, TxnKind.transfer);
    expect({for (final p in t.postings) p.accountId: p.amount}, {pnb: -2000000, au: 2000000});
  });

  test('F37 reversal keeps the original debit and links to it', () async {
    await savings(db, 'ICICI', 'icici', '512');
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Acct XX512 debited for Rs 349.00 on 10-Oct-26; EXAMPLE STORE credited. UPI:628312345678. Call 1800XXXXXXX for dispute.',
        ist('2026-10-10'),
      ),
      sms('ICICIT', fixture('F37').body, ist('2026-10-11')),
    ], ist('2026-10-11', 12));
    final d = await state(ist('2026-10-11', 12));
    final reversal = d.txns.values.singleWhere((t) => t.kind == TxnKind.reversal);
    expect(d.txns[reversal.reversesKey], isNotNull);
    expect(d.txns, hasLength(2));
  });

  test('C27 cash pocket: withdraw ₹2k, spend ₹500', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    final pocket = await cash(db);
    await anchor(db, icici, BalanceBasis.available, 1000000, ist('2026-09-01'));
    await read(db, [sms('ICICIT', fixture('F73').body, ist('2026-09-03'))], ist('2026-09-03', 12));
    await addConfig(
      db,
      db.manualEntry,
      ManualEntryCompanion.insert(
        kind: ManualKind.txn,
        accountId: pocket,
        direction: Value(Direction.outflow),
        amountPaise: 50000,
        eventOn: '2026-09-04',
        createdAt: ist('2026-09-04'),
      ),
    );
    final d = await state(ist('2026-09-05'));
    expect(d.states[icici]!.balance, 800000);
    expect(d.states[pocket]!.balance, 150000);
    expect(d.txns.values.where((t) => t.kind == TxnKind.spend).map((t) => t.amount), [50000]);
  });

  group('cards', () {
    late int icici, card;
    setUp(() async {
      icici = await savings(db, 'ICICI', 'icici', '512');
      card = await creditCard(
        db,
        'ICICI card',
        'icici',
        statementDay: 30,
        dueDay: 18,
        payFrom: icici,
        cards: [(CardKind.main, '6610', null), (CardKind.rupay, '6627', null)],
      );
      await anchor(db, card, BalanceBasis.billedUnpaid, 500000, ist('2026-09-01'));
      await anchor(db, card, BalanceBasis.unbilled, 0, ist('2026-09-01'));
    });

    test('C15 carried unpaid ₹5k plus ₹2k new spend is ₹7k, not ₹12k', () async {
      await read(db, [
        sms(
          'ICICIT',
          'INR 2,000.00 spent using ICICI Bank Card XX6610 on 12-Sep-26 on SHOP. Avl Limit: INR 93,000.00',
          ist('2026-09-12'),
        ),
        sms(
          'ICICIT',
          'ICICI Bank Credit Card XX6610 Statement is sent to a***@example.com. Total of Rs 7,000.00 or minimum of Rs 350.00 is due by 18-OCT-26.',
          ist('2026-10-01'),
        ),
      ], ist('2026-10-02'));
      final s = (await state(ist('2026-10-02'))).states[card]!;
      expect(s.debt, 700000);
      expect(s.billedUnpaid, 700000);
    });

    test('C13 payment after cutoff survives a delayed statement', () async {
      await read(db, [
        sms(
          'ICICIT',
          'INR 15,000.00 spent using ICICI Bank Card XX6610 on 12-Sep-26 on SHOP. Avl Limit: INR 80,000.00',
          ist('2026-09-12'),
        ),
        sms(
          'ICICIT',
          'Payment of Rs 10,000.00 has been received on your ICICI Bank Credit Card XX6610 through Bharat Bill Payment System on 02-OCT-26',
          ist('2026-10-02'),
        ),
        sms(
          'ICICIT',
          'ICICI Bank Credit Card XX6610 Statement is sent to a***@example.com. Total of Rs 20,000.00 or minimum of Rs 1,000.00 is due by 18-OCT-26.',
          ist('2026-10-05'),
        ),
      ], ist('2026-10-06'));
      final d = await state(ist('2026-10-06'));
      expect(d.states[card]!.debt, 1000000);
      expect(d.occs['cardbill:$card:2026-09-30']!.remaining, 1000000);
    });

    test('F97 a shared-limit gap across two cards is a capacity question, not debt', () async {
      await read(db, [
        sms('ICICIT', fixture('F97a').body, ist('2026-10-12')),
        sms('ICICIT', fixture('F97b').body, ist('2026-10-13')),
      ], ist('2026-10-13', 12));
      final d = await state(ist('2026-10-13', 12));
      expect(d.reviews.values.where((r) => r.kind == ReviewKind.missingTxn).single.payload['amount'], -50000);
      expect(d.states[card]!.debt, 500000 + 150000);
    });
  });

  test('F136 a fuel surcharge waiver cancels an untexted surcharge: the card owes the spend only', () async {
    final card = await creditCard(
      db,
      'Scapia',
      'federal',
      statementDay: 15,
      dueDay: 4,
      cards: [(CardKind.rupay, null, null)],
    );
    await anchor(db, card, BalanceBasis.billedUnpaid, 0, ist('2026-06-30'));
    await read(db, [
      sms('FEDSCP', fixture('F133').body, ist('2026-07-01')),
      sms('FEDSCP', fixture('F136').body, ist('2026-07-02')),
    ], ist('2026-07-03'));
    expect((await state(ist('2026-07-03'))).states[card]!.debt, 125000);
  });
}
