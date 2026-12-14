/// Local SMS intake (P04): one entry point for the inbox reader and the XML import.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import 'db/ledger_db.dart';
import 'ledger/persist.dart';
import 'parse/privacy.dart';
import 'parse/senders.dart';

class IncomingSms {
  const IncomingSms({
    required this.sender,
    required this.receivedAt,
    required this.body,
    required this.sourceRecordId,
    this.sent = false,
  });
  final String sender;
  final DateTime receivedAt;
  final String body;

  /// Inbox message _id or file record index: where it came from, never an acceptance gate.
  final String sourceRecordId;
  final bool sent;
}

class IngestResult {
  int accepted = 0;

  /// Fingerprints of the messages this call stored, oldest first: what is new to the ledger.
  final fingerprints = <String>[];
  int duplicates = 0;
  final ignored = <IgnoreReason, int>{};
}

/// Hash of normalised sender, received time and filtered text. Repeats of one SMS across the
/// inbox, files and a restored inbox share it; two real purchases don't (contract §4).
String fingerprint(String sender, DateTime receivedAt, String filteredBody) => sha256
    .convert(
      utf8.encode(
        '${senderHeader(sender)}\n${receivedAt.millisecondsSinceEpoch}\n${filteredBody.replaceAll(RegExp(r'\s+'), ' ').trim()}',
      ),
    )
    .toString();

/// Filters, stores unseen messages, counts dropped ones and moves the read position, all in one
/// transaction, then rebuilds the ledger in the same transaction. Every unseen message is accepted
/// whatever its timestamp; a killed or repeated read ends in the same state (C03–C05).
Future<IngestResult> ingest(
  LedgerDb db, {
  required SourceKind kind,
  required String sourceId,
  required List<IncomingSms> messages,
  required DateTime now,
  int? position,
  int errors = 0,
  bool rebuildAfter = true,
}) => db.transaction(() async {
  final r = IngestResult();
  for (final m in messages) {
    final filtered = filterSms(sender: m.sender, body: m.body, sent: m.sent);
    if (filtered.reason != null) {
      r.ignored.update(filtered.reason!, (n) => n + 1, ifAbsent: () => 1);
      continue;
    }
    final body = filtered.body!;
    assertNoSecret(body); // second check before the write (NFR-SEC-01)
    final fp = fingerprint(m.sender, m.receivedAt, body);
    final known = await (db.select(db.sms)..where((s) => s.fingerprint.equals(fp))).getSingleOrNull();
    if (known != null) {
      r.duplicates++;
      continue;
    }
    await db
        .into(db.sms)
        .insert(
          SmsCompanion.insert(
            fingerprint: fp,
            sender: m.sender,
            receivedAt: m.receivedAt,
            body: body,
            sourceId: sourceId,
            sourceRecordId: m.sourceRecordId,
            readAt: now,
          ),
        );
    r.accepted++;
    r.fingerprints.add(fp);
  }
  for (final MapEntry(key: reason, value: n) in r.ignored.entries) {
    await db.customStatement(
      'INSERT INTO ignored_count (source_id, reason, message_count) VALUES (?, ?, ?) '
      'ON CONFLICT (source_id, reason) DO UPDATE SET message_count = message_count + excluded.message_count',
      [sourceId, reason.name, n],
    );
  }
  final old = await (db.select(db.readPosition)..where((p) => p.sourceId.equals(sourceId))).getSingleOrNull();
  await db
      .into(db.readPosition)
      .insertOnConflictUpdate(
        ReadPositionCompanion.insert(
          sourceId: sourceId,
          sourceKind: kind,
          position: math.max(old?.position ?? 0, position ?? 0),
          errorCount: Value(errors),
          updatedAt: now,
        ),
      );
  if (rebuildAfter) await rebuild(db, now);
  return r;
});
