/// Read-only explanations of the engine's figures, with links back to their facts.
library;

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'expenses.dart' show openReview;
import 'setup_editor.dart';
import 'source_messages.dart';
import 'store.dart';
import 'transactions.dart' show TransactionsScreen, TxnScreen;
import 'words.dart';

String _label(String text) =>
    text.replaceAllMapped(RegExp(r'\d{4}-\d{2}-\d{2}'), (m) => day(m[0]!));

class CalculationScreen extends StatefulWidget {
  const CalculationScreen(this.snapshot, {super.key, this.stage});
  final Snapshot snapshot;
  final String? stage;
  @override
  State<CalculationScreen> createState() => _CalculationScreenState();
}

class _CalculationScreenState extends State<CalculationScreen> {
  final _stages = {
    for (final name in ['usable', 'free', 'safe', 'daily']) name: GlobalKey(),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _stages[widget.stage]?.currentContext;
      if (mounted && context != null) {
        Scrollable.ensureVisible(context, alignment: 0.05);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.snapshot;
    final n = s.n;
    final colors = Theme.of(context).colorScheme;
    final deductions = n.safe.lines
        .skip(1)
        .where((l) => l.amount < 0)
        .isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('How your money adds up')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: colors.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Spendable until ${day(n.horizon.end)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      moneyExact(n.safe.amount),
                      style: Theme.of(context).textTheme.headlineLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${confidenceWord(n.confidence)} · worked out ${when(s.asOf, s.today)}',
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Follow the three steps below. Tap a line to check its source. Exact amounts are shown here; Home rounds to rupees.',
                    ),
                  ],
                ),
              ),
            ),
            _step(
              context,
              s,
              'usable',
              '1',
              'Usable cash',
              'Available money in your accounts, after each minimum you want to keep.',
              n.usable,
            ),
            _step(
              context,
              s,
              'free',
              '2',
              'Free right now',
              'Start with usable cash. Deduct all unpaid card spending and money you chose to return now.',
              n.free,
            ),
            _step(
              context,
              s,
              'safe',
              '3',
              'Spendable until ${day(n.horizon.end)}',
              'Start with free right now. Deduct bills and repayments due by ${day(n.horizon.end)}, plus money reserved for future bills.',
              n.safe,
            ),
            if (!deductions)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'No additional bills or reserves are deducted before this date.',
                ),
              ),
            if (n.perDay != null)
              Card(
                key: _stages['daily'],
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your daily guide',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${moneyExact(n.safe.amount)} ÷ ${n.daysToSalary} days = ${moneyExact(n.perDay!)} a day',
                      ),
                      const Text(
                        'Rounded down to paise. Future salary is not included in today’s spendable money.',
                      ),
                    ],
                  ),
                ),
              ),
            if (n.reasons.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        n.confidence == Confidence.incomplete
                            ? 'What is still missing'
                            : 'Why this is an estimate',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      for (final reason in n.reasons.toSet())
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(_label(reason)),
                        ),
                      TextButton(
                        onPressed: () => openReview(context),
                        child: const Text('Check items to review'),
                      ),
                    ],
                  ),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'If people pay you back',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Text('Not counted above until the money arrives'),
                    for (final line in n.collections.lines.skip(1))
                      _line(context, s, line),
                    _AmountRow(
                      'Spendable after those collections',
                      moneyExact(n.collections.amount),
                    ),
                  ],
                ),
              ),
            ),
            if (s.f.accounts.any(
              (a) => a.kind == AccountKind.od && s.d.states[a.id]!.debt > 0,
            ))
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Borrowed from overdrafts, not subtracted above',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Text(
                        'You pay these back on your own schedule. Interest due before salary is deducted in step 3.',
                      ),
                      for (final a in s.f.accounts.where(
                        (a) =>
                            a.kind == AccountKind.od &&
                            s.d.states[a.id]!.debt > 0,
                      ))
                        _line(
                          context,
                          s,
                          Line(a.name, s.d.states[a.id]!.debt, [
                            'account:${a.id}',
                          ]),
                        ),
                      _AmountRow(
                        Numbers.ownMinusOweLabel,
                        moneyExact(n.ownMinusOwe.amount),
                      ),
                    ],
                  ),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Prediction: ${day(n.horizon.nextStart)} to ${day(n.horizon.nextEnd)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Text(
                      'Expected income and future commitments only. This does not change a balance or today’s spendable money.',
                    ),
                    for (final line in n.plan.lines) _line(context, s, line),
                    const Divider(),
                    _AmountRow(
                      n.plan.amount < 0
                          ? 'Predicted funding gap'
                          : 'Predicted left over',
                      moneyExact(n.plan.amount),
                      bold: true,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _step(
    BuildContext context,
    Snapshot s,
    String key,
    String number,
    String title,
    String explanation,
    Figure figure,
  ) => Card(
    key: _stages[key],
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$number. $title',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(explanation),
          const SizedBox(height: 12),
          for (final line in figure.lines) _line(context, s, line),
          const Divider(),
          _AmountRow('= $title', moneyExact(figure.amount), bold: true),
        ],
      ),
    ),
  );

  Widget _line(BuildContext context, Snapshot s, Line line) {
    final a = _account(s, line);
    final st = a == null ? null : s.d.states[a.id];
    final note = a?.kind == AccountKind.savings && st?.available != null
        ? '${moneyExact(st!.available!)} in the account − ${moneyExact(a!.minReservePaise)} minimum to keep'
        : a?.kind == AccountKind.card
        ? 'Billed ${moneyExact(st!.billedUnpaid)} + not billed yet ${moneyExact(st.unbilled)}'
        : null;
    return InkWell(
      key: ValueKey('calculation-line:${line.label}'),
      onTap: line.sources.isEmpty ? null : () => _openSource(context, s, line),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _AmountRow(
              _label(line.label),
              line.label.contains('(balance unknown)')
                  ? 'Not known'
                  : moneyExact(line.amount),
              linked: line.sources.isNotEmpty,
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(note, style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow(
    this.label,
    this.amount, {
    this.bold = false,
    this.linked = false,
  });
  final String label, amount;
  final bool bold, linked;
  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final number = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(amount, style: style)),
        if (linked)
          const Padding(
            padding: EdgeInsets.only(left: 6),
            child: Icon(Icons.chevron_right, size: 18),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (MediaQuery.textScalerOf(context).scale(1) > 1.4) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: style),
              number,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: Text(label, style: style)),
            const SizedBox(width: 12),
            Flexible(child: number),
          ],
        );
      },
    );
  }
}

