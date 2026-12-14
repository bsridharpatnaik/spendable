/// Accounts and settings (P30): balances with their starting balance, setup from SMS (P23), by hand
/// or from a setup file, SMS reading and notifications, backup and restore, delete all data (P02).
library;

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:pfm_tools/config_file.dart' show applyConfig;

import 'backup.dart' show BackupError, backupExtension;
import 'expenses.dart' show askAmount;
import 'model.dart';
import 'notify.dart' show notifySetting;
import 'platform.dart' as platform;
import 'store.dart';
import 'source_messages.dart';
import 'setup_editor.dart';
import 'reconciliation.dart';
import 'csv_export.dart';
import 'design.dart' show SheetForm;
import 'onboarding.dart';
import 'teach.dart' show openNotUnderstood, openTaught, unread;
import 'transactions.dart' show TransactionsScreen;
import 'words.dart';

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final s = m.snap;
    if (s == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final found =
        s.suggestions
            .where((x) => {'savings', 'od', 'card', 'salary'}.contains(x.kind))
            .toList()
          ..sort((a, b) => b.months.compareTo(a.months));
    final age = backupAgeDays(s);
    return Scaffold(
      appBar: AppBar(title: const Text('Accounts and settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 32),
        children: [
          const _Heading('Balances'),
          if (!s.setUp)
            const ListTile(title: Text('No accounts yet. Add them below.')),
          for (final a in s.f.accounts) _AccountTile(s, a),
          if (found.isNotEmpty) ...[
            const _Heading('Found in your SMS'),
            for (final x in found)
              ListTile(
                title: Text(_suggestionTitle(x)),
                subtitle: Text(
                  'Seen in ${x.months} of the last 12 months · last ${day(x.lastSeen)}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RemoveSuggestionButton(x),
                    TextButton(
                      onPressed: () => addAccount(context, from: x),
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ),
          ],
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Add an account'),
            subtitle: const Text(
              "A savings account, card or overdraft the app didn't find, such as one from a bank it can't read yet",
            ),
            onTap: () => addAccount(context),
          ),
          ListTile(
            leading: const Icon(Icons.file_open_outlined),
            title: const Text('Use a setup file'),
            subtitle: const Text(
              'Accounts, bills, EMIs, salary and people from a file made on your computer',
            ),
            onTap: () => _setupFile(context),
          ),
          ListTile(
            leading: const Icon(Icons.checklist_outlined),
            title: const Text('Guided setup'),
            subtitle: const Text(
              'Check accounts, expected income and commitments step by step',
            ),
            onTap: m.busy ? null : () => openGuidedSetup(context),
          ),
          ListTile(
            leading: const Icon(Icons.edit_note),
            title: const Text('Set up and edit'),
            subtitle: const Text(
              'Accounts, cards, bills, EMIs, salary and people',
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SetupScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: const Text('Reconcile balances'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ReconciliationScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.payments_outlined),
            title: const Text('Salary and recurring income'),
            subtitle: const Text(
              'Expected dates and amounts for predictions only',
            ),
            onTap: () => openIncome(context),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('Export transactions as CSV'),
            onTap: m.busy ? null : () => exportCsv(context),
          ),
          const _Heading('SMS'),
          ListTile(
            leading: const Icon(Icons.sms_outlined),
            title: Text(
              m.smsAllowed ? 'Reading SMS is on' : 'Reading SMS is off',
            ),
            subtitle: Text(
              s.inbox == null
                  ? 'Not read yet'
                  : 'Last read ${when(s.inbox!.updatedAt, s.today)}',
            ),
            trailing: m.smsAllowed
                ? null
                : TextButton(
                    onPressed: () => turnOnSms(context),
                    child: const Text('Turn on'),
                  ),
          ),
          if (m.smsAllowed)
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text('Read all SMS again'),
              subtitle: const Text(
                'Messages already counted are not counted twice',
              ),
              onTap: m.busy ? null : () => m.refresh(full: true),
            ),
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: const Text('Messages not understood'),
            subtitle: Text(
              unread(s).isEmpty
                  ? 'None'
                  : '${unread(s).length} · teach the app to read them, or share their shapes',
            ),
            onTap: () => openNotUnderstood(context),
          ),
          ListTile(
            leading: const Icon(Icons.school_outlined),
            title: const Text('Messages you taught'),
            subtitle: Text(switch (taughtFormats(s.f).length) {
              0 => 'None yet',
              1 => '1 kind of message',
              final n => '$n kinds of message',
            }),
            onTap: () => openTaught(context),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_outlined),
            title: const Text('Notify me about new bank SMS'),
            subtitle: const Text(
              'What moved and your new spendable amount, a moment after the SMS arrives. '
              'The lock screen shows no amounts.',
            ),
            value: s.f.settings[notifySetting] == 'true',
            onChanged: m.busy ? null : (on) => _notifications(context, on),
          ),
          const _Heading('Privacy'),
          SwitchListTile(
            secondary: const Icon(Icons.screen_share_outlined),
            title: const Text('Allow screenshots and screen sharing'),
            subtitle: const Text(
              'Turn off to keep your numbers out of screenshots, screen sharing and the recent-apps view.',
            ),
            value: s.f.settings[AppModel.captureSetting] != 'false',
            onChanged: m.busy
                ? null
                : (on) => m.change(settingJob(AppModel.captureSetting, '$on')),
          ),
          const _Heading('Backup'),
          ListTile(
            leading: const Icon(Icons.save_alt),
            title: const Text('Back up now'),
            subtitle: Text(
              age == null
                  ? 'No backup yet'
                  : 'Last backup ${age == 0 ? 'today' : '$age days ago'}',
            ),
            onTap: () => backupFlow(context),
          ),
          ListTile(
            leading: const Icon(Icons.restore),
            title: const Text('Restore from backup'),
            subtitle: const Text('Replaces everything in the app'),
            onTap: () => restoreFlow(context),
          ),
          ListTile(
            leading: Icon(
              Icons.delete_forever_outlined,
              color: Theme.of(context).colorScheme.error,
            ),
            title: const Text('Delete all data'),
            onTap: () => _deleteAll(context),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text.toUpperCase(),
      style: Theme.of(context).textTheme.labelMedium,
    ),
  );
}

class _AccountTile extends StatelessWidget {
  const _AccountTile(this.s, this.a);
  final Snapshot s;
  final AccountData a;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(a.name),
    subtitle: Text(accountStatus(s, a)),
    trailing: Text(balanceWords(s, a), style: _tabular),
    onTap: () => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TransactionsScreen(account: a.id)),
    ),
  );
}

