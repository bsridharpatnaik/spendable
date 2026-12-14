/// Transactions (roadmap M3–M5): what was counted on each account and where it came from, hand
/// entries, "Same as …" for a payment counted twice, and fixing a balance. SMS transactions are
/// never edited (decided 2026-10-16): the engine owns every number shown here.
library;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'accounts.dart' show bankKindJob, editMinimum, leftOutJob;
import 'expenses.dart' show answerJob, undoJob;
import 'model.dart';
import 'store.dart';
import 'words.dart';
import 'csv_export.dart';
import 'design.dart' show SheetForm;
import 'reconciliation.dart' show reconcileJob;
import 'setup_editor.dart';

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

// ---------------------------------------------------------------- jobs (top-level: they carry only their arguments)

/// Adds a hand entry, or changes hand entry [id] (the old version goes to history).
Job saveEntryJob(int? id, ManualEntryCompanion entry) => (db, now) async {
  if (id == null) {
    await addConfig(db, db.manualEntry, entry.copyWith(createdAt: Value(now)));
  } else {
    await editConfig(db, db.manualEntry, id, entry, now);
  }
};

Job deleteEntryJob(int id) =>
    (db, now) => deleteConfig(db, db.manualEntry, id, now);

Job restoreEntryJob(int id) =>
    (db, now) => editConfig(
      db,
      db.manualEntry,
      id,
      const ManualEntryCompanion(deletedAt: Value(null)),
      now,
    );

Job sameJob(String a, String b) => (db, now) async {
  await markSame(db, a, b, now);
};

Job fixJob(int account, Map<BalanceBasis, int> amounts) =>
    (db, now) => correctBalance(db, account, amounts, now);

Job removeFixJob(int account, DateTime at) =>
    (db, now) => removeCorrection(db, account, at, now);

// ---------------------------------------------------------------- list (M3)

/// Every movement on [account] (or on all accounts), newest first, with where it came from.
class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key, this.account});
  final int? account;

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final s = m.snap;
    if (s == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final a = s.f.account(account);
    final entries = ledgerEntries(s.f, s.d, account: a?.id);
    final header = a == null ? 0 : 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(a?.name ?? 'All transactions'),
        actions: [
          IconButton(
            tooltip: 'Export CSV',
            icon: const Icon(Icons.download_outlined),
            onPressed: m.busy ? null : () => exportCsv(context, account: a?.id),
          ),
        ],
      ),
      floatingActionButton: s.setUp
          ? FloatingActionButton.extended(
              onPressed: m.busy
                  ? null
                  : () => editEntry(context, account: a?.id),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            )
          : null,
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
        itemCount: header + (entries.isEmpty ? 1 : entries.length),
        itemBuilder: (context, i) {
          if (i < header) return _Header(s, a!);
          if (entries.isEmpty) {
            return const ListTile(title: Text('Nothing counted yet'));
          }
          return _EntryTile(s, entries[i - header], account: a);
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.s, this.a);
  final Snapshot s;
  final AccountData a;

  @override
  Widget build(BuildContext context) {
    final st = s.d.states[a.id]!;
    final busy = Model.of(context).busy;
    final leftOut = leftOutAccounts(s.f).contains(a.id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: Text(
                balanceWords(s, a),
                style: Theme.of(context).textTheme.headlineSmall!
                    .merge(_tabular),
              ),
              subtitle: Text(
                [
                  if (a.kind == AccountKind.card)
                    'Billed, not paid yet ${money(st.billedUnpaid)} · not billed yet ${money(st.unbilled)}',
                  if (a.kind == AccountKind.od &&
                      st.balance != null &&
                      st.limit != null)
                    '${money(st.debt)} used of ${money(st.limit!)} · ${money(st.leftToDraw!)} left to draw',
                  accountStatus(s, a),
                ].join('\n'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Fix balance'),
                    onPressed: busy ? null : () => fixBalance(context, s, a),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.tune),
                    label: const Text('Edit account'),
                    onPressed: busy
                        ? null
                        : () => openSetupEditor(
                            context,
                            setupSections.first,
                            row: a,
                          ),
                  ),
                  if (a.kind == AccountKind.savings)
                    OutlinedButton(
                      onPressed: busy ? null : () => editMinimum(context, a),
                      child: const Text('Minimum to keep'),
                    ),
                  if (a.kind == AccountKind.savings)
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => _run(
                              context,
                              leftOutJob(a.id, !leftOut),
                              leftOut
                                  ? 'Counted in Spendable'
                                  : 'Left out of Spendable',
                            ),
                      child: Text(
                        leftOut
                            ? 'Count in Spendable'
                            : 'Leave out of Spendable',
                      ),
                    ),
                  if (a.kind == AccountKind.savings || a.kind == AccountKind.od)
                    OutlinedButton(
                      onPressed: busy ? null : () => _switchKind(context, a),
                      child: Text(
                        a.kind == AccountKind.savings
                            ? 'This is an overdraft'
                            : 'This is a savings account',
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile(this.s, this.e, {this.account});
  final Snapshot s;
  final LedgerEntry e;
  final AccountData? account;

  @override
  Widget build(BuildContext context) {
    final t = e.txn;
    if (t == null) {
      final u = e.anchors.first;
      final fix = u.kind == AnchorKind.correction;
      return ListTile(
        leading: const Icon(Icons.flag_outlined),
        title: Text(fix ? 'Balance you set' : 'Starting balance'),
        subtitle: Text(
          '${when(e.at, s.today)} · ${fix
              ? 'tap to take it back'
              : u.provenance == Provenance.bankVerified
              ? 'from your bank SMS'
              : 'entered by you'}',
        ),
        trailing: Text(
          anchorWords(
            account!.kind,
            e.amount,
            left:
                account!.kind == AccountKind.od &&
                u.basis == BalanceBasis.available,
          ),
          style: _tabular,
        ),
        onTap: fix ? () => _removeFix(context, account!, e.at) : null,
      );
    }
    final title = t.merchant ?? kindWord(t.kind, inflow: inflow(t));
    final category = categoryWord(t);
    return ListTile(
      title: Text(title),
      subtitle: Text(
        [
          txnSource(s.d, t),
          if (category != title) category,
          if (account == null) accountsWords(s.f, t),
          if (!e.counted) 'before the balance you confirmed: not counted',
        ].join(' · '),
      ),
      trailing: Text(money(e.amount), style: _tabular),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TxnScreen(t.key)),
      ),
    );
  }
}

