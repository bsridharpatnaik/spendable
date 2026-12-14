// Transactions (roadmap M3–M5) on synthetic data: the list and each movement's source, hand
// entries, "Same as …" for a payment counted twice, fixing a balance, and the To review question
// about which SMS is a hand entry.
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/expenses.dart' show ReviewScreen;
import 'package:pfm_app/model.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_app/transactions.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;
import 'package:pfm_tools/config_file.dart';

import 'app_test.dart' show internal, texts;
import 'store_test.dart' show inbox, reader;

/// The bank's debit SMS; the bank texted this payment twice, with different references.
Map<Object?, Object?> debit(
  int id,
  String rupees,
  String date, {
  int hour = 10,
}) => {
  'id': id,
  'address': 'ICICIT',
  'date': DateTime.parse(
    '${date}T${hour.toString().padLeft(2, '0')}:00:00+05:30',
  ).millisecondsSinceEpoch,
  'body':
      'ICICI Bank Acct XX512 debited for Rs $rupees on ${date.substring(8)}-Oct-26; SHOP credited. '
      'UPI:9000000000$id. Call 1800XXXXXXX for dispute.',
};

void main() {
  late Directory dir;
  late AppModel m;
  setUp(() => dir = Directory.systemTemp.createTempSync('pfm-txns'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// The example setup (starting balances on 14 Oct) and the fixture inbox, plus [extra] SMS.
  Future<void> start(
    WidgetTester tester,
    Widget home, {
    List<Map<Object?, Object?>> extra = const [],
    Job? job,
  }) async {
    tester.view.physicalSize = const Size(
      1236,
      6000,
    ); // 412 dp wide, long enough to build every row
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    m = (await tester.runAsync(() async {
      final m = AppModel(
        Store(dir.path, dir.path, inBackground: false),
        smsCheck: () async => true,
        secure: (_) async {},
        watch: (_) async {},
      );
      await m.change((db, now) async {
        await applyConfig(
          db,
          File('../tools/example-config.json').readAsStringSync(),
          now,
        );
        await job?.call(db, now);
        await readInbox(db, reader([...inbox(), ...extra]), now);
      });
      return m;
    }))!;
    await tester.pumpWidget(
      Model(
        model: m,
        child: MaterialApp(home: home),
      ),
    );
    await tester.pump();
  }

  /// Taps [what], then lets the database work of any change finish between frames.
  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pump();
    for (var i = 0; i < 500 && m.busy; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  int icici() =>
      m.snap!.f.accounts.firstWhere((a) => a.name == 'ICICI Savings').id;
  int balance(int account) => m.snap!.d.states[account]!.balance!;
  int safe() => m.snap!.n.safe.amount;

  testWidgets(
    'M3 every movement is listed with where it came from; tapping shows the SMS',
    (tester) async {
      await start(
        tester,
        const TransactionsScreen(),
        extra: [debit(1, '500.00', '2026-10-15')],
      );
      expect(find.text('All transactions'), findsOneWidget);
      expect(
        find.textContaining('from your bank SMS of 15 Oct'),
        findsOneWidget,
      );
      expect(
        find.textContaining('not counted'),
        findsWidgets,
        reason: 'SMS from before the starting balances',
      );
      expect(texts(tester).where(internal.hasMatch), isEmpty);

      await tap(tester, find.textContaining('from your bank SMS of 15 Oct'));
      expect(find.text('SMS from ICICI Bank · 15 Oct'), findsOneWidget);
      expect(
        find.textContaining('UPI:90000000001'),
        findsOneWidget,
        reason: 'the SMS text itself',
      );
      expect(find.text('ICICI Savings'), findsOneWidget);
      expect(
        find.text('Edit'),
        findsNothing,
        reason: 'bank SMS are never edited',
      );
      expect(texts(tester).where(internal.hasMatch), isEmpty);
    },
  );

  testWidgets('M3 an account lists every posting behind its balance', (
    tester,
  ) async {
    await start(
      tester,
      const Text('wait'),
      extra: [debit(1, '500.00', '2026-10-15')],
    );
    final id = icici();
    await tester.pumpWidget(
      Model(
        model: m,
        child: MaterialApp(home: TransactionsScreen(account: id)),
      ),
    );
    await tester.pump();
    final lines = ledgerEntries(m.snap!.f, m.snap!.d, account: id);
    expect(
      lines.where((e) => e.txn != null),
      hasLength(m.snap!.d.postings.where((p) => p.accountId == id).length),
    );
    expect(find.text('Starting balance'), findsOneWidget);
    expect(find.text('SHOP'), findsWidgets);
    expect(find.text('Fix balance'), findsOneWidget);
    expect(texts(tester).where(internal.hasMatch), isEmpty);
  });

  testWidgets(
    'M4 "Same as…" counts a payment texted twice once; Count separately undoes it',
    (tester) async {
      await start(
        tester,
        const TransactionsScreen(),
        extra: [
          debit(1, '500.00', '2026-10-15'),
          debit(2, '500.00', '2026-10-15', hour: 11),
        ],
      );
      final before = balance(icici());
      expect(
        find.textContaining('from your bank SMS of 15 Oct'),
        findsNWidgets(2),
      );
      await tap(
        tester,
        find.textContaining('from your bank SMS of 15 Oct').first,
      );
      await tap(tester, find.text('Same as…'));
      await tap(tester, find.textContaining('₹500 · 15 Oct'));
      expect(find.text('Counted once'), findsOneWidget);
      expect(balance(icici()), before + 50000);
      expect(
        find.textContaining('from your bank SMS of 15 Oct'),
        findsOneWidget,
      );

      await tap(tester, find.textContaining('from your bank SMS of 15 Oct'));
      expect(
        find.textContaining('SMS from ICICI Bank'),
        findsNWidgets(2),
        reason: 'both SMS shown as its source',
      );
      await tap(tester, find.text('Count separately'));
      expect(balance(icici()), before);
    },
  );

  testWidgets('M4 a hand entry is added, edited, deleted and brought back', (
    tester,
  ) async {
    await start(tester, const Text('wait'));
    await tester.pumpWidget(
      Model(
        model: m,
        child: MaterialApp(home: TransactionsScreen(account: icici())),
      ),
    );
    await tester.pump();
    final before = safe();

    await tap(tester, find.text('Add'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '250');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'What was it? (optional)'),
      'Tea stall',
    );
    await tap(tester, find.text('Save'));
    expect(find.text('Tea stall'), findsOneWidget);
    expect(find.textContaining('added by you · Other'), findsOneWidget);
    expect(safe(), before - 25000);

    await tap(tester, find.text('Tea stall'));
    expect(find.text('Added by you'), findsOneWidget);
    await tap(tester, find.text('Edit'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '300');
    await tap(tester, find.text('Save'));
    expect(safe(), before - 30000);
    expect(find.text('₹300'), findsOneWidget);

    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(find.text('Tea stall'), findsNothing);
    expect(safe(), before);
    await tap(tester, find.text('Undo'));
    expect(find.text('Tea stall'), findsOneWidget);
    expect(safe(), before - 30000);
    expect(texts(tester).where(internal.hasMatch), isEmpty);
  });

  testWidgets(
    'M5 fixing a savings balance and a card; a fix can be taken back',
    (tester) async {
      await start(tester, const Text('wait'));
      final id = icici();
      await tester.pumpWidget(
        Model(
          model: m,
          child: MaterialApp(home: TransactionsScreen(account: id)),
        ),
      );
      await tester.pump();
      final before = balance(id);

      await tap(tester, find.text('Fix balance'));
      expect(find.text('Available balance now'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '70000');
      await tap(tester, find.text('Save'));
      expect(balance(id), 7000000);
      expect(find.text('₹70,000'), findsWidgets);
      expect(find.text('Balance you set'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      expect(balance(id), before);
      expect(find.text('Balance you set'), findsNothing);

      final card = m.snap!.f.accounts
          .firstWhere((a) => a.name == 'ICICI card')
          .id;
      await tester.pumpWidget(
        Model(
          model: m,
          child: MaterialApp(home: TransactionsScreen(account: card)),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('Fix balance'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Billed, not paid yet'),
        '1000',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Not billed yet'),
        '500',
      );
      await tap(tester, find.text('Save'));
      final st = m.snap!.d.states[card]!;
      expect((st.billedUnpaid, st.unbilled), (100000, 50000));
      expect(find.text('Owed ₹1,500'), findsWidgets);
      await tap(tester, find.text('Balance you set'));
      await tap(tester, find.text('Take back'));
      expect(find.text('Balance you set'), findsNothing);
    },
  );

  testWidgets('M4 To review asks which SMS is a hand entry when two could be', (
    tester,
  ) async {
    await start(
      tester,
      const ReviewScreen(),
      extra: [
        debit(1, '700.00', '2026-10-15'),
        debit(2, '700.00', '2026-10-16'),
      ],
      job: (db, now) async {
        final icici = (await db.select(db.account).get())
            .firstWhere((a) => a.name == 'ICICI Savings')
            .id;
        await addConfig(
          db,
          db.manualEntry,
          ManualEntryCompanion.insert(
            kind: ManualKind.txn,
            accountId: icici,
            direction: const Value(Direction.outflow),
            amountPaise: 70000,
            eventOn: '2026-10-15',
            createdAt: now,
          ),
        );
      },
    );
    final before = balance(icici());
    expect(find.textContaining('You added ₹700 by hand'), findsOneWidget);
    await tap(tester, find.text('SMS of 15 Oct'));
    expect(find.text('Matched to your entry'), findsOneWidget);
    expect(find.textContaining('You added ₹700 by hand'), findsNothing);
    expect(
      balance(icici()),
      before + 70000,
      reason: 'only the explicitly linked duplicate is removed; the other SMS stays counted',
    );
  });
}
