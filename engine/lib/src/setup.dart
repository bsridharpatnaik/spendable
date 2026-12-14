/// Setup suggestions from SMS history (P23) and the salary date rule (P17). Accounts found are
/// added by themselves, starting from their latest SMS balance (ADR 0004); the user can change,
/// leave out or remove any of them.
library;

import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import 'config.dart';
import 'db/ledger_db.dart';
import 'ledger/balances.dart' show cutoffOnOrBefore, smsStartBasis;
import 'ledger/calendar.dart';
import 'ledger/facts.dart';
import 'ledger/model.dart';
import 'ledger/persist.dart';
import 'numbers.dart' show leftOutSetting;
import 'parse/extract.dart';
import 'parse/senders.dart';

class Suggestion {
  Suggestion(this.kind, this.label, this.data, {required this.months, required this.lastSeen, String? key})
    : key = key ?? '$kind|$label';
  final String kind; // savings, od, card, emi, salary, bill, insurance, sip, mandate
  /// Stable identity, kept in [ignoredSuggestionsSetting] when the user removes this suggestion.
  final String key;
  final String label;
  final Map<String, Object?> data;

  /// Seen in this many of the last 12 months.
  final int months;
  final String lastSeen;
  @override
  String toString() => '$kind $label $data';
}

/// 'last_working_day' if salary landed on it at least 80% of the time, else 'day:N'.
String? learnIncomeRule(List<String> dates) {
  if (dates.isEmpty) return null;
  final lwd = dates.where((d) => d == incomeDate('last_working_day', monthOf(d))).length;
  if (dates.length >= 3 && lwd * 5 >= dates.length * 4) return 'last_working_day';
  final counts = <int, int>{};
  for (final d in dates) {
    counts.update(int.parse(d.substring(8)), (n) => n + 1, ifAbsent: () => 1);
  }
  final day =
      (counts.entries.toList()
            ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key)))
          .first
          .key;
  return 'day:$day';
}

