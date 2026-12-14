/// RFC 4180 CSV, one row per account movement. No raw SMS or message body.
library;

import 'entries.dart';
import 'db/types.dart';
import 'ledger/facts.dart';
import 'ledger/model.dart';

String _decimal(int p) => '${p < 0 ? '-' : ''}${p.abs() ~/ 100}.${(p.abs() % 100).toString().padLeft(2, '0')}';
String _cell(String value) {
  // User-controlled labels must not become spreadsheet formulas when opened.
  final safe = RegExp(r'^[\s]*[=+\-@\t\r\n]').hasMatch(value) ? "'$value" : value;
  return '"${safe.replaceAll('"', '""')}"';
}

String transactionsCsv(Facts f, Derived d, {int? account, String? from, String? to}) {
  final rows = <String>['transaction_id,date_ist,account,currency,change_rupees,type,merchant,category,counted,source'];
  for (final entry in ledgerEntries(f, d)) {
    final t = entry.txn!;
    if (from != null && t.date.compareTo(from) < 0 || to != null && t.date.compareTo(to) > 0) continue;
    for (final p in t.postings) {
      if (account != null && account != p.accountId) continue;
      final start = d.starts[p.accountId];
      final source = t.key.startsWith('manual:')
          ? 'Added by you'
          : smsOf(d, t).isNotEmpty
          ? 'Bank SMS'
          : 'Plan or adjustment';
      rows.add(
        [
          _cell(t.key),
          _cell(p.date),
          _cell(f.account(p.accountId)?.name ?? 'Unknown account'),
          _cell(t.currency),
          _decimal(p.amount),
          _cell(t.kind.name),
          _cell(t.merchant ?? ''),
          _cell(t.category ?? (t.kind == TxnKind.cashWithdrawal ? 'Cash' : 'Other')),
          '${start == null || p.at.isAfter(start)}',
          _cell(source),
        ].join(','),
      );
    }
  }
  return '\uFEFF${rows.join('\r\n')}\r\n';
}
