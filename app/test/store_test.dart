// Inbox reading (P04b) and backup/restore/delete all (P02): C03–C05, C29–C31, on synthetic SMS.
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/backup.dart';
import 'package:pfm_app/store.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:pfm_tools/config_file.dart';

import '../../engine/test/fixtures.dart';

/// A fake inbox: fixture SMS with increasing ids, one minute apart. Sent and dropped fixtures
/// are kept out because the real reader only queries the inbox.
List<Map<Object?, Object?>> inbox() => [
  for (final (i, f) in fixtures.where((f) => !f.sent).indexed)
    {
      'id': i + 1,
      'address': f.sender,
      'date': DateTime.utc(
        2026,
        10,
        1,
      ).add(Duration(minutes: i)).millisecondsSinceEpoch,
      'body': f.body,
    },
];

InboxReader reader(List<Map<Object?, Object?>> rows, {int? failAfter}) {
  var calls = 0;
  return (after, limit) async {
    if (failAfter != null && ++calls > failAfter) throw StateError('killed');
    return rows.where((r) => (r['id'] as int) > after).take(limit).toList();
  };
}

final now = DateTime.utc(2026, 10, 15, 6);

/// Every ledger table's rows, so two databases can be compared exactly (C30). Dropped-message
/// counts are left out: each overlapping re-read counts its dropped OTPs again (engine intake).
Future<Map<String, List<Map<String, Object?>>>> dump(LedgerDb db) async => {
  for (final t in db.allTables)
    if (t.actualTableName != 'config_history' &&
        t.actualTableName != 'ignored_count')
      t.actualTableName: [
        for (final r
            in await db
                .customSelect('SELECT * FROM ${t.actualTableName} ORDER BY 1')
                .get())
          {
            for (final MapEntry(:key, :value) in r.data.entries)
              if (key != 'read_at' && key != 'updated_at') key: value,
          },
      ],
};

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('pfm'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('reads in chunks, drops OTPs and personal SMS, and a re-read adds nothing (C03, C04, C29)', () async {
    final db = LedgerDb(NativeDatabase.memory());
    final rows = inbox();
    final added = await readInbox(db, reader(rows), now, chunk: 7);
    expect(added, isNotEmpty);
    final bodies = (await db.select(db.sms).get())
        .map((s) => s.body)
        .join('\n');
    for (final f in fixtures.where((f) => f.drop != null)) {
      expect(
        bodies.contains(f.body),
        isFalse,
        reason: '${f.id} must never be stored',
      );
    }
    expect(
      bodies,
      isNot(contains(RegExp(r'\bOTP\b.*\d{6}', caseSensitive: false))),
    );
    final pos = await db.select(db.readPosition).getSingle();
    expect(pos.position, rows.length);
    expect(await readInbox(db, reader(rows), now, chunk: 7), isEmpty);
    expect(
      await readInbox(db, reader(rows), now, full: true, chunk: 7),
      isEmpty,
    );
    await db.close();
  });

  test('a read killed part-way resumes to the same state as a clean read (NFR-REL-01, C05)', () async {
    final rows = inbox();
    final clean = LedgerDb(NativeDatabase.memory());
    await readInbox(clean, reader(rows), now, chunk: 5);
    final killed = LedgerDb(NativeDatabase.memory());
    await expectLater(
      readInbox(killed, reader(rows, failAfter: 3), now, chunk: 5),
      throwsStateError,
    );
    expect(
      (await killed.select(killed.sms).get()).length,
      lessThan((await clean.select(clean.sms).get()).length),
    );
    await readInbox(killed, reader(rows), now, chunk: 5);
    expect(await dump(killed), await dump(clean));
    await clean.close();
    await killed.close();
  });

  test('an older SMS that appears with a new id is still accepted', () async {
    final db = LedgerDb(NativeDatabase.memory());
    final rows = inbox();
    await readInbox(db, reader(rows.sublist(1)), now);
    final late = {...rows.first, 'id': rows.length + 500};
    expect(
      await readInbox(db, reader([...rows.sublist(1), late]), now),
      hasLength(1),
    );
    await db.close();
  });

  group('backup file (C31)', () {
    const fast = KdfParams(memoryKib: 1024, iterations: 1);
    final db = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    const manifest = {
      'app': appVersion,
      'schema': 1,
      'createdAt': '2026-10-15T00:00:00Z',
    };

    test('round trip', () async {
      final file = await seal(db, manifest, 'correct horse', kdf: fast);
      final back = await unseal(file, 'correct horse');
      expect(back.db, db);
      expect(back.manifest, manifest);
      expect(
        String.fromCharCodes(file)
            .contains(String.fromCharCodes(db.sublist(0, 64))),
        isFalse,
      );
    });

    test(
      'wrong passphrase, truncated file and any changed byte are refused',
      () async {
        final file = await seal(db, manifest, 'correct horse', kdf: fast);
        await expectLater(
          unseal(file, 'wrong horse'),
          throwsA(wrongPassphrase),
        );
        await expectLater(
          unseal(file.sublist(0, file.length - 1), 'correct horse'),
          throwsA(wrongPassphrase),
        );
        await expectLater(
          unseal(file.sublist(0, 30), 'correct horse'),
          throwsA(wrongPassphrase),
        );
        for (final at in [20, file.length ~/ 2, file.length - 1]) {
          final bad = Uint8List.fromList(file)..[at] ^= 1;
          await expectLater(
            unseal(bad, 'correct horse'),
            throwsA(isA<BackupError>()),
            reason: 'byte $at',
          );
        }
        await expectLater(
          unseal(Uint8List.fromList('hello'.codeUnits), 'x'),
          throwsA(notABackup),
        );
      },
    );
  });

  test('backup, delete all, restore, read the inbox again: identical ledger, nothing added (C30)', () async {
    final store = Store(dir.path, dir.path, inBackground: false);
    final rows = inbox();
    // Set up and read the inbox, as the app does.
    await store.run((db, now) async {
      final config = File('../tools/example-config.json').readAsStringSync();
      await applyConfig(db, config, now);
      await readInbox(db, reader(rows), now);
    });
    final before = await _withDb(store, dump);
    final out = await store.export('a long passphrase');
    final saved = '${dir.path}/saved.pfmbackup';
    File(out).renameSync(saved);
    expect(
      File(saved).readAsStringSync(encoding: latin1).contains('ZOMATO'),
      isFalse,
    );

    await store.deleteAll();
    expect(store.exists, isFalse);

    // Failures leave whatever is there untouched (C31): here, a fresh database.
    await store.run(
      (db, now) async => readInbox(db, reader(rows.take(3).toList()), now),
    );
    final fresh = await _withDb(store, dump);
    await expectLater(
      store.restore(saved, 'wrong passphrase'),
      throwsA(wrongPassphrase),
    );
    expect(await _withDb(store, dump), fresh);

    await store.restore(saved, 'a long passphrase');
    expect(await _withDb(store, dump), before);
    await store.run(
      (db, now) async =>
          expect(await readInbox(db, reader(rows), now), isEmpty),
    );
    expect(await _withDb(store, dump), before);
  });

  test('a backup from schema v1 (the phone before 2026-10-24) restores, gains the index, same ledger (C31)', () async {
    final store = Store(dir.path, dir.path, inBackground: false);
    await store.run((db, now) async {
      await applyConfig(
        db,
        File('../tools/example-config.json').readAsStringSync(),
        now,
      );
      await readInbox(db, reader(inbox()), now);
    });
    final before = await _withDb(store, dump);
    Future<List<String>> indexes(LedgerDb db) async => [
      for (final r
          in await db
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'index'",
              )
              .get())
        r.read<String>('name'),
    ];
    // Back to v1: v2 only added this index.
    await _withDb(store, (db) async {
      await db.customStatement('DROP INDEX economic_txn_reverses');
      await db.customStatement('PRAGMA user_version = 1');
    });
    final v1 = await seal(
      File(store.dbPath).readAsBytesSync(),
      {'app': '0.1.0', 'schema': 1, 'createdAt': '2026-10-20T00:00:00Z'},
      'pass',
      kdf: const KdfParams(memoryKib: 1024, iterations: 1),
    );
    File('${dir.path}/v1.pfmbackup').writeAsBytesSync(v1);
    await store.deleteAll();

    await store.restore('${dir.path}/v1.pfmbackup', 'pass');
    expect(await _withDb(store, indexes), contains('economic_txn_reverses'));
    expect(
      (await _withDb(
        store,
        (db) => db.customSelect('PRAGMA user_version').getSingle(),
      )).data.values.single,
      2,
    );
    expect(await _withDb(store, dump), before);
  });

  test('jobs share one background isolate (its parse cache lasts between saves); errors keep their message', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('pfm/platform'),
          (_) async => null, // holding the database
        );
    final store = Store(dir.path, dir.path);
    for (final n in ['1', '2']) {
      final s = await store.run(
        (db, now) => setSetting(db, 'worker_jobs', '${++_workerJobs}'),
      );
      expect(
        s.f.settings['worker_jobs'],
        n,
        reason: 'the count lives in the worker isolate',
      );
    }
    expect(_workerJobs, 0, reason: 'never on this isolate');
    await expectLater(
      store.run(
        (db, now) async => throw ConfigError('Choose savings or overdraft'),
      ),
      throwsA(
        isA<ConfigError>().having(
          (e) => e.message,
          'message',
          'Choose savings or overdraft',
        ),
      ),
    );
  });

  test(
    'a backup from a newer app version is refused and changes nothing (C31)',
    () async {
      final store = Store(dir.path, dir.path, inBackground: false);
      await store.run(null);
      final newer = await seal(
        Uint8List(0),
        {'app': '9.0.0', 'schema': 99},
        'pass',
        kdf: const KdfParams(memoryKib: 1024),
      );
      File('${dir.path}/newer.pfmbackup').writeAsBytesSync(newer);
      final before = File(store.dbPath).readAsBytesSync();
      await expectLater(
        store.restore('${dir.path}/newer.pfmbackup', 'pass'),
        throwsA(tooNew),
      );
      expect(File(store.dbPath).readAsBytesSync(), before);
    },
  );
}

Future<T> _withDb<T>(Store store, Future<T> Function(LedgerDb) fn) async {
  final db = LedgerDb(NativeDatabase(File(store.dbPath)));
  try {
    return await fn(db);
  } finally {
    await db.close();
  }
}

/// Counted in whichever isolate runs the job.
var _workerJobs = 0;
