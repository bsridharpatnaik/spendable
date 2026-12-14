/// All database work: reading the inbox, rebuilding the ledger and every change the user makes.
/// Each job runs in a background isolate (NFR-PERF-01), one at a time, and returns a fresh
/// [Snapshot] worked out by the engine. The app never computes money itself.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:pfm_engine/pfm_engine.dart';

import 'backup.dart';
import 'home_view.dart';
import 'platform.dart';

/// Everything the screens show, as the engine worked it out at [asOf].
class Snapshot {
  Snapshot(
    this.f,
    this.d,
    this.n,
    this.alerts,
    this.suggestions,
    this.inbox,
    this.asOf, {
    this.readError,
    this.fresh = const [],
  });
  final Facts f;
  final Derived d;
  final Numbers n;
  final List<Alert> alerts;
  final List<Suggestion> suggestions;

  /// When the inbox was last read; null if never.
  final ReadPositionData? inbox;
  final DateTime asOf;
  final String? readError;

  /// Fingerprints of the SMS this run's inbox read stored: new to the ledger, so never told before.
  final List<String> fresh;

  String get today => kolkataDate(asOf);
  bool get setUp => f.accounts.isNotEmpty;
  List<Review> get reviews => reviewQueue(d);
}

typedef InboxReader = Future<List<Map<Object?, Object?>>> Function(
  int after,
  int limit,
);
typedef Job = Future<void> Function(LedgerDb db, DateTime now);

const inboxSource = 'inbox';

/// Inbox ids re-read before the read position each time, so nothing at the boundary is missed.
/// Fingerprints make the overlap harmless (C04).
const inboxOverlap = 200;

/// Reads new inbox messages through the engine's filter and intake in chunks. Each chunk commits
/// with its read position, so a killed read resumes where it stopped (NFR-REL-01). Returns the
/// fingerprints of the new messages stored.
Future<List<String>> readInbox(
  LedgerDb db,
  InboxReader read,
  DateTime now, {
  bool full = false,
  void Function(int read)? onProgress,
  int chunk = 1000,
}) async {
  final pos = await (db.select(
    db.readPosition,
  )..where((p) => p.sourceId.equals(inboxSource))).getSingleOrNull();
  var after = full ? 0 : math.max(0, (pos?.position ?? 0) - inboxOverlap);
  final added = <String>[];
  var seen = 0;
  while (true) {
    final rows = await read(after, chunk);
    if (rows.isNotEmpty) after = rows.last['id'] as int;
    final r = await ingest(
      db,
      kind: SourceKind.inbox,
      sourceId: inboxSource,
      now: now,
      position: after,
      rebuildAfter: false,
      messages: [
        for (final m in rows)
          IncomingSms(
            sender: m['address'] as String? ?? '',
            receivedAt: DateTime.fromMillisecondsSinceEpoch(
              m['date'] as int,
              isUtc: true,
            ),
            body: m['body'] as String? ?? '',
            sourceRecordId: '${m['id']}',
          ),
      ],
    );
    added.addAll(r.fingerprints);
    seen += rows.length;
    onProgress?.call(seen);
    if (rows.length < chunk) return added;
  }
}

/// The SMS that woke the app (SmsJob) can reach the inbox a moment after the broadcast: waits
/// up to 10 s for a message after the read position.
Future<void> _landed(LedgerDb db, InboxReader read) async {
  final pos = await (db.select(
    db.readPosition,
  )..where((p) => p.sourceId.equals(inboxSource))).getSingleOrNull();
  for (var i = 0; i < 5 && (await read(pos?.position ?? 0, 1)).isEmpty; i++) {
    await Future<void>.delayed(const Duration(seconds: 2));
  }
}

/// Rebuilds the ledger and works out every number the screens show.
Future<Snapshot> snapshot(
  LedgerDb db,
  DateTime now, {
  String? readError,
  List<String> fresh = const [],
}) async {
  final (f, d) = await rebuild(db, now);
  final n = computeNumbers(f, d, now);
  return Snapshot(
    f,
    d,
    n,
    computeAlerts(f, d, n, now),
    suggestSetup(f, d, now),
    await (db.select(db.readPosition)
          ..where((p) => p.sourceId.equals(inboxSource))
          ..orderBy([(p) => OrderingTerm.desc(p.updatedAt)]))
        .getSingleOrNull(),
    now,
    readError: readError,
    fresh: fresh,
  );
}

class Store {
  Store(
    this.dir,
    this.cache, {
    this.inBackground = true,
    this.reader = readInboxRows,
  });

  /// App-private folders (platform.paths).
  final String dir, cache;

  /// Tests run jobs on the test isolate, without the phone (no database hold).
  final bool inBackground;

  /// The phone's inbox; tests pass a fake one.
  final InboxReader reader;
  String get dbPath => '$dir/ledger.sqlite';
  bool get exists => File(dbPath).existsSync();

  /// Home as of the last rebuild (instant start); not in backups, rebuilt from the database.
  String get homePath => '$dir/home.json';

