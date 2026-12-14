// NFR-PERF: a 7-year history (~25k stored financial SMS) rebuilds in seconds.
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('25k messages import and rebuild', () async {
    final db = openDb();
    addTearDown(db.close);
    final icici = await savings(db, 'ICICI', 'icici', '512');
    await anchor(db, icici, BalanceBasis.available, 50000000, ist('2024-01-01'));
    final card = await creditCard(
      db,
      'ICICI card',
      'icici',
      statementDay: 30,
      dueDay: 18,
      payFrom: icici,
      cards: [(CardKind.main, '6610', null)],
    );
    await anchor(db, card, BalanceBasis.billedUnpaid, 0, ist('2024-01-01'));
    final messages = <IncomingSms>[];
    var day = DateTime.utc(2024, 1, 2, 4);
    for (var i = 0; i < 25000; i++) {
      day = day.add(const Duration(minutes: 97));
      final d = kolkataDate(day);
      final on =
          '${d.substring(8)}-${['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][int.parse(d.substring(5, 7)) - 1]}-${d.substring(2, 4)}';
      messages.add(
        sms(
          'ICICIT',
          i.isEven
              ? 'INR ${100 + i % 900}.00 spent using ICICI Bank Card XX6610 on $on on SHOP${i % 37}. Avl Limit: INR 1,00,000.00'
              : 'ICICI Bank Acct XX512 debited for Rs ${50 + i % 300}.00 on $on; CAFE ${i % 11} credited. UPI:${600000000000 + i}. Call 1800XXXXXXX for dispute.',
          day,
        ),
      );
    }
    final sw = Stopwatch()..start();
    for (var i = 0; i < messages.length; i += 1000) {
      await ingest(
        db,
        kind: SourceKind.xmlFile,
        sourceId: 'xml:big',
        messages: messages.sublist(i, i + 1000),
        now: day,
        rebuildAfter: false,
      );
    }
    final ingestMs = sw.elapsedMilliseconds;
    final (f, d) = await rebuild(db, day);
    final rebuildMs = sw.elapsedMilliseconds - ingestMs;
    computeNumbers(f, d, day);
    // Every save rebuilds over full tables: clearing them must not scan per row (schema v2 index).
    final again = Stopwatch()..start();
    await rebuild(db, day);
    final againMs = again.elapsedMilliseconds;
    print(
      'ingest ${ingestMs}ms, rebuild ${rebuildMs}ms, rebuild again ${againMs}ms, total ${sw.elapsedMilliseconds}ms, txns ${d.txns.length}',
    );
    expect(d.txns.length, 25000);
    expect(rebuildMs, lessThan(20000));
    expect(againMs, lessThan(rebuildMs * 2 + 2000), reason: 'was ~5× the first rebuild before the index');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
