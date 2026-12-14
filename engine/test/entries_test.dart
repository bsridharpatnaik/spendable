// The transaction list, hand entries, "Same as …" and balance fixes (roadmap M3–M5), on
// invented SMS. Each change must survive a full re-read and a backup (a copy of the database).
import 'dart:io';

import 'package:drift/native.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'support.dart';

void main() {
  late LedgerDb db;
  late int icici;
  final inbox = <IncomingSms>[];
  final start = ist('2026-10-10', 9);
  final now = ist('2026-10-16', 12);

  setUp(() async {
    db = openDb();
    inbox.clear();
    icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 1000000, start);
  });
  tearDown(() => db.close());

  Future<Derived> state() async => (await rebuild(db, now)).$2;
  int balance(Derived d) => d.states[icici]!.balance!;

  Future<void> arrive(String sender, String body, DateTime at) async {
    final m = sms(sender, body, at);
    inbox.add(m);
    await read(db, [m], now);
  }

  /// The bank's debit SMS; two of them for one payment carry different references.
  Future<void> debit(String rupees, String date, String ref, {int hour = 10, int minute = 0}) => arrive(
    'ICICIT',
    'ICICI Bank Acct XX512 debited for Rs $rupees on ${date.substring(8)}-Oct-26; SHOP credited. '
        'UPI:$ref. Call 1800XXXXXXX for dispute.',
    ist(date, hour, minute),
  );

  Future<int> handEntry(int paise, String on, {int? account, String? what, String? category}) => addConfig(
    db,
    db.manualEntry,
    ManualEntryCompanion.insert(
      kind: ManualKind.txn,
      accountId: account ?? icici,
      direction: const Value(Direction.outflow),
      amountPaise: paise,
      eventOn: on,
      counterparty: Value(what),
      category: Value(category),
      createdAt: ist(on, 11),
    ),
  );

  /// A full re-read of every SMS adds nothing, and a copy of the database (what a backup file
  /// holds) rebuilds to the same ledger. [check] holds after both.
  Future<void> survives(void Function(Derived d) check) async {
    final again = await ingest(db, kind: SourceKind.inbox, sourceId: 'inbox', messages: inbox, now: now);
    expect(again.fingerprints, isEmpty, reason: 'nothing read twice');
    check(await state());
    final dir = Directory.systemTemp.createTempSync('pfm-copy');
    addTearDown(() => dir.deleteSync(recursive: true));
    await db.customStatement("VACUUM INTO '${dir.path}/ledger.sqlite'");
    final copy = LedgerDb(NativeDatabase(File('${dir.path}/ledger.sqlite')));
    addTearDown(copy.close);
    final (_, restored) = await rebuild(copy, now);
    check(restored);
    expect(await dumpDerived(copy), await dumpDerived(db));
  }

  test('M3 the list holds every posting behind a balance, newest first, with its source', () async {
    final card = await creditCard(
      db,
      'ICICI card',
      'icici',
      statementDay: 30,
      dueDay: 18,
      payFrom: icici,
      cards: [(CardKind.main, '6610', null)],
    );
    await anchor(db, card, BalanceBasis.billedUnpaid, 500000, start);
    await anchor(db, card, BalanceBasis.unbilled, 0, start);
    await debit('100.00', '2026-10-09', '777777777777'); // before the starting balance: history
    await debit('500.00', '2026-10-12', '888888888888');
    await arrive('ICICIT', fixture('F01').body, ist('2026-10-12', 12));
    await handEntry(2000, '2026-10-13', what: 'Locker fee', category: 'Fees and charges');
    final (f, d) = await rebuild(db, now);

    final lines = ledgerEntries(f, d, account: icici);
    expect([for (final e in lines) e.amount], [-2000, -50000, 1000000, -10000]);
    expect([for (final e in lines) e.at], [...lines.map((e) => e.at)]..sort((a, b) => b.compareTo(a)));
    expect(lines.where((e) => e.txn != null), hasLength(d.postings.where((p) => p.accountId == icici).length));
    expect([for (final e in lines) e.counted], [true, true, true, false], reason: 'old SMS stay history');
    expect([for (final e in lines) e.byUser], [true, false, true, false]);
    expect(lines[0].txn!.category, 'Fees and charges');
    expect(smsOf(d, lines[1].txn!).single.body, contains('UPI:888888888888'));
    expect(lines[2].anchors.single.kind, AnchorKind.opening);
    expect(
      lines.where((e) => e.counted).fold(0, (s, e) => s + e.amount),
      balance(d),
      reason: 'the starting balance plus what came after it is the balance',
    );

    final cardLines = ledgerEntries(f, d, account: card);
    expect([for (final e in cardLines) e.amount], [-125000, -500000]);
    expect(d.states[card]!.balance, -625000);
    expect(ledgerEntries(f, d), hasLength(d.txns.length), reason: 'all accounts: one line per movement');
  });

  test('M4 "Same as …": a payment counted twice counts once, survives a re-read and a backup, and undoes', () async {
    await debit('500.00', '2026-10-12', '111111111111');
    await debit('500.00', '2026-10-12', '222222222222', minute: 1);
    var d = await state();
    expect(d.txns, hasLength(2));
    expect(balance(d), 900000);
    final [first, second] = d.txns.values.toList();
    expect(sameCandidates(d, second), [first]);

    final id = await markSame(db, second.key, first.key, now);
    await survives((d) {
      expect(d.txns.keys, [first.key]);
      expect(balance(d), 950000);
      expect(d.sameAs, {second.key: first.key});
      expect(smsOf(d, d.txns[first.key]!), hasLength(2), reason: 'both SMS are its evidence');
    });

    await undoAnswer(db, id, now);
    d = await state();
    expect(d.txns, hasLength(2));
    expect(balance(d), 900000);
  });

  test('M4 a hand entry is edited, confirmed by a later SMS (FR-MAN-04), and deleted', () async {
    final id = await handEntry(25000, '2026-10-12', what: 'Plumber', category: 'Bills');
    var d = await state();
    expect(balance(d), 975000);
    await editConfig(db, db.manualEntry, id, const ManualEntryCompanion(amountPaise: Value(30000)), now);
    d = await state();
    expect(d.txns.keys, ['manual:$id']);
    expect(balance(d), 970000);

    await debit('300.00', '2026-10-13', '333333333333');
    d = await state();
    expect(d.txns, hasLength(2), reason: 'same amount and date are only a candidate');
    expect(balance(d), 940000);
    final smsTxn = d.txns.values.singleWhere((t) => t.key.startsWith('sms:'));
    await markSame(db, 'manual:$id', smsTxn.key, now);
    await survives((d) {
      expect(d.txns.keys, ['manual:$id'], reason: 'only explicit confirmation combines the movements');
      expect(smsOf(d, d.txns['manual:$id']!), hasLength(1));
      expect(d.txns['manual:$id']!.category, 'Bills');
      expect(balance(d), 970000);
    });

    await deleteConfig(db, db.manualEntry, id, now);
    d = await state();
    expect(d.txns.values.single.key, startsWith('sms:'), reason: 'the SMS counts by itself');
    expect(balance(d), 970000);
  });

  test('M4 a hand entry and an SMS days apart are marked the same; the user says which SMS it is', () async {
    final rent = await handEntry(50000, '2026-10-11');
    await debit('500.00', '2026-10-16', '444444444444');
    var d = await state();
    expect(d.txns, hasLength(2), reason: 'more than 3 days apart: not matched by itself');
    final sms = d.txns.values.firstWhere((t) => t.key.startsWith('sms:'));
    expect(sameCandidates(d, d.txns['manual:$rent']!), [sms]);
    await markSame(db, 'manual:$rent', sms.key, now);
    await survives((d) {
      expect(d.txns.keys, ['manual:$rent']);
      expect(d.sameAs, {sms.key: 'manual:$rent'});
      expect(balance(d), 950000);
    });

    // Two SMS of the same amount near one entry: the app asks which, and counts neither meanwhile.
    final dinner = await handEntry(70000, '2026-10-12');
    await debit('700.00', '2026-10-12', '555555555555', hour: 20);
    await debit('700.00', '2026-10-13', '666666666666');
    d = await state();
    final ask = d.reviews['manual:$dinner:sms']!;
    expect(ask.kind, ReviewKind.smsManualDiff);
    expect(ask.payload['dates'], ['2026-10-12', '2026-10-13']);
    expect(balance(d), 740000, reason: 'all established SMS remain counted while waiting');
    final [one, two] = (ask.payload['candidates'] as List).cast<String>();
    final said = await markSame(db, one, 'manual:$dinner', now);
    d = await state();
    expect(d.reviews.containsKey('manual:$dinner:sms'), isFalse);
    expect(d.txns.keys, containsAll(['manual:$dinner', two]));
    expect(balance(d), 810000);
    await undoAnswer(db, said, now);
    await answerReview(db, 'manual:$dinner:sms', 'none', now);
    d = await state();
    expect(d.txns.keys, containsAll(['manual:$dinner', one, two]), reason: 'none of them: all count');
    expect(balance(d), 740000);
  });

  test('an unrelated equal payment never silently confirms a hand entry', () async {
    final manual = await handEntry(50000, '2026-10-12', what: 'Plumber');
    await debit('500.00', '2026-10-13', '987654321001');
    await survives((d) {
      expect(d.txns, hasLength(2));
      expect(balance(d), 900000);
      expect(d.reviews['manual:$manual:sms']!.exposure, 50000);
    });
    await answerReview(db, 'manual:$manual:sms', 'none', now);
    expect(balance(await state()), 900000);
  });

  test('confirming a manual transfer keeps the destination account movement', () async {
    final pnb = await savings(db, 'PNB', 'pnb', '771');
    final au = await savings(db, 'AU', 'au', '203');
    await anchor(db, pnb, BalanceBasis.available, 3000000, start);
    await anchor(db, au, BalanceBasis.available, 0, start);
    await arrive('PNBSMS', fixture('F32').body.replaceAll('10-10-26', '12-10-26'), ist('2026-10-12'));
    await arrive('AUBANK', fixture('F31').body.replaceAll('10-OCT-26', '12-OCT-26'), ist('2026-10-12', 10, 5));
    final manual = await handEntry(2000000, '2026-10-12', account: pnb);
    var d = await state();
    final transfer = d.txns.values.singleWhere((t) => t.kind == TxnKind.transfer);
    await markSame(db, 'manual:$manual', transfer.key, now);
    await survives((d) {
      final t = d.txns['manual:$manual']!;
      expect(t.kind, TxnKind.transfer);
      expect({for (final p in t.postings) p.accountId: p.amount}, {pnb: -2000000, au: 2000000});
      expect(d.states[au]!.available, 8230000, reason: 'the SMS balance already includes the transfer');
      expect(
        d.states[pnb]!.available,
        124000,
        reason: 'confirmation uses bank event time, not later manual-entry time',
      );
    });
  });

  test('M5 fixing a balance counts from then on; earlier SMS stay history and the gap question closes', () async {
    await db.update(db.balanceAnchor).write(BalanceAnchorCompanion(amountPaise: const Value(15000)));
    await arrive('ICICIT', fixture('F96a').body, ist('2026-10-13')); // ₹50 out, balance ₹100
    await arrive('ICICIT', fixture('F96b').body, ist('2026-10-14')); // ₹10 out, balance ₹80: ₹10 missing
    var d = await state();
    expect(balance(d), 8000);
    expect(reviewQueue(d).single.kind, ReviewKind.missingTxn);

    final fixedAt = ist('2026-10-15', 9);
    await correctBalance(db, icici, {BalanceBasis.available: 7000}, fixedAt);
    d = await state();
    expect(balance(d), 7000);
    expect(reviewQueue(d), isEmpty, reason: 'the gap before the fix is history; the fix itself asks nothing');
    expect(reviewQueue(d, history: true).single.kind, ReviewKind.missingTxn);
    final (f, _) = await rebuild(db, now);
    expect([for (final e in ledgerEntries(f, d, account: icici)) e.counted], [true, false, false, true]);

    await removeCorrection(db, icici, fixedAt, now);
    d = await state();
    expect(balance(d), 8000);
    expect(reviewQueue(d), hasLength(1), reason: 'undone: the question is back');

    await correctBalance(db, icici, {BalanceBasis.available: 7000}, fixedAt);
    await arrive(
      'ICICIT',
      'ICICI Bank Acc XX512 debited Rs. 5.00 on 16-Oct-26 InfoUPI.Avl Bal Rs. 65.00',
      ist('2026-10-16'),
    );
    await survives((d) {
      expect(balance(d), 6500, reason: 'later SMS apply on top of the fix');
      expect(reviewQueue(d), isEmpty);
    });
    final (f2, d2) = await rebuild(db, now);
    expect(computeNumbers(f2, d2, now).confidence, Confidence.complete);
  });

  test('M5 a fix confirms an account that had no starting balance', () async {
    final kotak = await savings(db, 'Kotak', 'kotak', '918');
    expect((await state()).states[kotak]!.confirmed, isFalse);
    await correctBalance(db, kotak, {BalanceBasis.available: 120000}, ist('2026-10-15'));
    final s = (await state()).states[kotak]!;
    expect((s.confirmed, s.balance), (true, 120000));
  });

  test('M5 fixing a card sets billed and not billed yet and replaces an estimated bill', () async {
    final card = await creditCard(
      db,
      'ICICI card',
      'icici',
      statementDay: 30,
      dueDay: 18,
      payFrom: icici,
      cards: [(CardKind.main, '6610', null)],
    );
    await anchor(db, card, BalanceBasis.billedUnpaid, 0, ist('2026-09-01'));
    await anchor(db, card, BalanceBasis.unbilled, 0, ist('2026-09-01'));
    await arrive('ICICIT', fixture('F01').body.replaceAll('12-Oct-26', '12-Sep-26'), ist('2026-09-12'));
    var d = await state();
    expect(d.states[card]!.billEstimated, isTrue, reason: 'no statement SMS on the bill day');
    expect(reviewQueue(d).map((r) => r.kind), contains(ReviewKind.confirmEstimatedBill));

    // The card app shows ₹1,300 billed (a fee was never texted) and ₹200 not billed yet.
    await correctBalance(db, card, {
      BalanceBasis.billedUnpaid: 130000,
      BalanceBasis.unbilled: 20000,
    }, ist('2026-10-16', 9));
    await arrive(
      'ICICIT',
      fixture('F01').body.replaceAll('12-Oct-26', '16-Oct-26').replaceAll('1,48,400', '1,47,150'),
      ist('2026-10-16', 10),
    );
    await survives((d) {
      final s = d.states[card]!;
      expect((s.billedUnpaid, s.unbilled), (130000, 145000), reason: 'a spend after the fix is not billed yet');
      expect(s.billEstimated, isFalse);
      final bill = d.occs['cardbill:$card:2026-09-30']!;
      expect((bill.amount, bill.estimated, bill.remaining), (130000, false, 130000));
      expect(reviewQueue(d).map((r) => r.kind), isNot(contains(ReviewKind.confirmEstimatedBill)));
    });
  });
}