// ---------------------------------------------------------------- one transaction and its source

/// A movement, the SMS or hand entry behind it, and what the user can do with it.
class TxnScreen extends StatelessWidget {
  const TxnScreen(this.txnKey, {super.key});
  final String txnKey;

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final s = m.snap!;
    final t = s.d.txns[txnKey];
    if (t == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'This is now counted together with another transaction, or was deleted.',
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    final sms = smsOf(s.d, t);
    final entry = s.f.manual
        .where((x) => 'manual:${x.id}' == t.key)
        .firstOrNull;
    final repeats = [
      for (final MapEntry(:key, :value) in s.d.sameAs.entries)
        if (value == t.key) key,
    ];
    final candidates = sameCandidates(s.d, t);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 4),
      child: Text(text.toUpperCase(), style: theme.textTheme.labelMedium),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(t.merchant ?? kindWord(t.kind, inflow: inflow(t))),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            money(t.amount),
            style: theme.textTheme.headlineMedium!.merge(_tabular),
          ),
          Text('${day(t.date)} · ${categoryWord(t)}'),
          for (final p in t.postings)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(accountName(s.f, p.accountId)),
              trailing: Text(money(p.amount), style: _tabular),
            ),
          heading('Where it came from'),
          if (entry != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Added by you'),
              subtitle: Text(
                'Entered on ${day(kolkataDate(entry.createdAt))}${entry.note == null ? '' : ' · ${entry.note}'}',
              ),
            ),
          for (final e in sms)
            Card(
              child: ListTile(
                title: Text(
                  'SMS from ${e.institution?.name ?? 'your bank'} · ${when(e.receivedAt, s.today)}',
                ),
                subtitle: Text(e.body),
              ),
            ),
          if (entry == null && sms.isEmpty) Text(txnSource(s.d, t)),
          for (final r in repeats)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                entry != null
                    ? 'You said this SMS is your entry'
                    : 'You said these SMS are one payment',
              ),
              trailing: TextButton(
                onPressed: m.busy
                    ? null
                    : () => _run(
                        context,
                        undoJob(sameKey(r)),
                        'Counted separately',
                      ),
                child: const Text('Count separately'),
              ),
            ),
          if (entry != null && sms.isNotEmpty && repeats.isEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('The SMS was matched to your entry by itself'),
              trailing: TextButton(
                onPressed: m.busy
                    ? null
                    : () => _run(
                        context,
                        answerJob('${t.key}:sms', 'none'),
                        'Counted separately',
                        undo: undoJob('${t.key}:sms'),
                      ),
                child: const Text('Not the same'),
              ),
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // An SMS confirmed it: the bank's figure stands, so only deleting is offered.
              if (entry != null && sms.isEmpty)
                FilledButton.tonal(
                  onPressed: m.busy
                      ? null
                      : () => editEntry(context, entry: entry),
                  child: const Text('Edit'),
                ),
              if (entry != null)
                OutlinedButton(
                  onPressed: m.busy ? null : () => _delete(context, entry),
                  child: const Text('Delete'),
                ),
              if (candidates.isNotEmpty)
                OutlinedButton(
                  onPressed: m.busy
                      ? null
                      : () => _same(context, s, t, candidates),
                  child: const Text('Same as…'),
                ),
            ],
          ),
          if (entry == null && sms.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                "Bank SMS can't be changed. If the balance is wrong, use Fix balance on the account.",
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

/// Runs [job]; says [said] with an Undo that runs [undo].
Future<bool> _run(
  BuildContext context,
  Job job,
  String said, {
  Job? undo,
}) async {
  final m = Model.of(context);
  final ok = await m.change(job);
  if (context.mounted) {
    tell(
      context,
      ok ? said : m.error!,
      undo: ok && undo != null ? () => m.change(undo) : null,
    );
  }
  return ok;
}

/// "Same as …": pick the transaction this one repeats; it then counts once.
Future<void> _same(
  BuildContext context,
  Snapshot s,
  Txn t,
  List<Txn> candidates,
) async {
  final other = await showDialog<Txn>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Same payment as…'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Pick the one this repeats. The two will count once.'),
            for (final c in candidates)
              ListTile(
                title: Text('${money(c.amount)} · ${day(c.date)}'),
                subtitle: Text(
                  '${c.merchant ?? categoryWord(c)} · ${txnSource(s.d, c)}',
                ),
                onTap: () => Navigator.pop(context, c),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
  if (other == null || !context.mounted) return;
  final repeat = t.key.startsWith('manual:') ? other.key : t.key;
  final ok = await _run(
    context,
    sameJob(t.key, other.key),
    'Counted once',
    undo: undoJob(sameKey(repeat)),
  );
  if (ok && context.mounted && Model.of(context).snap!.d.txns[t.key] == null) {
    Navigator.pop(context);
  }
}

Future<void> _delete(BuildContext context, ManualEntryData entry) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete this entry?'),
      content: const Text(
        'It stops counting. A bank SMS for the same money still counts.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return;
  if (await _run(
        context,
        deleteEntryJob(entry.id),
        'Deleted',
        undo: restoreEntryJob(entry.id),
      ) &&
      context.mounted) {
    Navigator.pop(context);
  }
}

// ---------------------------------------------------------------- hand entries (M4)

/// Adds a hand entry (on [account] by default), or edits [entry].
Future<void> editEntry(
  BuildContext context, {
  int? account,
  ManualEntryData? entry,
}) async {
  final m = Model.of(context);
  final s = m.snap!;
  final job = await showModalBottomSheet<Job>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _EntryForm(s, account: account, entry: entry),
  );
  if (job == null || !context.mounted) return;
  final before = {for (final x in s.f.manual) x.id};
  if (!await m.change(job)) {
    if (context.mounted) tell(context, m.error!);
    return;
  }
  if (!context.mounted) return;
  final added = m.snap!.f.manual
      .where((x) => !before.contains(x.id))
      .firstOrNull;
  tell(
    context,
    entry == null ? 'Added' : 'Saved',
    undo: added == null ? null : () => m.change(deleteEntryJob(added.id)),
  );
}

