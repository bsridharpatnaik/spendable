import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/accounts.dart' show addAccountJob;
import 'package:pfm_app/csv_export.dart';
import 'package:pfm_app/design.dart';
import 'package:pfm_app/expenses.dart' show ReviewScreen;
import 'package:pfm_app/model.dart';
import 'package:pfm_app/reconciliation.dart';
import 'package:pfm_app/setup_editor.dart';
import 'package:pfm_app/source_messages.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Store store;
  late int bank;
  final now = DateTime.parse('2026-10-16T06:30:00Z');
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pfm-setup-test-');
    store = Store(dir.path, dir.path, inBackground: false);
    final s = await store.run(
      addAccountJob(
        kind: AccountKind.savings,
        name: 'Example Savings',
        institution: 'icici',
        masks: ['512'],
        opening: {BalanceBasis.available: 1000000},
        openingAt: DateTime.parse('2026-10-01T00:00:00Z'),
      ),
    );
    bank = s.f.accounts.single.id;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'setup creates and edits configuration with history and no duplicate rows',
    () async {
      var s = await store.run(
        saveSetupJob('income_source', null, {
          'name': 'Pay',
          'fixed': true,
          'amount_paise': 8000000,
          'date_rule': 'day:28',
          'account_id': bank,
        }),
      );
      final salary = s.f.income.single;
      s = await store.run(
        saveSetupJob('income_source', salary.id, {
          'name': 'Salary',
          'amount_paise': 8500000,
        }),
      );
      expect(s.f.income.single.name, 'Salary');
      expect(s.f.income.single.amountPaise, 8500000);
      await store.run((db, now) async {
        final history = await db.select(db.configHistory).get();
        expect(
          history.any(
            (h) =>
                h.entity == 'income_source' &&
                jsonDecode(h.rowJson)['name'] == 'Pay',
          ),
          true,
        );
      });
      s = await store.run(
        saveSetupJob('recurring_item', null, {
          'name': 'Example Bill',
          'kind': 'bill',
          'amount_paise': 200000,
          'frequency': 'monthly',
          'next_due': '2026-10-20',
          'pay_from_account_id': bank,
          'set_aside': false,
        }),
      );
      expect(s.f.recurring.single.name, 'Example Bill');
      s = await store.run(
        saveSetupJob('person', null, {'name': 'Example Person'}),
      );
      final person = s.f.persons.single.id;
      s = await store.run(
        saveSetupJob('udhaar', null, {
          'person_id': person,
          'direction': 'given',
          'amount_paise': 50000,
          'term': 'short',
          'return_now': false,
          'opened_on': '2026-10-10',
        }),
      );
      expect(
        s.d.states[bank]!.available,
        1000000,
        reason: 'recording a historical loan moves no cash',
      );
      await expectLater(
        store.run(deleteSetupJob('person', person)),
        throwsA(isA<ConfigError>()),
      );
      s = await store.run(deleteSetupJob('udhaar', s.f.udhaar.single.id));
      expect(s.f.udhaar, isEmpty);
    },
  );

  test('invalid saves roll back and fixed-income and due-date errors are actionable', () async {
    await expectLater(
      store.run(
        saveSetupJob('income_source', null, {
          'name': 'Pay',
          'fixed': true,
          'date_rule': 'day:1',
          'account_id': bank,
        }),
      ),
      throwsA(isA<ConfigError>()),
    );
    final s = await store.run(null);
    expect(s.f.income, isEmpty);
    expect(
      () => validateSetupValues('manual_entry', {
        'amount_paise': 100,
        'min_due_paise': 101,
      }),
      throwsA(isA<ConfigError>()),
    );
    await expectLater(
      store.run(
        saveSetupJob('emi', null, {
          'name': 'Loan',
          'amount_paise': 50000,
          'day_of_month': 10,
          'debit_account_id': -1,
        }),
      ),
      throwsA(isA<Exception>()),
    );
    expect((await store.run(null)).f.emis, isEmpty);
  });

  test('reconciliation retains before and bank figures and restores without changing expenses', () async {
    var s = await store.run(
      reconcileJob(bank, {BalanceBasis.available: 975000}),
    );
    expect(s.d.states[bank]!.available, 975000);
    expect(expenses(s.f, s.d, '2026-10-01', '2026-10-31'), isEmpty);
    final check =
        s.f.answers.entries
                .singleWhere((e) => e.key.startsWith('reconcile:'))
                .value
            as Map;
    expect((check['before'] as Map)['available'], 1000000);
    expect((check['reported'] as Map)['available'], 975000);
    final backup = await store.export('synthetic test passphrase');
    final saved = File('${dir.path}/saved.pfmbackup')
      ..writeAsBytesSync(File(backup).readAsBytesSync());
    await store.run(reconcileJob(bank, {BalanceBasis.available: 900000}));
    await store.restore(saved.path, 'synthetic test passphrase');
    s = await store.run(null);
    expect(s.d.states[bank]!.available, 975000);
    expect(
      s.f.answers.keys.where((k) => k.startsWith('reconcile:')),
      hasLength(1),
    );
  });

  Future<AppModel> model(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final m = AppModel(
          store,
          smsCheck: () async => false,
          secure: (_) async {},
          watch: (_) async {},
        );
        await m.change((db, at) async {});
        return m;
      }))!;
  Future<void> mount(WidgetTester tester, AppModel m, Widget child) =>
      tester.pumpWidget(
        Model(
          model: m,
          child: MaterialApp(theme: moneyTheme(Brightness.light), home: child),
        ),
      );
  Future<void> settle(WidgetTester tester, AppModel m) async {
    for (var i = 0; i < 500 && m.busy; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(m.error, isNull);
  }

  testWidgets(
    'salary form is usable without a file and persists a new income',
    (tester) async {
      tester.view.physicalSize = const Size(420, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final m = await model(tester);
      await mount(
        tester,
        m,
        SetupEditor(
          setupSections.firstWhere((s) => s.table == 'income_source'),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Name'),
        'Monthly salary',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Estimated monthly amount (₹)'),
        '80000',
      );
      await tester.tap(
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Expected into account',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Example Savings').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pump();
      await settle(tester, m);
      expect(m.snap!.f.income.single.amountPaise, 8000000);
      expect(m.snap!.d.txns, isEmpty);
      expect(m.snap!.d.postings, isEmpty);
      expect(m.snap!.d.states[bank]!.available, 1000000);
    },
  );

  testWidgets(
    'invalid amount above Save is revealed and never reaches integer parsing or storage',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final m = await model(tester);
      await mount(
        tester,
        m,
        SetupEditor(setupSections.firstWhere((s) => s.table == 'emi')),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Name'),
        'Example loan',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Monthly EMI (₹)'),
        'not-a-number',
      );
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'Monthly EMI (₹)').hitTestable(),
        findsOneWidget,
      );
      expect(m.snap!.f.emis, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  test('multiple expected incomes and chosen cycle survive backup without creating transactions', () async {
    var s = await store.run(
      saveSetupJob('income_source', null, {
        'name': 'Salary',
        'fixed': true,
        'amount_paise': 8000000,
        'date_rule': 'last_working_day',
        'account_id': bank,
      }),
    );
    final salary = s.f.income.single.id;
    s = await store.run(
      saveSetupJob('income_source', null, {
        'name': 'Rent',
        'fixed': true,
        'amount_paise': 1200000,
        'date_rule': 'calendar:5',
        'account_id': bank,
      }),
    );
    final rent = s.f.income.firstWhere((i) => i.name == 'Rent').id;
    s = await store.run(primaryIncomeJob(rent));
    expect(primaryIncome(s.f)!.id, rent);
    final backup = await store.export('synthetic income test passphrase');
    final other = Directory('${dir.path}/income-restore')..createSync();
    final restored = Store(other.path, other.path, inBackground: false);
    await restored.restore(backup, 'synthetic income test passphrase');
    final after = await restored.run(null);
    expect(primaryIncome(after.f)!.id, rent);
    expect(after.f.income.map((i) => i.id).toSet(), {salary, rent});
    expect(after.d.txns, isEmpty);
    expect(after.d.states[bank]!.available, 1000000);
  });

  testWidgets('review reveals the received message, sender and IST timestamp', (
    tester,
  ) async {
    final m = await model(tester);
    await tester.runAsync(
      () => m.change((db, at) async {
        await ingest(
          db,
          kind: SourceKind.inbox,
          sourceId: 'inbox',
          now: now,
          messages: [
            IncomingSms(
              sender: 'ICICIT',
              receivedAt: now,
              body: 'ICICI Bank Acct XX512 debited for Rs 500.00 on 16-Oct-26; SHOP credited. UPI:987654321009. Call 1800XXXXXXX for dispute.',
              sourceRecordId: '1',
            ),
          ],
        );
        await addConfig(
          db,
          db.manualEntry,
          ManualEntryCompanion.insert(
            kind: ManualKind.txn,
            accountId: bank,
            amountPaise: 50000,
            direction: const Value(Direction.outflow),
            eventOn: '2026-10-16',
            createdAt: now,
          ),
        );
      }),
    );
    await mount(tester, m, const ReviewScreen());
    await tester.pumpAndSettle();
    expect(find.text('Candidate 1'), findsOneWidget);
    await tester.tap(find.text('Received messages (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('UPI:987654321009'), findsOneWidget);
    expect(
      find.textContaining('ICICIT · 2026-10-16 12:00:00 IST'),
      findsOneWidget,
    );
    final r = m.snap!.reviews.singleWhere(
      (r) => r.kind == ReviewKind.smsManualDiff,
    );
    expect(reviewMessages(m.snap!, r), hasLength(1));
  });

  testWidgets(
    'CSV goes through the file picker and temporary plaintext is removed',
    (tester) async {
      final m = await model(tester);
      String? csv, path;
      List<int>? csvBytes;
      const channel = MethodChannel('pfm/platform');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'saveFile') {
              path = (call.arguments as Map)['path'] as String;
              csvBytes = File(path!).readAsBytesSync();
              csv = File(path!).readAsStringSync();
              return true;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await mount(tester, m, const CsvExportScreen());
      await tester.tap(find.text('Save CSV'));
      await tester.pump();
      for (var i = 0; i < 200 && csv == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpAndSettle();
      expect(csv, startsWith('transaction_id,'));
      expect(csvBytes!.take(3).toList(), [239, 187, 191]);
      expect(File(path!).existsSync(), false);
    },
  );

  testWidgets('setup and reconciliation fit a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final m = await model(tester);
    for (final page in [const SetupScreen(), const ReconciliationScreen()]) {
      await mount(tester, m, page);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
