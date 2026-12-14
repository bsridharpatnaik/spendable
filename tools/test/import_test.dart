// Synthetic data only. Temporary files live in the system temp directory.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:pfm_tools/config_file.dart';
import 'package:pfm_tools/import.dart';
import 'package:pfm_tools/report.dart';
import 'package:pfm_tools/xml_export.dart';
import 'package:test/test.dart';

String esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

final t0 = DateTime.utc(2026, 10, 10, 4, 30);
const messages = [
  ('ICICIT', 'ICICI Bank Acc XX512 debited Rs. 1,178.00 on 10-Oct-26 InfoBIL*ONL*AIRTEL.Avl Bal Rs. 82,340.50', 1),
  ('ICICIT', '123456 is the OTP for txn of INR 1,250.00 at ZOMATO on ICICI Bank card XX6610. Do not share OTP.', 1),
  ('INDANE', 'Invoice generated for Rs. 905Share DAC 4321 on delivery. Download eInvoice example.link', 1),
  ('98XXXXXX10', 'Hi, sending ₹500 now for the dinner', 1),
  ('ICICIT', 'BAL 512', 2),
  (
    'KOTAKB',
    'Sent Rs.5000.00 from Kotak Bank AC X918 to ravi.k@ybl on 10-10-26.UPI Ref 628112345678. Not you, example.link',
    1,
  ),
];

String attrShape(List<(String, String, int)> list, {bool descending = false}) {
  final rows = [
    for (final (i, (a, b, t)) in list.indexed)
      '<sms address="$a" date="${t0.add(Duration(minutes: i)).millisecondsSinceEpoch}" type="$t" body="${esc(b)}" read="1" />',
  ];
  return '<?xml version="1.0" encoding="UTF-8"?>\n<smses count="${rows.length}">\n${(descending ? rows.reversed : rows).join('\n')}\n</smses>\n';
}

String childShape(List<(String, String, int)> list) =>
    '<smsall>${[for (final (i, (a, b, t)) in list.indexed) '<sms><id>$i</id><threadId>1</threadId><address>$a</address><person/><date>${t0.add(Duration(minutes: i)).millisecondsSinceEpoch}</date><body>${esc(b)}</body><type>$t</type><read>1</read></sms>'].join()}</smsall>';