class _EntryForm extends StatefulWidget {
  const _EntryForm(this.s, {this.account, this.entry});
  final Snapshot s;
  final int? account;
  final ManualEntryData? entry;
  @override
  State<_EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<_EntryForm> {
  final _form = GlobalKey<FormState>();
  late final _e = widget.entry;
  late var _direction = _e?.direction ?? Direction.outflow;
  late final _amount = TextEditingController(
    text: _e == null ? '' : (_e.amountPaise / 100).toStringAsFixed(2),
  );
  late final _what = TextEditingController(text: _e?.counterparty ?? '');
  late int? _account =
      _e?.accountId ?? widget.account ?? _accounts.firstOrNull?.id;
  late String _date = _e?.eventOn ?? widget.s.today;
  late String _category = _e?.category ?? 'Other';

  /// No cash accounts (decided 2026-10-16): entries go on a bank account, card or overdraft.
  List<AccountData> get _accounts =>
      widget.s.f.accounts.where((a) => a.kind != AccountKind.cash).toList();

  Future<void> _pickDate() async {
    final today = DateTime.parse(widget.s.today);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_date),
      firstDate: DateTime(2000),
      lastDate: today,
    );
    if (picked != null) {
      setState(() => _date = picked.toIso8601String().substring(0, 10));
    }
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final out = _direction == Direction.outflow;
    final what = _what.text.trim();
    Navigator.pop(
      context,
      saveEntryJob(
        _e?.id,
        ManualEntryCompanion(
          kind: const Value(ManualKind.txn),
          accountId: Value(_account!),
          direction: Value(_direction),
          amountPaise: Value(parsePaise(_amount.text.trim())!),
          eventOn: Value(_date),
          counterparty: Value(what.isEmpty ? null : what),
          category: Value(out ? _category : null),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SheetForm(
    form: _form,
    children: [
      Text(
        _e == null ? 'Add a transaction' : 'Change your entry',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const Text(
        'For money the bank never texted: a fee, a charge, a payment whose SMS never came.',
      ),
      SegmentedButton<Direction>(
        segments: const [
          ButtonSegment(value: Direction.outflow, label: Text('Money out')),
          ButtonSegment(value: Direction.inflow, label: Text('Money in')),
        ],
        selected: {_direction},
        onSelectionChanged: (v) => setState(() => _direction = v.single),
      ),
      TextFormField(
        controller: _amount,
        autofocus: _e == null,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(
          labelText: 'Amount',
          prefixText: '₹ ',
        ),
        validator: (v) => (parsePaise((v ?? '').trim()) ?? 0) <= 0
            ? 'Enter an amount like 250 or 99.50'
            : null,
      ),
      TextFormField(
        controller: _what,
        decoration: const InputDecoration(labelText: 'What was it? (optional)'),
      ),
      DropdownButtonFormField<int>(
        initialValue: _account,
        decoration: const InputDecoration(labelText: 'Account'),
        items: [
          for (final a in _accounts)
            DropdownMenuItem(value: a.id, child: Text(a.name)),
        ],
        onChanged: (v) => setState(() => _account = v),
        validator: (v) => v == null ? 'Pick the account' : null,
      ),
      if (_direction == Direction.outflow)
        DropdownButtonFormField<String>(
          initialValue: categories.contains(_category) ? _category : 'Other',
          decoration: const InputDecoration(labelText: 'Category'),
          items: [
            for (final c in categories)
              DropdownMenuItem(value: c, child: Text(c)),
          ],
          onChanged: (v) => setState(() => _category = v!),
        ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('Date: ${day(_date)}'),
        trailing: const Icon(Icons.calendar_today_outlined),
        onTap: _pickDate,
      ),
      const Text(
        'If a bank SMS for the same money comes later, it confirms this entry instead of counting twice.',
      ),
      const SizedBox(height: 2),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}

// ---------------------------------------------------------------- fix a balance (M5)

/// "My bank app shows ₹X now": the user's figure counts from now; earlier SMS stay history.
Future<void> fixBalance(
  BuildContext context,
  Snapshot s,
  AccountData a, {
  bool reconcile = false,
}) async {
  final m = Model.of(context);
  final amounts = await showDialog<Map<BalanceBasis, int>>(
    context: context,
    builder: (_) => _FixForm(s, a, reconcile: reconcile),
  );
  if (amounts == null || !context.mounted) return;
  if (!await m.change(
    reconcile ? reconcileJob(a.id, amounts) : fixJob(a.id, amounts),
  )) {
    if (context.mounted) tell(context, m.error!);
    return;
  }
  final at = m.snap!.f.anchors
      .where((u) => u.accountId == a.id && u.kind == AnchorKind.correction)
      .map((u) => u.effectiveAt)
      .reduce((x, y) => x.isAfter(y) ? x : y);
  if (context.mounted) {
    tell(
      context,
      reconcile ? 'Bank comparison saved' : 'Balance fixed',
      undo: reconcile ? null : () => m.change(removeFixJob(a.id, at)),
    );
  }
}

/// Savings ↔ overdraft: an SMS can't tell which a bank account is (ADR 0004).
Future<void> _switchKind(BuildContext context, AccountData a) async {
  final od = a.kind == AccountKind.savings;
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        od ? 'Is ${a.name} an overdraft?' : 'Is ${a.name} a savings account?',
      ),
      content: Text(
        '${od ? 'What you use on an overdraft is a debt, never money to spend. Its SMS balance is taken as what is left to draw. ' : 'Its balance counts as money you can spend. '}'
        'It starts again from its latest SMS balance; a balance you set on it is dropped.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(od ? 'Make it an overdraft' : 'Make it savings'),
        ),
      ],
    ),
  );
  if (sure == true && context.mounted) {
    await _run(
      context,
      bankKindJob(a.id, od ? AccountKind.od : AccountKind.savings),
      od ? 'Now an overdraft' : 'Now a savings account',
    );
  }
}

Future<void> _removeFix(
  BuildContext context,
  AccountData a,
  DateTime at,
) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Take back this balance?'),
      content: const Text('The balance goes back to what your SMS add up to.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Take back'),
        ),
      ],
    ),
  );
  if (sure == true && context.mounted) {
    await _run(context, removeFixJob(a.id, at), 'Balance taken back');
  }
}

