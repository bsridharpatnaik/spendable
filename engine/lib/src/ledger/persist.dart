import 'package:drift/drift.dart' show Value;

import 'dart:convert';

import '../db/ledger_db.dart';
import '../parse/templates.dart';
import 'derive.dart';
import 'facts.dart';
import 'model.dart';

/// Rebuilds every derived table from the stored facts in one transaction and returns the
/// in-memory ledger. Same facts and [asOf] → same tables (ADR 0002).
Future<(Facts, Derived)> rebuild(LedgerDb db, DateTime asOf) => db.transaction(() async {
  await db.customStatement('PRAGMA defer_foreign_keys = ON'); // checked at commit
  final f = await Facts.load(db);
  final d = derive(f, asOf);
  await db.rebuildDerived(() => _persist(db, d));
  return (f, d);
});

Future<void> _persist(LedgerDb db, Derived d) async {
  // Tables were just cleared: ids are assigned here in a fixed order, so the rows can be
  // written in batches and the same facts always give the same ids.
  final txns = d.txns.values.toList()
    ..sort((a, b) => a.at.compareTo(b.at) != 0 ? a.at.compareTo(b.at) : a.key.compareTo(b.key));
  final txnIds = {for (final (i, t) in txns.indexed) t.key: i + 1};
  final eventIds = {for (final (i, e) in d.events.indexed) e.key: i + 1};
  final occs = d.occs.values.toList()..sort((a, b) => a.key.compareTo(b.key));
  final occIds = {for (final (i, o) in occs.indexed) o.key: i + 1};
  final reviews = d.reviews.values.toList()..sort((a, b) => a.subjectKey.compareTo(b.subjectKey));
  await db.batch((b) {
    b.insertAll(db.economicTxn, [
      for (final t in txns)
        EconomicTxnCompanion.insert(
          id: Value(txnIds[t.key]!),
          effectKey: t.key,
          kind: t.kind,
          status: t.fundingUnknown ? TxnStatus.needsReview : t.status,
          amountPaise: t.amount,
          currency: Value(t.currency),
          eventAt: t.at,
          localDate: t.date,
          merchant: Value(t.merchant),
          category: Value(t.category),
          personId: Value(t.personId),
          reversesId: Value(txnIds[t.reversesKey]),
        ),
    ]);
    b.insertAll(db.event, [
      for (final e in d.events)
        EventCompanion.insert(
          id: Value(eventIds[e.key]!),
          effectKey: e.key,
          smsId: Value(e.smsId),
          manualEntryId: Value(e.manualId),
          txnId: Value(txnIds[e.txnKey]),
          accountId: Value(e.accountId),
          cardId: Value(e.cardId),
          personId: Value(e.personId),
          type: e.parsed.type,
          status: e.status,
          parserVersion: parserVersion,
          templateId: Value(e.parsed.templateId),
          confidence: Value(e.parsed.confidence),
          detail: Value(e.parsed.detail),
          institution: Value(e.institution?.id),
          amountPaise: Value(e.parsed.amountPaise),
          currency: Value(e.parsed.currency),
          fxAmountMinor: Value(e.parsed.fxAmountMinor),
          fxCurrency: Value(e.parsed.fxCurrency),
          txnDate: Value(e.parsed.txnDate),
          txnAt: Value(e.parsed.txnAt),
          accountMask: Value(e.parsed.accountMask),
          cardMask: Value(e.parsed.cardMask),
          cardVariant: Value(e.parsed.cardVariant),
          holderName: Value(e.parsed.holderName),
          counterpartyRaw: Value(e.parsed.counterpartyRaw),
          counterpartyVpa: Value(e.parsed.counterpartyVpa),
          merchant: Value(e.parsed.merchant),
          refNo: Value(e.parsed.refNo),
          balancePaise: Value(e.parsed.balancePaise),
          availableLimitPaise: Value(e.parsed.availableLimitPaise),
          totalDuePaise: Value(e.parsed.totalDuePaise),
          minDuePaise: Value(e.parsed.minDuePaise),
          dueDate: Value(e.parsed.dueDate),
          period: Value(e.parsed.period),
          loanRef: Value(e.parsed.loanRef),
          billerRef: Value(e.parsed.billerRef),
        ),
    ]);
    b.insertAll(db.posting, [
      for (final t in txns)
        for (final p in t.postings)
          PostingCompanion.insert(
            effectKey: p.key,
            txnId: txnIds[t.key]!,
            accountId: p.accountId,
            cardId: Value(p.cardId),
            amountPaise: p.amount,
            eventAt: p.at,
            localDate: p.date,
          ),
    ]);
    b.insertAll(db.balanceSnapshot, [
      for (final s in d.snaps)
        BalanceSnapshotCompanion.insert(
          effectKey: s.key,
          accountId: s.accountId,
          eventId: eventIds[s.eventKey]!,
          basis: s.basis,
          amountPaise: s.amount,
          effectiveAt: s.at,
        ),
    ]);
    b.insertAll(db.hold, [
      for (final h in d.holds)
        HoldCompanion.insert(
          effectKey: h.key,
          accountId: h.accountId,
          kind: h.kind,
          amountPaise: h.amount,
          placedAt: h.placedAt,
          releasedAt: Value(h.releasedAt),
        ),
    ]);
    b.insertAll(db.occurrence, [
      for (final o in occs)
        OccurrenceCompanion.insert(
          id: Value(occIds[o.key]!),
          effectKey: o.key,
          kind: o.kind,
          emiId: Value(o.emiId),
          recurringItemId: Value(o.recurringId),
          accountId: Value(o.accountId),
          udhaarId: Value(o.udhaarId),
          label: Value(o.label),
          payFromAccountId: Value(o.payFrom),
          period: o.period,
          amountPaise: o.amount,
          paidPaise: Value(o.paid),
          estimated: o.estimated,
          minDuePaise: Value(o.minDue),
          statementDate: Value(o.statementDate),
          dueDate: o.dueDate,
          state: o.state,
        ),
    ]);
    b.insertAll(db.allocation, [
      for (final a in d.allocs)
        if (txnIds.containsKey(a.txnKey))
          AllocationCompanion.insert(
            effectKey: a.key,
            txnId: txnIds[a.txnKey]!,
            occurrenceId: Value(occIds[a.occKey]),
            shareId: Value(a.shareId),
            udhaarId: Value(a.udhaarId),
            amountPaise: a.amount,
          ),
    ]);
    b.insertAll(db.reviewItem, [
      for (final r in reviews)
        ReviewItemCompanion.insert(
          subjectKey: r.subjectKey,
          kind: r.kind,
          payload: jsonEncode({...r.payload, 'exposure': r.exposure}),
        ),
    ]);
  });
}