T? _mode<T>(Iterable<T> values) {
  final counts = <T, int>{};
  for (final v in values) {
    counts.update(v, (n) => n + 1, ifAbsent: () => 1);
  }
  return counts.isEmpty ? null : (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
}

List<Suggestion> suggestSetup(Facts f, Derived d, DateTime asOf) {
  final today = kolkataDate(asOf);
  // This month and the 11 before it: "seen 12/12" at most.
  final t = DateTime.parse(today);
  final yearAgo = DateTime.utc(t.year, t.month - 11).toIso8601String().substring(0, 10);
  final out = <Suggestion>[];
  final ignored = {...(jsonDecode(f.settings[ignoredSuggestionsSetting] ?? '[]') as List).cast<String>()};
  bool configuredMask(String mask) =>
      f.aliases.any((a) => masksMatch(a.mask, mask)) ||
      f.cards.any((c) => c.last4 != null && masksMatch(c.last4!, mask));

  void group(
    String kind,
    Iterable<Ev> events,
    String Function(Ev) by,
    Map<String, Object?> Function(String key, List<Ev> evs) data, {
    String Function(String key, List<Ev> evs)? label,
  }) {
    final groups = <String, List<Ev>>{};
    for (final e in events) {
      (groups[by(e)] ??= []).add(e);
    }
    for (final MapEntry(:key, value: evs) in groups.entries) {
      evs.sort((a, b) => a.at.compareTo(b.at));
      final last = evs.last.date;
      if (daysBetween(last, today) > 730) continue; // silent for 2+ years: hidden
      if (ignored.contains('$kind|$key')) continue; // removed by the user
      out.add(
        Suggestion(
          kind,
          label?.call(key, evs) ?? key,
          {...data(key, evs), 'sourceSmsIds': evs.map((e) => e.smsId).whereType<int>().toSet().toList()},
          months: evs.where((e) => e.date.compareTo(yearAgo) >= 0).map((e) => monthOf(e.date)).toSet().length,
          lastSeen: last,
          key: '$kind|$key',
        ),
      );
    }
  }

  // Bank accounts and overdrafts, with the latest balance to pre-fill (FR-SET-02a).
  final bankEvents = d.events.where(
    (e) =>
        e.institution?.channel == Channel.bank &&
        e.parsed.accountMask != null &&
        !e.type.name.startsWith('card') &&
        e.type != EventType.emiDebited &&
        !configuredMask(e.parsed.accountMask!),
  );
  // One account whose SMS print "XX731" and "XX0731": group under the longest matching digits.
  final bankMasks = <String, Set<String>>{};
  for (final e in bankEvents) {
    (bankMasks[e.institution!.id] ??= {}).add(e.parsed.accountMask!);
  }
  String fullMask(Ev e) {
    final m = e.parsed.accountMask!;
    final longer = bankMasks[e.institution!.id]!.where((x) => x.length > m.length && masksMatch(x, m)).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    // Two different longer accounts ("1731", "2731") could both be "731": keep it apart then.
    return longer.isNotEmpty && longer.every((x) => masksMatch(x, longer.first)) ? longer.first : m;
  }

  group('savings', bankEvents, (e) => '${e.institution!.id} XX${fullMask(e)}', (key, evs) {
    final withBalance = evs.where((e) => e.parsed.balancePaise != null).toList();
    final latest = withBalance.isEmpty ? null : withBalance.last;
    final overdraft = latest != null && latest.parsed.balancePaise! < 0;
    return {
      'institution': evs.first.institution!.id,
      'mask': fullMask(evs.first),
      'overdraft': overdraft,
      'balance': latest?.parsed.balancePaise,
      'balanceDate': latest?.date,
      'basis': latest == null
          ? null
          : (RegExp(r'avl|available', caseSensitive: false).hasMatch(latest.body) ? 'available' : 'unknown'),
      if (latest != null)
        'start': _start(latest.at, latest.smsId, {
          smsStartBasis(overdraft ? AccountKind.od : AccountKind.savings, latest.parsed.balancePaise!, latest.body):
              latest.parsed.balancePaise!,
        }),
    };
  });
  // A lender's "limit X, available Y" SMS carries no loan number: it belongs to that lender's overdraft.
  final limits = d.events.where((e) => e.type == EventType.odLimit && e.parsed.availableLimitPaise != null).toList()
    ..sort((a, b) => a.at.compareTo(b.at));
  group(
    'od',
    d.events.where((e) => (e.type == EventType.odDrawdown || e.type == EventType.odRepayment) && e.accountId == null),
    (e) => '${e.institution?.id} ${e.parsed.loanRef}',
    (key, evs) {
      final limit = limits.where((e) => e.institution?.id == evs.first.institution?.id).lastOrNull;
      return {
        'institution': evs.first.institution?.id,
        'reference': evs.first.parsed.loanRef,
        if (limit != null)
          'start': _start(limit.at, limit.smsId, {
            BalanceBasis.outstanding: limit.amount - limit.parsed.availableLimitPaise!,
          }),
      };
    },
  );

  // Cards: masks that move one available limit together are one bill.
  // Cards with no digits in their SMS (e.g. Scapia) group under the bank alone.
  final cardEvents =
      d.events.where((e) => e.type.name.startsWith('card') && e.institution?.channel == Channel.bank).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
  String cardKey(Ev e) => '${e.institution!.id}:${e.parsed.cardMask ?? 'none'}';
  bool configuredCard(Ev e) => e.parsed.cardMask == null
      ? f.accounts.any((a) => a.kind == AccountKind.card && a.institution == e.institution!.id)
      : configuredMask(e.parsed.cardMask!);
  final parent = <String, String>{};
  String root(String m) => parent[m] == null || parent[m] == m ? m : root(parent[m]!);
  final prevByBank = <String, Ev>{};
  for (final e in cardEvents.where((e) => e.parsed.availableLimitPaise != null && e.parsed.cardMask != null)) {
    final p = prevByBank[e.institution!.id];
    if (p != null && p.parsed.cardMask != e.parsed.cardMask) {
      final expected = p.parsed.availableLimitPaise! - (e.type == EventType.cardSpend ? e.amount : 0);
      if ((e.parsed.availableLimitPaise! - expected).abs() <= expected ~/ 50) {
        parent[root(cardKey(e))] = root(cardKey(p));
      }
    }
    prevByBank[e.institution!.id] = e;
  }
  // A maskless SMS (Scapia, some cashback) belongs to the bank's only numbered card, when it has one.
  final numbered = <String, Set<String>>{};
  for (final e in cardEvents.where((e) => e.parsed.cardMask != null)) {
    (numbered[e.institution!.id] ??= {}).add(root(cardKey(e)));
  }
  String cardGroup(Ev e) {
    final only = numbered[e.institution!.id];
    return e.parsed.cardMask == null && only?.length == 1 ? only!.single : root(cardKey(e));
  }

  group('card', cardEvents.where((e) => !configuredCard(e)), cardGroup, (key, evs) {
    final statements = evs.where((e) => e.type == EventType.cardStatement || e.type == EventType.cardDueReminder);
    final members =
        cardEvents.where((e) => cardGroup(e) == key).map((e) => e.parsed.cardMask).whereType<String>().toSet().toList()
          ..sort();
    final statementDay = _mode(statements.map((e) => int.parse(kolkataDate(e.receivedAt).substring(8))));
    // The latest statement is the whole debt at its cutoff: billed, nothing unbilled yet. Spends
    // after the cutoff count on top of it (as in balances.dart).
    final bill = evs.where((e) => e.type == EventType.cardStatement && e.parsed.totalDuePaise != null).lastOrNull;
    String? cutoff;
    if (bill != null && statementDay != null) {
      final received = kolkataDate(bill.receivedAt);
      final ref = bill.parsed.dueDate == null ? received : addDays(bill.parsed.dueDate!, -1);
      cutoff = cutoffOnOrBefore(statementDay, ref.compareTo(received) < 0 ? ref : received);
    }
    return {
      'institution': evs.first.institution!.id,
      'cards': members,
      'addOnHolders': evs.map((e) => e.parsed.holderName).whereType<String>().toSet().toList(),
      'dueDay': _mode(
        statements.map((e) => e.parsed.dueDate).whereType<String>().map((d) => int.parse(d.substring(8))),
      ),
      'statementDay': statementDay,
      'lastBill': statements.isEmpty ? null : statements.last.parsed.totalDuePaise,
      if (cutoff != null)
        'start': _start(endOfDay(cutoff), bill!.smsId, {
          BalanceBasis.billedUnpaid: bill.parsed.totalDuePaise!,
          BalanceBasis.unbilled: 0,
        }),
    };
  }, label: (key, evs) => '${evs.first.institution!.name} card');

  // EMIs: amount, day and paying account from lender reminders (FR-EMI-01).
  group(
    'emi',
    d.events.where(
      (e) =>
          {EventType.emiDueReminder, EventType.emiReceived, EventType.emiDebited}.contains(e.type) &&
          e.parsed.loanRef != null &&
          e.emiId == null,
    ),
    (e) => e.parsed.loanRef!,
    (key, evs) {
      final reminders = evs.where((e) => e.type == EventType.emiDueReminder);
      return {
        'lender': evs.first.institution?.name,
        'loanRef': key,
        'amount': _mode(evs.map((e) => e.amount)),
        'day': _mode(reminders.map((e) => e.parsed.dueDate).whereType<String>().map((d) => int.parse(d.substring(8)))),
        'payFromMask': _mode(reminders.map((e) => e.parsed.accountMask).whereType<String>()),
      };
    },
  );

  final salary = d.events.where((e) => e.type == EventType.salaryCredit).toList();
  if (f.income.isEmpty) {
    group(
      'salary',
      salary,
      (e) => '${e.institution?.id} XX${e.parsed.accountMask}',
      (key, evs) => {
        'amount': evs.last.amount,
        'rule': learnIncomeRule(evs.map((e) => e.parsed.txnDate ?? e.date).toList()),
        'mask': evs.last.parsed.accountMask,
      },
    );
  }
  bool known(Ev e) => e.recurringId != null;
  group(
    'bill',
    d.events.where((e) => (e.type == EventType.billGenerated || e.type == EventType.billPaid) && !known(e)),
    (e) => '${e.institution?.id ?? senderHeader('')} ${e.parsed.billerRef ?? ''}'.trim(),
    (key, evs) => {
      'biller': evs.first.institution?.name,
      'reference': evs.first.parsed.billerRef,
      'amount': evs.last.amount,
      'nextDue': evs
          .map((e) => e.parsed.dueDate)
          .whereType<String>()
          .fold<String?>(null, (m, x) => m == null || x.compareTo(m) > 0 ? x : m),
    },
  );
  group(
    'insurance',
    d.events.where((e) => (e.type == EventType.insuranceDue || e.type == EventType.insurancePaid) && !known(e)),
    (e) => e.parsed.billerRef ?? e.institution?.id ?? 'policy',
    (key, evs) => {
      'insurer': evs.first.institution?.name,
      'policy': key,
      'amount': evs.last.amount,
      'nextDue': evs
          .map((e) => e.parsed.dueDate)
          .whereType<String>()
          .fold<String?>(null, (m, x) => m == null || x.compareTo(m) > 0 ? x : m),
    },
  );
  group(
    'sip',
    d.events.where((e) => e.type == EventType.sipProcessed),
    (e) => e.parsed.billerRef ?? 'sip',
    (key, evs) => {
      'folio': key,
      'amount': evs.last.amount,
      'day': _mode(evs.map((e) => e.parsed.txnDate).whereType<String>().map((d) => int.parse(d.substring(8)))),
    },
  );
  final revoked = d.events
      .where((e) => e.type == EventType.mandateRevoked)
      .map((e) => e.parsed.merchant?.toLowerCase())
      .toSet();
  group(
    'mandate',
    d.events.where((e) => e.type == EventType.mandateCreated && !revoked.contains(e.parsed.merchant?.toLowerCase())),
    (e) => e.parsed.merchant ?? 'mandate',
    (key, evs) => {'merchant': key, 'max': evs.last.parsed.maxAmountPaise},
  );
  return out;
}

/// A starting balance a suggestion can take from SMS: when it applies, the SMS behind it, and
/// the amount for each basis (a card's billed and not billed yet together).
Map<String, Object?> _start(DateTime at, int? smsId, Map<BalanceBasis, int> parts) => {
  'at': at.toIso8601String(),
  'sms': smsId,
  'parts': {for (final MapEntry(:key, :value) in parts.entries) key.name: value},
};

/// Suggestion keys [autoAddAccounts] has added, as a JSON list: each is added once, so an account
/// the user removes stays removed.
const autoAddedSetting = 'auto_added_suggestions';

/// Adds every account in [suggestions] (from [suggestSetup] on [f]) seen in the last six months,
/// each starting from the latest balance its SMS printed (ADR 0004), then the salary into one of
/// them. Nothing is asked: the user can fix a balance, mark an overdraft or leave an account out
/// later. A card needs a statement for its bill day; without one it stays a suggestion. Runs
/// after each read; returns whether it added anything, so the numbers need working out again.
Future<bool> autoAddAccounts(LedgerDb db, Facts f, List<Suggestion> suggestions, DateTime now) =>
    db.transaction(() async {
      final today = kolkataDate(now);
      final found = suggestions.where((x) => {'savings', 'od', 'card', 'salary'}.contains(x.kind));
      final saved = f.settings[autoAddedSetting];
      if (saved == null && f.accounts.isNotEmpty) {
        // Set up before ADR 0004: what the user chose not to add stays a suggestion.
        await setSetting(db, autoAddedSetting, jsonEncode([for (final x in found) x.key]..sort()));
        return false;
      }
      final done = {...(jsonDecode(saved ?? '[]') as List).cast<String>()};
      final added = <String, int>{}; // account digits → account, for the salary
      for (final x in found.where((x) => x.kind != 'salary' && !done.contains(x.key))) {
        if (daysBetween(x.lastSeen, today) > 183) continue;
        final id = await _addFound(db, x, now);
        if (id == null) continue;
        done.add(x.key);
        if (x.data['mask'] case final String mask) added[mask] = id;
      }
      final salary = found.where((x) => x.kind == 'salary' && !done.contains(x.key)).firstOrNull;
      final mask = '${salary?.data['mask']}';
      final into =
          added.entries.where((m) => masksMatch(m.key, mask)).firstOrNull?.value ??
          f.aliases.where((al) => masksMatch(al.mask, mask)).firstOrNull?.accountId;
      if (salary != null && into != null && f.income.isEmpty) {
        await addConfig(
          db,
          db.incomeSource,
          IncomeSourceCompanion.insert(
            name: 'Salary',
            fixed: true,
            amountPaise: Value(salary.data['amount'] as int),
            dateRule: salary.data['rule'] as String? ?? 'last_working_day',
            accountId: into,
            createdAt: now,
          ),
        );
        done.add(salary.key);
      }
      final changed = done.length > {...(jsonDecode(saved ?? '[]') as List)}.length;
      if (changed) await setSetting(db, autoAddedSetting, jsonEncode(done.toList()..sort()));
      return changed;
    });

Future<int?> _addFound(LedgerDb db, Suggestion x, DateTime now) async {
  final data = x.data;
  final kind = switch (x.kind) {
    'card' => AccountKind.card,
    'od' => AccountKind.od,
    _ => data['overdraft'] == true ? AccountKind.od : AccountKind.savings,
  };
  if (kind == AccountKind.card && data['statementDay'] == null) return null;
  final bank = institutions[data['institution']]?.name ?? '${data['institution']}';
  final id = await addConfig(
    db,
    db.account,
    AccountCompanion.insert(
      kind: kind,
      name: switch (x.kind) {
        'savings' => '$bank XX${data['mask']}',
        'od' => '$bank overdraft',
        _ => x.label,
      },
      institution: Value(data['institution'] as String?),
      statementDay: Value(data['statementDay'] as int?),
      dueDay: Value(data['dueDay'] as int?),
      limitMode: Value(kind == AccountKind.card ? LimitMode.shared : null),
      limitPaise: Value(kind == AccountKind.od ? 0 : null), // 0: not known (balances.dart)
      createdAt: now,
    ),
  );
  for (final mask in [?data['mask'] as String?, ?data['reference'] as String?]) {
    await addConfig(db, db.accountAlias, AccountAliasCompanion.insert(accountId: id, mask: mask));
  }
  for (final (i, last4) in (data['cards'] as List? ?? const []).indexed) {
    await addConfig(
      db,
      db.card,
      CardCompanion.insert(
        accountId: id,
        kind: i == 0 ? CardKind.main : CardKind.virtual,
        last4: Value('$last4'),
        createdAt: now,
      ),
    );
  }
  if (data['start'] case final Map<String, Object?> start) await _addStart(db, id, start, now);
  return id;
}

Future<void> _addStart(LedgerDb db, int account, Map<String, Object?> start, DateTime now) async {
  for (final MapEntry(:key, :value) in (start['parts'] as Map).cast<String, int>().entries) {
    await addConfig(
      db,
      db.balanceAnchor,
      BalanceAnchorCompanion.insert(
        accountId: account,
        kind: AnchorKind.opening,
        basis: BalanceBasis.values.byName(key),
        amountPaise: value,
        effectiveAt: DateTime.parse(start['at'] as String),
        provenance: Provenance.bankVerified,
        suggestedFromSmsId: Value(start['sms'] as int?),
        createdAt: now,
      ),
    );
  }
}

/// A bank account is savings or an overdraft; an SMS can't tell which. Changing it drops the
/// account's starting balances and fixes (a figure means something else on the other kind) and
/// starts it again from the latest balance its SMS printed, if any.
Future<void> setBankKind(LedgerDb db, int account, AccountKind kind, DateTime now) => db.transaction(() async {
  if (kind != AccountKind.savings && kind != AccountKind.od) throw ConfigError('Choose savings or overdraft');
  final (f, d) = await rebuild(db, now);
  final a = f.account(account);
  if (a == null || (a.kind != AccountKind.savings && a.kind != AccountKind.od)) {
    throw ConfigError('Only a bank account can be savings or an overdraft');
  }
  if (a.kind == kind) return;
  for (final u in f.anchors.where((u) => u.accountId == account)) {
    await deleteConfig(db, db.balanceAnchor, u.id, now);
  }
  await editConfig(
    db,
    db.account,
    account,
    AccountCompanion(kind: Value(kind), limitPaise: a.limitPaise == null ? const Value(0) : const Value.absent()),
    now,
  );
  final latest =
      (d.events
              .where(
                (e) => e.accountId == account && e.parsed.balancePaise != null && e.status != EventStatus.needsReview,
              )
              .toList()
            ..sort((x, y) => x.at.compareTo(y.at)))
          .lastOrNull;
  if (latest == null) return;
  final balance = latest.parsed.balancePaise!;
  await _addStart(
    db,
    account,
    _start(latest.at, latest.smsId, {smsStartBasis(kind, balance, latest.body): balance}),
    now,
  );
});

/// Leaves a savings account out of Spendable, or counts it again.
Future<void> setLeftOut(LedgerDb db, int account, bool out) async {
  final row = await (db.select(db.setting)..where((s) => s.key.equals(leftOutSetting))).getSingleOrNull();
  final ids = {...row == null ? const <int>[] : (jsonDecode(row.value) as List).cast<int>()};
  out ? ids.add(account) : ids.remove(account);
  await setSetting(db, leftOutSetting, jsonEncode(ids.toList()..sort()));
}
