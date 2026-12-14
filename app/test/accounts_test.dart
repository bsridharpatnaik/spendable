// Accounts and settings on synthetic data: changing an account's minimum to keep, adding an account
// by hand for a bank the app can't read and teaching it a message.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/accounts.dart';
import 'package:pfm_app/model.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_app/teach.dart';
import 'package:pfm_app/words.dart';
import 'package:pfm_engine/pfm_engine.dart' show addDays, kolkataDate;
import 'package:pfm_tools/config_file.dart';

import 'app_test.dart' show internal, texts;
import 'store_test.dart' show inbox, reader;

/// A bank no bundled format knows; no dates in the text, so each counts when it arrives.
const first =
    'Dear Customer, Rs.1,250.00 debited from A/c XX512 to QUICKMART STORES. UPI Ref 612345678901. -XYZ Bank';
const second =
    'Dear Customer, Rs.80.00 debited from A/c XX512 to TEA POINT. UPI Ref 612345678999. -XYZ Bank';

/// The rebuild does real database work: let real time pass between frames until it is done.
Future<void> settle(WidgetTester tester, AppModel m) async {
  for (var i = 0; i < 500 && (i == 0 || m.busy); i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('pfm-accounts'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets(
    'a savings account\'s screen changes its minimum to keep and the spendable figure',
    (tester) async {
      final m = (await tester.runAsync(() async {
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
          await readInbox(db, reader(inbox()), now);
        });
        return m;
      }))!;
      final before = m.snap!;
      int minimum() => m.snap!.f.accounts
          .firstWhere((a) => a.name == 'ICICI Savings')
          .minReservePaise;
      expect(minimum(), 1000000);

      await tester.pumpWidget(
        Model(
          model: m,
          child: const MaterialApp(home: AccountsScreen()),
        ),
      );
      await tester.tap(find.text('ICICI Savings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Minimum to keep'));
      await tester.pumpAndSettle();
      expect(
        find.text('10000.00'),
        findsOneWidget,
        reason: 'the current minimum, in rupees',
      );
      await tester.enterText(find.byType(TextField), '15000');
      await tester.tap(find.text('Save'));
      await settle(tester, m);

      expect(minimum(), 1500000);
      expect(m.snap!.n.safe.amount, before.n.safe.amount - 500000);
      expect(find.textContaining('minimum to keep ₹15,000'), findsOneWidget);
      expect(find.text('Minimum to keep saved'), findsOneWidget);
    },
  );

  testWidgets(
    "only an unknown bank's SMS: add its account from the teach screen, teach it, see the balance",
    (tester) async {
      tester.view.physicalSize = const Size(1236, 6000);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final now = DateTime.now().toUtc();
      Map<Object?, Object?> row(int id, String body, Duration ago) => {
        'id': id,
        'address': 'AD-XYZBNK-S',
        'date': now.subtract(ago).millisecondsSinceEpoch,
        'body': body,
      };
      final m = (await tester.runAsync(() async {
        final m = AppModel(
          Store(dir.path, dir.path, inBackground: false),
          smsCheck: () async => true,
          secure: (_) async {},
          watch: (_) async {},
        );
        await m.change(
          (db, now) => readInbox(
            db,
            reader([
              row(1, first, const Duration(minutes: 20)),
              row(2, second, const Duration(minutes: 10)),
            ]),
            now,
          ),
        );
        return m;
      }))!;
      expect(m.snap!.f.accounts, isEmpty);
      expect(
        m.snap!.suggestions,
        isEmpty,
        reason: 'no format reads this bank, so nothing is found in the SMS',
      );

      await tester.pumpWidget(
        Model(
          model: m,
          child: const MaterialApp(home: NotUnderstoodScreen()),
        ),
      );
      await tester.tap(find.text('XYZBNK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(first));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add the account'));
      await tester.pumpAndSettle();

      expect(find.text('Add an account'), findsOneWidget);
      expect(
        find.text('512'),
        findsOneWidget,
        reason: "the message's digits, pre-filled",
      );
      expect(find.text('Starting balance from now'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Name'),
        'XYZ Savings',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Starting balance (₹)'),
        '10000',
      );
      // From the start of yesterday, so both messages count on top of it.
      final yesterday = addDays(kolkataDate(now), -1);
      await tester.tap(find.text('Starting balance from now'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Switch to input'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        const DefaultMaterialLocalizations().formatCompactDate(
          DateTime.parse(yesterday),
        ),
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(
        find.text('Starting balance from the start of ${day(yesterday)}'),
        findsOneWidget,
      );
      expect(texts(tester).where(internal.hasMatch), isEmpty);
      await tester.tap(find.text('Add account'));
      await settle(tester, m);

      final xyz = m.snap!.f.accounts.single;
      expect(xyz.institution, isNull);
      expect(m.snap!.f.masksOf(xyz.id), ['512']);
      expect(
        m.snap!.d.states[xyz.id]!.available,
        1000000,
        reason: 'not taught yet: the messages count nothing',
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'XYZ Savings'))
            .selected,
        isTrue,
        reason: 'the new account is picked',
      );

      // Amount, money out and the shop are filled in from the message: nothing else to tap.
      expect(
        find.text(
          'This message and 1 more from XYZBNK: money out of XYZ Savings.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Save and count them'));
      await settle(tester, m);

      final st = m.snap!.d.states[xyz.id]!;
      expect(st.available, 1000000 - 125000 - 8000);
      expect(st.estimated, isFalse);
      await tester.pumpWidget(
        Model(
          model: m,
          child: const MaterialApp(home: AccountsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(money(1000000 - 125000 - 8000)), findsOneWidget);
      expect(
        find.textContaining(
          'Starting balance on ${day(yesterday)} · Worked out',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    '"Add an account" in Accounts and settings fits a 320 dp phone at 200% text size',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final m = (await tester.runAsync(() async {
        final m = AppModel(
          Store(dir.path, dir.path, inBackground: false),
          smsCheck: () async => true,
          secure: (_) async {},
          watch: (_) async {},
        );
        await m.change((db, now) async {});
        return m;
      }))!;
      await tester.pumpWidget(
        Model(
          model: m,
          child: const MaterialApp(home: AccountsScreen()),
        ),
      );
      await tester.tap(find.text('Add an account'));
      await tester.pumpAndSettle();
      for (final kind in ['Card', 'Overdraft', 'Savings']) {
        await tester.tap(find.text(kind));
        await tester.pumpAndSettle();
      }
      expect(find.text('Last digits of the account'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a bank account found in SMS: mark it an overdraft (left to draw, never cash), or leave it out',
    (tester) async {
      tester.view.physicalSize = const Size(1236, 4000);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final now = DateTime.now().toUtc();
      final m = (await tester.runAsync(() async {
        final m = AppModel(
          Store(
            dir.path,
            dir.path,
            inBackground: false,
            reader: reader([
              {
                'id': 1,
                'address': 'PNBSMS',
                'date': now
                    .subtract(const Duration(days: 1))
                    .millisecondsSinceEpoch,
                'body': 'Ac XX1234 Debited with Rs.5000.00, 05-10-2026 09:00:00. Aval Bal Rs.995000.00 . Helpline',
              },
            ]),
          ),
          smsCheck: () async => true,
          secure: (_) async {},
          watch: (_) async {},
        );
        await m.refresh();
        return m;
      }))!;
      final a = m.snap!.f.accounts.single;
      expect(
        m.snap!.n.usable.amount,
        99500000,
        reason: 'added by itself as savings',
      );
      await tester.pumpWidget(
        Model(
          model: m,
          child: const MaterialApp(home: AccountsScreen()),
        ),
      );
      await tester.tap(find.text(a.name));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Starting balance from SMS of'),
        findsOneWidget,
      );

      await tester.tap(find.text('Leave out of Spendable'));
      await settle(tester, m);
      expect(m.snap!.n.usable.amount, 0);
      expect(find.textContaining('Left out of Spendable'), findsWidgets);
      await tester.tap(find.text('Count in Spendable'));
      await settle(tester, m);
      expect(m.snap!.n.usable.amount, 99500000);

      await tester.tap(find.text('This is an overdraft'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make it an overdraft'));
      await settle(tester, m);
      expect(m.snap!.f.account(a.id)!.kind.name, 'od');
      expect(
        m.snap!.n.usable.amount,
        0,
        reason: 'what is left to draw is never cash',
      );
      expect(find.text('₹9,95,000 left to draw'), findsWidgets);
      expect(find.text('This is a savings account'), findsOneWidget);
    },
  );
}