/// "I closed this account": after a yes, the app never suggests [x] again. Its SMS stay saved,
/// and it can still be added by hand.
class RemoveSuggestionButton extends StatelessWidget {
  const RemoveSuggestionButton(this.x, {super.key});
  final Suggestion x;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Remove',
    icon: const Icon(Icons.delete_outline),
    onPressed: Model.of(context).busy ? null : () => _remove(context),
  );

  Future<void> _remove(BuildContext context) async {
    final m = Model.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${_suggestionTitle(x)}?'),
        content: const Text(
          "For an account you've closed or don't want to track. The app won't suggest it again. "
          'Its old messages stay saved, and you can still add it yourself later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    final ok = await m.change((db, now) => ignoreSuggestion(db, x.key));
    if (context.mounted) tell(context, ok ? 'Removed' : m.error!);
  }
}

Future<void> editMinimum(BuildContext context, AccountData a) async {
  final m = Model.of(context);
  final paise = await askAmount(
    context,
    'Minimum to keep in ${a.name}',
    initial: a.minReservePaise,
  );
  if (paise == null || paise == a.minReservePaise) return;
  final ok = await m.change(minimumJob(a.id, paise));
  if (context.mounted) tell(context, ok ? 'Minimum to keep saved' : m.error!);
}

String _bank(Suggestion x) =>
    institutions[x.data['institution']]?.name ?? '${x.data['institution']}';

