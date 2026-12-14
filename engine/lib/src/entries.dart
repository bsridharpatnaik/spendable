/// The transaction list (M3): every money movement behind a balance, newest first, with where it
/// came from, and the starting balances and fixes the user gave.
library;

import 'db/ledger_db.dart';
import 'ledger/balances.dart' show assetValue;
import 'ledger/facts.dart';
import 'ledger/model.dart';

/// One line of the list: a money movement, or a balance the user set.
class LedgerEntry {
  LedgerEntry(this.at, this.amount, {this.txn, this.anchors = const [], this.counted = true});

  final DateTime at;

  /// On one account: the signed change, or the balance a starting balance or fix set (asset
  /// convention: card and overdraft debt negative). For all accounts: the movement's change, or
  /// its amount when it moved money between two of the user's accounts.
  final int amount;
  final Txn? txn;

  /// A starting balance or fix: one row, or a card's billed and not billed yet together.
  final List<BalanceAnchorData> anchors;

  /// False before the account's starting balance or latest fix: history that changes nothing.
  final bool counted;

  String get date => kolkataDate(at);

  /// Added by the user: a hand entry, or a balance they set.
  bool get byUser => txn == null || txn!.key.startsWith('manual:');
}

/// The SMS behind [t], one per message, oldest first.
List<Ev> smsOf(Derived d, Txn t) {
  final seen = <String>{};
  return [
    for (final k in t.eventKeys)
      if (d.eventByKey[k] case final e? when e.smsId != null && seen.add(e.sourceKey)) e,
  ]..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
}

/// The list for [account], or for all accounts (one line per movement, no balances).
List<LedgerEntry> ledgerEntries(Facts f, Derived d, {int? account}) {
  // A posting at the very instant of a starting balance or fix is already in it.
  bool counted(int acct, DateTime at) => d.starts[acct] == null || at.isAfter(d.starts[acct]!);
  final out = <LedgerEntry>[
    for (final t in d.txns.values)
      if (account == null)
        LedgerEntry(
          t.at,
          t.postings.length == 1 ? t.postings.single.amount : t.amount,
          txn: t,
          counted: t.postings.any((p) => counted(p.accountId, p.at)),
        )
      else
        for (final p in t.postings.where((p) => p.accountId == account))
          LedgerEntry(p.at, p.amount, txn: t, counted: counted(account, p.at)),
  ];
  if (account != null) {
    final anchors = f.anchors.where((u) => u.accountId == account && u.basis != BalanceBasis.emiPrincipal).toList();
    for (final at in anchors.map((u) => u.effectiveAt).toSet()) {
      final parts = anchors.where((u) => u.effectiveAt == at).toList();
      out.add(LedgerEntry(at, parts.fold(0, (s, u) => s + assetValue(u.basis, u.amountPaise)), anchors: parts));
    }
  }
  // Newest first; a balance set at the same instant as a movement already includes it, so it goes above.
  int rank(LedgerEntry e) => e.txn == null ? 0 : 1;
  return out..sort(
    (a, b) => b.at != a.at
        ? b.at.compareTo(a.at)
        : rank(a) != rank(b)
        ? rank(a) - rank(b)
        : (b.txn?.key ?? '').compareTo(a.txn?.key ?? ''),
  );
}
