// Screens on synthetic data (P24–P30) and the app lock (C32).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:pfm_app/expenses.dart';
import 'package:pfm_app/lock.dart';
import 'package:pfm_app/main.dart';
import 'package:pfm_app/model.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_app/words.dart' show money;
import 'package:pfm_engine/pfm_engine.dart' hide Card;
import 'package:pfm_tools/config_file.dart';

import 'store_test.dart' show inbox, reader;

class FakeAuth implements LocalAuthentication {
  FakeAuth({this.supported = true, this.pass = true});
  bool supported, pass;
  int asked = 0;

  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #isDeviceSupported => Future.value(supported),
    #authenticate => Future.value(++asked > 0 && pass),
    _ => super.noSuchMethod(i),
  };
}

/// The app goes to the background and comes back, through every lifecycle state.
void leaveAndReturn(WidgetTester tester) {
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

/// Every piece of text on screen.
List<String> texts(WidgetTester tester) => [
  for (final e in find.byType(Text).evaluate())
    (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? '',
];

/// Internal terms that must never reach the screen (FR-UX-09).
final internal = RegExp(
  r'posting|occurrence|receivable|payable|fingerprint|cursor|read position|\bN[1-5]\b|sms:|txn:|udhaar:|null',
  caseSensitive: false,
);

void main() {
  late Directory dir;
  late Snapshot empty, setUp;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('pfm-ui');
    String folder(String name) =>
        (Directory('${dir.path}/$name')..createSync()).path;
    final a = Store(folder('a'), dir.path, inBackground: false);
    empty = await a.run((db, now) async => readInbox(db, reader(inbox()), now));
    final b = Store(folder('b'), dir.path, inBackground: false);
    setUp = await b.run((db, now) async {
      await applyConfig(
        db,
        File('../tools/example-config.json').readAsStringSync(),
        now,
      );
      // A bank message in a format no template knows, after the starting balances: a note.
      final unread = {
        'id': 900,
        'address': 'ICICIT',
        'date': DateTime.utc(2026, 10, 14, 8).millisecondsSinceEpoch,
        'body': 'ICICI Bank: Rs 99.00 adjustment noted for ref ZZ1 on your relationship',
      };
      // Money from a UPI ID after the starting balances: a question with answers.
      final received = {
        'id': 901,
        'address': 'KOTAKB',
        'date': DateTime.utc(2026, 10, 14, 10).millisecondsSinceEpoch,
        'body': 'Received Rs.2500.00 in your Kotak Bank AC X918 from anil.k@okaxis on 14-10-26.UPI Ref:628012345699.',
      };
      await readInbox(db, reader([...inbox(), unread, received]), now);
    });
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  Future<void> show(WidgetTester tester, Snapshot s, {bool tall = true}) async {
    if (tall) {
      tester.view.physicalSize = const Size(
        1236,
        6000,
      ); // 412 dp wide, long enough to build every row
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }
    final m =
        AppModel(
            Store(dir.path, dir.path, inBackground: false),
            smsCheck: () async => true,
            secure: (_) async {},
            watch: (_) async {},
          )
          ..snap = s
          ..smsAllowed = true;
    await tester.pumpWidget(MoneyApp(model: m, lock: false));
    await tester.pump();
  }

  group('app lock (C32)', () {
    Widget app(FakeAuth auth, {Duration after = const Duration(minutes: 5)}) =>
        MaterialApp(
          home: AppLock(auth: auth, after: after, child: const Text('SECRET')),
        );

    testWidgets('shows nothing until the phone lock passes', (tester) async {
      final auth = FakeAuth(pass: false);
      await tester.pumpWidget(app(auth));
      await tester.pumpAndSettle();
      expect(find.text('SECRET'), findsNothing);
      expect(find.text('Unlock'), findsOneWidget);
      auth.pass = true;
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();
      expect(find.text('SECRET'), findsOneWidget);
    });

    testWidgets('a phone without a screen lock stays locked and explains why', (
      tester,
    ) async {
      await tester.pumpWidget(app(FakeAuth(supported: false)));
      await tester.pumpAndSettle();
      expect(find.text('SECRET'), findsNothing);
      expect(find.textContaining('no screen lock'), findsOneWidget);
      expect(find.text('Open phone settings'), findsOneWidget);
    });

    testWidgets('locks again after time in the background', (tester) async {
      final auth = FakeAuth();
      await tester.pumpWidget(app(auth, after: Duration.zero));
      await tester.pumpAndSettle();
      expect(find.text('SECRET'), findsOneWidget);
      auth.pass = false;
      leaveAndReturn(tester);
      await tester.pumpAndSettle();
      expect(find.text('SECRET'), findsNothing);
      expect(auth.asked, 2);
    });

    testWidgets('a short trip away does not lock', (tester) async {
      await tester.pumpWidget(app(FakeAuth()));
      await tester.pumpAndSettle();
      leaveAndReturn(tester);
      await tester.pumpAndSettle();
      expect(find.text('SECRET'), findsOneWidget);
    });
  });

  testWidgets('before setup: no spendable figure, a way to set up', (
    tester,
  ) async {
    await show(tester, empty);
    expect(find.textContaining('Spendable'), findsNothing);
    expect(find.text('Set up accounts'), findsOneWidget);
    expect(texts(tester).where(internal.hasMatch), isEmpty);
  });

  testWidgets('home shows the engine figure, the next bill and plain words', (
    tester,
  ) async {
    await show(tester, setUp);
    expect(find.textContaining('Spendable until'), findsOneWidget);
    expect(find.text('Next bill'.toUpperCase()), findsOneWidget);
    expect(find.textContaining('ICICI card'), findsWidgets);
    expect(texts(tester).where(internal.hasMatch), isEmpty);

    await tester.tap(find.text('How is this worked out?'));
    await tester.pumpAndSettle();
    // A minimum to keep is shown where it's taken off; overdraft money in use is shown, not subtracted.
    expect(find.textContaining('− ₹10,000 minimum to keep'), findsOneWidget);
    final sheet = find.byType(Scrollable).last;
    for (final f in [
      find.textContaining('Borrowed from overdrafts, not subtracted above'),
      find.text('Bajaj flexi'),
      find.text('Own minus owe (loans not included)'),
    ]) {
      await tester.scrollUntilVisible(f, 100, scrollable: sheet);
      expect(f, findsOneWidget);
    }
    await tester.scrollUntilVisible(
      find.text('If people pay you back'),
      -100,
      scrollable: sheet,
    );
    expect(find.text('If people pay you back'), findsOneWidget);
    expect(texts(tester).where(internal.hasMatch), isEmpty);
  });

  testWidgets('every tab renders with plain words', (tester) async {
    await show(tester, setUp);
    for (final tab in ['Expenses', 'Bills', 'People']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      expect(texts(tester).where(internal.hasMatch), isEmpty, reason: tab);
    }
    expect(find.text('To collect'), findsOneWidget);
    expect(find.text('Ravi'), findsOneWidget);
    await tester.tap(find.text('Bills').last);
    await tester.pumpAndSettle();
    expect(find.text('Scapia'), findsOneWidget);
    expect(find.text('Not billed yet'), findsWidgets);
  });

  testWidgets(
    'review: every item remains discoverable; only answerable questions get answer buttons',
    (tester) async {
      final qs = questions(setUp), ns = notes(setUp);
      expect(qs, isNotEmpty);
      expect(ns, isNotEmpty);
      expect(setUp.reviews.length, greaterThan(qs.length));
      await show(tester, setUp);
      expect(
        find.text(
          '${setUp.reviews.length} ${setUp.reviews.length == 1 ? 'item' : 'items'} to review',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Expenses').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('To review: ${setUp.reviews.length}'));
      await tester.pumpAndSettle();
      expect(find.byType(ReviewCard), findsNWidgets(qs.length));
      await tester.tap(find.text('Also noticed'));
      await tester.pumpAndSettle();
      for (final n in ns) {
        expect(find.text(n), findsOneWidget);
      }
      expect(texts(tester).where(internal.hasMatch), isEmpty);
    },
  );

  testWidgets(
    'a start shows the last numbers at once, labelled, then swaps in new ones (NFR-PERF-01)',
    (tester) async {
      // Made outside the test's fake clock, so its jobs can run in runAsync below.
      final m = (await tester.runAsync(() async {
        final store = Store(
          '${dir.path}/b',
          dir.path,
          inBackground: false,
          reader: reader(inbox()),
        );
        return AppModel(
          store,
          smsCheck: () async => true,
          secure: (_) async {},
          watch: (_) async {},
        );
      }))!..busy = true; // the inbox read and rebuild of this start are still running
      expect(m.home, isNotNull, reason: 'saved by the setUpAll rebuild');
      await tester.pumpWidget(MoneyApp(model: m, lock: false));
      await tester.pump();
      final figure = money(setUp.n.safe.amount);
      expect(find.text(figure), findsOneWidget);
      expect(find.textContaining('Numbers from '), findsOneWidget);
      expect(find.textContaining('updating'), findsOneWidget);
      expect(texts(tester).where(internal.hasMatch), isEmpty);
      await tester.tap(find.text('Expenses').last);
      await tester.pump();
      expect(find.text('Working out your numbers…'), findsOneWidget);

      m.busy = false;
      await tester.runAsync(m.refresh);
      await tester.pump();
      expect(find.textContaining('Your spending'), findsOneWidget);
      await tester.tap(find.text('Home').last);
      await tester.pump();
      expect(find.text(figure), findsOneWidget);
      expect(find.textContaining('Numbers from '), findsNothing);
      expect(find.textContaining('SMS read '), findsOneWidget);
    },
  );

  test('screenshots are allowed unless the owner turns them off', () async {
    final calls = <bool>[];
    final store = Store('${dir.path}/b', dir.path, inBackground: false);
    final m = AppModel(
      store,
      smsCheck: () async => false,
      secure: (on) async => calls.add(on),
      watch: (_) async {},
    );
    await m.refresh();
    expect(calls.last, isFalse);
    await m.change(
      (db, now) => setSetting(db, AppModel.captureSetting, 'false'),
    );
    expect(calls.last, isTrue);
    await m.change(
      (db, now) => setSetting(db, AppModel.captureSetting, 'true'),
    );
    expect(calls.last, isFalse);
    m.forget();
    expect(calls.last, isFalse);
  });

  testWidgets('fits a 320 dp phone at 200% text size', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, setUp, tall: false);
    for (final tab in ['Expenses', 'Bills', 'People', 'Home']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
    }
    // Transactions, one transaction's source, and an account with its buttons (M3–M5).
    await tester.tap(find.byTooltip('All transactions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Accounts and settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ICICI Savings'));
    await tester.pumpAndSettle();
    expect(find.text('Fix balance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