String _suggestionTitle(Suggestion x) => switch (x.kind) {
  'savings' => '${_bank(x)} account XX${x.data['mask']}',
  'od' => '${_bank(x)} overdraft',
  'card' => x.label,
  'salary' => 'Salary into ${x.label}',
  _ => x.label,
};

// ---------------------------------------------------------------- setup (P23)

/// Top-level jobs carry only their arguments into the background isolate.
Job addAccountJob({
  required AccountKind kind,
  required String name,
  String? institution,
  List<String> masks = const [],
  List<String> cards = const [],
  int minReserve = 0,
  int? statementDay,
  int? dueDay,
  int? payFrom,
  int? limit,
  required Map<BalanceBasis, int> opening,
  required DateTime openingAt,
}) =>
    (db, now) => db.transaction(() async {
      final id = await addConfig(
        db,
        db.account,
        AccountCompanion.insert(
          kind: kind,
          name: name,
          institution: Value(institution),
          minReservePaise: Value(minReserve),
          statementDay: Value(statementDay),
          dueDay: Value(dueDay),
          payFromAccountId: Value(payFrom),
          limitMode: Value(kind == AccountKind.card ? LimitMode.shared : null),
          limitPaise: Value(limit),
          createdAt: now,
        ),
      );
      for (final mask in masks) {
        await addConfig(
          db,
          db.accountAlias,
          AccountAliasCompanion.insert(accountId: id, mask: mask),
        );
      }
      for (final (i, last4) in cards.indexed) {
        await addConfig(
          db,
          db.card,
          CardCompanion.insert(
            accountId: id,
            kind: i == 0 ? CardKind.main : CardKind.virtual,
            last4: Value(last4),
            createdAt: now,
          ),
        );
      }
      // A starting balance the user confirmed (FR-SET-02a): never assumed from SMS alone.
      for (final MapEntry(key: basis, value: amount) in opening.entries) {
        await addConfig(
          db,
          db.balanceAnchor,
          BalanceAnchorCompanion.insert(
            accountId: id,
            kind: AnchorKind.opening,
            basis: basis,
            amountPaise: amount,
            effectiveAt: openingAt,
            provenance: Provenance.userVerified,
            createdAt: now,
          ),
        );
      }
    });

Job addSalaryJob(String name, int amount, String rule, int account) =>
    (db, now) async {
      await addConfig(
        db,
        db.incomeSource,
        IncomeSourceCompanion.insert(
          name: name,
          fixed: true,
          amountPaise: Value(amount),
          dateRule: rule,
          accountId: account,
          createdAt: now,
        ),
      );
    };

Job setupFileJob(String path) => (db, now) async {
  await applyConfig(db, File(path).readAsStringSync(), now);
};

/// The old minimum goes to config history (FR-CFG-11); the rebuild uses the new one.
Job minimumJob(int account, int minReserve) =>
    (db, now) => editConfig(
      db,
      db.account,
      account,
      AccountCompanion(minReservePaise: Value(minReserve)),
      now,
    );

Job settingJob(String key, String value) =>
    (db, now) => setSetting(db, key, value);

/// Leaves a savings account out of Spendable, or counts it again (ADR 0004).
Job leftOutJob(int account, bool out) =>
    (db, now) => setLeftOut(db, account, out);

/// A bank account is savings or an overdraft; it starts again from its latest SMS balance.
Job bankKindJob(int account, AccountKind kind) =>
    (db, now) => setBankKind(db, account, kind, now);

/// When the latest SMS balance of an account was sent: the starting balance takes effect then,
/// so later SMS apply on top of it and earlier ones don't.
DateTime? _balanceAt(Snapshot s, Suggestion x) => s.d.events
    .where(
      (e) =>
          e.institution?.id == x.data['institution'] &&
          e.parsed.accountMask == x.data['mask'] &&
          e.parsed.balancePaise == x.data['balance'] &&
          e.date == x.data['balanceDate'],
    )
    .map((e) => e.at)
    .fold<DateTime?>(null, (m, t) => m == null || t.isAfter(m) ? t : m);

