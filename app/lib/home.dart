/// Tabs (Home · Expenses · Bills · People) and Home: the spendable figure, what needs attention
/// and the next bill (docs/features.md §2). Home can show the numbers saved after the last rebuild
/// (HomeView) while new ones are worked out; the other tabs wait for them.
library;

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'accounts.dart';
import 'bills.dart';
import 'expenses.dart';
import 'home_view.dart';
import 'model.dart';
import 'people.dart';
import 'store.dart';
import 'transactions.dart';
import 'words.dart';
import 'design.dart';
import 'calculations.dart';
import 'onboarding.dart';
import 'setup_editor.dart';
import 'reconciliation.dart';
import 'csv_export.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => ShellState();
}

class ShellState extends State<Shell> {
  int tab = 0;
  void go(int i) => setState(() => tab = i);

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final s = m.snap;
    final v = m.home!;
    return Scaffold(
      appBar: AppBar(
        title: Text(const ['Your money', 'Expenses', 'Bills', 'People'][tab]),
        actions: [
          if (m.busy)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          IconButton(
            tooltip: 'All transactions',
            icon: const Icon(Icons.list_alt),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TransactionsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Accounts and settings',
            icon: const Icon(Icons.account_balance_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AccountsScreen()),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: RefreshIndicator(
            onRefresh: m.refresh,
            child: switch ((tab, s)) {
              (0, _) => HomeTab(v, s, onTab: go),
              (_, null) => const _Waiting(),
              (1, final s?) => ExpensesTab(s),
              (2, final s?) => BillsTab(s),
              (_, final s?) => PeopleTab(s),
            },
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: go,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: v.questions > 0,
              label: Text('${v.questions}'),
              child: const Icon(Icons.receipt_long_outlined),
            ),
            label: 'Expenses',
          ),
          const NavigationDestination(
            icon: Icon(Icons.event_note_outlined),
            label: 'Bills',
          ),
          const NavigationDestination(
            icon: Icon(Icons.people_outline),
            label: 'People',
          ),
        ],
      ),
    );
  }
}

/// Another tab before the first numbers of this start are worked out.
class _Waiting extends StatelessWidget {
  const _Waiting();
  @override
  Widget build(BuildContext context) => ListView(
    children: const [
      SizedBox(height: 120),
      Center(child: CircularProgressIndicator()),
      SizedBox(height: 16),
      Text('Working out your numbers…', textAlign: TextAlign.center),
    ],
  );
}

class HomeTab extends StatelessWidget {
  const HomeTab(this.v, this.s, {super.key, required this.onTab});
  final HomeView v;

