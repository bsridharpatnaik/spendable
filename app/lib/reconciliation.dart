import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'model.dart';
import 'source_messages.dart';
import 'store.dart';
import 'transactions.dart' show fixBalance;
import 'words.dart';

/// Retains both sides of a comparison, even when the amounts agree. A new anchor
/// is the confirmed bank figure; audit answers preserve the previous difference.
Job reconcileJob(int account, Map<BalanceBasis, int> reported) =>
    (db, now) => db.transaction(() async {
      final (f, d) = await rebuild(db, now);
      final a = f.account(account);
      if (a == null) throw ConfigError('This account no longer exists');
      final bases = a.kind == AccountKind.card
          ? {
              BalanceBasis.billedUnpaid,
              BalanceBasis.unbilled,
              BalanceBasis.cardCredit,
            }
          : a.kind == AccountKind.od
          ? {BalanceBasis.outstanding}
          : {BalanceBasis.available};
      if (reported.keys.toSet().difference(bases).isNotEmpty ||
          bases.difference(reported.keys.toSet()).isNotEmpty) {
        throw ConfigError('Enter all the balance fields for this account');
      }
      final st = d.states[account]!;
      final expected = <String, int?>{
        'available': st.available,
        'outstanding': st.balance == null ? null : st.debt,
        'billedUnpaid': st.balance == null ? null : st.billedUnpaid,
        'unbilled': st.balance == null ? null : st.unbilled,
        'cardCredit': st.balance == null ? null : st.cardCredit,
      };
      await answerReview(
        db,
        'reconcile:$account:${now.microsecondsSinceEpoch}',
        {
          'account': account,
          'checkedAt': now.toIso8601String(),
          'before': {for (final b in reported.keys) b.name: expected[b.name]},
          'reported': {for (final e in reported.entries) e.key.name: e.value},
        },
        now,
      );
      await correctBalance(db, account, reported, now);
    });

class ReconciliationScreen extends StatelessWidget {
  const ReconciliationScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final m = Model.of(context), s = Model.of(context).snap;
    if (s == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Reconcile balances')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Compare each account with your bank app. A correction confirms the balance from now on; it does not explain a missing transaction or create an expense.',
          ),
          if (s.f.accounts.isEmpty)
            const ListTile(title: Text('Add an account first')),
          for (final a in s.f.accounts) _account(context, s, a, m.busy),
        ],
      ),
    );
  }

  Widget _account(BuildContext context, Snapshot s, AccountData a, bool busy) {
    final checks =
        s.f.answers.entries
            .where((e) => e.key.startsWith('reconcile:${a.id}:'))
            .toList()
          ..sort((x, y) => x.key.compareTo(y.key));
    final anchors =
        s.f.anchors
            .where((x) => x.accountId == a.id && !x.effectiveAt.isAfter(s.asOf))
            .toList()
          ..sort((x, y) => y.effectiveAt.compareTo(x.effectiveAt));
    final gaps = s.d.reviews.values
        .where(
          (r) =>
              r.kind == ReviewKind.missingTxn &&
              r.accountId == a.id &&
              !s.d.history(r.accountId, r.at),
        )
        .toList();
    final st = s.d.states[a.id]!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(a.name, style: Theme.of(context).textTheme.titleMedium),
            Text('App balance: ${balanceWords(s, a)}'),
            if (a.kind == AccountKind.card)
              Text(
                'Billed ${moneyExact(st.billedUnpaid)} · Not billed ${moneyExact(st.unbilled)} · Credit ${moneyExact(st.cardCredit)}',
              ),
            Text(
              anchors.isEmpty
                  ? 'Never confirmed against your bank'
                  : 'Last balance confirmed: ${anchors.first.effectiveAt.toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} IST',
            ),
            Text(
              gaps.isEmpty
                  ? 'No unresolved SMS balance differences'
                  : '${gaps.length} unresolved SMS balance difference(s)',
            ),
            for (final gap in gaps)
              ExpansionTile(
                title: Text(
                  '${gap.payload['capacity'] == true ? 'Card limit change to check' : 'Balance difference'} ${moneyExact(gap.payload['amount'] as int? ?? 0)}',
                ),
                children: [SourceMessages(reviewMessages(s, gap))],
              ),
            for (final e in checks.reversed.take(5)) _check(e.value, s),
            if (anchors.any((x) => x.kind == AnchorKind.correction))
              ExpansionTile(
                title: const Text('Balance correction history'),
                children: [
                  for (final x in anchors.where(
                    (x) => x.kind == AnchorKind.correction,
                  ))
                    ListTile(
                      title: Text(
                        '${_basis(x.basis.name)}: ${moneyExact(x.amountPaise)}',
                      ),
                      subtitle: Text(_stamp(x.effectiveAt.toIso8601String())),
                    ),
                ],
              ),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => fixBalance(context, s, a, reconcile: true),
              child: const Text('Compare with bank'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _check(Object? raw, Snapshot s) {
    if (raw is! Map) return const SizedBox.shrink();
    final before = raw['before'] as Map? ?? {},
        reported = raw['reported'] as Map? ?? {};
    final active = s.f.anchors.any(
      (a) =>
          a.accountId == raw['account'] &&
          a.effectiveAt.millisecondsSinceEpoch ==
              DateTime.parse(raw['checkedAt'] as String).millisecondsSinceEpoch,
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${active ? 'Checked' : 'Comparison taken back'} ${_stamp(raw['checkedAt'] as String)}',
      ),
      subtitle: Text(
        [
          for (final e in reported.entries)
            '${_basis('${e.key}')}: bank ${moneyExact(e.value as int)}, difference ${before[e.key] is int ? moneyExact((e.value as int) - (before[e.key] as int)) : 'unknown before check'}',
        ].join('\n'),
      ),
    );
  }
}

String _basis(String b) => switch (b) {
  'available' => 'Available',
  'outstanding' => 'Used',
  'billedUnpaid' => 'Billed',
  'unbilled' => 'Not billed yet',
  'cardCredit' => 'Card credit',
  _ => 'Balance',
};

String _stamp(String iso) =>
    '${DateTime.parse(iso).toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} IST';
