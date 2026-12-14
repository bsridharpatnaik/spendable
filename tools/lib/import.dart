/// Feeds an SMS export through the engine's own filter and intake, in chunks, then rebuilds.
library;

import 'dart:io';

import 'package:pfm_engine/pfm_engine.dart';

import 'xml_export.dart';

class ImportResult {
  ImportResult(this.stats);
  final ExportStats stats;
  int accepted = 0, duplicates = 0;
  final ignored = <IgnoreReason, int>{};

  @override
  String toString() => [
    'Records read: ${stats.records} (too long ${stats.tooLong}, malformed ${stats.malformed})',
    'Stored: $accepted new, $duplicates already stored',
    'Dropped before storage: ${{for (final e in ignored.entries) e.key.name: e.value}}',
    if (stats.failedAt != null)
      'File is damaged after record ${stats.failedAt} (${stats.error}). Records before it are stored; fix or re-export and run again.',
  ].join('\n');
}

/// The source id is the file name, so re-running the same file skips what is already stored
/// and different files never block each other.
Future<ImportResult> importExport(LedgerDb db, File file, DateTime now, {int chunk = 1000}) async {
  final stats = ExportStats();
  final result = ImportResult(stats);
  final sourceId = 'xml:${file.uri.pathSegments.last}';
  final batch = <IncomingSms>[];
  var position = 0;
  Future<void> flush() async {
    if (batch.isEmpty) return;
    final r = await ingest(
      db,
      kind: SourceKind.xmlFile,
      sourceId: sourceId,
      messages: batch,
      now: now,
      position: position,
      rebuildAfter: false,
    );
    result
      ..accepted += r.accepted
      ..duplicates += r.duplicates;
    for (final e in r.ignored.entries) {
      result.ignored.update(e.key, (v) => v + e.value, ifAbsent: () => e.value);
    }
    batch.clear();
  }

  await for (final r in readExport(file, stats)) {
    batch.add(
      IncomingSms(sender: r.address, receivedAt: r.date, body: r.body, sourceRecordId: '${r.index}', sent: r.type != 1),
    );
    position = r.index + 1;
    if (batch.length >= chunk) await flush();
  }
  await flush();
  await rebuild(db, now);
  return result;
}

/// True when [path] is inside the git repository this tool runs from or is run in (it is
/// public: D23).
bool insideRepo(String path) {
  final target = File(path).absolute.path;
  for (final start in [File.fromUri(Platform.script).parent, Directory.current]) {
    var dir = start.absolute;
    while (!Directory('${dir.path}/.git').existsSync() && dir.parent.path != dir.path) {
      dir = dir.parent;
    }
    if (Directory('${dir.path}/.git').existsSync() && target.startsWith('${dir.path}/')) return true;
  }
  return false;
}