/// Adds what a suggestion found, or an account by hand without one ([digits] pre-filled, e.g. from
/// a message the app can't read yet). Returns the new account's id.
Future<int?> addAccount(
  BuildContext context, {
  Suggestion? from,
  String digits = '',
}) async {
  final m = Model.of(context);
  final s = m.snap!;
  final job = await (from?.kind == 'salary'
      ? _salaryForm(context, s, from!)
      : showModalBottomSheet<Job>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => _AccountForm(s, from, digits: digits),
        ));
  if (job == null) return null;
  final ok = await m.change(job);
  if (context.mounted) tell(context, ok ? 'Added' : m.error!);
  if (!ok) return null;
  final old = {for (final a in s.f.accounts) a.id};
  return m.snap!.f.accounts.where((a) => !old.contains(a.id)).firstOrNull?.id;
}

Future<Job?> _salaryForm(BuildContext context, Snapshot s, Suggestion x) async {
  final account = s.f.accounts
      .where(
        (a) => s.f.aliases.any(
          (al) =>
              al.accountId == a.id && masksMatch(al.mask, '${x.data['mask']}'),
        ),
      )
      .firstOrNull;
  if (account == null) {
    tell(context, 'Add the account the salary goes into first');
    return null;
  }
  final amount = x.data['amount'] as int;
  final rule = x.data['rule'] as String? ?? 'last_working_day';
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Add salary?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SourceMessages(
              s.f.sms
                  .where(
                    (m) => (x.data['sourceSmsIds'] as List? ?? const [])
                        .contains(m.id),
                  )
                  .toList(),
            ),
            Text(
              '${money(amount)} into ${account.name}, '
              '${rule == 'last_working_day' ? 'on the last working day of each month' : 'on day ${rule.split(':').last} of each month'}.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Add salary'),
        ),
      ],
    ),
  );
  return ok == true ? addSalaryJob('Salary', amount, rule, account.id) : null;
}