  /// The saved Home, or null if there is none or it can't be read.
  HomeView? get cached {
    try {
      return HomeView.fromJson(
        jsonDecode(File(homePath).readAsStringSync()) as Map<String, Object?>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _queue = Future.value();

  /// The background isolate every job runs in. It lives as long as this Store, so the engine's
  /// parse cache survives between saves (a fresh isolate per job re-parsed every stored SMS).
  Future<SendPort>? _worker;

  /// One job at a time. On the phone the app screen and the SMS job are two Flutter engines in one
  /// process, so the database is also held through the platform for the whole job.
  Future<T> _serial<T>(Future<T> Function() fn) {
    final next = _queue.then((_) async {
      if (!inBackground) return fn();
      await holdDb();
      try {
        return await _inWorker(fn);
      } finally {
        await releaseDb();
      }
    });
    _queue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<T> _inWorker<T>(Future<T> Function() fn) async {
    final worker = await (_worker ??= _startWorker());
    final reply = ReceivePort();
    worker.send((fn, reply.sendPort));
    final (ok, value, trace) = await reply.first as (bool, Object?, String?);
    reply.close();
    if (!ok) Error.throwWithStackTrace(value!, StackTrace.fromString(trace!));
    return value as T;
  }

  /// Runs [job] on the database, then rebuilds and saves Home for the next start. With [readSms],
  /// reads the inbox first; [waitForSms] first waits for a just-arrived SMS to reach the inbox.
  Future<Snapshot> run(
    Job? job, {
    bool readSms = false,
    bool full = false,
    bool waitForSms = false,
    SendPort? progress,
  }) {
    final (path, home, read) = (dbPath, homePath, reader);
    final token = RootIsolateToken.instance;
    final background = inBackground;
    return _serial(() async {
      if (background && token != null) {
        BackgroundIsolateBinaryMessenger.ensureInitialized(token);
      }
      final db = LedgerDb(NativeDatabase(File(path)));
      try {
        final now = DateTime.now().toUtc();
        if (job != null) await job(db, now);
        String? readError;
        var fresh = const <String>[];
        if (readSms) {
          try {
            if (waitForSms) await _landed(db, read);
            fresh = await readInbox(
              db,
              read,
              now,
              full: full,
              onProgress: progress?.send,
            );
          } on PlatformException catch (e) {
            readError = e.code; // never the message text
          }
        }
        var s = await snapshot(db, now, readError: readError, fresh: fresh);
        // Accounts found in what was read are added by themselves (ADR 0004).
        if (readSms && await autoAddAccounts(db, s.f, s.suggestions, now)) {
          s = await snapshot(db, now, readError: readError, fresh: fresh);
        }
        File('$home.tmp')
          ..writeAsStringSync(jsonEncode(HomeView.of(s).toJson()))
          ..renameSync(home);
        return s;
      } finally {
        await db.close();
      }
    });
  }

  /// Encrypts a snapshot of the database into a temporary file and returns its path.
  Future<String> export(String passphrase) {
    final (path, cacheDir) = (dbPath, cache);
    return _serial(() async {
      final db = LedgerDb(NativeDatabase(File(path)));
      try {
        final out = '$cacheDir/backup.$backupExtension';
        await exportBackup(db, cacheDir, out, passphrase, DateTime.now());
        return out;
      } finally {
        await db.close();
      }
    });
  }

  /// Replaces the database with the backup at [file] after verifying it (C31). The saved Home
  /// belonged to the old data.
  Future<Map<String, Object?>> restore(String file, String passphrase) {
    final (path, cacheDir, home) = (dbPath, cache, homePath);
    return _serial(() async {
      final manifest = await restoreBackup(file, passphrase, path, cacheDir);
      if (File(home).existsSync()) File(home).deleteSync();
      return manifest;
    });
  }

  /// Delete all data (FR-USR-05): the database holds every setting and read position too.
  Future<void> deleteAll() {
    final (path, home) = (dbPath, homePath);
    return _serial(() async {
      for (final name in [
        path,
        '$path-journal',
        '$path-wal',
        '$path-shm',
        home,
      ]) {
        final f = File(name);
        if (f.existsSync()) f.deleteSync();
      }
    });
  }
}

Future<SendPort> _startWorker() async {
  final ready = ReceivePort();
  await Isolate.spawn(_serve, ready.sendPort, debugName: 'store');
  return await ready.first as SendPort;
}

/// The worker: runs each job it is sent (one at a time: [Store] queues them) and replies with
/// (true, result, null) or (false, error, stack trace).
void _serve(SendPort ready) {
  final jobs = ReceivePort();
  ready.send(jobs.sendPort);
  jobs.listen((message) async {
    final (fn, reply) = message as (Future<Object?> Function(), SendPort);
    try {
      reply.send((true, await fn(), null));
    } catch (e, st) {
      try {
        reply.send((false, e, '$st'));
      } catch (_) {
        reply.send((
          false,
          StateError('$e'),
          '$st',
        )); // an error that can't cross isolates
      }
    }
  });
}
