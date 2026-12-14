// The "Add account" sheets of guided setup at a 360 dp phone (1080 px at 3x) with a status bar,
// a navigation bar and, in one pass, the keyboard. Fields keep a gap so a floating label never
// overlaps the help text above it, and the sheet stays below the status bar.
// PFM_FONT_DIR (Roboto + MaterialIcons) and PFM_PREVIEW_DIR save PNGs for review.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/main.dart';
import 'package:pfm_app/model.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_engine/pfm_engine.dart' show AccountKind;

import 'store_test.dart' show reader;

void main() {
  late Directory dir;
  late AppModel model;
  const channel = MethodChannel('pfm/platform');
  setUpAll(() async {
    final fonts = Platform.environment['PFM_FONT_DIR'];
    if (fonts == null) return;
    for (final entry in {
      'Roboto': ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf'],
      'MaterialIcons': ['MaterialIcons-Regular.otf'],
    }.entries) {
      final loader = FontLoader(entry.key);
      for (final file in entry.value) {
        loader.addFont(
          File('$fonts/$file')
              .readAsBytes()
              .then((b) => ByteData.sublistView(b)),
        );
      }
      await loader.load();
    }
  });
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pfm-sheet-');
    final now = DateTime.now().toUtc();
    var id = 0;
    Map<String, Object> sms(String address, String body, int daysAgo) => {
      'id': ++id,
      'address': address,
      'date': now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch,
      'body': body,
    };
    final store = Store(
      dir.path,
      dir.path,
      inBackground: false,
      reader: reader([
        for (var i = 0; i < 30; i++)
          sms(
            'AX-ICICIB',
            'ICICI Bank Acc XX512 debited Rs. ${50 + i}.00 on 13-Oct-26 InfoUPI.Avl Bal Rs. ${82340 - i}.50',
            30 - i,
          ),
        sms(
          'AX-ICICIB',
          'INR 1,250.00 spent using ICICI Bank Card XX6610 on 12-Oct-26 on ZOMATO. Avl Limit: INR 1,48,400.00 If not you, call 1800XXXXXXX/SMS BLOCK 6610 to 92XXXXXXXX',
          2,
        ),
        // Not seen for over six months: found, but not added by itself (ADR 0004). XX512 is added,
        // and the card, with no statement for its bill day, stays a suggestion too.
        sms(
          'AX-ICICIB',
          'ICICI Bank Acc XX777 debited Rs. 10.00 on 13-Feb-26 InfoUPI.Avl Bal Rs. 82,314.50',
          250,
        ),
      ]),
    );
    model = AppModel(
      store,
      smsCheck: () async => true,
      secure: (_) async {},
      watch: (_) async {},
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return call.method == 'askSms' || call.method == 'smsAllowed'
              ? true
              : null;
        });
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> settle(WidgetTester t) async {
    await t.pump();
    for (var i = 0; i < 300 && model.busy; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t);
  }

  Future<void> check(WidgetTester t, String name) async {
    expect(t.takeException(), isNull, reason: '$name must fit');
    final sheet = t.getRect(find.byType(BottomSheet));
    expect(
      sheet.top,
      greaterThanOrEqualTo(100 / 3),
      reason: '$name below the status bar',
    );
    final fields =
        find
            .byWidgetPredicate((w) => w is FormField)
            .hitTestable()
            .evaluate()
            .map((e) => t.getRect(find.byElementPredicate((x) => x == e)))
            .toList()
          ..sort((a, b) => a.top.compareTo(b.top));
    for (var i = 1; i < fields.length; i++) {
      expect(
        fields[i].top - fields[i - 1].bottom,
        greaterThanOrEqualTo(8),
        reason: '$name: field ${i + 1} touches the one above',
      );
    }
    final out = Platform.environment['PFM_PREVIEW_DIR'];
    if (out == null) return;
    await t.runAsync(() async {
      final view = t.binding.renderViews.first;
      final image = await (view.debugLayer! as OffsetLayer).toImage(
        Offset.zero & t.view.physicalSize,
        pixelRatio: 2 / 3,
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final keyboard in [false, true]) {
    testWidgets(
      'add-account sheets fit the phone, keyboard ${keyboard ? 'open' : 'closed'}',
      (t) async {
        t.view.physicalSize = const Size(1080, 2354);
        t.view.devicePixelRatio = 3;
        t.view.padding = const FakeViewPadding(top: 100, bottom: 48);
        t.view.viewPadding = const FakeViewPadding(top: 100, bottom: 48);
        addTearDown(t.view.reset);
        await t.pumpWidget(MoneyApp(model: model, lock: false));
        await tap(t, find.text('Start fresh'));
        await tap(t, find.text('Read existing SMS'));
        await tap(t, find.text('Continue'));
        final k = keyboard ? '-keyboard' : '';
        Future<void> open(Finder f, String name) async {
          await tap(t, f);
          expect(
            t
                .getRect(
                  find
                      .descendant(
                        of: find.byType(BottomSheet),
                        matching: find.textContaining('Add '),
                      )
                      .first,
                )
                .top,
            lessThan(
              t
                  .getRect(find.byWidgetPredicate((w) => w is FormField).first)
                  .top,
            ),
            reason: 'the title comes first',
          );
          if (keyboard) {
            await t.tap(find.byType(TextFormField).at(1));
            t.view.viewInsets = const FakeViewPadding(bottom: 900);
            await t.pumpAndSettle();
          }
          await check(t, '$name$k');
          if (!keyboard && name == 'savings') {
            await t.tap(find.textContaining('Received messages'));
            await t.pumpAndSettle();
            await check(t, '$name-messages');
          }
          t.view.viewInsets = FakeViewPadding.zero;
          await t.pumpAndSettle();
          Navigator.of(t.element(find.byType(Form))).pop();
          await t.pumpAndSettle();
        }

        await open(find.text('icici XX777'), 'savings');
        await open(find.text('ICICI Bank card'), 'card');
        await open(find.text('Add an account yourself'), 'by-hand');
      },
    );
  }

  testWidgets('a removed suggestion asks first and never comes back', (
    t,
  ) async {
    t.view.physicalSize = const Size(1080, 2354);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MoneyApp(model: model, lock: false));
    await tap(t, find.text('Start fresh'));
    await tap(t, find.text('Read existing SMS'));
    await tap(t, find.text('Continue'));
    final remove = find.descendant(
      of: find.widgetWithText(ListTile, 'icici XX777'),
      matching: find.byTooltip('Remove'),
    );
    await tap(t, remove);
    await tap(t, find.text('Cancel'));
    expect(find.text('icici XX777'), findsOneWidget);
    await tap(t, remove);
    await tap(t, find.widgetWithText(FilledButton, 'Remove'));
    expect(find.text('icici XX777'), findsNothing);
    expect(find.text('ICICI Bank card'), findsOneWidget);
    await tap(t, find.text('Back'));
    await tap(t, find.text('Read SMS again'));
    await tap(t, find.text('Continue'));
    expect(
      find.text('icici XX777'),
      findsNothing,
      reason: 'reading SMS again does not bring it back',
    );
  });

  testWidgets(
    'a bank account from SMS can be added as an overdraft: used is the limit minus the SMS available',
    (t) async {
      t.view.physicalSize = const Size(1080, 4000);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MoneyApp(model: model, lock: false));
      await tap(t, find.text('Start fresh'));
      await tap(t, find.text('Read existing SMS'));
      await tap(t, find.text('Continue'));
      expect(
        find.textContaining('XX512'),
        findsOneWidget,
        reason: 'added by itself from its latest SMS balance',
      );
      await tap(t, find.text('icici XX777'));
      await tap(t, find.text('Overdraft'));
      expect(find.text('Minimum to keep (₹)'), findsNothing);
      await t.enterText(
        find.widgetWithText(TextFormField, 'Limit (₹)'),
        '100000',
      );
      await t.pump();
      // The latest SMS balance shows ₹82,314.50 available.
      expect(find.text('17685.50'), findsOneWidget);
      expect(
        find.text('₹17,685.50 used of ₹1,00,000 · ₹82,314.50 left to draw'),
        findsOneWidget,
      );
      await tap(t, find.text('Add account'));
      final a = model.snap!.f.accounts.singleWhere(
        (a) => a.kind == AccountKind.od,
      );
      expect(a.limitPaise, 10000000);
      expect(
        model.snap!.d.states[a.id]!.debt,
        1768550,
        reason: 'a debt, never money to spend',
      );
    },
  );
}
