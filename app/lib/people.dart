/// People (FR-UDH): To collect and You owe, kept separate and never added to spendable money.
library;

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'store.dart';
import 'words.dart';
import 'setup_editor.dart';

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class PeopleTab extends StatelessWidget {
  const PeopleTab(this.s, {super.key});
  final Snapshot s;

  @override
  Widget build(BuildContext context) {
    final f = s.f, d = s.d;
    final refunds = refundsByPurchase(f, d);
    final collect = <(String, int, String)>[
      for (final sh in f.shares)
        if (shareOwed(f, d, sh, refunds) case final owed when owed > 0)
          (
            personName(f, sh.personId),
            owed,
            'Share of ${d.txns[sh.txnKey]?.merchant ?? 'a purchase'}'
                '${d.txns[sh.txnKey] == null ? '' : ' on ${day(d.txns[sh.txnKey]!.date)}'}',
          ),
      for (final u in f.udhaar.where(
        (u) => u.direction == UdhaarDirection.given,
      ))
        if (udhaarRemaining(d, u) case final left when left > 0)
          (personName(f, u.personId), left, _note(u)),
    ];
    final owe = <(String, int, String)>[
      for (final u in f.udhaar.where(
        (u) => u.direction == UdhaarDirection.taken,
      ))
        if (udhaarRemaining(d, u) case final left when left > 0)
          (personName(f, u.personId), left, _note(u)),
    ];
    int sum(List<(String, int, String)> l) => l.fold(0, (t, x) => t + x.$2);
    Widget section(
      String title,
      String help,
      List<(String, int, String)> rows,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(title, style: Theme.of(context).textTheme.titleMedium),
          subtitle: Text(help),
          trailing: Text(
            money(sum(rows)),
            style: Theme.of(context).textTheme.titleMedium!.merge(_tabular),
          ),
        ),
        if (rows.isEmpty) const ListTile(dense: true, title: Text('Nobody')),
        for (final (who, amount, note) in rows)
          ListTile(
            title: Text(who),
            subtitle: note.isEmpty ? null : Text(note),
            trailing: Text(money(amount), style: _tabular),
          ),
      ],
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: OutlinedButton.icon(
            icon: const Icon(Icons.edit_note),
            label: const Text('Manage people and shared purchases'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SetupScreen()),
            ),
          ),
        ),
        Card(
          child: section(
            'To collect',
            'Counted only when the money arrives',
            collect,
          ),
        ),
        const SizedBox(height: 12),
        Card(child: section('You owe', 'Udhaar you took', owe)),
      ],
    );
  }
}

String _note(UdhaarData u) => [
  if (u.expectedDate != null) 'Expected ${day(u.expectedDate!)}',
  if (u.note != null) u.note!,
].join(' · ');
