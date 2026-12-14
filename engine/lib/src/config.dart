/// User configuration (P03): add, edit and soft-delete items with history and validation.
/// Database constraints catch shapes and ranges; this checks how items link to each other.
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import 'db/ledger_db.dart';

class ConfigError implements Exception {
  ConfigError(this.message);
  final String message;
  @override
  String toString() => 'ConfigError: $message';
}

GeneratedColumn<int> _id(TableInfo table) => table.columnsByName['id']! as GeneratedColumn<int>;

/// Adds a config row and checks its links. Returns the new id.
Future<int> addConfig<T extends Table, D extends DataClass>(LedgerDb db, TableInfo<T, D> table, Insertable<D> row) =>
    db.transaction(() async {
      final id = await db.into(table).insert(row);
      await _validate(db, table.actualTableName, id);
      return id;
    });

/// Changes a config row; the old version goes to config_history (FR-CFG-11).
Future<void> editConfig<T extends Table, D extends DataClass>(
  LedgerDb db,
  TableInfo<T, D> table,
  int id,
  Insertable<D> changes,
  DateTime now,
) => db.transaction(() async {
  await _history(db, table, id, now);
  await (db.update(table)..where((_) => _id(table).equals(id))).write(changes);
  await _validate(db, table.actualTableName, id);
});

/// Soft delete: the row and its history stay for past numbers.
Future<void> deleteConfig<T extends Table, D extends DataClass>(
  LedgerDb db,
  TableInfo<T, D> table,
  int id,
  DateTime now,
) => db.transaction(() async {
  if (!table.columnsByName.containsKey('deleted_at')) {
    throw ConfigError('${table.actualTableName} rows are not deleted');
  }
  await _history(db, table, id, now);
  await db.customUpdate(
    'UPDATE ${table.actualTableName} SET deleted_at = ? WHERE id = ?',
    variables: [Variable.withInt(now.millisecondsSinceEpoch), Variable.withInt(id)],
    updates: {table},
  );
});

Future<void> _history(LedgerDb db, TableInfo table, int id, DateTime now) async {
  final old = await (db.select(table)..where((_) => _id(table).equals(id))).getSingle() as DataClass;
  await db
      .into(db.configHistory)
      .insert(
        ConfigHistoryCompanion.insert(
          entity: table.actualTableName,
          rowId: id,
          rowJson: jsonEncode(old.toJson()),
          validUntil: now,
        ),
      );
}

/// "My bank app shows ₹X now" (M5): the user's figures, from [now] on. A card's billed and not
/// billed yet amounts are stored at one instant, so they make one balance. Earlier SMS stay history.
Future<void> correctBalance(LedgerDb db, int accountId, Map<BalanceBasis, int> amounts, DateTime now) =>
    db.transaction(() async {
      for (final MapEntry(key: basis, value: amount) in amounts.entries) {
        await addConfig(
          db,
          db.balanceAnchor,
          BalanceAnchorCompanion.insert(
            accountId: accountId,
            kind: AnchorKind.correction,
            basis: basis,
            amountPaise: amount,
            effectiveAt: now,
            provenance: Provenance.userVerified,
            createdAt: now,
          ),
        );
      }
    });

/// Takes back the fix made at [at] on [accountId]; the balance goes back to what came before it.
Future<void> removeCorrection(LedgerDb db, int accountId, DateTime at, DateTime now) => db.transaction(() async {
  final rows = await (db.select(db.balanceAnchor)..where((u) => u.accountId.equals(accountId))).get();
  for (final u in rows.where((u) => u.kind == AnchorKind.correction && u.effectiveAt == at && u.deletedAt == null)) {
    await deleteConfig(db, db.balanceAnchor, u.id, now);
  }
});

Future<void> setSetting(LedgerDb db, String key, String value) =>
    db.into(db.setting).insertOnConflictUpdate(SettingCompanion.insert(key: key, value: value));

/// Setting holding the [Suggestion.key]s the user removed (a closed account, say), as a JSON list.
const ignoredSuggestionsSetting = 'ignored_suggestions';

/// Never suggest [key] again. Its SMS stay stored; nothing else changes.
Future<void> ignoreSuggestion(LedgerDb db, String key) async {
  final row = await (db.select(db.setting)..where((s) => s.key.equals(ignoredSuggestionsSetting))).getSingleOrNull();
  final keys = {...row == null ? const <String>[] : (jsonDecode(row.value) as List).cast<String>(), key};
  await setSetting(db, ignoredSuggestionsSetting, jsonEncode(keys.toList()..sort()));
}

