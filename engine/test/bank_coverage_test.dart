import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'support.dart';

void main() {
  final now = ist('2026-10-16');
  test('debit-card digits require a savings alias and never become card debt', () async {
    final db = openDb();
    addTearDown(db.close);
    final bank = await savings(db, 'Example HDFC', 'hdfc', '8642');
    final other = await savings(db, 'Second HDFC', 'hdfc', '9753');
    final card = await creditCard(
      db,
      'Example credit card',
      'hdfc',
      statementDay: 20,
      dueDay: 5,
      cards: [(CardKind.main, '2468', null)],
    );
    for (final id in [bank, other]) {
      await anchor(db, id, BalanceBasis.available, 5000000, ist('2026-10-01'));
    }
    await anchor(db, card, BalanceBasis.billedUnpaid, 0, ist('2026-10-01'));
    await anchor(db, card, BalanceBasis.unbilled, 0, ist('2026-10-01'));
    final message = sms('JD-HDFCBK-S', fixture('F367').body, ist('2026-10-12', 19));
    await read(db, [message], now);
    var (f, d) = await rebuild(db, now);
    expect(d.txns, isEmpty, reason: 'a debit-card number does not identify a savings account until linked');
    expect(d.reviews.values.any((r) => r.kind == ReviewKind.newAccount), true);
    expect(d.states[card]!.debt, 0);
    await addConfig(db, db.accountAlias, AccountAliasCompanion.insert(accountId: bank, mask: '2468'));
    (f, d) = await rebuild(db, now);
    expect(d.txns.values.single.kind, TxnKind.cashWithdrawal);
    expect(d.states[bank]!.available, 1765045, reason: 'reported balance already includes the withdrawal');
    expect(d.states[other]!.available, 5000000);
    expect(d.states[card]!.debt, 0);
    expect(byCategory(expenses(f, d, '2026-10-01', '2026-10-31')), {'Cash': 240000});
    await read(db, [message], now);
    expect((await rebuild(db, now)).$2.txns, hasLength(1));
  });

  test('AutoPay notice and money debit are two events but only one posting', () async {
    final db = openDb();
    addTearDown(db.close);
    final bank = await savings(db, 'Example HDFC', 'hdfc', '8642');
    await anchor(db, bank, BalanceBasis.available, 1000000, ist('2026-10-01'));
    final m = sms('VM-HDFCBN-T', fixture('F368').body, ist('2026-10-12'));
    await read(db, [m], now);
    final (f, d) = await rebuild(db, now);
    expect(d.events.map((e) => e.type), containsAll([EventType.mandateDebit, EventType.accountDebit]));
    expect(d.txns, hasLength(1));
    expect(d.postings, hasLength(1));
    expect(d.states[bank]!.available, 674925);
    expect(expenses(f, d, '2026-10-01', '2026-10-31').single.personal, 325075);
    await read(db, [m], now);
    expect((await rebuild(db, now)).$2.states[bank]!.available, 674925);
  });

  test('changing DLT prefixes and suffixes retain HDFC formats; untrusted copies cannot post', () {
    for (final sender in ['HDFCBK', 'AD-HDFCBK', 'JD-HDFCBK-S', 'VM-HDFCBN-T']) {
      expect(classify(sender, fixture('F367').body).events.single.type, EventType.accountDebit);
    }
    expect(filterSms(sender: 'AD-HDFCBK-P', body: fixture('F367').body).body, isNull);
    expect(filterSms(sender: '9999999999', body: fixture('F367').body).body, isNull);
    expect(classify('AD-NEWBNK-S', fixture('F367').body).events.every((e) => e.needsReview), true);
  });
}