AccountData? _account(Snapshot s, Line line) {
  for (final key in line.sources) {
    if (key.startsWith('account:')) {
      return s.f.account(int.tryParse(key.substring(8)));
    }
  }
  return null;
}

void _openSource(BuildContext context, Snapshot s, Line line) {
  final account = _account(s, line);
  final due = line.sources
      .map((key) => s.d.occs[key])
      .whereType<Occ>()
      .firstOrNull;
  final reserveKey = line.sources
      .where((key) => key.startsWith('reserve:'))
      .firstOrNull;
  final reserveId = reserveKey == null
      ? null
      : int.tryParse(reserveKey.substring(8));
  final reserve = s.f.recurring.where((r) => r.id == reserveId).firstOrNull;
  final loanKey = line.sources
      .where((key) => key.startsWith('udhaar:'))
      .firstOrNull;
  final loanId = loanKey == null ? null : int.tryParse(loanKey.substring(7));
  final loan = s.f.udhaar.where((u) => u.id == loanId).firstOrNull;
  final shareKey = line.sources
      .where((key) => key.startsWith('share:'))
      .firstOrNull;
  final shareId = shareKey == null ? null : int.tryParse(shareKey.substring(6));
  final share = s.f.shares.where((sh) => sh.id == shareId).firstOrNull;
  final incomeKey = line.sources
      .where((key) => key.startsWith('income:'))
      .firstOrNull;
  final incomeId = incomeKey == null
      ? null
      : int.tryParse(incomeKey.substring(7));
  final income = s.f.income.where((i) => i.id == incomeId).firstOrNull;
  final payments = s.d.allocs.where(
    (a) =>
        (due != null && a.occKey == due.key) ||
        (loan != null && a.udhaarId == loan.id) ||
        (share != null && a.shareId == share.id),
  );
  final txnKeys = {
    for (final p in payments) p.txnKey,
    if (share != null) share.txnKey,
  };
  final sources = [...line.sources, ...txnKeys];
  final messages = reviewMessages(
    s,
    Review('calculation', ReviewKind.lowConfidence, {'sources': sources}),
  );
  String? table = income != null
      ? 'income_source'
      : reserve != null
      ? 'reserve_entry'
      : due?.emiId != null
      ? 'emi'
      : due?.recurringId != null
      ? 'recurring_item'
      : loan != null
      ? 'udhaar'
      : null;
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Text(
            _label(line.label),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          _AmountRow(
            'Amount in the calculation',
            moneyExact(line.amount),
            bold: true,
          ),
          if (account != null) ...[
            const SizedBox(height: 12),
            Text(accountStatus(s, account)),
            Text(
              'These are the saved balances and counted movements as of ${when(s.asOf, s.today)}.',
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('View account and transactions'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => TransactionsScreen(account: account.id),
                ),
              ),
            ),
          ],
          if (due != null) ...[
            const SizedBox(height: 12),
            _AmountRow('Scheduled amount', moneyExact(due.amount)),
            _AmountRow('Already paid', moneyExact(due.paid)),
            _AmountRow('Still unpaid', moneyExact(due.remaining)),
            Text(
              'Due ${day(due.dueDate)}${due.estimated ? ' · estimated' : ''}',
            ),
            if (due.recurringId != null &&
                s.f.recurring.any((r) => r.id == due.recurringId && r.setAside))
              const Text(
                'Saved money for this bill is deducted separately in step 3, so it is not deducted twice.',
              ),
          ],
          if (reserve != null) ...[
            const SizedBox(height: 12),
            _AmountRow(
              'Saved so far',
              moneyExact(reserveFunded(s.f, s.d, reserve, s.today)),
            ),
            const Text(
              'This amount is earmarked for a future bill, so it is kept out of spendable money.',
            ),
            for (final entry in s.f.reserves.where(
              (e) =>
                  e.recurringItemId == reserve.id &&
                  e.effectiveOn.compareTo(s.today) <= 0,
            ))
              _AmountRow(
                '${day(entry.effectiveOn)} · ${entry.kind == ReserveEntryKind.release ? 'Released' : 'Saved'}',
                moneyExact(entry.amountPaise),
              ),
          ],
          if (loan != null) ...[
            _AmountRow('Original amount', moneyExact(loan.amountPaise)),
            _AmountRow(
              'Still to settle',
              moneyExact(udhaarRemaining(s.d, loan)),
            ),
          ],
          if (income != null) ...[
            const SizedBox(height: 12),
            _AmountRow(
              'Estimated monthly amount',
              moneyExact(income.amountPaise!),
            ),
            Text('Expected into ${accountName(s.f, income.accountId)}'),
            const Text(
              'This is a saved income schedule, not a transaction. Only actual receipts change account balances.',
            ),
          ],
          for (final key in txnKeys)
            if (s.d.txns[key] case final txn?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(txn.merchant ?? 'Related payment'),
                subtitle: Text('${day(txn.date)} · ${moneyExact(txn.amount)}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => TxnScreen(key)),
                ),
              ),
          SourceMessages(
            messages,
            empty: 'This comes from your saved setup or confirmed balance; no received SMS is linked to this line.',
          ),
          if (table != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.tune),
              label: const Text('View saved setup'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SetupListScreen(
                    setupSections.firstWhere(
                      (section) => section.table == table,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