/// One account from a suggestion, or by hand when [x] is null: name, starting balance (pre-filled
/// from the latest SMS when there is one) and, for cards, the bill days. By hand it also asks the
/// kind, the last digits and the day the starting balance is from. One account at a time: no
/// "Confirm all".
class _AccountForm extends StatefulWidget {
  const _AccountForm(this.s, this.x, {this.digits = ''});
  final Snapshot s;
  final Suggestion? x;
  final String digits;
  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: _defaultName());
  late final _data = widget.x?.data ?? const {};
  late final _balance = TextEditingController(
    text: _rupees(_data['balance'] as int?),
  );
  final _reserve = TextEditingController(text: '0');
  final _unbilled = TextEditingController(text: '0');
  late final _billed = TextEditingController(
    text: _rupees(_data['lastBill'] as int?) ?? '0',
  );
  final _limit = TextEditingController();

  /// A bank account from SMS can be an overdraft: its SMS "available" is limit − used, not money
  /// held. Starts as an overdraft when the SMS balance is negative.
  late AccountKind _bankKind = _data['overdraft'] == true
      ? AccountKind.od
      : AccountKind.savings;
  late final _used = TextEditingController(
    text: switch (_data['balance']) {
      final int b when b < 0 => _rupees(-b),
      _ => '',
    },
  );

  /// Whether the user typed "Used" themselves; until then it follows limit − SMS available.
  bool _usedTyped = false;

  /// The SMS's available amount on an overdraft: what is left to draw.
  int? get _smsAvailable => switch (_data['balance']) {
    final int b when b >= 0 && widget.x?.kind == 'savings' => b,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _limit.addListener(() {
      final limit = parsePaise(_limit.text.trim()), avl = _smsAvailable;
      if (_usedTyped || limit == null || avl == null) return;
      setState(() => _used.text = limit >= avl ? _rupees(limit - avl)! : '');
    });
  }

  late final _statementDay = TextEditingController(
    text: '${_data['statementDay'] ?? ''}',
  );
  late final _dueDay = TextEditingController(text: '${_data['dueDay'] ?? ''}');
  late final _digits = TextEditingController(text: widget.digits);
  int? _payFrom;

  /// By hand: the kind picked and the Kolkata day the starting balance is from.
  AccountKind _kind = AccountKind.savings;
  late String _from = widget.s.today;

  String _defaultName() => switch (widget.x) {
    null => '',
    final x when x.kind == 'savings' => '${_bank(x)} XX${x.data['mask']}',
    final x when x.kind == 'od' => '${_bank(x)} overdraft',
    final x => x.label,
  };

  static String? _rupees(int? paise) =>
      paise == null ? null : (paise / 100).toStringAsFixed(2);

  String? _amount(String? v) => parsePaise((v ?? '').trim()) == null
      ? 'Enter an amount like 12500.50'
      : null;

  String? _optionalAmount(String? v) =>
      (v ?? '').trim().isEmpty ? null : _amount(v);

  String? _day(String? v) {
    final n = int.tryParse((v ?? '').trim());
    return n == null || n < 1 || n > 31 ? 'A day from 1 to 31' : null;
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_from),
      firstDate: DateTime(2000),
      lastDate: DateTime.parse(widget.s.today),
    );
    if (picked != null) {
      setState(() => _from = picked.toIso8601String().substring(0, 10));
    }
  }

  @override
  Widget build(BuildContext context) {
    final x = widget.x;
    final s = widget.s;
    final kind = switch (x?.kind) {
      null => _kind,
      'card' => AccountKind.card,
      'od' => AccountKind.od,
      _ => _bankKind,
    };
    final smsDate = _data['balanceDate'] as String?;
    final today = _from == s.today;
    final savings = s.f.accounts
        .where((a) => a.kind == AccountKind.savings)
        .toList();
    InputDecoration label(String text, [String? help]) =>
        InputDecoration(labelText: text, helperText: help);
    const money = TextInputType.numberWithOptions(decimal: true);
    return SheetForm(
      form: _form,
      children: [
        Text(
          x == null ? 'Add an account' : 'Add ${_suggestionTitle(x)}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (x != null)
          SourceMessages(
            s.f.sms
                .where(
                  (m) => (x.data['sourceSmsIds'] as List? ?? const []).contains(
                    m.id,
                  ),
                )
                .toList(),
          ),
        if (x?.kind == 'savings') ...[
          SegmentedButton<AccountKind>(
            segments: const [
              ButtonSegment(value: AccountKind.savings, label: Text('Savings')),
              ButtonSegment(value: AccountKind.od, label: Text('Overdraft')),
            ],
            selected: {_bankKind},
            onSelectionChanged: (v) => setState(() => _bankKind = v.single),
          ),
          Text(
            _bankKind == AccountKind.od
                ? 'An overdraft lends you money up to a limit. What you use is a debt, never money to spend.'
                : 'Choose Overdraft if this account has a limit you borrow from (OD, cash credit, flexi loan).',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (x == null)
          SegmentedButton<AccountKind>(
            segments: const [
              ButtonSegment(value: AccountKind.savings, label: Text('Savings')),
              ButtonSegment(value: AccountKind.card, label: Text('Card')),
              ButtonSegment(value: AccountKind.od, label: Text('Overdraft')),
            ],
            selected: {_kind},
            onSelectionChanged: (v) => setState(() => _kind = v.single),
          ),
        TextFormField(
          controller: _name,
          decoration: label('Name', x == null ? 'Like XYZ Bank savings' : null),
          validator: (v) => v!.trim().isEmpty ? 'Enter a name' : null,
        ),
        if (x == null) ...[
          TextFormField(
            controller: _digits,
            keyboardType: TextInputType.number,
            validator: (v) =>
                v!.trim().isEmpty || RegExp(r'^\d{3,}$').hasMatch(v.trim())
                ? null
                : 'At least 3 digits, like 512',
            decoration: label(
              kind == AccountKind.card
                  ? 'Last digits of the card'
                  : 'Last digits of the account',
              'As your bank SMS shows them, like XX512',
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              today
                  ? 'Starting balance from now'
                  : 'Starting balance from the start of ${day(_from)}',
            ),
            subtitle: Text(
              today
                  ? 'Use the numbers your bank app shows now. To count older messages, pick an earlier day.'
                  : 'Use the balance at the start of that day. Messages from that day on are counted on top of it.',
            ),
            trailing: const Icon(Icons.edit_calendar_outlined),
            onTap: _pickDay,
          ),
        ],
        if (kind == AccountKind.savings) ...[
          TextFormField(
            controller: _balance,
            keyboardType: money,
            validator: _amount,
            decoration: label(
              'Starting balance (₹)',
              x == null
                  ? null
                  : smsDate == null
                  ? 'The available balance in your bank app now'
                  : 'From SMS on ${day(smsDate)}. Change it if your bank app shows a different balance now.',
            ),
          ),
          TextFormField(
            controller: _reserve,
            keyboardType: money,
            validator: _amount,
            decoration: label(
              'Minimum to keep (₹)',
              'Money this account must never go below',
            ),
          ),
        ],
        if (kind == AccountKind.od) ...[
          TextFormField(
            controller: _limit,
            keyboardType: money,
            validator: _optionalAmount,
            decoration: label(
              'Limit (₹)',
              'The most you can borrow on it. Leave empty if not known.',
            ),
          ),
          TextFormField(
            controller: _used,
            keyboardType: money,
            validator: _optionalAmount,
            onChanged: (_) => setState(() => _usedTyped = true),
            decoration: label(x == null ? 'Used (₹)' : 'Used now (₹)', switch ((
              _smsAvailable,
              smsDate,
            )) {
              (final avl?, final date?) =>
                'SMS on ${day(date)} shows ${moneyExact(avl)} available, so used is the limit minus that. '
                    'Change it if your bank app shows a different amount.',
              (_, final date?) =>
                'Leave empty to start from the SMS on ${day(date)}.',
              _ => 'What you owe on it now, from the bank or lender app. Leave empty if not known.',
            }),
          ),
          if ((parsePaise(_used.text.trim()), parsePaise(_limit.text.trim()))
              case (final used?, final limit?))
            Text(
              '${moneyExact(used)} used of ${moneyExact(limit)}'
              '${limit >= used ? ' · ${moneyExact(limit - used)} left to draw' : ''}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
        ],
        if (kind == AccountKind.card) ...[
          TextFormField(
            controller: _billed,
            keyboardType: money,
            validator: _amount,
            decoration: label(
              'Billed, not paid yet (₹)',
              x == null ? 'From your card app' : 'From your card app, now',
            ),
          ),
          TextFormField(
            controller: _unbilled,
            keyboardType: money,
            validator: _amount,
            decoration: label(
              'Not billed yet (₹)',
              'Spending since the last bill',
            ),
          ),
          TextFormField(
            controller: _statementDay,
            keyboardType: TextInputType.number,
            validator: _day,
            decoration: label('Bill day of the month'),
          ),
          TextFormField(
            controller: _dueDay,
            keyboardType: TextInputType.number,
            validator: _day,
            decoration: label('Due day of the month'),
          ),
          DropdownButtonFormField<int>(
            initialValue: _payFrom,
            decoration: label('Paid from'),
            items: [
              for (final a in savings)
                DropdownMenuItem(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) => setState(() => _payFrom = v),
          ),
        ],
        const SizedBox(height: 2),
        FilledButton(
          onPressed: () => _save(kind, smsDate),
          child: const Text('Add account'),
        ),
      ],
    );
  }

  void _save(AccountKind kind, String? smsDate) {
    if (!_form.currentState!.validate()) return;
    final x = widget.x;
    int p(TextEditingController c) => parsePaise(c.text.trim())!;
    final smsBalance = _data['balance'] as int?;
    final limit = parsePaise(_limit.text.trim()),
        used = parsePaise(_used.text.trim());
    final start = _data['start'] as Map<String, Object?>?;
    // Unchanged SMS balance: it applies from that SMS. A typed balance applies from now, or by hand
    // from the start of the day picked.
    final fromSms = switch (kind) {
      AccountKind.savings => smsBalance != null && p(_balance) == smsBalance,
      // Used worked out from that SMS (limit − available, or a negative balance), or left empty
      // to start from that SMS, applies from it.
      AccountKind.od =>
        smsBalance != null &&
            x?.kind == 'savings' &&
            (used == null ||
                used ==
                    (smsBalance < 0 ? -smsBalance : (limit ?? 0) - smsBalance)),
      _ => false,
    };
    final smsBody = widget.s.f.sms
        .where((m) => m.id == start?['sms'])
        .firstOrNull
        ?.body;
    final at =
        (fromSms ? _balanceAt(widget.s, x!) : null) ??
        (kind == AccountKind.od && x?.kind == 'od' && used == null
            ? DateTime.tryParse('${start?['at']}')
            : null) ??
        (x == null && _from != widget.s.today
            ? startOfDay(_from)
            : DateTime.now().toUtc());
    final digits = _digits.text.trim();
    Navigator.pop(
      context,
      addAccountJob(
        kind: kind,
        name: _name.text.trim(),
        institution: _data['institution'] as String?,
        masks: [
          if (_data['mask'] case final String m) m,
          if (_data['reference'] case final String r) r,
          if (x == null && kind != AccountKind.card && digits.isNotEmpty)
            digits,
        ],
        cards: [
          for (final c in (_data['cards'] as List? ?? [])) '$c',
          if (x == null && kind == AccountKind.card && digits.isNotEmpty)
            digits,
        ],
        minReserve: kind == AccountKind.savings ? p(_reserve) : 0,
        statementDay: kind == AccountKind.card
            ? int.parse(_statementDay.text.trim())
            : null,
        dueDay: kind == AccountKind.card
            ? int.parse(_dueDay.text.trim())
            : null,
        payFrom: _payFrom,
        limit: kind == AccountKind.od ? limit ?? 0 : null, // 0: not known
        opening: switch (kind) {
          AccountKind.card => {
            BalanceBasis.billedUnpaid: p(_billed),
            BalanceBasis.unbilled: p(_unbilled),
          },
          // Nothing typed: what the SMS printed (what is left to draw, or minus what is used).
          AccountKind.od when used != null => {BalanceBasis.outstanding: used},
          AccountKind.od when fromSms && smsBody != null => {
            smsStartBasis(AccountKind.od, smsBalance!, smsBody): smsBalance,
          },
          AccountKind.od when x?.kind == 'od' && start != null => {
            for (final MapEntry(:key, :value)
                in (start['parts'] as Map).cast<String, int>().entries)
              BalanceBasis.values.byName(key): value,
          },
          AccountKind.od => {},
          _ => {
            fromSms && _data['basis'] != 'available'
                ? BalanceBasis.unknown
                : BalanceBasis.available: p(
              _balance,
            ),
          },
        },
        openingAt: at,
      ),
    );
  }
}

Future<void> _setupFile(BuildContext context) async {
  final m = Model.of(context);
  final path = '${m.store.cache}/setup.json';
  if (!await platform.openFile(path)) return;
  try {
    final ok = await m.change(setupFileJob(path));
    if (context.mounted) tell(context, ok ? 'Setup file applied' : m.error!);
  } finally {
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  }
}

Future<void> turnOnSms(BuildContext context) async {
  final m = Model.of(context);
  if (await platform.askSms()) {
    await m.refresh();
  } else if (context.mounted) {
    tell(context, 'Allow SMS in the app settings to read bank messages');
    await platform.openAppSettings();
  }
}

/// Turning on asks for the new-SMS and notification permissions first.
Future<void> _notifications(BuildContext context, bool on) async {
  final m = Model.of(context);
  if (on && !await platform.askNotify()) {
    if (context.mounted) {
      tell(
        context,
        'Allow SMS and notifications in the app settings to get them',
      );
    }
    await platform.openAppSettings();
    return;
  }
  await m.change(settingJob(notifySetting, '$on'));
}

// ---------------------------------------------------------------- backup (P02)

Future<String?> _passphrase(BuildContext context, {required bool create}) {
  final a = TextEditingController(), b = TextEditingController();
  final form = GlobalKey<FormState>();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(create ? 'Choose a passphrase' : 'Backup passphrase'),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              create
                  ? "If you forget this passphrase, the backup can't be opened. Nobody can recover it."
                  : 'This replaces everything in the app with the backup.',
            ),
            TextFormField(
              controller: a,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Passphrase'),
              validator: (v) =>
                  create && v!.length < 8 ? 'At least 8 characters' : null,
            ),
            if (create)
              TextFormField(
                controller: b,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Type it again'),
                validator: (v) => v != a.text ? "The two don't match" : null,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(context, a.text);
          },
          child: Text(create ? 'Make backup' : 'Restore'),
        ),
      ],
    ),
  );
}

