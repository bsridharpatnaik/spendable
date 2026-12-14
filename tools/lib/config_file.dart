/// Applies a private JSON configuration (kept outside the repo) through the engine's own
/// config functions, so the same validation runs as in the app. Amounts are in rupees.
library;

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:pfm_engine/pfm_engine.dart';

int paise(Object? rupees) {
  final s = rupees.toString().trim();
  final negative = s.startsWith('-');
  final p = parsePaise(negative ? s.substring(1) : s);
  if (p == null) throw ConfigError('Not an amount: $rupees');
  return negative ? -p : p;
}

DateTime _at(Object? iso) => DateTime.parse(iso as String).toUtc();

/// Example: tools/example-config.json. Returns account ids by their config key.
Future<Map<String, int>> applyConfig(LedgerDb db, String json, DateTime now) => db.transaction(() async {
  if ((await db.select(db.account).get()).isNotEmpty) {
    throw ConfigError('This database already has accounts; use a new --db');
  }
  final c = jsonDecode(json) as Map<String, Object?>;
  final ids = <String, int>{};
  int ref(Object? key) => ids[key] ?? (throw ConfigError('Unknown account "$key"'));
  List<Map<String, Object?>> list(String name) => [
    for (final x in (c[name] as List? ?? [])) (x as Map).cast<String, Object?>(),
  ];

  for (final a in list('accounts')) {
    final kind = AccountKind.values.byName(a['kind'] as String);
    final id = await addConfig(
      db,
      db.account,
      AccountCompanion.insert(
        kind: kind,
        name: a['name'] as String,
        institution: Value(a['institution'] as String?),
        minReservePaise: Value(a['minReserve'] == null ? 0 : paise(a['minReserve'])),
        balanceBasis: Value(a['balanceBasis'] == null ? null : BalanceBasis.values.byName(a['balanceBasis'] as String)),
        statementDay: Value(a['statementDay'] as int?),
        dueDay: Value(a['dueDay'] as int?),
        dueGapDays: Value(a['dueGapDays'] as int?),
        payFromAccountId: Value(a['payFrom'] == null ? null : ref(a['payFrom'])),
        limitMode: Value(
          kind == AccountKind.card ? LimitMode.values.byName(a['limitMode'] as String? ?? 'shared') : null,
        ),
        // An overdraft's limit is optional: 0 means not known (ADR 0004). Interest isn't estimated, so
        // older files' rateBps, interestDay and interestTo are ignored.
        limitPaise: Value(a['limit'] == null ? (kind == AccountKind.od ? 0 : null) : paise(a['limit'])),
        createdAt: now,
      ),
    );
    ids[a['key'] as String] = id;
    for (final m in (a['masks'] as List? ?? [])) {
      await addConfig(db, db.accountAlias, AccountAliasCompanion.insert(accountId: id, mask: m as String));
    }
    for (final card in (a['cards'] as List? ?? []).cast<Map>()) {
      await addConfig(
        db,
        db.card,
        CardCompanion.insert(
          accountId: id,
          kind: CardKind.values.byName(card['kind'] as String? ?? 'main'),
          last4: Value(card['last4'] as String?),
          holderName: Value(card['holder'] as String?),
          createdAt: now,
        ),
      );
    }
    // Starting balances: each one confirmed by the owner against the bank app (FR-SET-02a).
    final opening = (a['opening'] as Map?)?.cast<String, Object?>();
    if (opening != null) {
      final at = _at(opening['at']);
      for (final MapEntry(:key, :value) in opening.entries.where((e) => e.key != 'at')) {
        await addConfig(
          db,
          db.balanceAnchor,
          BalanceAnchorCompanion.insert(
            accountId: id,
            kind: AnchorKind.opening,
            basis: BalanceBasis.values.byName(key),
            amountPaise: paise(value),
            effectiveAt: at,
            provenance: Provenance.userVerified,
            createdAt: now,
          ),
        );
      }
    }
  }
  // Card purchases converted to EMI: the principal is deferred, each instalment joins a bill.
  for (final p in list('cardEmis')) {
    await addConfig(
      db,
      db.cardEmiPlan,
      CardEmiPlanCompanion.insert(
        accountId: ref(p['card']),
        principalPaise: paise(p['principal']),
        instalmentPaise: Value(p['instalment'] == null ? null : paise(p['instalment'])),
        monthsTotal: Value(p['months'] as int?),
        firstPeriod: Value(p['firstPeriod'] as String?),
        rateBps: Value(p['rateBps'] as int?),
        feePaise: Value(p['fee'] == null ? null : paise(p['fee'])),
        createdAt: now,
      ),
    );
  }
  // A card statement as printed: it outranks SMS and sets the bill and the debt at its cut-off
  // (FR-CARD-06), so fees and spends that never came by SMS are in. "on" is the statement date.
  for (final b in list('cardBills')) {
    final id = ref(b['card']);
    final account = await (db.select(db.account)..where((a) => a.id.equals(id))).getSingle();
    if (account.kind != AccountKind.card) throw ConfigError('"${b['card']}" is not a card');
    await db
        .into(db.manualEntry)
        .insert(
          ManualEntryCompanion.insert(
            kind: ManualKind.cardBill,
            accountId: id,
            amountPaise: paise(b['total']),
            eventOn: b['on'] as String,
            minDuePaise: Value(b['minDue'] == null ? null : paise(b['minDue'])),
            dueDate: Value(b['dueDate'] as String?),
            createdAt: now,
          ),
        );
  }
  for (final e in list('emis')) {
    await addConfig(
      db,
      db.emi,
      EmiCompanion.insert(
        name: e['name'] as String,
        lender: Value(e['lender'] as String?),
        loanRef: Value(e['loanRef'] as String?),
        amountPaise: paise(e['amount']),
        dayOfMonth: e['day'] as int,
        debitAccountId: ref(e['debitAccount']),
        lastMonth: Value(e['lastMonth'] as String?),
        createdAt: now,
      ),
    );
  }
  for (final r in list('recurring')) {
    final id = await addConfig(
      db,
      db.recurringItem,
      RecurringItemCompanion.insert(
        name: r['name'] as String,
        kind: RecurringKind.values.byName(r['kind'] as String? ?? 'bill'),
        amountPaise: paise(r['amount']),
        frequency: Frequency.values.byName(r['frequency'] as String? ?? 'monthly'),
        everyDays: Value(r['everyDays'] as int?),
        nextDue: r['nextDue'] as String,
        payFromAccountId: Value(r['payFrom'] == null ? null : ref(r['payFrom'])),
        billerRef: Value(r['billerRef'] as String?),
        setAside: Value(r['setAside'] as bool? ?? false),
        createdAt: now,
      ),
    );
    if (r['saved'] != null && paise(r['saved']) > 0) {
      await addConfig(
        db,
        db.reserveEntry,
        ReserveEntryCompanion.insert(
          recurringItemId: id,
          kind: ReserveEntryKind.opening,
          amountPaise: paise(r['saved']),
          effectiveOn: kolkataDate(now),
          createdAt: now,
        ),
      );
    }
  }
  for (final i in list('income')) {
    await addConfig(
      db,
      db.incomeSource,
      IncomeSourceCompanion.insert(
        name: i['name'] as String,
        fixed: i['fixed'] as bool? ?? true,
        amountPaise: Value(i['amount'] == null ? null : paise(i['amount'])),
        dateRule: i['rule'] as String? ?? 'last_working_day',
        accountId: ref(i['account']),
        createdAt: now,
      ),
    );
  }
  for (final p in list('people')) {
    final id = await addConfig(db, db.person, PersonCompanion.insert(name: p['name'] as String, createdAt: now));
    for (final v in (p['vpas'] as List? ?? [])) {
      await addConfig(
        db,
        db.personAlias,
        PersonAliasCompanion.insert(personId: id, kind: AliasKind.vpa, value: (v as String).toLowerCase()),
      );
    }
  }
  // Money lent or borrowed (udhaar). "person" names an entry in "people".
  final people = {for (final p in await db.select(db.person).get()) p.name: p.id};
  for (final u in list('udhaar')) {
    await addConfig(
      db,
      db.udhaar,
      UdhaarCompanion.insert(
        personId: people[u['person']] ?? (throw ConfigError('Unknown person "${u['person']}"')),
        direction: UdhaarDirection.values.byName(u['direction'] as String),
        amountPaise: paise(u['amount']),
        term: UdhaarTerm.values.byName(u['term'] as String? ?? 'short'),
        expectedDate: Value(u['expectedDate'] as String?),
        openedOn: u['openedOn'] as String,
        note: Value(u['note'] as String?),
        createdAt: now,
      ),
    );
  }
  return ids;
});

/// Independent amounts from the bank, card and OD apps, by account name (P31 reconciliation).
/// Savings: available balance; cards and OD: amount owed.
Map<String, int> verifyAmounts(String json) {
  final v = (jsonDecode(json) as Map)['verify'] as Map? ?? {};
  return {for (final MapEntry(:key, :value) in v.entries) key as String: paise(value)};
}
