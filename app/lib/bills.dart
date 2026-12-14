/// Bills: Card bills · Monthly & EMIs · Yearly (docs/features.md §2). AutoPay is a property of a bill,
/// never a second amount.
library;

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'home.dart' show figureLines;
import 'store.dart';
import 'words.dart';
import 'setup_editor.dart';

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class BillsTab extends StatefulWidget {
  const BillsTab(this.s, {super.key});
  final Snapshot s;
  @override
  State<BillsTab> createState() => _BillsTabState();
}

class _BillsTabState extends State<BillsTab> {
  int _view = 0;

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Plan the next payment',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Manage bills and EMIs',
                icon: const Icon(Icons.tune),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SetupScreen()),
                ),
              ),
            ],
          ),
        ),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Card bills')),
            ButtonSegment(value: 1, label: Text('Monthly & EMIs')),
            ButtonSegment(value: 2, label: Text('Yearly')),
          ],
          selected: {_view},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _view = v.first),
        ),
        const SizedBox(height: 8),
        ...switch (_view) {
          0 => cardBills(s),
          1 => monthly(s),
          _ => yearly(s),
        },
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _showPlan(context, s),
          child: const Text('Next month'),
        ),
      ],
    );
  }
}

/// One card per card account: the bill to pay first, then what isn't billed yet.
List<Widget> cardBills(Snapshot s) {
  final cards = s.f.accounts.where((a) => a.kind == AccountKind.card).toList();
  if (cards.isEmpty) return [const ListTile(title: Text('No cards set up'))];
  return [
    for (final a in cards)
      () {
        final st = s.d.states[a.id]!;
        final bills =
            s.d.occs.values
                .where(
                  (o) =>
                      o.kind == OccurrenceKind.cardBill &&
                      o.accountId == a.id &&
                      !o.superseded,
                )
                .where((o) => (o.statementDate ?? '').compareTo(s.today) <= 0)
                .toList()
              ..sort((x, y) => y.dueDate.compareTo(x.dueDate));
        final bill =
            bills.where((o) => !o.settled).lastOrNull ?? bills.firstOrNull;
        return Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                ListTile(
                  title: Text(a.name),
                  subtitle: Text(
                    bill == null
                        ? 'No bill yet'
                        : [
                            billStatus(bill, s.today) == 'Due'
                                ? 'Due ${day(bill.dueDate)}'
                                : '${billStatus(bill, s.today)} · due ${day(bill.dueDate)}',
                            if (bill.payFrom != null)
                              'From ${accountName(s.f, bill.payFrom)}',
                            if (bill.minDue != null && !bill.settled)
                              'Minimum ${money(bill.minDue! - bill.paid)}',
                          ].join('\n'),
                  ),
                  isThreeLine: bill != null && bill.payFrom != null,
                  trailing: bill == null
                      ? null
                      : Text(money(bill.remaining), style: _tabular),
                ),
                ListTile(
                  dense: true,
                  title: const Text('Not billed yet'),
                  subtitle: st.deferredPrincipal > 0
                      ? Text('EMI still to come ${money(st.deferredPrincipal)}')
                      : null,
                  trailing: Text(money(st.unbilled), style: _tabular),
                ),
                if (st.cardCredit > 0)
                  ListTile(
                    dense: true,
                    title: const Text('Credit on card'),
                    trailing: Text(money(st.cardCredit)),
                  ),
              ],
            ),
          ),
        );
      }(),
  ];
}

Widget _due(Snapshot s, Occ o) => Card(
  child: ListTile(
    title: Text(dueLabel(s.f, o)),
    subtitle: Text(
      [
        '${o.estimated ? 'Estimate · ' : ''}${o.paid > 0 ? 'Part paid · ' : ''}due ${day(o.dueDate)}',
        if (o.payFrom != null) 'From ${accountName(s.f, o.payFrom)}',
      ].join(' · '),
    ),
    trailing: Text(money(o.remaining), style: _tabular),
  ),
);

List<Widget> monthly(Snapshot s) {
  final yearlyIds = {
    for (final r in s.f.recurring.where((r) => r.frequency == Frequency.yearly))
      r.id,
  };
  final dues =
      s.d.occs.values
          .where(
            (o) =>
                !o.settled &&
                o.kind != OccurrenceKind.cardBill &&
                o.kind != OccurrenceKind.notice &&
                !yearlyIds.contains(o.recurringId),
          )
          .toList()
        ..sort((a, b) => a.dueDate.compareTo(b.dueDate));
  return dues.isEmpty
      ? [const ListTile(title: Text('Nothing due'))]
      : [for (final o in dues) _due(s, o)];
}

/// Yearly bills: target, renewal date, money saved for it and what is still to save.
List<Widget> yearly(Snapshot s) {
  final items = s.f.recurring
      .where((r) => r.frequency == Frequency.yearly)
      .toList();
  if (items.isEmpty) {
    return [const ListTile(title: Text('No yearly bills set up'))];
  }
  return [
    for (final r in items)
      () {
        final next =
            (s.d.occs.values
                    .where((o) => o.recurringId == r.id && !o.settled)
                    .toList()
                  ..sort((a, b) => a.dueDate.compareTo(b.dueDate)))
                .firstOrNull;
        final saved = reserveFunded(s.f, s.d, r, s.today);
        final target = next?.remaining ?? r.amountPaise;
        return ListTile(
          title: Text(r.name),
          subtitle: Text(
            [
              'Due ${day(next?.dueDate ?? r.nextDue)}',
              if (r.setAside) 'Saved for yearly bills ${money(saved)}',
              if (r.setAside && target > saved)
                'Still to save ${money(target - saved)}',
            ].join(' · '),
          ),
          trailing: Text(money(target), style: _tabular),
        );
      }(),
  ];
}

void _showPlan(BuildContext context, Snapshot s) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.7,
    builder: (context, scroll) => ListView(
      controller: scroll,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        Text(
          '  Forecast: ${day(s.n.horizon.nextStart)} to ${day(s.n.horizon.nextEnd)}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text('  Expected salary is not money you have yet.'),
        figureLines(
          s.n.plan.lines,
          total: s.n.plan.amount < 0 ? 'Funding gap' : 'Left over',
        ),
      ],
    ),
  ),
);
