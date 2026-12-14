// Teaching the app a message (roadmap M2, §5a). Invented bank, sender, text and amounts only.
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'support.dart';

final now = ist('2026-10-16', 12);

const bank = 'AD-XYZBNK-S';
const first =
    'Dear Customer, Rs.1,250.00 debited from A/c XX4321 on 14-Oct-26 to QUICKMART STORES. '
    'UPI Ref 612345678901. Not you? Call 18001234567 -XYZ Bank';
const second =
    'Dear Customer, Rs.80.00 debited from A/c XX4321 on 15-Oct-26 to TEA POINT. '
    'UPI Ref 612345678999. Not you? Call 18001234567 -XYZ Bank';

/// The span of [text] in [body], as if the user tapped those words.
Span tap(String body, String text) {
  final i = body.indexOf(text);
  if (i < 0) throw ArgumentError(text);
  return (start: i, end: i + text.length);
}

void main() {
  late LedgerDb db;
  late int xyz;
  setUp(() async {
    db = openDb();
    xyz = await savings(db, 'XYZ savings', 'xyz', '4321');
    await anchor(db, xyz, BalanceBasis.available, 5000000, setupAt);
  });
  tearDown(() => db.close());

  Future<SmsData> stored(Facts f, String body) async => f.sms.firstWhere((s) => s.body == body);

  Future<TaughtFormat> teachFirst() async {
    await read(db, [sms(bank, first, ist('2026-10-14', 9)), sms(bank, second, ist('2026-10-15', 18))], now);
    final f = await Facts.load(db);
    final example = await stored(f, first);
    return teach(
      f,
      example,
      accountId: xyz,
      direction: Direction.outflow,
      amount: tap(first, 'Rs.1,250.00'),
      merchant: tap(first, 'QUICKMART STORES.'),
    );
  }

  int? available(Derived d) => d.states[xyz]!.available;

  test('one example counts it and every SMS of that shape from that sender', () async {
    var (f, d) = await rebuild(db, now);
    expect(notUnderstood(f, d), isEmpty, reason: 'nothing read yet');
    final t = await teachFirst();
    (f, d) = await rebuild(db, now);
    expect(notUnderstood(f, d), hasLength(2), reason: 'an unknown bank: not understood before teaching');
    expect(available(d), 5000000, reason: 'never guessed');

    final shown = preview(f, t);
    expect([for (final (_, p) in shown) p.amountPaise], [8000, 125000], reason: 'newest first');
    expect(shown.last.$2.merchant, 'QUICKMART STORES');
    expect(shown.first.$2.merchant, 'TEA POINT');
    expect(shown.first.$2.accountMask, '4321');
    expect(shown.first.$2.txnDate, '2026-10-15');
    expect(t.pattern, isNot(contains('1,250')));
    expect(t.pattern, isNot(contains('612345678901')));

    final id = await saveFormat(db, t, now);
    (f, d) = await rebuild(db, now);
    expect(available(d), 5000000 - 125000 - 8000);
    expect(countedBy(d, id).map((e) => e.amount), unorderedEquals([125000, 8000]));
    expect(notUnderstood(f, d), isEmpty);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.unknownSender), isEmpty);

    // A later SMS of the shape is counted as it arrives.
    await read(db, [
      sms(bank, second.replaceAll('80.00', '45.50').replaceAll('15-Oct', '16-Oct'), ist('2026-10-16', 11)),
    ], now);
    (f, d) = await rebuild(db, now);
    expect(available(d), 5000000 - 125000 - 8000 - 4550);
    expect(countedBy(d, id), hasLength(3));
  });

  test('a phishing copy from another sender, a promotional sender or another account counts nothing', () async {
    final id = await saveFormat(db, await teachFirst(), now);
    final copy = second.replaceAll('80.00', '9,999.00');
    await read(db, [
      sms('VM-XYZBNQ-S', copy, ist('2026-10-16', 9)),
      sms('AD-XYZBNK-P', copy, ist('2026-10-16', 10)),
      sms(bank, copy.replaceAll('XX4321', 'XX9876'), ist('2026-10-16', 11)),
    ], now);
    final (f, d) = await rebuild(db, now);
    expect(available(d), 5000000 - 125000 - 8000);
    expect(countedBy(d, id), hasLength(2));
    expect(notUnderstood(f, d), hasLength(2), reason: 'the promotional sender is dropped before storage');
  });

  test('deleting a taught format removes its effect; undo brings it back', () async {
    final id = await saveFormat(db, await teachFirst(), now);
    await deleteFormat(db, id, now);
    var (f, d) = await rebuild(db, now);
    expect(available(d), 5000000);
    expect(notUnderstood(f, d), hasLength(2));
    expect(taughtFormats(f), isEmpty);
    await deleteFormat(db, id, now, undo: true);
    (f, d) = await rebuild(db, now);
    expect(available(d), 5000000 - 125000 - 8000);
  });

  test('an edit replaces the format; "Not this one" keeps one SMS out', () async {
    final t = await teachFirst();
    final id = await saveFormat(db, t, now);
    var (f, d) = await rebuild(db, now);
    final tea = await stored(f, second);
    await answerReview(db, notThisOneKey(tea), 'no', now);
    (f, d) = await rebuild(db, now);
    expect(available(d), 5000000 - 125000);
    expect(notUnderstood(f, d).single.body, second);
    expect(preview(f, t), hasLength(1));

    // Edit: the same example counted as money in.
    final edited = teach(f, t.example, id: id, accountId: xyz, direction: Direction.inflow, amount: t.amount);
    final newId = await saveFormat(db, edited, now);
    (f, d) = await rebuild(db, now);
    expect([for (final x in taughtFormats(f)) x.id], [newId]);
    expect(available(d), 5000000 + 125000);
  });

  test('a bundled format wins: nothing is counted twice', () async {
    final card = await creditCard(
      db,
      'ICICI card',
      'icici',
      statementDay: 20,
      dueDay: 8,
      cards: [(CardKind.main, '6610', null)],
    );
    await anchor(db, card, BalanceBasis.unbilled, 0, setupAt);
    final f01 = fixtures.firstWhere((x) => x.id == 'F01');
    await read(db, [sms(f01.sender, f01.body, ist('2026-10-12', 13))], now);
    var (f, d) = await rebuild(db, now);
    final s = f.sms.single;
    final t = teach(
      f,
      s,
      accountId: card,
      direction: Direction.outflow,
      amount: tap(s.body, '1,250.00'),
      merchant: tap(s.body, 'ZOMATO.'),
    );
    expect(preview(f, t), isEmpty, reason: 'the bundled format already understands it');
    await saveFormat(db, t, now);
    (f, d) = await rebuild(db, now);
    expect(d.events.single.parsed.templateId, isNot(startsWith('taught:')));
    expect(d.txns.values.single.amount, 125000);
    expect(d.states[card]!.debt, 125000);
  });

  test('a card format counts spends on that card', () async {
    final card = await creditCard(
      db,
      'XYZ card',
      'xyz',
      statementDay: 20,
      dueDay: 8,
      cards: [(CardKind.main, '7788', null)],
    );
    await anchor(db, card, BalanceBasis.unbilled, 0, setupAt);
    const spend = 'Rs 499.00 spent on XYZ Card XX7788 at ZEST CAFE on 14-Oct-26. Avl limit Rs 50,000.00';
    await read(db, [
      sms('BZ-XYZCRD', spend, ist('2026-10-14', 20)),
      sms(
        'BZ-XYZCRD',
        spend.replaceAll('499.00', '1,499.00').replaceAll('ZEST CAFE', 'BOOK NOOK'),
        ist('2026-10-15', 20),
      ),
    ], now);
    var (f, d) = await rebuild(db, now);
    final s = f.sms.first;
    final id = await saveFormat(
      db,
      teach(
        f,
        s,
        accountId: card,
        direction: Direction.outflow,
        amount: tap(spend, '499.00'),
        merchant: tap(spend, 'ZEST CAFE'),
      ),
      now,
    );
    (f, d) = await rebuild(db, now);
    expect(countedBy(d, id).map((e) => e.type).toSet(), {EventType.cardSpend});
    expect(countedBy(d, id).map((e) => e.cardId).toSet(), {isNotNull});
    expect(d.states[card]!.debt, 49900 + 149900);
  });

  test('"Same kind as before?" widens a format by one span of words', () async {
    final id = await saveFormat(db, await teachFirst(), now);
    const bill =
        'Dear Customer, Rs.300.00 debited from A/c XX4321 on 16-Oct-26 towards CITY POWER BILL. '
        'UPI Ref 612345670000. Not you? Call 18001234567 -XYZ Bank';
    const other = 'Your XYZ Bank A/c XX4321 is credited with Rs.5,000.00 on 16-Oct-26 by NEFT from ACME LTD';
    await read(db, [sms(bank, bill, ist('2026-10-16', 9)), sms(bank, other, ist('2026-10-16', 10))], now);
    var (f, d) = await rebuild(db, now);
    final t = taughtFormats(f).single;
    expect(sameKind(f, t, await stored(f, other)), isNull, reason: 'a different kind of message');
    final q = sameKindQuestions(f, d).single;
    expect(q.$2.body, bill);
    final widened = q.$3;
    expect(widened.id, id);
    final to = first.indexOf(' to ') + 1;
    expect(widened.wide.single, (start: to, end: to + 2), reason: 'only "to" became any text');
    expect([for (final (_, p) in preview(f, widened)) p.amountPaise], [30000, 8000, 125000]);
    await saveFormat(db, widened, now);
    (f, d) = await rebuild(db, now);
    expect(available(d), 5000000 - 125000 - 8000 - 30000);
    expect(notUnderstood(f, d).single.body, other);
    expect(sameKindQuestions(f, d), isEmpty);
  });

  test('a taught format is the user\'s own fact: kept in the database, rebuilt the same way', () async {
    await saveFormat(db, await teachFirst(), now);
    await rebuild(db, now);
    final before = await dumpDerived(db);
    await rebuild(db, now);
    expect(await dumpDerived(db), before);
    expect((await db.select(db.learnedRule).get()).single.kind, RuleKind.taughtFormat);
  });

  test('a pasted SMS finds the stored one', () async {
    await teachFirst();
    final f = await Facts.load(db);
    expect(findSms(f, '  ${second.replaceAll(' ', '  ')} ')?.body, second);
    expect(findSms(f, 'Something else entirely, not stored'), isNull);
  });

  test('shapes contain no digits, names or UPI IDs', () {
    const body =
        'Dear SRIDEVI, Rs.500.00 sent from A/c XX4321 to RAVI KUMAR ravi.k99@okxyz on 14-Oct-26. '
        'Ref 612345678901. Not you? Mail help@xyzbank.in -XYZ Bank';
    final shapes = [
      messageShape(body),
      messageShape(body, amount: tap(body, 'Rs.500.00'), merchant: tap(body, 'RAVI KUMAR')),
      messageShape('राजेश को ₹200 भेजे गए'),
    ];
    for (final s in shapes) {
      expect(s, isNot(matches(RegExp(r'\d'))));
      expect(s, isNot(contains('@')));
      expect(
        s.toLowerCase(),
        isNot(anyOf(contains('ravi'), contains('kumar'), contains('sridevi'), contains('okxyz'))),
      );
      expect(s, isNot(contains('राजेश')));
    }
    expect(shapes[1], contains('<amount>'));
    expect(shapes[1], contains('<name>'));
    expect(shapes[0], contains('sent'));
  });
}
