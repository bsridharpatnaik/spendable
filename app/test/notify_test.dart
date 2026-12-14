// Spend notifications (ADR 0003) and the saved Home for an instant start, on synthetic SMS.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/home_view.dart';
import 'package:pfm_app/notify.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_tools/config_file.dart';

import 'store_test.dart' show inbox;

void main() {
  late Directory dir;
  late List<Map<Object?, Object?>> rows;
  late Store store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pfm-notify');
    rows = inbox();
    // A live inbox: reads see rows added later, like SMS arriving.
    store = Store(
      dir.path,
      dir.path,
      inBackground: false,
      reader: (after, limit) async => rows.where((r) => (r['id'] as int) > after).take(limit).toList(),
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  /// One more inbox row, a few seconds after the previous one and before now.
  void arrive(String body, {String sender = 'ICICIT'}) {
    final at = DateTime.now().toUtc().subtract(Duration(seconds: 300 - rows.length));
    rows.add({'id': rows.length + 1, 'address': sender, 'date': at.millisecondsSinceEpoch, 'body': body});
  }

  void spend(int rupees, String merchant) {
    // The date printed is the IST date of the time arrive() gives this row, so it matches near midnight too.
    final d = DateTime.now().toUtc().subtract(Duration(seconds: 300 - rows.length)).add(const Duration(hours: 5, minutes: 30));
    final on = '${d.day.toString().padLeft(2, '0')}-${months[d.month - 1]}-${d.year % 100}';
    arrive('INR $rupees.00 spent using ICICI Bank Card XX6610 on $on on $merchant. Avl Limit: INR 1,00,000.00');
  }

  /// A personal SMS: dropped before storage, but it reaches the inbox so the job stops waiting.
  void personal() => arrive('Reaching in 10 mins', sender: '+919812345678');

  /// What SmsJob does when an SMS arrives.
  Future<Note?> job() async => spendNote(await store.run(null, readSms: true, waitForSms: true));

  test('one notification per new money movement, never again on the overlap or after a restore', () async {
    // The app's own reads (setup and opening) never notify: the owner is looking at them.
    await store.run((db, now) => applyConfig(db, File('../tools/example-config.json').readAsStringSync(), now));
    await store.run(null, readSms: true);
    final backup = await store.export('a long passphrase');

    spend(697, 'SWIGGY');
    final one = await job();
    expect(one!.title, '₹697 on ICICI card');
    expect(one.text, startsWith('Spendable now '));
    expect(one.lines, isNull);

    personal(); // the next read re-reads the 200-id overlap, 697 included
    expect(await job(), isNull);

    // Several at once (a bulk read): one notification listing each.
    spend(120, 'CHAAYOS');
    spend(450, 'UBER');
    personal();
    spend(2300, 'AMAZON');
    final bulk = await job();
    expect(bulk!.title, '3 new bank transactions');
    expect(bulk.lines!.split('\n'), ['₹120 on ICICI card', '₹450 on ICICI card', '₹2,300 on ICICI card']);

    // Restore the older backup: the app re-reads the inbox itself, and a job after that finds
    // nothing new to tell.
    await store.restore(backup, 'a long passphrase');
    expect(store.cached, isNull, reason: 'the saved Home belonged to the replaced data');
    await store.run(null, readSms: true);
    personal();
    expect(await job(), isNull);
  });

  test('every rebuild saves Home; delete all removes it', () async {
    expect(store.cached, isNull);
    await store.run((db, now) => applyConfig(db, File('../tools/example-config.json').readAsStringSync(), now));
    final s = await store.run(null, readSms: true);
    final saved = store.cached!;
    expect(saved.toJson(), HomeView.of(s).toJson());
    expect(saved.setUp, isTrue);
    expect(saved.asOf, s.asOf);
    File(store.homePath).writeAsStringSync('{"v": 0}');
    expect(store.cached, isNull, reason: 'an unreadable file waits for a rebuild instead');
    await store.deleteAll();
    expect(File(store.homePath).existsSync(), isFalse);
  });
}
