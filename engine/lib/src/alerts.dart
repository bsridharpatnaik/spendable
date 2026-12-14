/// In-app alerts and reminders (P21, FR-ALR). No push notifications (D21): the app shows
/// these when it opens. One alert per cause and stage; each can be snoozed.
library;

import 'dart:math' as math;

import 'db/ledger_db.dart';
import 'ledger/calendar.dart';
import 'ledger/facts.dart';
import 'ledger/model.dart';
import 'numbers.dart';
import 'plan.dart';

enum Severity { critical, warning, info }

class Alert {
  const Alert(this.key, this.type, this.severity, this.data);

  /// Cause and stage; the same key never shows twice, and snoozing is per key.
  final String key;
  final String type;
  final Severity severity;
  final Map<String, Object?> data;
  @override
  String toString() => key;
}

List<int> _days(String setting) => setting.split(',').map(int.parse).toList()..sort();

/// The reminder stage for [days] left: the smallest configured lead time that has started.
int? _stage(List<int> stages, int days) =>
    days < 0 ? null : stages.where((s) => days <= s).fold<int?>(null, (m, s) => m == null ? s : math.min(m, s));

List<Alert> computeAlerts(Facts f, Derived d, Numbers n, DateTime asOf) {
  final today = kolkataDate(asOf);
  final out = <Alert>[];
  void add(String key, String type, Severity s, Map<String, Object?> data) {
    final snooze = f.answers['alert:$key'];
    if (snooze is Map && snooze['until'] is String && today.compareTo(snooze['until'] as String) < 0) return;
    if (!out.any((a) => a.key == key)) out.add(Alert(key, type, s, data));
  }

  for (final p in projections(f, d, n, asOf).where((p) => p.shortfall > 0)) {
    add('floor:${p.accountId}', 'belowMinimum', Severity.critical, {
      'account': p.accountId,
      'amount': p.shortfall,
      'date': p.lowestDate,
    });
  }

  final cardStages = _days(f.setting('card_bill_reminder_days'));
  for (final o in d.occs.values.where(
    (o) => o.kind == OccurrenceKind.cardBill && !o.superseded && (o.statementDate ?? '').compareTo(today) <= 0,
  )) {
    final days = daysBetween(today, o.dueDate);
    if (o.remaining > 0) {
      final stage = _stage(cardStages, days);
      // Full-balance reminders continue after a partial or minimum payment (C11).
      if (stage != null) {
        add('carddue:${o.key}:$stage', 'cardBillDue', Severity.warning, {
          'occurrence': o.key,
          'remaining': o.remaining,
          'due': o.dueDate,
        });
      }
      if (days < 0) {
        add('cardlate:${o.key}', 'latePayment', Severity.warning, {'occurrence': o.key, 'remaining': o.remaining});
      }
      if (o.minDue != null && !o.minCovered && stage != null) {
        add('cardmin:${o.key}:$stage', 'minimumDue', Severity.warning, {
          'occurrence': o.key,
          'minimum': o.minDue! - o.paid,
        });
      }
    }
    if (o.pendingPayment) add('pending:${o.key}', 'checkPayment', Severity.info, {'occurrence': o.key});
  }

  for (final o in d.occs.values.where(
    (o) => o.kind == OccurrenceKind.emi && !o.settled && daysBetween(o.dueDate, today) >= 2,
  )) {
    add('eminotseen:${o.key}', 'emiNotSeen', Severity.warning, {'occurrence': o.key, 'amount': o.remaining});
  }
  if (n.horizon.kind == HorizonKind.awaitingSalary) {
    add('salarylate:${n.horizon.salaryDate}', 'salaryNotReceived', Severity.warning, {
      'expected': n.horizon.salaryDate,
    });
  }
  for (final u in f.udhaar.where(
    (u) => u.direction == UdhaarDirection.given && u.expectedDate != null && u.expectedDate!.compareTo(today) < 0,
  )) {
    final left = udhaarRemaining(d, u);
    if (left > 0) add('udhaardue:${u.id}', 'udhaarOverdue', Severity.warning, {'udhaar': u.id, 'amount': left});
  }

  final refunds = refundsByPurchase(f, d);
  final firstNudge = int.parse(f.setting('collect_reminder_first_days'));
  final writeOff = int.parse(f.setting('collect_writeoff_suggest_days'));
  for (final s in f.shares) {
    final owed = shareOwed(f, d, s, refunds);
    final t = d.txns[s.txnKey];
    if (owed <= 0 || t == null) continue;
    final age = daysBetween(t.date, today);
    if (age >= firstNudge) {
      add('collect:${s.id}', 'collectBack', Severity.info, {'share': s.id, 'amount': owed, 'person': s.personId});
    }
    if (age >= writeOff) add('writeoff:${s.id}', 'convertOrWriteOff', Severity.info, {'share': s.id});
    final card = t.postings.map((p) => f.account(p.accountId)).where((a) => a?.kind == AccountKind.card).firstOrNull;
    final bill = d.occs.values.where(
      (o) => o.accountId == card?.id && o.kind == OccurrenceKind.cardBill && !o.superseded && o.remaining > 0,
    );
    if (bill.any((o) => daysBetween(today, o.dueDate) <= cardStages.last)) {
      add('uncollectedbill:${s.id}', 'uncollectedBillDue', Severity.warning, {'share': s.id, 'amount': owed});
    }
  }

  for (final o in d.occs.values.where((o) => o.kind == OccurrenceKind.recurring && !o.settled)) {
    final r = f.recurring.where((r) => r.id == o.recurringId).firstOrNull;
    if (r?.frequency != Frequency.yearly) continue;
    final stage = _stage([7, 30], daysBetween(today, o.dueDate));
    if (stage != null) {
      add('yearly:${o.key}:$stage', 'yearlyDue', Severity.info, {'occurrence': o.key, 'amount': o.remaining});
    }
  }

  final staleDays = int.parse(f.setting('stale_balance_days'));
  for (final a in f.accounts.where((a) => a.kind != AccountKind.cash)) {
    final at = d.states[a.id]!.verifiedAt;
    if (at != null && asOf.difference(at).inDays > staleDays) {
      add('stale:${a.id}', 'staleBalance', Severity.info, {'account': a.id});
    }
  }
  if (n.plan.amount < 0) {
    add('plan:${n.horizon.nextStart}', 'nextMonthShortfall', Severity.warning, {'amount': -n.plan.amount});
  }

  for (final r in d.reviews.values.where(
    (r) =>
        {ReviewKind.newCard, ReviewKind.newAccount, ReviewKind.unknownSender}.contains(r.kind) &&
        !d.history(r.accountId, r.at),
  )) {
    add('review:${r.subjectKey}', r.kind.name, Severity.info, r.payload);
  }
  for (final e in d.events.where(
    (e) => e.type == EventType.cardStatus && e.accountId != null && daysBetween(e.date, today) <= 7,
  )) {
    add('cardstatus:${e.key}', 'cardStatus', Severity.info, {'account': e.accountId, 'status': e.parsed.detail});
  }
  for (final e in d.events.where((e) => e.type == EventType.sipRejectedRefund && daysBetween(e.date, today) <= 30)) {
    add('kyc:${e.key}', 'kycAction', Severity.info, {'amount': e.amount});
  }

  final last = f.settings['last_backup_at'];
  final backupDays = int.parse(f.setting('backup_reminder_days'));
  if (last == null || asOf.difference(DateTime.parse(last)).inDays > backupDays) {
    add('backup', 'backupOld', Severity.info, {'lastBackup': last});
  }
  out.sort((a, b) => a.severity.index.compareTo(b.severity.index));
  return out;
}