Future<AccountData> _account(LedgerDb db, int? id, String what, Set<AccountKind> kinds) async {
  final a = id == null ? null : await (db.select(db.account)..where((a) => a.id.equals(id))).getSingleOrNull();
  if (a == null || a.deletedAt != null) throw ConfigError('$what must be an existing account');
  if (!kinds.contains(a.kind)) throw ConfigError('$what must be a ${kinds.map((k) => k.name).join(' or ')} account');
  return a;
}

Future<void> _person(LedgerDb db, int id) async {
  final p = await (db.select(db.person)..where((p) => p.id.equals(id))).getSingleOrNull();
  if (p == null || p.deletedAt != null) throw ConfigError('Choose an existing person');
}

const _anchorBases = {
  AccountKind.savings: {BalanceBasis.available, BalanceBasis.ledger, BalanceBasis.unknown},
  AccountKind.cash: {BalanceBasis.available},
  AccountKind.od: {BalanceBasis.outstanding, BalanceBasis.available, BalanceBasis.ledger},
  AccountKind.card: {
    BalanceBasis.billedUnpaid,
    BalanceBasis.unbilled,
    BalanceBasis.cardCredit,
    BalanceBasis.outstanding,
    BalanceBasis.emiPrincipal,
  },
};

Future<void> _validate(LedgerDb db, String table, int id) async {
  switch (table) {
    case 'account':
      final a = await (db.select(db.account)..where((x) => x.id.equals(id))).getSingle();
      if (a.payFromAccountId != null) {
        await _account(db, a.payFromAccountId, 'Pay-from', {AccountKind.savings, AccountKind.od});
      }
      if (a.limitMode == LimitMode.shared &&
          (await db.select(db.card).get()).any(
            (c) => c.accountId == id && c.deletedAt == null && c.ownLimitPaise != null,
          )) {
        throw ConfigError('Clear separate card limits before choosing a shared limit');
      }
      if (a.interestToAccountId != null) {
        await _account(db, a.interestToAccountId, 'Interest account', {AccountKind.savings});
      }
    case 'card':
      final c = await (db.select(db.card)..where((x) => x.id.equals(id))).getSingle();
      final a = await _account(db, c.accountId, 'A card', {AccountKind.card});
      if (c.ownLimitPaise != null && a.limitMode != LimitMode.perCard) {
        throw ConfigError('Own limit needs a per-card limit');
      }
    case 'account_alias':
      final x = await (db.select(db.accountAlias)..where((x) => x.id.equals(id))).getSingle();
      await _account(db, x.accountId, 'Alias owner', AccountKind.values.toSet());
    case 'emi':
      final e = await (db.select(db.emi)..where((x) => x.id.equals(id))).getSingle();
      await _account(db, e.debitAccountId, 'EMI debit account', {AccountKind.savings, AccountKind.od});
    case 'card_emi_plan':
      final p = await (db.select(db.cardEmiPlan)..where((x) => x.id.equals(id))).getSingle();
      await _account(db, p.accountId, 'Card EMI account', {AccountKind.card});
      if (p.purchaseTxnKey != null) {
        final t = await (db.select(
          db.economicTxn,
        )..where((t) => t.effectKey.equals(p.purchaseTxnKey!))).getSingleOrNull();
        if (t == null) throw ConfigError('Choose an existing card purchase');
        final posts = await (db.select(db.posting)..where((x) => x.txnId.equals(t.id))).get();
        if (!posts.any((x) => x.accountId == p.accountId && x.amountPaise < 0)) {
          throw ConfigError('The purchase must be on this card bill');
        }
      }
    case 'recurring_item':
      final r = await (db.select(db.recurringItem)..where((x) => x.id.equals(id))).getSingle();
      if (r.payFromAccountId != null) await _account(db, r.payFromAccountId, 'Pay-from', AccountKind.values.toSet());
    case 'income_source':
      final i = await (db.select(db.incomeSource)..where((x) => x.id.equals(id))).getSingle();
      await _account(db, i.accountId, 'Income account', {AccountKind.savings, AccountKind.od});
      if (i.dateRule != 'last_working_day' &&
          !RegExp(r'^(?:day|calendar):([1-9]|[12]\d|3[01])$').hasMatch(i.dateRule)) {
        throw ConfigError('Choose a valid payday');
      }
    case 'balance_anchor':
      final b = await (db.select(db.balanceAnchor)..where((x) => x.id.equals(id))).getSingle();
      final a = await _account(db, b.accountId, 'Starting balance account', AccountKind.values.toSet());
      if (!_anchorBases[a.kind]!.contains(b.basis)) {
        throw ConfigError('${b.basis.name} is not a ${a.kind.name} balance');
      }
      if (b.amountPaise < 0 && b.basis != BalanceBasis.available && b.basis != BalanceBasis.ledger) {
        throw ConfigError('Only a balance can be negative; debts are entered as positive amounts');
      }
    case 'manual_entry':
      final m = await (db.select(db.manualEntry)..where((x) => x.id.equals(id))).getSingle();
      final a = await _account(db, m.accountId, 'The account', AccountKind.values.toSet());
      if (m.kind != ManualKind.txn && a.kind != AccountKind.card) {
        throw ConfigError('Statements and unbilled totals need a card account');
      }
      if (m.counterAccountId != null) {
        if (m.counterAccountId == m.accountId) throw ConfigError('Choose a different account on the other side');
        await _account(db, m.counterAccountId, 'Other account', AccountKind.values.toSet());
      }
    case 'reserve_entry':
      final e = await (db.select(db.reserveEntry)..where((x) => x.id.equals(id))).getSingle();
      final r = await (db.select(db.recurringItem)..where((x) => x.id.equals(e.recurringItemId))).getSingle();
      if (!r.setAside) throw ConfigError('Turn on "set aside" for ${r.name} first');
    case 'person_alias':
      final p = await (db.select(db.personAlias)..where((x) => x.id.equals(id))).getSingle();
      await _person(db, p.personId);
    case 'udhaar':
      final u = await (db.select(db.udhaar)..where((x) => x.id.equals(id))).getSingle();
      await _person(db, u.personId);
      if (u.fundingTxnKey != null) {
        final t = await (db.select(
          db.economicTxn,
        )..where((x) => x.effectKey.equals(u.fundingTxnKey!))).getSingleOrNull();
        if (t == null || t.amountPaise != u.amountPaise) throw ConfigError('Choose a payment for the full loan amount');
        final posts = await (db.select(db.posting)..where((x) => x.txnId.equals(t.id))).get();
        final sign = u.direction == UdhaarDirection.given ? -1 : 1;
        if (posts.length != 1 || posts.single.amountPaise.sign != sign) {
          throw ConfigError('Choose money out for lending, or money in for borrowing');
        }
        final others = await db.select(db.udhaar).get();
        if (others.any((x) => x.id != id && x.deletedAt == null && x.fundingTxnKey == u.fundingTxnKey)) {
          throw ConfigError('This payment already funds another loan');
        }
      }
    case 'mandate':
      final m = await (db.select(db.mandate)..where((x) => x.id.equals(id))).getSingle();
      if (m.accountId != null) await _account(db, m.accountId, 'AutoPay account', AccountKind.values.toSet());
      if (m.recurringItemId != null && m.emiId != null) throw ConfigError('Link AutoPay to one bill or one EMI');
      if (m.recurringItemId != null) {
        final r = await (db.select(db.recurringItem)..where((x) => x.id.equals(m.recurringItemId!))).getSingleOrNull();
        if (r == null || r.deletedAt != null) throw ConfigError('Choose an existing bill');
      }
      if (m.emiId != null) {
        final e = await (db.select(db.emi)..where((x) => x.id.equals(m.emiId!))).getSingleOrNull();
        if (e == null || e.deletedAt != null) throw ConfigError('Choose an existing EMI');
      }
    case 'share':
      final s = await (db.select(db.share)..where((x) => x.id.equals(id))).getSingle();
      await _person(db, s.personId);
      final txn = await (db.select(db.economicTxn)..where((t) => t.effectKey.equals(s.txnKey))).getSingleOrNull();
      if (txn == null) throw ConfigError('Unknown transaction ${s.txnKey}');
      final others = await (db.select(db.share)..where((x) => x.txnKey.equals(s.txnKey) & x.deletedAt.isNull())).get();
      if (others.fold(0, (t, x) => t + x.amountPaise) > txn.amountPaise) {
        throw ConfigError('Shares add up to more than the spend'); // C23-style overflow
      }
  }
}
