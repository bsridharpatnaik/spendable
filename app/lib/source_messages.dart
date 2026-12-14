/// Only messages already admitted by the engine's privacy filter are displayed.
library;

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'store.dart';

List<SmsData> reviewMessages(Snapshot s, Review r) {
  final ids = <int>{};
  final visited = <String>{};
  final bySource = {for (final sms in s.f.sms) 'sms:${sms.fingerprint}': sms};
  void visit(Object? value) {
    if (value is Map) {
      ids.addAll(
        ((value['sourceSmsIds'] as List?) ?? const []).whereType<int>(),
      );
      for (final x in value.values) {
        visit(x);
      }
    }
    if (value is List) {
      for (final x in value) {
        visit(x);
      }
    }
    if (value is! String || !visited.add(value)) return;
    final txn = s.d.txns[value];
    if (txn != null) {
      for (final e in smsOf(s.d, txn)) {
        ids.add(e.smsId!);
      }
    }
    final event = s.d.eventByKey[value];
    if (event != null && event.smsId != null) ids.add(event.smsId!);
    for (final match in RegExp(r'sms:[a-f0-9]+').allMatches(value)) {
      final sms = bySource[match.group(0)];
      if (sms != null) ids.add(sms.id);
    }
    final other = s.d.reviews[value];
    if (other != null && other != r) visit(other.payload);
  }

  visit(r.subjectKey);
  visit(r.payload);
  for (final id in (r.payload['sourceSmsIds'] as List? ?? const [])) {
    if (id is int) ids.add(id);
  }
  final sender = r.payload['sender'];
  if (ids.isEmpty && sender is String) {
    for (final sms in s.f.sms) {
      if (senderHeader(sms.sender) == sender) ids.add(sms.id);
    }
  }
  return s.f.sms.where((m) => ids.contains(m.id)).toList()
    ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
}

class SourceMessages extends StatefulWidget {
  const SourceMessages(
    this.messages, {
    super.key,
    this.empty =
        'No SMS is linked. This comes from your saved setup or an estimate.',
  });
  final List<SmsData> messages;
  final String empty;
  @override
  State<SourceMessages> createState() => _SourceMessagesState();
}

class _SourceMessagesState extends State<SourceMessages> {
  int _shown = 20;
  @override
  Widget build(BuildContext context) => widget.messages.isEmpty
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(widget.empty),
        )
      : ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('Received messages (${widget.messages.length})'),
          children: [
            for (final m in widget.messages.reversed.take(_shown))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${m.sender} · ${m.receivedAt.toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 19).replaceFirst('T', ' ')} IST',
                ),
                subtitle: SelectableText(m.body),
              ),
            if (_shown < widget.messages.length)
              TextButton(
                onPressed: () => setState(() => _shown += 20),
                child: const Text('Show more received messages'),
              ),
          ],
        );
}