class _FixForm extends StatefulWidget {
  const _FixForm(this.s, this.a, {this.reconcile = false});
  final bool reconcile;
  final Snapshot s;
  final AccountData a;
  @override
  State<_FixForm> createState() => _FixFormState();
}

class _FixFormState extends State<_FixForm> {
  final _form = GlobalKey<FormState>();
  late final _st = widget.s.d.states[widget.a.id]!;

  /// Each figure the account's app shows, pre-filled with what the app works out now.
  late final _fields = switch (widget.a.kind) {
    AccountKind.card => {
      BalanceBasis.billedUnpaid: (
        'Billed, not paid yet',
        _text(_st.balance == null ? null : _st.billedUnpaid),
      ),
      BalanceBasis.unbilled: (
        'Not billed yet',
        _text(_st.balance == null ? null : _st.unbilled),
      ),
      if (widget.reconcile)
        BalanceBasis.cardCredit: (
          'Card credit',
          _text(_st.balance == null ? null : _st.cardCredit),
        ),
    },
    AccountKind.od => {
      BalanceBasis.outstanding: (
        'Used now',
        _text(_st.balance == null ? null : _st.debt),
      ),
    },
    _ => {
      BalanceBasis.available: ('Available balance now', _text(_st.available)),
    },
  };

  static TextEditingController _text(int? paise) => TextEditingController(
    text: paise == null
        ? ''
        : '${paise < 0 ? '-' : ''}${paise.abs() ~/ 100}.${(paise.abs() % 100).toString().padLeft(2, '0')}',
  );