/// Export: encrypted snapshot → Android's save dialog → "last backup" date (FR-USR-06).
Future<void> backupFlow(BuildContext context) async {
  final m = Model.of(context);
  final pass = await _passphrase(context, create: true);
  if (pass == null || !context.mounted) return;
  tell(context, 'Making the backup…');
  String? file;
  try {
    file = await m.store.export(pass);
    final name = 'money-${m.snap?.today ?? 'backup'}.$backupExtension';
    if (await platform.saveFile(file, name)) {
      await m.change(
        settingJob('last_backup_at', DateTime.now().toUtc().toIso8601String()),
      );
      if (context.mounted) {
        tell(
          context,
          'Backup saved. Keep the file and the passphrase somewhere safe.',
        );
      }
    }
  } catch (_) {
    if (context.mounted) {
      tell(context, "Couldn't make the backup. Nothing was changed.");
    }
  } finally {
    if (file != null && File(file).existsSync()) File(file).deleteSync();
  }
}

/// Restore: pick the file, enter its passphrase, verify everything, swap, read SMS again.
/// Returns true once the backup is in place.
Future<bool> restoreFlow(BuildContext context) async {
  final m = Model.of(context);
  final file = '${m.store.cache}/restore.$backupExtension';
  if (!await platform.openFile(file) || !context.mounted) return false;
  try {
    while (true) {
      if (!context.mounted) return false;
      final pass = await _passphrase(context, create: false);
      if (pass == null || !context.mounted) return false;
      try {
        await m.store.restore(file, pass);
        m.forget();
        if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
        await platform.askSms(); // a reinstall has no SMS permission yet
        await m.refresh(); // the inbox is read again; fingerprints add nothing twice (C30)
        return true;
      } on BackupError catch (e) {
        if (context.mounted) tell(context, e.message);
      }
    }
  } finally {
    if (File(file).existsSync()) File(file).deleteSync();
  }
}

Future<void> _deleteAll(BuildContext context) async {
  final m = Model.of(context);
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete all data?'),
      content: const Text(
        'Accounts, starting balances, answers, stored SMS details and settings are removed from this phone. '
        'Your SMS inbox is not touched. Back up first if you may want them again.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'backup'),
          child: const Text('Back up first'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'delete'),
          child: Text(
            'Delete everything',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  if (choice == 'backup') return backupFlow(context);
  if (choice != 'delete') return;
  await m.store.deleteAll();
  m.forget();
  if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
}
