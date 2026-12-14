// ADR 0004: accounts found in SMS are added by themselves, each starting from its latest SMS
// balance; Spendable waits only for figures it needs; an overdraft needs no figure at all.
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'support.dart';

final now = ist('2026-10-13', 12);

void main() {
  late LedgerDb db;
  setUp(() => db = openDb());
  tearDown(() => db.close());

  Future<(Facts, Derived, Numbers)> state([DateTime? at]) async {
    final (f, d) = await rebuild(db, at ?? now);
    return (f, d, computeNumbers(f, d, at ?? now));
  }

  /// One read's auto-add, as the app runs it after reading the inbox.
  Future<bool> autoAdd([DateTime? at]) async {
    final (f, d) = await rebuild(db, at ?? now);
    return autoAddAccounts(db, f, suggestSetup(f, d, at ?? now), at ?? now);
  }

  String icici(String amount, String day, String balance) =>
      'ICICI Bank Acc XX512 debited Rs. $amount on $day InfoUPI.Avl Bal Rs. $balance';

  test('a fresh install adds the savings account, card and salary from SMS; nothing is asked', () async {
    await read(db, [
      sms('ICICIT', icici('50.00', '13-Oct-25', '100.00'), ist('2025-10-13')), // a year old: history
      sms('ICICIT', icici('1,178.00', '26-Sep-26', '82,340.50'), ist('2026-09-26')),
      sms('ICICIT', fixture('F12').body, ist('2026-09-28')), // card statement: ₹42,180 due 18 Oct
      sms(
        'ICICIT',
        'ICICI Bank Acc XX512 is credited with salary of Rs. 1,72,000.00 on 30-Sep-26 Info: NEFT-CITIN26300123456 The Avl Bal Rs. 2,54,340.50',
        ist('2026-09-30'),
      ),
      sms('ICICIT', icici('500.00', '05-Oct-26', '2,53,840.50'), ist('2026-10-05')),
      sms('ICICIT', fixture('F01').body, ist('2026-10-12')), // card spend ₹1,250 after the statement
    ], now);
    expect(await autoAdd(), isTrue);

    final (f, d, n) = await state();
    final bank = f.accounts.singleWhere((a) => a.kind == AccountKind.savings);
    final card = f.accounts.singleWhere((a) => a.kind == AccountKind.card);
    expect(f.anchors.map((u) => u.provenance).toSet(), {Provenance.bankVerified});
    expect(
      (d.states[bank.id]!.available, d.states[bank.id]!.fromSms, d.states[bank.id]!.confirmed),
      (25384050, true, true),
    );
    expect((d.states[card.id]!.billedUnpaid, d.states[card.id]!.unbilled), (4218000, 125000));
    expect(card.statementDay, 28);
    expect(f.income.single.accountId, bank.id);
    expect(n.missing, isEmpty);
    expect(n.confidence, isNot(Confidence.incomplete));
    expect(n.usable.amount, 25384050);
    expect(d.history(bank.id, ist('2025-10-13')), isTrue);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.missingTxn), isEmpty, reason: 'old SMS are history');

    expect(await autoAdd(), isFalse, reason: 'each account once');
    await deleteConfig(db, db.account, card.id, now);
    expect(await autoAdd(), isFalse, reason: 'a removed account stays removed');
    expect((await Facts.load(db)).accounts, hasLength(1));
  });

  test('a card with no statement yet has no bill day: it stays a suggestion', () async {
    await read(db, [sms('ICICIT', fixture('F01').body, ist('2026-10-12'))], now);
    expect(await autoAdd(), isFalse);
    final (f, d, _) = await state();
    expect(f.accounts, isEmpty);
    expect(suggestSetup(f, d, now).where((x) => x.kind == 'card'), hasLength(1));
  });

  test('an install set up before ADR 0004 keeps what it left unadded; later accounts are added', () async {
    final mine = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, mine, BalanceBasis.available, 10000000, ist('2026-09-01'));
    String other(String acct, String day) =>
        'ICICI Bank Acc XX$acct debited Rs. 10.00 on $day InfoUPI.Avl Bal Rs. 990.00';
    await read(db, [sms('ICICIT', other('777', '01-Oct-26'), ist('2026-10-01'))], now);
    expect(await autoAdd(), isFalse);
    expect((await Facts.load(db)).accounts, hasLength(1));

    await read(db, [sms('ICICIT', other('888', '12-Oct-26'), ist('2026-10-12'))], now);
    expect(await autoAdd(), isTrue);
    final names = (await Facts.load(db)).accounts.map((a) => a.name);
    expect(names, containsAll(['ICICI', 'ICICI Bank XX888']));
    expect(names.any((n) => n.contains('777')), isFalse);
  });

  test('an account not seen for six months is not added', () async {
    await read(db, [sms('ICICIT', icici('10.00', '01-Mar-26', '990.00'), ist('2026-03-01'))], now);
    expect(await autoAdd(), isFalse);
  });

  test('a balance that is not known blocks Spendable until it is added or the account is left out', () async {
    final kotak = await savings(db, 'Kotak', 'kotak', '918');
    var (_, _, n) = await state();
    expect(n.confidence, Confidence.incomplete);
    expect(n.missing, [kotak]);
    expect(n.reasons, contains('Add the balance of Kotak, or leave it out'));

    await setLeftOut(db, kotak, true);
    (_, _, n) = await state();
    expect(n.confidence, Confidence.complete);
    expect(n.missing, isEmpty);
    expect(n.usable.lines.single.label, 'Kotak (left out)');

    await setLeftOut(db, kotak, false);
    (_, _, n) = await state();
    expect(n.missing, [kotak]);
  });

  test('a card with no starting figure blocks Spendable; an overdraft never does', () async {
    final card = await creditCard(db, 'HDFC card', 'hdfc', statementDay: 5);
    final od = await addConfig(
      db,
      db.account,
      AccountCompanion.insert(
        kind: AccountKind.od,
        name: 'Flexi',
        institution: const Value('bajaj_finance'),
        limitPaise: const Value(0),
        createdAt: now,
      ),
    );
    final (_, d, n) = await state();
    expect(n.missing, [card]);
    expect(n.reasons, ['Add what you owe on HDFC card']);
    expect(d.states[od]!.balance, isNull);
    expect(n.ownMinusOwe.lines.map((l) => l.label), contains('Flexi used (not known)'));
  });

  group('overdrafts', () {
    const pnb =
        'Ac XX1234 Debited with Rs.5000.00, 05-10-2026 09:00:00. Aval Bal Rs.995000.00 . Helpline 1800XXXXXX-PNB';

    test('a bank OD that prints what is left: "left to draw" with no limit, used once the limit is set', () async {
      await read(db, [sms('PNBSMS', pnb, ist('2026-10-05', 9))], now);
      await autoAdd();
      final id = (await Facts.load(db)).accounts.single.id;
      var (_, _, n) = await state();
      expect(n.usable.amount, 99500000, reason: 'found as savings until the user says otherwise');

      await setBankKind(db, id, AccountKind.od, now);
      var (f, d, _) = await state();
      (_, _, n) = await state();
      expect(f.account(id)!.kind, AccountKind.od);
      expect(f.anchors.single.basis, BalanceBasis.available);
      expect((d.states[id]!.leftToDraw, d.states[id]!.balance), (99500000, null));
      expect(n.usable.amount, 0, reason: 'never cash');
      expect(n.missing, isEmpty, reason: 'never blocks Spendable');

      await editConfig(db, db.account, id, const AccountCompanion(limitPaise: Value(100000000)), now);
      (_, d, _) = await state();
      expect((d.states[id]!.debt, d.states[id]!.leftToDraw), (500000, 99500000));

      await setBankKind(db, id, AccountKind.savings, now);
      (f, d, _) = await state();
      expect(
        (f.account(id)!.kind, f.anchors.single.basis, d.states[id]!.available),
        (AccountKind.savings, BalanceBasis.unknown, 99500000),
      );
    });

    test('a balance printed as DR is minus what is used: added as an overdraft', () async {
      await read(db, [
        sms(
          'PNBSMS',
          'Ac XX5566 Debited with Rs.5000.00, 05-10-2026 09:00:00. Aval Bal Rs.25000.00 DR . Helpline',
          ist('2026-10-05'),
        ),
      ], now);
      await autoAdd();
      final (f, d, _) = await state();
      final od = f.accounts.single;
      expect((od.kind, f.anchors.single.basis), (AccountKind.od, BalanceBasis.ledger));
      expect(d.states[od.id]!.debt, 2500000);
    });

    test("the lender's limit SMS gives what is used with no limit typed (Bajaj Flexi)", () async {
      String drawdown(String day) =>
          'Drawdown Update!\nDrawdown Rs. 50,000 made on $day-10-26 towards your loan a/c no. P400PSP0123456 processed successfully.';
      await read(db, [
        sms('BAJAJF', drawdown('05'), ist('2026-10-05')),
        sms('BAJAJF', fixture('F156').body, ist('2026-10-10')), // limit ₹5,00,000, ₹4,50,000 left
      ], now);
      await autoAdd();
      await read(db, [sms('BAJAJF', drawdown('11'), ist('2026-10-11'))], now);
      final (f, d, n) = await state();
      final od = f.accounts.single;
      expect((od.kind, od.limitPaise, f.anchors.single.basis), (AccountKind.od, 0, BalanceBasis.outstanding));
      expect(
        (d.states[od.id]!.debt, d.states[od.id]!.limit, d.states[od.id]!.leftToDraw),
        (10000000, 50000000, 40000000),
      );
      expect(n.missing, isEmpty);
      expect(await autoAdd(), isFalse, reason: 'an added overdraft is no longer suggested');
    });
  });
}
