import 'package:drift/drift.dart';

import 'ledger_db.steps.dart';
import 'types.dart';

export 'types.dart';

part 'ledger_db.g.dart';

/// Settings defaults (D6; listed in docs/features.md §11). The setting table holds only changes.
const defaultSettings = {
  'planning_cycle': 'salary_to_salary',
  'od_used_in_free_now': 'not_deducted',
  'yearly_payments': 'set_aside_monthly',
  'short_term_udhaar_given': 'counted_once_received',
  'spent_for_other': 'receivable_separate',
  'card_bill_reminder_days': '5,2,0',
  'collect_reminder_first_days': '3',
  'collect_reminder_repeat_days': '7',
  'collect_writeoff_suggest_days': '60',
  'stale_balance_days': '7',
  'review_inbox': 'after_each_read',
  'backup_reminder_days': '7',
  'app_lock_after_minutes': '5',
  'foreign_markup_bps': '350',
  'currency': 'INR',
};

@DriftDatabase(include: {'schema.drift'})
class LedgerDb extends _$LedgerDb {
  LedgerDb(super.e);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: stepByStep(
      // An index only: no row changes, so a v1 backup restores the same ledger.
      from1To2: (m, schema) => m.createIndex(schema.economicTxnReverses),
    ),
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  /// Derived tables, children first so the deletes respect foreign keys.
  List<TableInfo> get derivedTables => [
    allocation,
    posting,
    balanceSnapshot,
    hold,
    reviewItem,
    event,
    occurrence,
    economicTxn,
  ];

  /// Clears every derived table and runs [derive] in one transaction (ADR 0002).
  ///
  /// [derive] reads facts and writes derived rows. It must read facts in a fixed
  /// order and give every row a stable effect key, so the same facts always produce
  /// the same tables. Row ids restart at 1 after the clear.
  Future<void> rebuildDerived(Future<void> Function() derive) => transaction(() async {
    for (final table in derivedTables) {
      await delete(table).go();
    }
    await derive();
  });

  /// The answer (JSON) for [subjectKey]: the latest one that isn't undone.
  Future<String?> answerFor(String subjectKey) async {
    final row =
        await (select(userAnswer)
              ..where((a) => a.subjectKey.equals(subjectKey) & a.undoneAt.isNull())
              ..orderBy([(a) => OrderingTerm.desc(a.id)])
              ..limit(1))
            .getSingleOrNull();
    return row?.answer;
  }

  Future<String?> settingValue(String key) async {
    final row = await (select(setting)..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value ?? defaultSettings[key];
  }
}