void main() {
  late Directory tmp;
  late LedgerDb db;
  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    tmp = Directory.systemTemp.createTempSync('pfm_test');
    db = LedgerDb(NativeDatabase.memory());
  });
  tearDown(() async {
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  File write(String name, String text) => File('${tmp.path}/$name')..writeAsStringSync(text);

  Future<List<ExportRecord>> records(File f, [ExportStats? s]) => readExport(f, s ?? ExportStats()).toList();

  test('both export shapes give the same records', () async {
    final a = await records(write('a.xml', attrShape(messages)));
    final b = await records(write('b.xml', childShape(messages)));
    expect(a.map((r) => (r.address, r.body, r.type, r.date)), b.map((r) => (r.address, r.body, r.type, r.date)));
    expect(a.first.body, messages.first.$2);
  });

  test('C29 via XML: secrets, personal and sent never stored; descending order is fine', () async {
    final r = await importExport(db, write('sms.xml', attrShape(messages, descending: true)), t0);
    expect(
      (r.accepted, r.ignored[IgnoreReason.otp], r.ignored[IgnoreReason.personal], r.ignored[IgnoreReason.sent]),
      (3, 1, 1, 1),
    );
    final all = (await db.select(db.sms).get()).map((s) => s.body).join(' ');
    expect(all, isNot(contains('4321')));
    expect(all, isNot(contains('123456 is the OTP')));
    expect(all, isNot(contains('dinner')));
  });

  test('a corrupt tail reports where it broke; a re-run continues without duplicates', () async {
    final full = attrShape(messages);
    final cut = full.substring(0, full.indexOf('<sms address="KOTAKB"') + 30);
    final stats = ExportStats();
    final first = await importExport(db, write('sms.xml', cut), t0);
    expect(first.stats.failedAt, isNotNull);
    expect(first.accepted, 2);
    final again = await importExport(db, write('sms.xml', full), t0);
    expect((again.accepted, again.duplicates), (1, 2));
    expect(stats.failedAt, isNull);
  });

  test('entities are never expanded or fetched', () async {
    final secret = write('secret.txt', 'TOP-SECRET-CONTENT');
    final xml =
        '<?xml version="1.0"?>\n<!DOCTYPE smses [\n<!ENTITY xxe SYSTEM "file://${secret.path}">\n'
        '<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;"><!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;">\n]>\n'
        '<smses><sms address="ICICIT" date="${t0.millisecondsSinceEpoch}" type="1" body="&xxe; &c; Rs 10 debited" /></smses>';
    final stats = ExportStats();
    final list = await records(write('evil.xml', xml), stats);
    for (final r in list) {
      expect(r.body, isNot(contains('TOP-SECRET')));
      expect(r.body.length, lessThan(200));
    }
  });

  test('a 50 MB export streams within a bounded memory budget', () async {
    final file = File('${tmp.path}/big.xml');
    final sink = file.openWrite()..write('<?xml version="1.0" encoding="UTF-8"?>\n<smses>\n');
    for (var n = 0; n < 250000; n++) {
      final (a, b, _) = messages[n % messages.length];
      sink.write(
        '<sms address="$a" date="${t0.millisecondsSinceEpoch + n}" type="1" body="${esc(b)} #$n" read="1" service_center="+910000000000" contact_name="(Unknown)" />\n',
      );
    }
    sink.write('</smses>\n');
    await sink.close();
    expect(file.lengthSync(), greaterThan(50 * 1000 * 1000));
    final before = ProcessInfo.currentRss;
    var count = 0, peak = before;
    final stats = ExportStats();
    await for (final _ in readExport(file, stats)) {
      if (++count % 10000 == 0 && ProcessInfo.currentRss > peak) peak = ProcessInfo.currentRss;
    }
    expect(count, 250000);
    expect(peak - before, lessThan(200 * 1024 * 1024), reason: 'streaming, not loading the file');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('config, import and report end to end; the report holds no SMS text', () async {
    const config = '''
{
  "accounts": [
    {"key": "icici", "kind": "savings", "name": "ICICI Savings", "institution": "icici", "masks": ["512"], "minReserve": 10000,
     "opening": {"at": "2026-10-01T09:00:00+05:30", "available": 90000}},
    {"key": "kotak", "kind": "savings", "name": "Kotak Savings", "institution": "kotak", "masks": ["918"],
     "opening": {"at": "2026-10-01T09:00:00+05:30", "available": 20000}},
    {"key": "card", "kind": "card", "name": "ICICI card", "institution": "icici", "statementDay": 30, "dueDay": 18, "payFrom": "icici",
     "cards": [{"kind": "main", "last4": "6610"}], "opening": {"at": "2026-10-01T09:00:00+05:30", "billedUnpaid": 4218, "unbilled": 0}}
  ],
  "income": [{"name": "Salary", "amount": 172000, "rule": "last_working_day", "account": "icici"}],
  "people": [{"name": "Ravi", "vpas": ["ravi.k@ybl"]}],
  "verify": {"ICICI Savings": 82340.50, "Kotak Savings": 15000}
}''';
    await applyConfig(db, config, t0);
    await importExport(db, write('sms.xml', attrShape(messages)), t0);
    final now = DateTime.utc(2026, 10, 10, 12);
    final (f, d) = await rebuild(db, now);
    final text = report(f, d, now, verify: verifyAmounts(config));
    expect(text, contains('Spendable until 2026-10-30'));
    expect(text, contains('ICICI Savings'));
    expect(text, contains('difference ₹0'));
    for (final m in messages.where((m) => m.$2.length > 25)) {
      expect(text, isNot(contains(m.$2.substring(0, 25))));
    }
    expect(text, isNot(contains('ravi.k@ybl')));
    expect(skeleton('Sent Rs.5000 to ravi.k@ybl ref 1234'), 'Sent Rs.#### to <id> ref ####');
  });

  test('the example config applies, with a card EMI plan and a yearly item saved at zero', () async {
    final json = File('example-config.json').readAsStringSync().replaceFirst('"saved": 6708', '"saved": 0');
    await applyConfig(db, json, t0);
    final plan = (await db.select(db.cardEmiPlan).get()).single;
    expect(
      (plan.principalPaise, plan.monthsTotal, plan.firstPeriod, plan.rateBps, plan.feePaise),
      (6000000, 6, '2026-11', 1500, 19900),
    );
    expect(await db.select(db.reserveEntry).get(), isEmpty);
    final (f, d) = await rebuild(db, t0);
    expect(receivables(f, d).single.label, 'Ravi owes you');
  });

  test('a card statement entered in the config sets the bill, its minimum and due date', () async {
    final json = File('example-config.json').readAsStringSync().replaceFirst(
      '"cardEmis"',
      '"cardBills": [{"card": "iciciCard", "on": "2026-10-31", "total": 65000.50, "minDue": 3250, "dueDate": "2026-11-17"}],\n  "cardEmis"',
    );
    await applyConfig(db, json, t0);
    final (f, d) = await rebuild(db, DateTime.utc(2026, 11, 1, 6));
    final card = f.accounts.singleWhere((a) => a.name == 'ICICI card');
    final bill = d.occs.values.singleWhere((o) => o.accountId == card.id && o.statementDate == '2026-10-30');
    expect((bill.amount, bill.minDue, bill.dueDate, bill.estimated), (6500050, 325000, '2026-11-17', false));
    expect(d.states[card.id]!.debt, 6500050);
    expect(
      () => applyConfig(
        LedgerDb(NativeDatabase.memory()),
        json.replaceFirst('"card": "iciciCard"', '"card": "icici"'),
        t0,
      ),
      throwsA(isA<ConfigError>()),
    );
  });

  test('private files inside the repository are refused', () {
    // A source ZIP need not be a Git checkout. Build the repository boundary explicitly.
    final previous = Directory.current;
    final repo = Directory(Directory.systemTemp.createTempSync('pfm-repo-test-').resolveSymbolicLinksSync());
    Directory('${repo.path}/.git').createSync();
    try {
      Directory.current = repo;
      expect(insideRepo('${repo.path}/engine/x.sqlite'), isTrue);
      expect(insideRepo('${Directory.systemTemp.path}/x.sqlite'), isFalse);
    } finally {
      Directory.current = previous;
      repo.deleteSync(recursive: true);
    }
  });
}
