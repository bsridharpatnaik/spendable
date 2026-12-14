/// What Home shows, taken from an engine snapshot. Saved after every rebuild so the next start
/// shows it at once, labelled with when it was worked out, while the inbox is read again.
library;

import 'package:pfm_engine/pfm_engine.dart';

import 'store.dart';
import 'words.dart';

String horizonTitle(Numbers n) => switch (n.horizon.kind) {
  HorizonKind.salary ||
  HorizonKind.salaryToday => 'Spendable until ${day(n.horizon.end)}',
  HorizonKind.awaitingSalary =>
    'Spendable until ${day(n.horizon.end)} (salary not seen yet)',
  HorizonKind.thirtyDays =>
    'Spendable for 30 days, until ${day(n.horizon.end)}',
};

/// The next unpaid bill or due, of any kind.
Occ? nextDue(Snapshot s) =>
    (s.d.occs.values
            .where(
              (o) =>
                  !o.settled &&
                  o.kind != OccurrenceKind.notice &&
                  (o.statementDate ?? '').compareTo(s.today) <= 0,
            )
            .toList()
          ..sort((a, b) => a.dueDate.compareTo(b.dueDate)))
        .firstOrNull;

/// Guided setup as last worked out, shown at once on the next start while the inbox is read
/// (instant start during setup). Names and statuses only: nothing can be changed from it.
class SetupPreview {
  const SetupPreview(this.step, this.accounts, this.suggestions);
  final int step;
  final List<({String name, String status, bool confirmed})> accounts;
  final List<String> suggestions;

  static SetupPreview? of(Snapshot s) =>
      s.f.settings['onboarding_state'] != 'active'
      ? null
      : SetupPreview(
          (int.tryParse(s.f.settings['onboarding_step'] ?? '') ?? 0).clamp(
            0,
            4,
          ),
          [
            for (final a in s.f.accounts)
              (
                name: a.name,
                status: accountStatus(s, a),
                // As on the live setup screen: a warning only for a figure Spendable needs.
                confirmed: !s.n.missing.contains(a.id),
              ),
          ],
          [
            for (final x in s.suggestions)
              if ({'savings', 'card', 'od'}.contains(x.kind)) x.label,
          ],
        );

  Map<String, Object?> toJson() => {
    'step': step,
    'accounts': [
      for (final a in accounts) [a.name, a.status, a.confirmed],
    ],
    'suggestions': suggestions,
  };

  static SetupPreview fromJson(Map<String, Object?> j) => SetupPreview(
    j['step'] as int,
    [
      for (final a in (j['accounts'] as List).cast<List>())
        (name: a[0] as String, status: a[1] as String, confirmed: a[2] as bool),
    ],
    (j['suggestions'] as List).cast<String>(),
  );
}

class HomeView {
  HomeView({
    required this.asOf,
    required this.title,
    required this.confidence,
    required this.safe,
    required this.perDay,
    required this.days,
    required this.attention,
    required this.questions,
    required this.nextTitle,
    required this.nextFrom,
    required this.nextAmount,
    required this.lastBackup,
    required this.inboxReadAt,
    required this.readError,
    this.setupPending = false,
    this.setup,
    this.missing = const [],
  });

  factory HomeView.of(Snapshot s) {
    final n = s.n;
    // Same message for several causes (e.g. new cards): one line with a count.
    final counts = <String, int>{};
    for (final a in s.alerts) {
      if (alertText(s, a) case final t?) {
        counts.update(t, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final next = nextDue(s);
    return HomeView(
      asOf: s.asOf,
      title: horizonTitle(n),
      confidence: n.confidence,
      // No accounts yet, or a figure it needs is missing: no figure at all, never one that looks real.
      safe: s.setUp && n.missing.isEmpty ? n.safe.amount : null,
      perDay: n.perDay,
      days: n.daysToSalary,
      attention: [
        for (final MapEntry(key: t, value: n) in counts.entries)
          n == 1 ? t : '$t ($n)',
      ],
      questions: s.reviews.length,
      nextTitle: next == null
          ? null
          : '${day(next.dueDate)}  ${dueLabel(s.f, next)}',
      nextFrom: next?.payFrom == null
          ? null
          : 'From ${accountName(s.f, next!.payFrom)}',
      nextAmount: next?.remaining,
      lastBackup: s.f.settings['last_backup_at'],
      inboxReadAt: s.inbox?.updatedAt,
      readError: s.readError,
      setupPending: {
        'active',
        'later',
      }.contains(s.f.settings['onboarding_state']),
      setup: SetupPreview.of(s),
      missing: [
        for (final id in n.missing)
          if (s.f.account(id) case final a?)
            (id: id, name: a.name, kind: a.kind),
      ],
    );
  }

  /// When the engine worked these numbers out.
  final DateTime asOf;
  final String title;
  final Confidence confidence;
  final int? safe, perDay, days;
  final List<String> attention;
  final int questions;
  final String? nextTitle, nextFrom;
  final int? nextAmount;
  final String? lastBackup;
  final DateTime? inboxReadAt;
  final String? readError;
  final bool setupPending;

  /// Guided setup in progress: what to show while the inbox is read again.
  final SetupPreview? setup;

  /// Accounts whose figure Spendable still needs (a savings balance, what a card owes).
  final List<({int id, String name, AccountKind kind})> missing;

  bool get setUp => safe != null || missing.isNotEmpty;

  /// Days since the last backup at [now], or null if never.
  int? backupAge(DateTime now) => lastBackup == null
      ? null
      : now.difference(DateTime.parse(lastBackup!)).inDays;

  static const _version = 1;

  Map<String, Object?> toJson() => {
    'v': _version,
    'asOf': asOf.toIso8601String(),
    'title': title,
    'confidence': confidence.name,
    'safe': safe,
    'perDay': perDay,
    'days': days,
    'attention': attention,
    'questions': questions,
    'nextTitle': nextTitle,
    'nextFrom': nextFrom,
    'nextAmount': nextAmount,
    'lastBackup': lastBackup,
    'inboxReadAt': inboxReadAt?.toIso8601String(),
    'readError': readError,
    'setupPending': setupPending,
    'setup': setup?.toJson(),
    'missing': [
      for (final a in missing) [a.id, a.name, a.kind.name],
    ],
  };

  /// Throws on a file from another version or a damaged one; the caller then waits for a rebuild.
  factory HomeView.fromJson(Map<String, Object?> j) {
    if (j['v'] != _version) throw FormatException('home view ${j['v']}');
    DateTime? at(String k) =>
        j[k] == null ? null : DateTime.parse(j[k] as String);
    return HomeView(
      asOf: at('asOf')!,
      title: j['title'] as String,
      confidence: Confidence.values.byName(j['confidence'] as String),
      safe: j['safe'] as int?,
      perDay: j['perDay'] as int?,
      days: j['days'] as int?,
      attention: (j['attention'] as List).cast<String>(),
      questions: j['questions'] as int,
      nextTitle: j['nextTitle'] as String?,
      nextFrom: j['nextFrom'] as String?,
      nextAmount: j['nextAmount'] as int?,
      lastBackup: j['lastBackup'] as String?,
      inboxReadAt: at('inboxReadAt'),
      readError: j['readError'] as String?,
      setupPending: j['setupPending'] as bool? ?? false,
      setup: j['setup'] == null
          ? null
          : SetupPreview.fromJson(j['setup'] as Map<String, Object?>),
      missing: [
        for (final a in (j['missing'] as List? ?? const []).cast<List>())
          (
            id: a[0] as int,
            name: a[1] as String,
            kind: AccountKind.values.byName(a[2] as String),
          ),
      ],
    );
  }
}
