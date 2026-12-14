// Teaching the app a message (roadmap M2) on synthetic data: store jobs and screens.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/expenses.dart';
import 'package:pfm_app/model.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_app/teach.dart';
import 'package:pfm_app/source_messages.dart';
import 'package:pfm_app/words.dart' show moneyExact;
import 'package:pfm_engine/pfm_engine.dart' hide Card;
import 'package:pfm_tools/config_file.dart';

import 'app_test.dart' show internal, texts;
import 'store_test.dart' show inbox, reader;

const first =
    'Dear Customer, Rs.1,250.00 debited from A/c XX512 on 14-Oct-26 to QUICKMART STORES. '
    'UPI Ref 612345678901. -XYZ Bank';
const second =
    'Dear Customer, Rs.80.00 debited from A/c XX512 on 15-Oct-26 to TEA POINT. '
    'UPI Ref 612345678999. -XYZ Bank';

Span tap(String body, String text) {
  final i = body.indexOf(text);
  return (start: i, end: i + text.length);
}

void main() {
  late Directory dir;
  late Store store;
  late Snapshot before, taught;
  late int icici;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('pfm-teach');
    store = Store(dir.path, dir.path, inBackground: false);
    before = await store.run((db, now) async {
      await applyConfig(
        db,
        File('../tools/example-config.json').readAsStringSync(),
        now,
      );
      Map<Object?, Object?> row(int id, String body, DateTime at) => {
        'id': id,
        'address': 'AD-XYZBNK-S',
        'date': at.millisecondsSinceEpoch,
        'body': body,
      };
      await readInbox(
        db,
        reader([
          ...inbox(),
          row(900, first, DateTime.utc(2026, 10, 14, 8)),
          row(901, second, DateTime.utc(2026, 10, 15, 8)),
        ]),
        now,
      );
    });
    icici = before.f.accounts.firstWhere((a) => a.name == 'ICICI Savings').id;
    final example = unread(before).firstWhere((x) => x.body == first);
    taught = await store.run(
      saveFormatJob(
        teach(
          before.f,
          example,
          accountId: icici,
          direction: Direction.outflow,
          amount: tap(first, 'Rs.1,250.00'),
          merchant: tap(first, 'QUICKMART STORES.'),
        ),
      ),
    );
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('each suggestion links only its own SMS even when the header has other messages', () {
    final reviews = before.reviews.where(
      (r) =>
          r.kind == ReviewKind.lowConfidence && r.payload['sender'] == 'XYZBNK',
    );
    expect(reviews, hasLength(2));
    expect(
      {for (final r in reviews) reviewMessages(before, r).single.body},
      {first, second},
    );
    expect(moneyExact(325075), '₹3,250.75');
    expect(moneyExact(-105), '−₹1.05');
    expect(moneyExact(100000), '₹1,000');
  });

  test('teaching counts the example and its kind; deleting removes them; undo brings them back', () async {
    final was = before.d.states[icici]!.available!;
    expect(
      unread(before).where((x) => x.sender == 'AD-XYZBNK-S'),
      hasLength(2),
    );
    expect(taught.d.states[icici]!.available, was - 125000 - 8000);
    expect(unread(taught).where((x) => x.sender == 'AD-XYZBNK-S'), isEmpty);
    final id = taughtFormats(taught.f).single.id!;
    final deleted = await store.run(deleteFormatJob(id));
    expect(deleted.d.states[icici]!.available, was);
    expect(
      unread(deleted).where((x) => x.sender == 'AD-XYZBNK-S'),
      hasLength(2),
    );
    final back = await store.run(deleteFormatJob(id, undo: true));
    expect(back.d.states[icici]!.available, was - 125000 - 8000);
  });

  Future<AppModel> show(WidgetTester tester, Snapshot s, Widget screen) async {
    tester.view.physicalSize = const Size(1236, 6000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final m = AppModel(
      store,
      smsCheck: () async => true,
      secure: (_) async {},
      watch: (_) async {},
    )..snap = s;
    await tester.pumpWidget(
      Model(
        model: m,
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pump();
    return m;
  }

  testWidgets(
    'messages not understood → teach: mark it, see what it would count',
    (tester) async {
      await show(tester, before, const NotUnderstoodScreen());
      expect(find.text('XYZBNK'), findsOneWidget);
      expect(find.text('2 messages'), findsOneWidget);
      expect(texts(tester).where(internal.hasMatch), isEmpty);
      await tester.tap(find.text('XYZBNK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(first));
      await tester.pumpAndSettle();

      expect(find.text('Teach this message'), findsOneWidget);
      expect(find.text('Save and count it'), findsOneWidget);
      // Another bank's account with the same digits is never picked for it.
      expect(find.text('Choose the account'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'ICICI Savings'));
      await tester.pumpAndSettle();
      // Amount, money out and the shop came from the message: other shops count too.
      expect(
        find.text(
          'This message and 1 more from XYZBNK: money out of ICICI Savings.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('₹80 · TEA POINT'), findsOneWidget);
      expect(find.text('Save and count them'), findsOneWidget);
      // Tapping a marked shop word clears it: its words become fixed text.
      await tester.tap(find.text('QUICKMART'));
      await tester.pumpAndSettle();
      expect(
        find.text('Only this message from XYZBNK: money out of ICICI Savings.'),
        findsOneWidget,
      );
      expect(find.textContaining('Tap the shop or person'), findsOneWidget);
      // Tapping a number marks the amount; tapping the shop's words marks them again.
      await tester.tap(find.text('Rs.1,250.00'));
      await tester.tap(find.text('QUICKMART'));
      await tester.tap(find.text('STORES.'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This message and 1 more from XYZBNK: money out of ICICI Savings.',
        ),
        findsOneWidget,
      );
      expect(texts(tester).where(internal.hasMatch), isEmpty);
    },
  );

  testWidgets(
    'messages taught: counted ones with "Not this one"; the shape shared has no digits',
    (tester) async {
      await show(tester, taught, const TaughtScreen());
      expect(find.text('From XYZBNK'), findsOneWidget);
      expect(
        find.text('Money out of ICICI Savings · 2 counted'),
        findsOneWidget,
      );
      await tester.tap(find.text('From XYZBNK'));
      await tester.pumpAndSettle();
      expect(find.text('Counted by what you taught (2)'), findsOneWidget);
      expect(find.text('Not this one'), findsNWidgets(2));
      expect(texts(tester).where(internal.hasMatch), isEmpty);
      await tester.tap(find.text('Share its shape'));
      await tester.pumpAndSettle();
      final shared = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .data!;
      expect(shared, contains('<amount>'));
      expect(shared, contains('<name>'));
      expect(shared, isNot(matches(RegExp(r'\d'))));
      expect(shared, isNot(contains('QUICKMART')));
    },
  );

  testWidgets('spending counted by what you taught is marked', (tester) async {
    await show(tester, taught, Scaffold(body: ExpensesTab(taught)));
    // The tab opens on today's month; the taught SMS are from October 2026.
    for (var i = 0; i < 120 && find.text('Oct 2026').evaluate().isEmpty; i++) {
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Counted by what you taught'), findsNWidgets(2));
  });

  testWidgets(
    'filled in from the message, but nothing counts until the account is chosen and Save pressed',
    (tester) async {
      final sms = unread(before).firstWhere((x) => x.body == first);
      await show(tester, before, TeachScreen(sms));
      expect(find.text('XYZBNK · 14 Oct'), findsOneWidget);
      expect(find.text('What will be counted'), findsOneWidget);
      expect(find.text('Tap the amount in the message'), findsNothing);
      expect(find.text('Choose money out or money in'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      final oldBalance = before.d.states[icici]!.available;
      await tester.tap(find.widgetWithText(ChoiceChip, 'ICICI Savings'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      expect(
        find.text(
          'This message and 1 more from XYZBNK: money out of ICICI Savings.',
        ),
        findsOneWidget,
      );
      expect(before.d.states[icici]!.available, oldBalance);
    },
  );
}