  /// Paise typed by the user; only a bank balance can be below zero.
  int? _paise(BalanceBasis basis, String raw) {
    final v = raw.trim().replaceFirst('−', '-');
    final negative = v.startsWith('-') && basis == BalanceBasis.available;
    final p = parsePaise(negative ? v.substring(1) : v);
    return p == null ? null : (negative ? -p : p);
  }

  String _comparison(BalanceBasis b, String raw) {
    final expected = switch (b) {
      BalanceBasis.billedUnpaid =>
        _st.balance == null ? null : _st.billedUnpaid,
      BalanceBasis.unbilled => _st.balance == null ? null : _st.unbilled,
      BalanceBasis.cardCredit => _st.balance == null ? null : _st.cardCredit,
      BalanceBasis.outstanding => _st.balance == null ? null : _st.debt,
      _ => _st.available,
    };
    final entered = _paise(b, raw);
    return expected == null
        ? 'App balance unknown; this confirms it'
        : entered == null
        ? 'App: ${money(expected)}'
        : 'App: ${money(expected)} · Difference: ${money(entered - expected)}';
  }

  @override
  void dispose() {
    for (final pair in _fields.values) {
      pair.$2.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.reconcile ? 'Compare' : 'Fix'} ${widget.a.name}'),
    content: Form(
      key: _form,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            const Text(
              'Enter what your bank or card app shows now. It counts from now on; earlier SMS stay as history.',
            ),
            for (final MapEntry(key: basis, value: (label, c))
                in _fields.entries)
              TextFormField(
                controller: c,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: InputDecoration(
                  labelText: label,
                  prefixText: '₹ ',
                  helperText: widget.reconcile
                      ? _comparison(basis, c.text)
                      : null,
                ),
                onChanged: (_) => setState(() {}),
                validator: (v) => _paise(basis, v ?? '') == null
                    ? 'Enter an amount like 12500.50'
                    : null,
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, {
            for (final MapEntry(key: b, value: (_, c)) in _fields.entries)
              b: _paise(b, c.text)!,
          });
        },
        child: const Text('Save'),
      ),
    ],
  );
}
