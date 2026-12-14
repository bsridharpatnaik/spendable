import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'support.dart';

void main() {
  group('bank-independent review suggestions', () {
    final cases = <(String, EventType, int, String?)>[
      (
        'A/c XX8642 deducted INR 3250.75 towards EXAMPLE LENDER UMRN: TEST12345678',
        EventType.accountDebit,
        325075,
        '8642',
      ),
      (
        'Withdrawn Rs.2400 From Example Bank Card x2468 At EXAMPLE BRANCH On 2026-07-10:19:30:50 Bal Rs.17650.45',
        EventType.accountDebit,
        240000,
        null,
      ),
      ('Available balance Rs.9000. A/c XX8642 debited Rs.500 on 2026-07-10.', EventType.accountDebit, 50000, '8642'),
      ('INR 450.25 credited to A/c XX8642 on 12-Oct-26.', EventType.accountCredit, 45025, '8642'),
      ('Rs.80 spent using Debit Card x2468 on 12-Oct-26 at EXAMPLE SHOP.', EventType.accountDebit, 8000, null),
      ('Rs.80 spent using Credit Card x2468 on 12-Oct-26 at EXAMPLE SHOP.', EventType.cardSpend, 8000, null),
      ('Rs.80 refunded to Credit Card x2468 on 12-Oct-26.', EventType.cardRefund, 8000, null),
      ('A/c No. 8642 has been charged INR 30 for service on 12-Oct-26.', EventType.accountDebit, 3000, '8642'),
      ('Rs.60 credited back to A/c XX8642 for a payment debited earlier.', EventType.accountCredit, 6000, '8642'),
    ];
    for (final (body, type, paise, account) in cases) {
      test(body, () {
        final p = classify('VM-NEWBNK-S', body).events.single;
        expect(p.templateId, 'generic');
        expect(p.needsReview, true);
        expect((p.type, p.amountPaise, p.accountMask), (type, paise, account));
        final selected = body.substring(p.amountStart!, p.amountEnd!);
        expect(amounts(selected).single.paise, paise);
      });
    }
    for (final body in [
      'A/c XX8642 payment of Rs.500 failed. No amount debited.',
      'A/c XX8642 payment of Rs.500 is pending and will be debited later.',
      'A/c XX8642 payment Rs.500 declined.',
      'A/c XX8642: Rs.500 to be debited tomorrow.',
      'Refund of Rs.500 initiated for A/c XX8642.',
      'OTP for Rs.500 purchase on Card x2468.',
      'Rs.500 debited and Rs.200 credited to A/c XX8642.',
      'Rs.500 debited with a fee of Rs.10 from A/c XX8642.',
      'Card x2468 spent USD 20 at EXAMPLE SHOP.',
    ]) {
      test('withholds misleading details: $body', () {
        final out = classify('VM-NEWBNK-S', body);
        expect(out.events, isEmpty);
        expect(out.unknownFormat, true);
      });
    }
    test('ISO dates retain the year, day and IST time', () {
      final p = classify('AD-NEWBNK-T', cases[1].$1).events.single;
      expect(p.txnDate, '2026-07-10');
      expect(p.txnAt, DateTime.parse('2026-07-10T14:00:50Z'));
      expect(p.cardMask, '2468');
    });
    test('verified formats still win', () {
      final p = classify('VM-HDFCBN-T', fixture('F368').body).events;
      expect(p, isNotEmpty);
      expect(p.every((e) => e.templateId != 'generic' && !e.needsReview), true);
    });
  });

  test('unknown and known senders create review items and never change any ledger number', () async {
    final db = openDb();
    addTearDown(db.close);
    final bank = await savings(db, 'Example Savings', 'hdfc', '8642');
    await anchor(db, bank, BalanceBasis.available, 1000000, ist('2026-10-01'));
    final now = ist('2026-10-16');
    await read(db, [
      sms('AD-NEWBNK-S', 'A/c XX8642 charged Rs.500 on 12-Oct-26. Available balance Rs.1.', ist('2026-10-12')),
      sms(
        'AD-HDFCBK-S',
        'Unfamiliar account layout: A/c XX8642 charged Rs.500 on 12-Oct-26. Available balance Rs.1.',
        ist('2026-10-12'),
      ),
    ], now);
    final (f, d) = await rebuild(db, now);
    expect(d.events, hasLength(2));
    expect(d.txns, isEmpty);
    expect(d.postings, isEmpty);
    expect(d.states[bank]!.available, 1000000, reason: 'suggested balances cannot replace confirmed balances');
    expect(expenses(f, d, '2026-10-01', '2026-10-31'), isEmpty);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.lowConfidence), hasLength(2));
    expect(notUnderstood(f, d), hasLength(2));
    final example = f.sms.first;
    final p = d.events.firstWhere((e) => e.smsId == example.id).parsed;
    await saveFormat(
      db,
      teach(
        f,
        example,
        accountId: bank,
        direction: Direction.outflow,
        amount: (start: p.amountStart!, end: p.amountEnd!),
      ),
      now,
    );
    final (after, confirmed) = await rebuild(db, now);
    expect(confirmed.txns, hasLength(1), reason: 'only the explicitly taught sender and shape count');
    expect(confirmed.states[bank]!.available, 950000, reason: 'taught formats do not adopt guessed balances');
    expect(notUnderstood(after, confirmed), hasLength(1));
    final again = (await rebuild(db, now)).$2;
    expect(again.states[bank]!.available, 950000);
  });
}
