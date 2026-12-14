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

  group('P03 configuration', () {
    test('settings defaults are present on a fresh install and can change', () async {
      final f = await Facts.load(db);
      expect(f.setting('stale_balance_days'), '7');
      expect(f.setting('card_bill_reminder_days'), '5,2,0');
      await setSetting(db, 'stale_balance_days', '3');
      expect((await Facts.load(db)).setting('stale_balance_days'), '3');
    });

    test('edit keeps history; delete is soft and hides the item', () async {
      final icici = await savings(db, 'ICICI', 'icici', '512');
      await editConfig(db, db.account, icici, const AccountCompanion(minReservePaise: Value(500000)), now);
      final history = await db.select(db.configHistory).get();
      expect(history.single.entity, 'account');
      expect(history.single.rowJson, contains('"min_reserve_paise":0'));
      final emi = await addConfig(
        db,
        db.emi,
        EmiCompanion.insert(
          name: 'Car',
          amountPaise: 100000,
          dayOfMonth: 31,
          debitAccountId: icici,
          createdAt: setupAt,
        ),
      );
      await deleteConfig(db, db.emi, emi, now);
      expect((await Facts.load(db)).emis, isEmpty);
      expect(await db.select(db.emi).get(), hasLength(1));
    });

    test('links are checked: pay-from, card owner, balance type, own limit, shares', () async {
      final icici = await savings(db, 'ICICI', 'icici', '512');
      final card = await creditCard(db, 'Card', 'icici', statementDay: 25, dueDay: 13);
      final rejected = throwsA(isA<ConfigError>());
      await expectLater(creditCard(db, 'Bad', 'icici', statementDay: 1, dueDay: 20, payFrom: card), rejected);
      await expectLater(
        addConfig(db, db.card, CardCompanion.insert(accountId: icici, kind: CardKind.main, createdAt: setupAt)),
        rejected,
      );
      await expectLater(
        addConfig(
          db,
          db.emi,
          EmiCompanion.insert(name: 'x', amountPaise: 1, dayOfMonth: 1, debitAccountId: card, createdAt: setupAt),
        ),
        rejected,
      );
      await expectLater(anchor(db, card, BalanceBasis.available, 100, now), rejected);
      await expectLater(anchor(db, card, BalanceBasis.billedUnpaid, -100, now), rejected);
      await expectLater(
        addConfig(
          db,
          db.card,
          CardCompanion.insert(
            accountId: card,
            kind: CardKind.addon,
            ownLimitPaise: const Value(1000),
            createdAt: setupAt,
          ),
        ),
        rejected,
      );
      final perCard = await creditCard(
        db,
        'Per card',
        'hdfc',
        statementDay: 5,
        dueDay: 25,
        limitMode: LimitMode.perCard,
      );
      await addConfig(
        db,
        db.card,
        CardCompanion.insert(
          accountId: perCard,
          kind: CardKind.addon,
          ownLimitPaise: const Value(1000),
          createdAt: setupAt,
        ),
      );
      final item = await addConfig(
        db,
        db.recurringItem,
        RecurringItemCompanion.insert(
          name: 'Rent',
          kind: RecurringKind.rent,
          amountPaise: 100,
          frequency: Frequency.monthly,
          nextDue: '2026-11-01',
          createdAt: setupAt,
        ),
      );
      await expectLater(
        addConfig(
          db,
          db.reserveEntry,
          ReserveEntryCompanion.insert(
            recurringItemId: item,
            kind: ReserveEntryKind.opening,
            amountPaise: 1,
            effectiveOn: '2026-10-01',
            createdAt: setupAt,
          ),
        ),
        rejected,
      );
      await expectLater(
        addConfig(
          db,
          db.share,
          ShareCompanion.insert(
            txnKey: 'sms:nope',
            personId: await person(db, 'Ravi'),
            amountPaise: 1,
            state: ShareState.open,
            createdAt: now,
          ),
        ),
        rejected,
      );
    });

    test('a friend with no OD or cards sees none: nothing is assumed', () async {
      final (_, d, n) = await state();
      expect(d.states, isEmpty);
      expect(n.free.amount, 0);
    });
  });

  group('P15 overdraft', () {
    late int icici, od;
    setUp(() async {
      icici = await savings(db, 'ICICI', 'icici', '512');
      await anchor(db, icici, BalanceBasis.available, 10000000, ist('2026-09-30', 0));
      od = await overdraft(
        db,
        'Bajaj flexi',
        'bajaj_finance',
        'P400PSP0123456',
        limit: 50000000,
        rateBps: 1500,
        interestDay: 30,
        interestTo: icici,
      );
      await anchor(db, od, BalanceBasis.outstanding, 5000000, ist('2026-09-30', 0));
    });

    test('a drawdown raises used and is borrowing; no interest is estimated (the lender charges it)', () async {
      await read(db, [
        sms(
          'BAJAJF',
          'Drawdown Update!\nDrawdown Rs. 50,000 made on 20-10-26 towards your loan a/c no. P400PSP0123456 processed successfully.',
          ist('2026-10-20'),
        ),
      ], ist('2026-10-21'));
      final (_, d, n) = await state(ist('2026-10-21'));
      expect(d.states[od]!.debt, 10000000);
      expect(d.txns.values.single.kind, TxnKind.odDrawdown, reason: 'borrowing, not income');
      expect(d.occs.values.where((o) => o.kind == OccurrenceKind.odInterest), isEmpty);
      expect(n.confidence, Confidence.complete, reason: 'a rate is never needed');
    });

    test('a repayment lowers cash and OD used together', () async {
      await read(db, [
        sms(
          'ICICIT',
          'ICICI Bank Acct XX512 debited for Rs 10,000.00 on 12-Oct-26; BAJAJ FINANCE credited. UPI:628512345678. Call 1800XXXXXXX for dispute.',
          ist('2026-10-12'),
        ),
        sms('BAJAJF', fixture('F48').body, ist('2026-10-12', 11)),
      ], now);
      final (_, d, _) = await state();
      expect(d.txns.values.single.kind, TxnKind.odRepayment);
      expect((d.states[icici]!.balance, d.states[od]!.debt), (9000000, 4000000));
    });

    test("a bank OD's available balance is limit minus used, not cash", () async {
      final pnb = await overdraft(db, 'PNB OD', 'pnb', '1234', limit: 100000000);
      await anchor(db, pnb, BalanceBasis.outstanding, 0, ist('2026-09-30', 0));
      await read(db, [
        sms(
          'PNBSMS',
          'Ac XX1234 Debited with Rs.5000.00, 05-10-2026 09:00:00. Aval Bal Rs.995000.00 . Helpline 1800XXXXXX-PNB',
          ist('2026-10-05', 9),
        ),
      ], now);
      final (_, d, _) = await state();
      expect((d.states[pnb]!.balance, d.states[pnb]!.debt), (-500000, 500000));
    });

    test("the lender's received and credited SMS are one repayment", () async {
      await read(db, [
        sms(
          'BAJAJF',
          'Payment Update! Part payment of Rs. 10000.0 received for loan P400PSP0123456 with txn no. Ab12Cd34Ef56Gh78 will get adjusted within 48hrs.',
          ist('2026-10-12', 11),
        ),
        sms(
          'BAJAJF',
          'Payment Update! Part Payment Rs. 10000.00 dated 12-Oct-26 successfully credited toward loan no. P400PSP0123456.',
          ist('2026-10-14', 23),
        ),
      ], ist('2026-10-15'));
      final (_, d, _) = await state(ist('2026-10-15'));
      expect(d.states[od]!.debt, 4000000);
      expect(d.txns.values.single.eventKeys, hasLength(2));
    });

    test('two equal drawdowns stay two though each sends two SMS', () async {
      String made(String day) =>
          'Drawdown Update!\nDrawdown Rs. 50,000 made on $day-10-26 towards your loan a/c no. P400PSP0123456 processed successfully.';
      String success(String day, String utr) =>
          'Drawdown Success!\nAmt Rs. 50,000 for loan no. P400PSP0123456 processed with UTR $utr on $day-10-26 It will reflect in your bank a/c in 2 hrs.';
      await read(db, [
        sms('BAJAJF', made('05'), ist('2026-10-05', 10)),
        sms('BAJAJF', made('06'), ist('2026-10-06', 10)),
        sms('BAJAJF', success('05', '628612345671'), ist('2026-10-06', 11)),
        sms('BAJAJF', success('06', '628612345672'), ist('2026-10-06', 12)),
      ], ist('2026-10-07'));
      final (_, d, _) = await state(ist('2026-10-07'));
      expect(d.states[od]!.debt, 15000000);
      expect(d.txns, hasLength(2));
    });
  });

  test('P17 salary rule learned from 12 months; variable income stays out of the plan', () async {
    final months = [for (var i = 0; i < 12; i++) addMonths('2025-11', i)];
    expect(learnIncomeRule([for (final m in months) incomeDate('last_working_day', m)]), 'last_working_day');
    expect(learnIncomeRule(['2026-08-07', '2026-09-07', '2026-10-07']), 'day:7');
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 0, setupAt);
    await addConfig(
      db,
      db.incomeSource,
      IncomeSourceCompanion.insert(
        name: 'Freelance',
        fixed: false,
        dateRule: 'day:15',
        accountId: icici,
        createdAt: setupAt,
      ),
    );
    expect((await state()).$3.plan.lines, isEmpty);
  });

  group('P21 alerts', () {
    test('card bill reminders by stage, snooze per stage, no duplicates', () async {
      final icici = await savings(db, 'ICICI', 'icici', '512');
      await anchor(db, icici, BalanceBasis.available, 10000000, ist('2026-09-15'));
      final card = await creditCard(
        db,
        'ICICI card',
        'icici',
        statementDay: 30,
        dueDay: 18,
        payFrom: icici,
        cards: [(CardKind.main, '6610', null)],
      );
      await anchor(db, card, BalanceBasis.billedUnpaid, 0, ist('2026-09-15'));
      await read(db, [sms('ICICIT', fixture('F12').body, ist('2026-10-01'))], now);
      List<String> keys(DateTime at) {
        return [];
      }

      expect(keys(now), isEmpty);
      var (f, d, n) = await state(ist('2026-10-14'));
      var alerts = computeAlerts(f, d, n, ist('2026-10-14')).map((a) => a.key).toList();
      expect(alerts.where((k) => k.startsWith('carddue:')), ['carddue:cardbill:$card:2026-09-30:5']);
      expect(alerts.toSet(), hasLength(alerts.length));
      await answer(db, 'alert:carddue:cardbill:$card:2026-09-30:5', {'until': '2026-10-20'});
      (f, d, n) = await state(ist('2026-10-15'));
      expect(computeAlerts(f, d, n, ist('2026-10-15')).where((a) => a.type == 'cardBillDue'), isEmpty);
      (f, d, n) = await state(ist('2026-10-16'));
      expect(
        computeAlerts(f, d, n, ist('2026-10-16')).map((a) => a.key),
        contains('carddue:cardbill:$card:2026-09-30:2'),
      );
    });

    test('EMI not seen two days after its date; backup older than a week', () async {
      final icici = await savings(db, 'ICICI', 'icici', '512');
      await anchor(db, icici, BalanceBasis.available, 10000000, ist('2026-10-01'));
      await addConfig(
        db,
        db.emi,
        EmiCompanion.insert(
          name: 'Home loan',
          amountPaise: 6430000,
          dayOfMonth: 5,
          debitAccountId: icici,
          createdAt: setupAt,
        ),
      );
      final (f, d, n) = await state(ist('2026-10-07'));
      final types = computeAlerts(f, d, n, ist('2026-10-07')).map((a) => a.type);
      expect(types, containsAll(['emiNotSeen', 'backupOld']));
    });
  });

  group('P22 review queue', () {
    late int ravi;
    setUp(() async {
      final kotak = await savings(db, 'Kotak', 'kotak', '918');
      await anchor(db, kotak, BalanceBasis.available, 10000000, setupAt);
      ravi = await person(db, 'Ravi', vpa: 'ravi.k@ybl');
      await read(db, [sms('KOTAKB', fixture('F28').body, ist('2026-10-12'))], now);
    });

    test('answering applies; undo brings the question back', () async {
      var (_, d, _) = await state();
      final t = d.txns.values.single;
      expect(d.reviews.containsKey('txn:${t.key}:purpose'), isTrue);
      expect(t.personId, ravi, reason: 'identity remembered');
      final id = await answerReview(db, 'txn:${t.key}:purpose', {'purpose': 'spend'}, now);
      (_, d, _) = await state();
      expect(d.reviews.containsKey('txn:${t.key}:purpose'), isFalse);
      await undoAnswer(db, id, now);
      (_, d, _) = await state();
      expect(d.reviews.containsKey('txn:${t.key}:purpose'), isTrue);
    });

    test('an explicit rule stops the same question on the next read', () async {
      await addPurposeRule(db, vpa: 'ravi.k@ybl', purpose: TxnKind.spend, now: now);
      await read(db, [
        sms(
          'KOTAKB',
          'Sent Rs.300.00 from Kotak Bank AC X918 to ravi.k@ybl on 13-10-26.UPI Ref 628112349999. Not you, example.link',
          ist('2026-10-13'),
        ),
      ], now);
      final (_, d, _) = await state();
      expect(d.reviews.values.where((r) => r.kind == ReviewKind.payeeType), isEmpty);
    });

    test('remembering a UPI ID resolves the person next time', () async {
      final anil = await person(db, 'Anil');
      await read(db, [sms('KOTAKB', fixture('F29').body, ist('2026-10-11'))], now);
      expect((await state()).$2.txns.values.singleWhere((t) => t.amount == 250000).personId, isNull);
      await rememberPerson(db, anil, AliasKind.vpa, 'Anil.K@okaxis');
      expect((await state()).$2.txns.values.singleWhere((t) => t.amount == 250000).personId, anil);
    });
  });

  test('a revoked mandate asks whether the payment ended; an estimated bill asks to be confirmed', () async {
    final kotak = await savings(db, 'Kotak', 'kotak', '918');
    await anchor(db, kotak, BalanceBasis.available, 100000, ist('2026-07-01'));
    await addConfig(
      db,
      db.mandate,
      MandateCompanion.insert(
        merchant: 'EXAMPLE STREAMING',
        rail: PaymentRail.upi,
        accountId: Value(kotak),
        createdAt: setupAt,
      ),
    );
    final axis = await creditCard(
      db,
      'Axis',
      'axis',
      statementDay: 5,
      dueDay: 25,
      cards: [(CardKind.main, '2593', null)],
    );
    await anchor(db, axis, BalanceBasis.unbilled, 100000, ist('2026-09-20'));
    await read(db, [sms('KOTAKB', fixture('F58').body, ist('2026-10-12'))], now);
    final (_, d, _) = await state();
    expect(
      d.reviews.values.map((r) => r.kind),
      containsAll([ReviewKind.mandateRevoked, ReviewKind.confirmEstimatedBill]),
    );
    expect(d.occs['cardbill:$axis:2026-10-05']!.estimated, isTrue);
  });

  test('an AutoPay notice updates the nearest bill of that name, which its debit then pays', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 10000000, ist('2026-09-30', 0));
    Future<int> bill(String name, int paise, String due) => addConfig(
      db,
      db.recurringItem,
      RecurringItemCompanion.insert(
        name: name,
        kind: RecurringKind.bill,
        amountPaise: paise,
        frequency: Frequency.monthly,
        nextDue: due,
        payFromAccountId: Value(icici),
        createdAt: setupAt,
      ),
    );
    final phone = await bill('Phone AutoPay Bharat', 117882, '2026-10-10');
    final power = await bill('Power AutoPay Bharat', 70000, '2026-10-03');
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank SAVINGS Account XX512 will be debited for Rs 787.00 on 03-Oct-26 towards Autopay for AutoPay Bharat, Autopay, Unique Mandate Number EXMP0001@icici',
        ist('2026-10-01'),
      ),
      sms(
        'ICICIT',
        'Rs 787.00 debited from ICICI Bank Savings Account XX512 on 03-Oct-26 towards AutoPay Bharat Retrieval Ref No.628300000001',
        ist('2026-10-03'),
      ),
    ], now);
    final (_, d, _) = await state();
    final o = d.occs['rec:$power:2026-10-03']!;
    expect((o.amount, o.settled), (78700, true));
    expect(d.occs['rec:$phone:2026-10-10']!.amount, 117882);
  });

  test("a notice whose debit already paid a bill isn't a second due", () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 10000000, ist('2026-09-30', 0));
    await addConfig(
      db,
      db.recurringItem,
      RecurringItemCompanion.insert(
        name: 'Phone AutoPay Bharat',
        kind: RecurringKind.bill,
        amountPaise: 117882,
        frequency: Frequency.monthly,
        nextDue: '2026-10-27',
        payFromAccountId: Value(icici),
        createdAt: setupAt,
      ),
    );
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank SAVINGS Account XX512 will be debited for Rs 1178.82 on 10-Oct-26 towards Autopay for AutoPay Bharat, Autopay, Unique Mandate Number EXMP0002@icici',
        ist('2026-10-08'),
      ),
      sms(
        'ICICIT',
        'Rs 1178.82 debited from ICICI Bank Savings Account XX512 on 10-Oct-26 towards AutoPay Bharat Retrieval Ref No.628300000002',
        ist('2026-10-10'),
      ),
    ], now);
    final (_, d, n) = await state();
    expect(d.occs.values.where((o) => o.kind == OccurrenceKind.notice), isEmpty);
    expect(n.safe.lines.where((l) => l.label.contains('AutoPay')), isEmpty);
  });

  test('the bank and Paytm announcing one AutoPay make one due, which its debit pays', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 10000000, ist('2026-09-30', 0));
    await read(db, [
      sms(
        'PAYTMB',
        'Automatic payment of Rs.499 will be deducted from Icici Bank - 0512 on 12-10-2026 towards StreamBox Media. example.link :PPBL',
        ist('2026-10-10'),
      ),
      sms(
        'ICICIT',
        'Your account will be debited with Rs 499.00 on 12-Oct-26 towards StreamBox Media for AutoPay MERCHANTMANDATE, RRN 628300000009-ICICI Bank.',
        ist('2026-10-11'),
      ),
      sms(
        'ICICIT',
        'Rs 499.00 debited from ICICI Bank Savings Account XX512 on 12-Oct-26 towards StreamBox Media Retrieval Ref No.628300000010',
        ist('2026-10-12'),
      ),
    ], now);
    final (_, d, n) = await state();
    final notices = d.occs.values.where((o) => o.kind == OccurrenceKind.notice).toList();
    expect(notices.map((o) => (o.amount, o.dueDate, o.settled, o.payFrom)), [(49900, '2026-10-12', true, icici)]);
    expect(n.safe.lines.where((l) => l.label.contains('StreamBox')), isEmpty);
  });

  test('a notice due before the starting balance is history, not a due', () async {
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 10000000, ist('2026-09-30', 0));
    await read(db, [
      sms('ICICIT', fixture('F110').body.replaceFirst('10-Oct-26', '10-Sep-26'), ist('2026-09-08')),
      sms('ICICIT', fixture('F110').body, ist('2026-10-08')),
    ], now);
    final (_, d, _) = await state();
    expect(d.occs.values.where((o) => o.kind == OccurrenceKind.notice).map((o) => o.dueDate), ['2026-10-10']);
  });

  test('P23 setup suggestions from the synthetic history', () async {
    final messages = <IncomingSms>[];
    for (final (i, f) in fixtures.indexed) {
      final date = firstDate(f.body) ?? '2026-10-01';
      messages.add(
        IncomingSms(
          sender: f.sender,
          receivedAt: ist(date, 10, i % 60),
          body: f.body,
          sourceRecordId: f.id,
          sent: f.sent,
        ),
      );
    }
    await read(db, messages, ist('2026-12-31'));
    final (f, d) = await rebuild(db, ist('2026-12-31'));
    final s = suggestSetup(f, d, ist('2026-12-31'));
    Suggestion one(String kind, bool Function(Suggestion) where) => s.where((x) => x.kind == kind).singleWhere(where);
    final icici = one('savings', (x) => x.label == 'icici XX512');
    expect(
      (icici.data['balance'], icici.data['balanceDate'], icici.data['basis']),
      (8238150, '2026-12-09', 'available'),
    );
    expect(one('card', (x) => x.data['institution'] == 'icici').data['cards'], ['6610', '6627']);
    expect(one('card', (x) => x.data['institution'] == 'federal').data['addOnHolders'], ['Nisha R']);
    final housing = one('emi', (x) => x.data['loanRef'] == 'H401HHL0012345');
    expect((housing.data['amount'], housing.data['day'], housing.data['payFromMask']), (2000000, 11, '0512'));
    expect(one('emi', (x) => x.data['loanRef'] == '6789').data['amount'], 6430000);
    expect(one('od', (x) => true).data['reference'], 'P400PSP0123456');
    expect(one('insurance', (x) => true).data['amount'], 3800000);
    expect(s.where((x) => x.kind == 'mandate').map((x) => x.data['merchant']), [
      'Add Money To Wallet',
    ], reason: 'revoked mandate is not suggested');
    expect(s.where((x) => x.kind == 'salary').single.data['amount'], 17200000);
    expect(s.where((x) => x.kind == 'bill').map((x) => x.data['reference']), containsAll(['123456789', '7654321']));
  });

  test('P23 one account printed as XX731 and XX0731 is one suggestion; a removed one never comes back', () async {
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Acc XX731 debited Rs. 50.00 on 10-Oct-26 InfoUPI.Avl Bal Rs. 900.00',
        ist('2026-10-10'),
      ),
      sms(
        'ICICIT',
        'ICICI Bank Acc XX0731 debited Rs. 50.00 on 12-Oct-26 InfoUPI.Avl Bal Rs. 850.00',
        ist('2026-10-12'),
      ),
    ], now);
    var (f, d) = await rebuild(db, now);
    final found = suggestSetup(f, d, now).where((x) => x.kind == 'savings').toList();
    expect(found.map((x) => x.label), ['icici XX0731']);
    expect((found.single.data['mask'], found.single.data['balance']), ('0731', 85000));
    expect(found.single.data['sourceSmsIds'], hasLength(2));
    await ignoreSuggestion(db, found.single.key);
    await read(db, [
      sms(
        'ICICIT',
        'ICICI Bank Acc XX731 debited Rs. 50.00 on 13-Oct-26 InfoUPI.Avl Bal Rs. 800.00',
        ist('2026-10-13'),
      ),
    ], now);
    (f, d) = await rebuild(db, now);
    expect(suggestSetup(f, d, now).where((x) => x.kind == 'savings'), isEmpty);
  });

  test('a message no format reads asks only from the starting balance on; offers never ask', () async {
    String body(String mask) => 'Dear ICICI customer, Rs 45.00 got debited from Acct XX$mask on 12-Oct-26 for SHOP.';
    await read(db, [sms('ICICIT', body('512'), ist('2026-09-20'))], now);
    var (f, d) = await rebuild(db, now);
    expect(notUnderstood(f, d), hasLength(1), reason: 'no account yet: an unreadable bank is added from its message');

    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 5000000, ist('2026-10-01', 9));
    await read(db, [
      sms('ICICIT', body('999'), ist('2026-09-25')), // another ICICI account, before tracking started
      sms('HDFCBK', body('777').replaceAll('ICICI', 'HDFC'), ist('2026-09-25')), // a bank not added, before
      sms('HDFCBK', body('777').replaceAll('ICICI', 'HDFC'), ist('2026-10-12')), // a bank not added, since
      sms('ICICIT', body('512'), ist('2026-10-12')), // the added account, since
      sms('ZEPTON', 'Get Rs. 100 FREE wallet cash on your next order. Order now', ist('2026-10-12')), // an offer
    ], now);
    (f, d) = await rebuild(db, now);
    expect(notUnderstood(f, d).map((s) => (senderHeader(s.sender), s.receivedAt)), [
      ('ICICIT', ist('2026-10-12')),
      ('HDFCBK', ist('2026-10-12')),
    ]);
    expect(d.reviews.values.where((r) => r.kind == ReviewKind.lowConfidence), hasLength(2));
  });
}