  /// Null while [v] is the saved Home from the last start.
  final Snapshot? s;
  final void Function(int) onTab;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final backupAge = v.backupAge(DateTime.now());
    final safe = v.safe;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _ReadStatus(v, fresh: s != null),
        if (v.setUp && !v.setupPending && (backupAge == null || backupAge > 7))
          _Banner(
            backupAge == null
                ? 'No backup yet'
                : 'Last backup $backupAge days ago',
            action: 'Back up now',
            onTap: () => backupFlow(context),
          ),
        if (v.setupPending)
          _Banner(
            'Setup is paused. Add your salary, EMIs and yearly bills so Spendable counts them.',
            action: 'Continue setup',
            onTap: s == null ? () {} : () => openGuidedSetup(context),
          ),
        if (!v.setUp && !v.setupPending)
          _Banner(
            'Add your accounts and their starting balances to see what you can spend.',
            action: 'Set up accounts',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AccountsScreen()),
            ),
          ),
        if (v.missing.isNotEmpty) _Missing(v, s),
        const SizedBox(height: 8),
        // No accounts yet, or a figure missing: no figure at all, never one that looks real.
        if (safe != null)
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: safe < 0
                    ? const [Color(0xFF782F30), Color(0xFF512C32)]
                    : const [Color(0xFF165A47), Color(0xFF123D36)],
              ),
            ),
            padding: const EdgeInsets.all(24),
            child: Theme(
              data: t.copyWith(
                textTheme: t.textTheme.apply(
                  bodyColor: Colors.white,
                  displayColor: Colors.white,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        v.title,
                        style: const TextStyle(
                          color: Color(0xFFD8E9E2),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: v.confidence == Confidence.complete
                              ? const Color(0xFFD5EDD8)
                              : const Color(0xFFFFE0A3),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          confidenceWord(v.confidence),
                          style: const TextStyle(
                            color: Color(0xFF263D32),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  InkWell(
                    key: const ValueKey('explain-spendable'),
                    onTap: s == null
                        ? null
                        : () => showCalculation(context, s!),
                    child: Text(
                      money(safe),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 38,
                        letterSpacing: -1,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (safe < 0 || v.perDay != null)
                    InkWell(
                      key: const ValueKey('explain-daily'),
                      onTap: s == null
                          ? null
                          : () => showCalculation(context, s!, stage: 'daily'),
                      child: Text(
                        safe < 0
                            ? 'Funding needed before your next salary'
                            : 'About ${money(v.perDay!)} a day for ${v.days} days',
                        style: const TextStyle(color: Color(0xFFD8E9E2)),
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: s == null
                        ? null
                        : () => showCalculation(context, s!),
                    icon: const Icon(Icons.arrow_forward, size: 18),
                    label: const Text('How is this worked out?'),
                  ),
                ],
              ),
            ),
          ),
        if (s != null && safe != null) ...[
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final wide =
                  box.maxWidth >= 320 &&
                  MediaQuery.textScalerOf(context).scale(1) < 1.5;
              final width = wide ? (box.maxWidth - 12) / 2 : box.maxWidth;
              return Wrap(
                spacing: 12,
                children: [
                  SizedBox(
                    width: width,
                    child: MoneyMetric(
                      'Usable cash',
                      money(s!.n.usable.amount),
                      key: const ValueKey('explain-usable'),
                      onTap: () =>
                          showCalculation(context, s!, stage: 'usable'),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: MoneyMetric(
                      'Free right now',
                      money(s!.n.free.amount),
                      key: const ValueKey('explain-free'),
                      icon: Icons.account_balance_outlined,
                      onTap: () => showCalculation(context, s!, stage: 'free'),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: s == null ? null : () => _showManageActions(context),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            child: const Row(
              children: [
                Icon(Icons.tune),
                SizedBox(width: 12),
                Text('Manage & export'),
                Spacer(),
                Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
        if (v.attention.isNotEmpty || v.questions > 0) ...[
          const _Heading('Needs attention'),
          for (final a in v.attention.take(4))
            ListTile(
              dense: true,
              leading: const Icon(Icons.error_outline),
              title: Text(a),
            ),
          if (v.questions > 0)
            ListTile(
              dense: true,
              leading: const Icon(Icons.help_outline),
              title: Text(
                '${v.questions} ${v.questions == 1 ? 'item' : 'items'} to review',
              ),
              trailing: const Text('Review'),
              onTap: s == null ? null : () => openReview(context),
            ),
        ],
        if (v.nextTitle case final next?) ...[
          _Heading('Next bill', action: 'All bills', onTap: () => onTab(2)),
          ListTile(
            title: Text(next),
            subtitle: v.nextFrom == null ? null : Text(v.nextFrom!),
            trailing: Text(
              money(v.nextAmount!),
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

void _showManageActions(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheetContext).height * .85,
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Manage your money',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              _ManageAction(
                icon: Icons.tune,
                title: 'Set up & edit',
                subtitle: 'Bills, EMIs, reserves and other details',
                onTap: () => _openManageAction(
                  sheetContext,
                  context,
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SetupScreen()),
                  ),
                ),
              ),
              _ManageAction(
                icon: Icons.payments_outlined,
                title: 'Expected income',
                subtitle: 'Forecasts only; does not change today’s balance',
                onTap: () => _openManageAction(
                  sheetContext,
                  context,
                  () => openIncome(context),
                ),
              ),
              _ManageAction(
                icon: Icons.fact_check_outlined,
                title: 'Reconcile balances',
                subtitle: 'Compare your records with account balances',
                onTap: () => _openManageAction(
                  sheetContext,
                  context,
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ReconciliationScreen(),
                    ),
                  ),
                ),
              ),
              _ManageAction(
                icon: Icons.download_outlined,
                title: 'Export transactions (CSV)',
                subtitle: 'Save a filtered file to your device',
                onTap: () => _openManageAction(
                  sheetContext,
                  context,
                  () => exportCsv(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void _openManageAction(
  BuildContext sheetContext,
  BuildContext pageContext,
  VoidCallback open,
) {
  Navigator.pop(sheetContext);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (pageContext.mounted) open();
  });
}

class _ManageAction extends StatelessWidget {
  const _ManageAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    onTap: onTap,
  );
}

/// "SMS read 10:42 · Check balances" (FR-UX: import freshness and verification stay separate).
/// Before this start's numbers are in: "Numbers from 10:42 · updating…".
class _ReadStatus extends StatelessWidget {
  const _ReadStatus(this.v, {required this.fresh});
  final HomeView v;
  final bool fresh;
  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final style = Theme.of(context).textTheme.bodySmall;
    final today = kolkataDate(DateTime.now());
    final read = v.inboxReadAt == null ? null : when(v.inboxReadAt!, today);
    final last = read == null ? null : 'last read $read';
    final (text, action, onTap) = !fresh
        ? m.error != null
              ? (
                  '${m.error} · numbers from ${when(v.asOf, today)}',
                  'Try again',
                  () => m.refresh(),
                )
              : ('Numbers from ${when(v.asOf, today)} · updating…', null, null)
        : !m.smsAllowed
        ? (
            'SMS reading is off${last == null ? '' : ' · $last'}',
            'Turn on',
            () => turnOnSms(context),
          )
        : v.readError != null
        ? (
            "Couldn't read SMS${last == null ? '' : ' · $last'}",
            'Read again',
            () => m.refresh(),
          )
        : (read == null ? 'SMS not read yet' : 'SMS read $read', null, null);
    return Row(
      children: [
        Expanded(child: Text(text, style: style)),
        if (action != null) TextButton(onPressed: onTap, child: Text(action)),
      ],
    );
  }
}

/// What Spendable still needs (ADR 0004): each account's missing figure, with a way to add it.
/// A savings account can be left out instead; a card can't, since its debt would go uncounted.
class _Missing extends StatelessWidget {
  const _Missing(this.v, this.s);
  final HomeView v;

  /// Null while [v] is the saved Home from the last start.
  final Snapshot? s;

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final n = v.missing.length;
    return Card(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              n == 1
                  ? 'To see Spendable, add one more figure'
                  : 'To see Spendable, add $n more figures',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final x in v.missing) ...[
              const SizedBox(height: 8),
              Text(
                x.kind == AccountKind.card
                    ? '${x.name}: what you owe now'
                    : '${x.name}: balance now',
              ),
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (x.kind != AccountKind.card)
                    TextButton(
                      onPressed: s == null || m.busy
                          ? null
                          : () async {
                              if (!await m.change(leftOutJob(x.id, true)) &&
                                  context.mounted) {
                                tell(context, m.error!);
                              }
                            },
                      child: const Text('Leave it out'),
                    ),
                  TextButton(
                    onPressed: switch (s?.f.account(x.id)) {
                      final a? when !m.busy => () => fixBalance(context, s!, a),
                      _ => null,
                    },
                    child: Text(
                      x.kind == AccountKind.card
                          ? 'Add what I owe'
                          : 'Add balance',
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner(this.text, {required this.action, required this.onTap});
  final String text, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onTap, child: Text(action)),
          ),
        ],
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.action, this.onTap});
  final String text;
  final String? action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text.toUpperCase(),
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        if (action != null) TextButton(onPressed: onTap, child: Text(action!)),
      ],
    ),
  );
}

/// Engine labels carry ISO dates; the screen shows '18 Oct'.
String plainLabel(String label) =>
    label.replaceAllMapped(RegExp(r'\d{4}-\d{2}-\d{2}'), (m) => day(m[0]!));

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
const _bold = TextStyle(
  fontWeight: FontWeight.w600,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Each line once, then the total they add up to.
Widget figureLines(
  Iterable<Line> lines, {
  String? total,
  int? amount,
  String? Function(Line)? note,
}) => Column(
  children: [
    for (final l in lines)
      ListTile(
        dense: true,
        title: Text(plainLabel(l.label)),
        subtitle: switch (note?.call(l)) {
          final n? => Text(n),
          null => null,
        },
        trailing: Text(money(l.amount), style: _tabular),
      ),
    if (total != null)
      ListTile(
        title: Text(total, style: _bold),
        trailing: Text(
          money(amount ?? lines.fold(0, (t, l) => t + l.amount)),
          style: _bold,
        ),
      ),
  ],
);

void showCalculation(BuildContext context, Snapshot s, {String? stage}) =>
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CalculationScreen(s, stage: stage)),
    );
