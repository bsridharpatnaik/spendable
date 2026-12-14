import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/ledger_db.dart';

/// Every stored fact, loaded once for a rebuild. Soft-deleted config is left out.
class Facts {
  Facts({
    required this.accounts,
    required this.aliases,
    required this.cards,
    required this.emis,
    required this.cardEmiPlans,
    required this.recurring,
    required this.mandates,
    required this.income,
    required this.persons,
    required this.personAliases,
    required this.udhaar,
    required this.shares,
    required this.reserves,
    required this.anchors,
    required this.manual,
    required this.answers,
    required this.rules,
    required this.sms,
    required this.settings,
  });

  final List<AccountData> accounts;
  final List<AccountAliasData> aliases;
  final List<CardData> cards;
  final List<EmiData> emis;
  final List<CardEmiPlanData> cardEmiPlans;
  final List<RecurringItemData> recurring;
  final List<MandateData> mandates;
  final List<IncomeSourceData> income;
  final List<PersonData> persons;
  final List<PersonAliasData> personAliases;
  final List<UdhaarData> udhaar;
  final List<ShareData> shares;
  final List<ReserveEntryData> reserves;
  final List<BalanceAnchorData> anchors;

  /// Live manual entries: not deleted and not replaced by a later edit.
  final List<ManualEntryData> manual;

  /// Latest answer that isn't undone, per subject key, JSON-decoded.
  final Map<String, Object?> answers;
  final List<LearnedRuleData> rules;
  final List<SmsData> sms;
  final Map<String, String> settings;

  AccountData? account(int? id) => id == null ? null : accounts.where((a) => a.id == id).firstOrNull;

  String setting(String key) => settings[key] ?? defaultSettings[key]!;

  /// Digits an account's SMS print: its masks and its cards' last digits.
  List<String> masksOf(int accountId) => [
    for (final a in aliases)
      if (a.accountId == accountId) a.mask,
    for (final c in cards)
      if (c.accountId == accountId && c.last4 != null) c.last4!,
  ];

  static Future<Facts> load(LedgerDb db) async {
    bool live(dynamic row) => row.deletedAt == null;
    final answerRows =
        await (db.select(db.userAnswer)
              ..where((a) => a.undoneAt.isNull())
              ..orderBy([(a) => OrderingTerm(expression: a.id)]))
            .get();
    final manual = (await (db.select(
      db.manualEntry,
    )..orderBy([(m) => OrderingTerm(expression: m.id)])).get()).where(live).toList();
    final superseded = {for (final m in manual) ?m.supersedesId};
    return Facts(
      accounts: (await _byId(db, db.account)).where(live).cast<AccountData>().toList(),
      aliases: (await _byId(db, db.accountAlias)).cast<AccountAliasData>(),
      cards: (await _byId(db, db.card)).where(live).cast<CardData>().toList(),
      emis: (await _byId(db, db.emi)).where(live).cast<EmiData>().toList(),
      cardEmiPlans: (await _byId(db, db.cardEmiPlan)).where(live).cast<CardEmiPlanData>().toList(),
      recurring: (await _byId(db, db.recurringItem)).where(live).cast<RecurringItemData>().toList(),
      mandates: (await _byId(db, db.mandate)).where(live).cast<MandateData>().toList(),
      income: (await _byId(db, db.incomeSource)).where(live).cast<IncomeSourceData>().toList(),
      persons: (await _byId(db, db.person)).where(live).cast<PersonData>().toList(),
      personAliases: (await _byId(db, db.personAlias)).cast<PersonAliasData>(),
      udhaar: (await _byId(db, db.udhaar)).where(live).cast<UdhaarData>().toList(),
      shares: (await _byId(db, db.share)).where(live).cast<ShareData>().toList(),
      reserves: (await _byId(db, db.reserveEntry)).where(live).cast<ReserveEntryData>().toList(),
      anchors: (await _byId(db, db.balanceAnchor)).where(live).cast<BalanceAnchorData>().toList(),
      manual: manual.where((m) => !superseded.contains(m.id)).toList(),
      answers: {for (final a in answerRows) a.subjectKey: jsonDecode(a.answer)},
      rules: (await _byId(db, db.learnedRule)).where(live).cast<LearnedRuleData>().toList(),
      sms:
          await (db.select(db.sms)..orderBy([
                (s) => OrderingTerm(expression: s.receivedAt),
                (s) => OrderingTerm(expression: s.fingerprint),
              ]))
              .get(),
      settings: {for (final s in await db.select(db.setting).get()) s.key: s.value},
    );
  }
}

Future<List<dynamic>> _byId(LedgerDb db, TableInfo table) =>
    (db.select(table)..orderBy([(_) => OrderingTerm(expression: table.columnsByName['id']!)])).get();
