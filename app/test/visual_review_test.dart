// Render real Flutter screens using invented data only. Set PFM_PREVIEW_DIR to
// save PNGs for review; no device, inbox access or real database is involved.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/design.dart';
import 'package:pfm_app/calculations.dart';
import 'package:pfm_app/home.dart';
import 'package:pfm_app/bills.dart';
import 'package:pfm_app/expenses.dart';
import 'package:pfm_app/people.dart';
import 'package:pfm_app/csv_export.dart';
import 'package:pfm_app/model.dart';
import 'package:pfm_app/onboarding.dart';
import 'package:pfm_app/reconciliation.dart';
import 'package:pfm_app/setup_editor.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_app/teach.dart';
import 'package:pfm_tools/config_file.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'store_test.dart' show reader;

void main() {
  late Directory dir;
  late Store store;
  late Snapshot snapshot;
  Snapshot fixtureTime(Snapshot raw) {
    final at = DateTime.utc(2026, 10, 16, 12);
    final derived = derive(raw.f, at);
    return Snapshot(
      raw.f,
      derived,
      computeNumbers(raw.f, derived, at),
      computeAlerts(raw.f, derived, computeNumbers(raw.f, derived, at), at),
      suggestSetup(raw.f, derived, at),
      raw.inbox,
      at,
    );
  }

  const body =
      'A/c XX8642 deducted INR 3250.75 towards EXAMPLE LENDER UMRN: TEST12345678';
  setUpAll(() async {
    final fonts = Platform.environment['PFM_FONT_DIR'];
    if (fonts != null) {
      for (final entry in {
        'Roboto': ['Roboto-Regular.ttf', 'Roboto-Bold.ttf'],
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
    }
    dir = Directory.systemTemp.createTempSync('pfm-visual-');
    store = Store(dir.path, dir.path, inBackground: false);
    snapshot = await store.run((db, _) async {
      final now = DateTime.utc(2026, 10, 16, 12);
      await applyConfig(db, '''{
        "accounts": [
          {"key":"bank","kind":"savings","name":"Everyday savings","institution":"hdfc","masks":["8642"],"minReserve":5000,
           "opening":{"at":"2026-10-01T09:00:00+05:30","available":65000}},
          {"key":"reserve","kind":"savings","name":"Rainy day fund","institution":"kotak","masks":["9753"],"minReserve":10000,
           "opening":{"at":"2026-10-01T09:00:00+05:30","available":25000}},
          {"key":"card","kind":"card","name":"Everyday credit card","institution":"hdfc","statementDay":20,"dueDay":5,"payFrom":"bank",
           "cards":[{"kind":"main","last4":"2468"}],
           "opening":{"at":"2026-10-01T09:00:00+05:30","billedUnpaid":8500,"unbilled":3200}}
        ],
        "income":[{"name":"Salary","fixed":true,"amount":95000,"rule":"last_working_day","account":"bank"}],
        "recurring":[{"name":"Electricity","kind":"bill","amount":1800,"frequency":"monthly","nextDue":"2026-10-22","payFrom":"bank"}],
        "people":[{"name":"Example Friend"}]
      }''', now);
      await readInbox(
        db,
        reader([
          {
            'id': 1,
            'address': 'AD-NEWBNK-S',
            'date': DateTime.utc(2026, 10, 15, 8).millisecondsSinceEpoch,
            'body': body,
          },
        ]),
        now,
      );
    });
    snapshot = fixtureTime(snapshot);
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  Future<void> render(
    WidgetTester tester,
    String name,
    Widget page, {
    Brightness brightness = Brightness.light,
    double scale = 1,
    double width = 390,
  }) async {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final model =
        AppModel(
            store,
            smsCheck: () async => true,
            secure: (_) async {},
            watch: (_) async {},
          )
          ..snap = snapshot
          ..smsAllowed = true;
    final boundary = GlobalKey();
    await tester.pumpWidget(
      Model(
        model: model,
        child: MaterialApp(
          theme: moneyTheme(brightness),
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(key: boundary, child: page),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.takeException(),
      isNull,
      reason: '$name must fit the phone screen',
    );
    if (name == 'message-review') {
      expect(find.text('Teach this message'), findsOneWidget);
      expect(
        find.text('3250.75'),
        findsOneWidget,
        reason: 'the message, word by word',
      );
    }
    final output = Platform.environment['PFM_PREVIEW_DIR'];
    if (output != null && scale == 1) {
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory(output).createSync(recursive: true);
        File('$output/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }
  }

  testWidgets('small phone with large text across core journeys', (t) async {
    for (final (name, page) in <(String, Widget)>[
      ('bills-small', BillsTab(snapshot)),
      ('people-small', PeopleTab(snapshot)),
      ('expenses-small', ExpensesTab(snapshot)),
      (
        'income-form-small',
        SetupEditor(
          setupSections.firstWhere((s) => s.table == 'income_source'),
        ),
      ),
      ('export-small', const CsvExportScreen()),
      ('review-small', TeachScreen(snapshot.f.sms.single)),
      ('calculations-small', CalculationScreen(snapshot)),
    ]) {
      await render(t, name, Scaffold(body: page), scale: 2, width: 320);
      await t.pumpWidget(const SizedBox.shrink());
    }
  });
  testWidgets('unfamiliar SMS stays reachable without answerable questions', (
    t,
  ) async {
    await render(t, 'review-entry', Scaffold(body: ExpensesTab(snapshot)));
    expect(find.text('To review: 1'), findsOneWidget);
    await t.tap(find.text('To review: 1'));
    await t.pumpAndSettle();
    expect(find.text('Messages not understood: 1'), findsOneWidget);
    await t.tap(find.text('Messages not understood: 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('NEWBNK'));
    await t.pumpAndSettle();
    await t.tap(find.text(body));
    await t.pumpAndSettle();
    expect(find.text('Teach this message'), findsOneWidget);
  });
  testWidgets('onboarding steps fit a small phone and preserve progress', (
    t,
  ) async {
    final original = snapshot;
    for (var step = 0; step < 5; step++) {
      snapshot = fixtureTime(
        (await t.runAsync(() => store.run(setupStepJob(step))))!,
      );
      await render(
        t,
        'onboarding-small-$step',
        const OnboardingScreen(),
        scale: 2,
        width: 320,
      );
      await t.pumpWidget(const SizedBox.shrink());
    }
    snapshot = fixtureTime(
      (await t.runAsync(() => store.run(setupStepJob(0))))!,
    );
    await render(t, 'onboarding', const OnboardingScreen());
    snapshot = original;
  });
  testWidgets('home light', (t) => render(t, 'home-light', const Shell()));
  testWidgets(
    'headline and account links expose the calculation and its source',
    (t) async {
      await render(t, 'calculation-entry', const Shell());
      await t.tap(find.byKey(const ValueKey('explain-spendable')));
      await t.pumpAndSettle();
      expect(find.text('How your money adds up'), findsOneWidget);
      expect(find.text('1. Usable cash'), findsOneWidget);
      expect(find.text('2. Free right now'), findsOneWidget);
      expect(find.text('3. Spendable until 30 Oct'), findsOneWidget);
      expect(find.text('₹61,500'), findsWidgets);
      expect(find.text('₹61,500 ÷ 14 days = ₹4,392.85 a day'), findsOneWidget);
      await t.ensureVisible(
        find.byKey(const ValueKey('calculation-line:Everyday savings')),
      );
      await t.tap(
        find.byKey(const ValueKey('calculation-line:Everyday savings')),
      );
      await t.pumpAndSettle();
      expect(find.text('View account and transactions'), findsOneWidget);
      await t.tap(find.text('View account and transactions'));
      await t.pumpAndSettle();
      expect(find.text('Everyday savings'), findsWidgets);
      expect(find.text('Fix balance'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'home dark',
    (t) => render(t, 'home-dark', const Shell(), brightness: Brightness.dark),
  );
  testWidgets(
    'calculation breakdown',
    (t) => render(t, 'calculations', CalculationScreen(snapshot)),
  );
  testWidgets(
    'calculation with large text',
    (t) =>
        render(t, 'calculations-large', CalculationScreen(snapshot), scale: 2),
  );
  testWidgets(
    'expected income',
    (t) => render(
      t,
      'expected-income',
      SetupListScreen(
        setupSections.firstWhere((s) => s.table == 'income_source'),
      ),
    ),
  );
  testWidgets('setup', (t) => render(t, 'setup', const SetupScreen()));
  testWidgets(
    'reconciliation',
    (t) => render(t, 'reconciliation', const ReconciliationScreen()),
  );
  testWidgets(
    'message suggestion',
    (t) => render(t, 'message-review', TeachScreen(snapshot.f.sms.single)),
  );
  testWidgets(
    'home with large text',
    (t) => render(t, 'home-large-text', const Shell(), scale: 2),
  );
  testWidgets(
    'message review with large text',
    (t) => render(
      t,
      'review-large-text',
      TeachScreen(snapshot.f.sms.single),
      scale: 2,
    ),
  );
}
