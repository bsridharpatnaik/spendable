/// Streaming reader for SMS Backup & Restore exports (P04a). Both documented shapes:
/// `<smses><sms address=".." date=".." type="1" body=".."/></smses>` and
/// `<smsall><sms><address/><date/><type/><body/></sms></smsall>`.
/// No DTD or external entity is ever resolved; record and body sizes are bounded.
library;

import 'dart:convert';
import 'dart:io';

import 'package:xml/xml_events.dart';

class ExportRecord {
  const ExportRecord(this.index, this.address, this.date, this.body, this.type);

  /// Position in the file, used as the source record id (file order is not chronological).
  final int index;
  final String address;
  final DateTime date;
  final String body;

  /// 1 = received. Anything else (sent, draft, outbox) is dropped as sent.
  final int type;
}

class ExportStats {
  int records = 0;
  int tooLong = 0;
  int malformed = 0;

  /// Set when the file ends in a broken record: the number of good records before it.
  int? failedAt;
  String? error;
}

const maxBodyChars = 4000;

/// Emits records one by one; memory stays flat however big the file is (NFR-PERF-02).
Stream<ExportRecord> readExport(File file, ExportStats stats) async* {
  Map<String, String>? fields;
  String? field;
  final text = StringBuffer();
  var index = 0;
  ExportRecord? finish(Map<String, String> f) {
    final i = index++;
    stats.records++;
    final body = f['body'] ?? '';
    final date = int.tryParse(f['date'] ?? '');
    if (body.length > maxBodyChars) {
      stats.tooLong++;
      return null;
    }
    if (date == null || f['address'] == null) {
      stats.malformed++;
      return null;
    }
    return ExportRecord(
      i,
      f['address']!,
      DateTime.fromMillisecondsSinceEpoch(date, isUtc: true),
      body,
      int.tryParse(f['type'] ?? '') ?? 1,
    );
  }

  final events = file.openRead().transform(utf8.decoder).toXmlEvents().normalizeEvents().flatten();
  try {
    await for (final e in events) {
      switch (e) {
        case XmlStartElementEvent(name: 'sms'):
          fields = {for (final a in e.attributes) a.name: a.value};
          if (e.isSelfClosing) {
            final r = finish(fields);
            fields = null;
            if (r != null) yield r;
          }
        case XmlStartElementEvent(:final name) when fields != null:
          field = name;
          text.clear();
        case XmlTextEvent(:final value) || XmlCDATAEvent(:final value) when field != null:
          if (text.length <= maxBodyChars) text.write(value);
        case XmlEndElementEvent(name: 'sms') when fields != null:
          final r = finish(fields);
          fields = null;
          if (r != null) yield r;
        case XmlEndElementEvent(:final name) when field == name && fields != null:
          fields[name] = text.toString();
          field = null;
        default:
      }
    }
  } on Exception catch (e) {
    // A corrupt tail: report where it broke; everything before it was already handed over.
    stats
      ..failedAt = index
      ..error = e.runtimeType.toString();
  }
}
