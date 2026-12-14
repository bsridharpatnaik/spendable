/// Reconciliation report: counts, amounts and numbers only. No SMS text, names or account
/// numbers are printed, unless --skeletons asks for anonymised message shapes.
library;

import 'package:pfm_engine/pfm_engine.dart';

String inr(int paise) {
  final neg = paise < 0;
  final rupees = (paise.abs() / 100).round().toString();
  var head = rupees.length > 3 ? rupees.substring(0, rupees.length - 3) : '';
  final tail = rupees.length > 3 ? rupees.substring(rupees.length - 3) : rupees;
  final groups = <String>[];
  while (head.length > 2) {
    groups.insert(0, head.substring(head.length - 2));
    head = head.substring(0, head.length - 2);
  }
  if (head.isNotEmpty) groups.insert(0, head);
  return '${neg ? '-' : ''}₹${[...groups, tail].join(',')}';
}

/// Digits, UPI IDs and e-mail addresses removed: the shape of a message, not its content.
String skeleton(String body) =>
    body.replaceAll(RegExp(r'[\w.-]+@[\w.-]+'), '<id>').replaceAll(RegExp(r'\d'), '#').replaceAll(RegExp(r'\s+'), ' ');

String _figure(String title, Figure f) => [
  '$title: ${inr(f.amount)}',
  for (final l in f.lines) '    ${l.label.padRight(48)} ${inr(l.amount).padLeft(14)}',
].join('\n');

/// [verify] holds amounts read from the bank, card and OD apps, by account name.
String report(Facts f, Derived d, DateTime asOf, {Map<String, int> verify = const {}, bool skeletons = false}) {
  final n = computeNumbers(f, d, asOf);
  final out = StringBuffer();
  final byType = <String, int>{};
  for (final e in d.events) {
    byType.update(e.type.name, (v) => v + 1, ifAbsent: () => 1);
  }
  out
    ..writeln('Stored financial SMS: ${f.sms.length}; events by type: $byType')
    ..writeln(
      'Events needing review (not applied): ${d.events.where((e) => e.status == EventStatus.needsReview).length}, '
      '${d.events.where((e) => e.status == EventStatus.needsReview && !d.history(e.accountId, e.at)).length} '
      'since the starting balances',
    );
  final unknown = <String, List<String>>{};
  for (final r in d.reviews.values.where(
    (r) => r.kind == ReviewKind.unknownFormat || r.kind == ReviewKind.lowConfidence,
  )) {
    final sms = f.sms.where((s) => 'sms:${s.fingerprint}' == r.payload['sms']).firstOrNull;
    if (sms != null) (unknown[senderHeader(sms.sender)] ??= []).add(sms.body);
  }
  if (unknown.isNotEmpty) {
    out.writeln('Messages no reviewed template understood, by sender:');
    for (final e in (unknown.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length))).take(20)) {
      out.writeln('  ${e.key}: ${e.value.length}');
      if (skeletons) {
        for (final s in e.value.map(skeleton).toSet().take(3)) {
          out.writeln('      $s');
        }
      }
    }
  }
  out.writeln('\nAccounts (worked out from confirmed starting balances and later SMS):');
  for (final a in f.accounts) {
    final s = d.states[a.id]!;
    final shown = a.kind == AccountKind.savings ? s.available : s.balance;
    final bank = verify[a.name];
    final mine = a.kind == AccountKind.savings || a.kind == AccountKind.cash ? (shown ?? 0) : s.debt;
    final check = bank == null ? '' : '  bank app ${inr(bank)}  difference ${inr(mine - bank)}';
    final value = shown == null
        ? 'unknown'
        : (a.kind == AccountKind.card || a.kind == AccountKind.od ? 'owed ${inr(s.debt)}' : inr(shown));
    out.writeln(
      '  ${a.name.padRight(24)} $value${s.verifiedAt == null ? '' : '  as of ${kolkataDate(s.verifiedAt!)}'}$check',
    );
  }
  out
    ..writeln(
      '\nSpendable until ${n.horizon.end} (${n.horizon.kind.name}): ${inr(n.safe.amount)}  [${n.confidence.name}]',
    )
    ..writeln(n.perDay == null ? '' : 'About ${inr(n.perDay!)} a day for ${n.daysToSalary} days')
    ..writeln(n.reasons.isEmpty ? '' : 'Why not certain: ${n.reasons.toSet().join('; ')}')
    ..writeln(_figure('Usable cash', n.usable))
    ..writeln(_figure('Free right now', n.free))
    ..writeln(_figure('Spendable', n.safe))
    ..writeln(_figure('If people pay you back', n.collections))
    ..writeln(_figure('Next month plan', n.plan))
    ..writeln(_figure(Numbers.ownMinusOweLabel, n.ownMinusOwe));
  final kinds = <String, int>{};
  for (final r in reviewQueue(d)) {
    kinds.update(r.kind.name, (v) => v + 1, ifAbsent: () => 1);
  }
  out
    ..writeln('\nTo review: $kinds')
    ..writeln('From before the starting balances (kept, not counted): ${reviewQueue(d, history: true).length}');
  return out.toString();
}
