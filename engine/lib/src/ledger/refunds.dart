/// Refunds can offset the purchase only up to its value. Extra credit remains a
/// real account movement, but needs review instead of creating negative spending.
library;

import 'dart:math' as math;

import '../db/types.dart';
import 'calendar.dart';
import 'facts.dart';
import 'model.dart';

({Map<String, int> purchases, Map<String, int> excess}) refundAllocation(Facts f, Derived d) {
  final used = <String, int>{}, excess = <String, int>{};
  final refunds = d.txns.values.where((t) => t.kind == TxnKind.refund).toList()
    ..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.key.compareTo(b.key));
  for (final r in refunds) {
    final link = f.answers['txn:${r.key}:refundOf'];
    Txn? purchase = link is String ? d.txns[link] : null;
    if (link is String && purchase == null) {
      excess[r.key] = r.amount;
      continue;
    }
    if (purchase != null &&
        (purchase.kind != TxnKind.spend ||
            purchase.postings.isEmpty ||
            r.postings.isEmpty ||
            purchase.postings.first.accountId != r.postings.first.accountId)) {
      excess[r.key] = r.amount;
      continue;
    }
    if (purchase == null && r.merchant != null && r.postings.isNotEmpty) {
      final hits = d.txns.values
          .where(
            (t) =>
                t.kind == TxnKind.spend &&
                t.merchant?.toLowerCase() == r.merchant!.toLowerCase() &&
                t.amount >= r.amount &&
                daysBetween(t.date, r.date) >= 0 &&
                daysBetween(t.date, r.date) <= 90 &&
                t.postings.isNotEmpty &&
                t.postings.first.accountId == r.postings.first.accountId,
          )
          .toList();
      if (hits.length == 1) purchase = hits.single;
    }
    if (purchase == null) continue;
    final remaining = math.max(0, purchase.amount - (used[purchase.key] ?? 0));
    final allocated = math.min(remaining, r.amount);
    used[purchase.key] = (used[purchase.key] ?? 0) + allocated;
    if (allocated < r.amount) excess[r.key] = r.amount - allocated;
  }
  return (purchases: used, excess: excess);
}

Map<String, int> refundsByPurchase(Facts f, Derived d) => refundAllocation(f, d).purchases;
