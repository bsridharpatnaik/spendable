import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/accounts.dart' show addAccountJob;
import 'package:pfm_app/home_view.dart';
import 'package:pfm_app/main.dart';
import 'package:pfm_app/model.dart';
import 'package:pfm_app/onboarding.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'store_test.dart' show reader;

void main() {
  late Directory dir;
  late Store store;
  late AppModel model;
  var allowed = false, asks = 0;
  const channel = MethodChannel('pfm/platform');
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pfm-onboard-');
    store = Store(
      dir.path,
      dir.path,
      inBackground: false,
      reader: reader([
        {
          'id': 1,
          'address': 'HDFCBK',
          'date': DateTime.now().toUtc().millisecondsSinceEpoch,
          'body': 'PAYMENT ALERT! INR 3250.75 deducted from HDFC Bank A/C No 8642 towards EXAMPLE LENDER UMRN: TEST12345678',
        },
      ]),
    );
    model = AppModel(
      store,
      smsCheck: () async => allowed,
      secure: (_) async {},
      watch: (_) async {},
    );
    allowed = false;
    asks = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'askSms') {
            asks++;
            return allowed;
          }
          if (call.method == 'smsAllowed') return allowed;
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    dir.deleteSync(recursive: true);
  });
  Future<void> settle(WidgetTester t) async {
    await t.pump();
    for (var i = 0; i < 300 && model.busy; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(model.error, isNull);
  }

  Future<void> start(WidgetTester t) async {
    t.view.physicalSize = const Size(420, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MoneyApp(model: model, lock: false));
    await t.tap(find.text('Start fresh'));
    await settle(t);
    expect(find.text('Step 1 of 5'), findsOneWidget);
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.ensureVisible(find.text(label).last);
    await t.tap(find.text(label).last);
    await settle(t);
  }

  testWidgets(
    'fresh install offers SMS, handles refusal, completes manual setup without phantom transactions',
    (t) async {
      await start(t);
      expect(
        asks,
        0,
        reason: 'the privacy step comes before the permission request',
      );
      await tap(t, 'Read existing SMS');
      expect(asks, 1);
      expect(find.textContaining('SMS access is off'), findsOneWidget);
      await tap(t, 'Continue with manual setup');
      expect(find.text('Step 2 of 5'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
            .onPressed,
        isNotNull,
        reason: 'nothing has to be added to go on (ADR 0004)',
      );
      await tap(t, 'Add an account yourself');
      await t.enterText(
        find.widgetWithText(TextFormField, 'Name'),
        'Example Savings',
      );
      await t.enterText(
        find.widgetWithText(TextFormField, 'Last digits of the account'),
        '8642',
      );
      await t.enterText(
        find.widgetWithText(TextFormField, 'Starting balance (₹)'),
        '20000',
      );
      await tap(t, 'Add account');
      expect(model.snap!.f.accounts, hasLength(1));
      await tap(t, 'Continue');
      expect(find.text('Step 3 of 5'), findsOneWidget);
      await tap(t, 'Continue with 30-day horizon');
      await tap(t, 'Continue');
      expect(find.text('Step 5 of 5'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Finish setup'),
            )
            .onPressed,
        isNull,
      );
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await tap(t, 'Finish setup');
      expect(find.text('Your money'), findsOneWidget);
      expect(model.snap!.f.settings[setupStateKey], 'done');
      expect(model.snap!.d.txns, isEmpty);
      expect(model.snap!.d.states.values.single.available, 2000000);
    },
  );
  testWidgets(
    'reading existing messages adds the account they show; Home asks only for the figure it needs',
    (t) async {
      await start(t);
      allowed = true;
      await tap(t, 'Read existing SMS');
      expect(model.snap!.f.sms, hasLength(1));
      final a = model.snap!.f.accounts.single;
      expect(a.name, endsWith('XX8642'));
      expect(find.text('1 financial message saved'), findsOneWidget);
      expect(find.textContaining('1 account found and added'), findsOneWidget);
      await tap(t, 'Continue');
      expect(find.text(a.name), findsOneWidget);
      expect(model.snap!.f.settings[setupStepKey], '1');
      expect(model.snap!.n.missing, [
        a.id,
      ], reason: 'that SMS printed no balance');

      await tap(t, 'Finish later');
      expect(
        find.text('To see Spendable, add one more figure'),
        findsOneWidget,
      );
      expect(find.text('${a.name}: balance now'), findsOneWidget);
      expect(find.byKey(const ValueKey('explain-spendable')), findsNothing);
      await tap(t, 'Leave it out');
      expect(find.text('To see Spendable, add one more figure'), findsNothing);
      expect(find.byKey(const ValueKey('explain-spendable')), findsOneWidget);
    },
  );
  testWidgets(
    'pause and restart resume the saved step; Home shows Spendable meanwhile',
    (t) async {
      await start(t);
      await t.runAsync(
        () => model.change(
          addAccountJob(
            kind: AccountKind.savings,
            name: 'Example Savings',
            institution: 'hdfc',
            masks: ['8642'],
            opening: {BalanceBasis.available: 1000000},
            openingAt: DateTime.utc(2026, 10, 1),
          ),
        ),
      );
      await t.runAsync(() => model.change(setupStepJob(2)));
      await settle(t);
      await tap(t, 'Finish later');
      expect(find.text('Continue setup'), findsOneWidget);
      expect(find.byKey(const ValueKey('explain-spendable')), findsOneWidget);
      expect(HomeView.fromJson(model.home!.toJson()).setupPending, true);
      model = AppModel(
        store,
        smsCheck: () async => false,
        secure: (_) async {},
        watch: (_) async {},
      );
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(MoneyApp(model: model, lock: false));
      await settle(t);
      await tap(t, 'Continue setup');
      expect(find.text('Step 3 of 5'), findsOneWidget);
    },
  );
  testWidgets(
    'restarting during setup shows the saved setup at once, then the real one',
    (t) async {
      await start(t);
      await t.runAsync(
        () => model.change(
          addAccountJob(
            kind: AccountKind.savings,
            name: 'Example Savings',
            institution: 'hdfc',
            masks: ['8642'],
            opening: {BalanceBasis.available: 1000000},
            openingAt: DateTime.utc(2026, 10, 1),
          ),
        ),
      );
      await t.runAsync(() => model.change(setupStepJob(1)));
      await settle(t);
      model = AppModel(
        store,
        smsCheck: () async => false,
        secure: (_) async {},
        watch: (_) async {},
      );
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(MoneyApp(model: model, lock: false));
      // First frame, before anything is read: the saved setup, nothing to tap.
      expect(find.text('Updating with your latest messages…'), findsOneWidget);
      expect(find.text('Step 2 of 5'), findsOneWidget);
      expect(find.text('Example Savings'), findsOneWidget);
      expect(find.text('Add an account yourself'), findsNothing);
      await settle(t);
      expect(find.text('Updating with your latest messages…'), findsNothing);
      expect(find.text('Add an account yourself'), findsOneWidget);
    },
  );
  test('completion needs only the summary checked; legacy users and older cached views stay compatible', () async {
    var s = await store.run(
      addAccountJob(
        kind: AccountKind.savings,
        name: 'Example Savings',
        institution: 'hdfc',
        masks: ['8642'],
        opening: {BalanceBasis.available: 1000000},
        openingAt: DateTime.utc(2026, 10, 1),
      ),
    );
    expect(
      setupPending(s),
      false,
      reason: 'existing users are not forced into onboarding',
    );
    final old = HomeView.of(s).toJson()
      ..remove('setupPending')
      ..remove('missing');
    expect(HomeView.fromJson(old).setupPending, false);
    expect(HomeView.fromJson(old).missing, isEmpty);
    await expectLater(
      store.run(finishSetupJob(false)),
      throwsA(isA<ConfigError>()),
    );
    s = await store.run(finishSetupJob(true));
    expect(s.d.txns, isEmpty);
    expect(s.f.settings[setupStateKey], 'done');
  });
}
