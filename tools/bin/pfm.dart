/// Phase 1 Mac tool. Everything stays on this Mac; nothing is uploaded.
///
///   dart run bin/pfm.dart import  --db ~/pfm-private/ledger.sqlite --xml ~/pfm-private/sms.xml
///   dart run bin/pfm.dart suggest --db ~/pfm-private/ledger.sqlite
///   dart run bin/pfm.dart config  --db ~/pfm-private/ledger.sqlite --file ~/pfm-private/config.json
///   dart run bin/pfm.dart report  --db ~/pfm-private/ledger.sqlite [--file config.json] [--skeletons]
///
/// Optional --now 2026-10-14T18:00:00+05:30 fixes "today" for repeatable reports.
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:pfm_tools/config_file.dart';
import 'package:pfm_tools/import.dart';
import 'package:pfm_tools/report.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) return _usage();
  final opts = <String, String>{};
  for (var i = 1; i < args.length; i++) {
    if (!args[i].startsWith('--')) return _usage();
    final hasValue = i + 1 < args.length && !args[i + 1].startsWith('--');
    opts[args[i].substring(2)] = hasValue ? args[++i] : 'true';
  }
  final dbPath = opts['db'];
  if (dbPath == null) return _usage();
  for (final p in [dbPath, opts['xml'], opts['file']].whereType<String>()) {
    if (insideRepo(p)) {
      stderr.writeln('Refusing $p: private data must stay outside the public repository.');
      exitCode = 2;
      return;
    }
  }
  final now = opts['now'] == null ? DateTime.now().toUtc() : DateTime.parse(opts['now']!).toUtc();
  final db = LedgerDb(NativeDatabase(File(dbPath)));
  try {
    switch (args.first) {
      case 'import':
        final xml = opts['xml'];
        if (xml == null) return _usage();
        final r = await importExport(db, File(xml), now);
        stdout.writeln(r);
        if (r.stats.failedAt != null) exitCode = 1;
      case 'suggest':
        final (f, d) = await rebuild(db, now);
        for (final s in suggestSetup(f, d, now)) {
          stdout.writeln(
            '${s.kind.padRight(9)} ${s.label.padRight(32)} seen ${s.months}/12 months, last ${s.lastSeen}  ${s.data}',
          );
        }
      case 'config':
        final file = opts['file'];
        if (file == null) return _usage();
        final ids = await applyConfig(db, File(file).readAsStringSync(), now);
        stdout.writeln('Added ${ids.length} accounts. Run "report" next.');
      case 'report':
        final file = opts['file'];
        final (f, d) = await rebuild(db, now);
        final verify = file == null ? const <String, int>{} : verifyAmounts(File(file).readAsStringSync());
        stdout.write(report(f, d, now, verify: verify, skeletons: opts['skeletons'] == 'true'));
      default:
        _usage();
    }
  } on ConfigError catch (e) {
    stderr.writeln(e.message);
    exitCode = 2;
  } finally {
    await db.close();
  }
}

void _usage() {
  stderr.writeln(
    'Usage: pfm <import|suggest|config|report> --db FILE [--xml FILE] [--file FILE] [--now ISO] [--skeletons]',
  );
  exitCode = 64;
}
