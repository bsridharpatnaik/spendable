/// In-app configuration uses the engine's validation, transactions and audit history.
library;

import 'package:drift/drift.dart'
    show
        DataClass,
        Table,
        TableInfo,
        Expression,
        Constant,
        Variable,
        RawValuesInsertable;
import 'package:flutter/material.dart' hide Table;
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'accounts.dart' show RemoveSuggestionButton, addAccount;
import 'model.dart';
import 'source_messages.dart';
import 'store.dart';
import 'words.dart';

class SetupField {
  const SetupField(
    this.key,
    this.label, {
    this.type = 'text',
    this.required = false,
    this.options,
    this.ref,
    this.initial,
    this.help,
  });
  final String key, label, type;
  final bool required;
  final Map<String, String>? options;
  final String? ref, help;
  final Object? initial;
}

class SetupSection {
  const SetupSection(
    this.table,
    this.title,
    this.icon,
    this.fields, {
    this.help,
  });
  final String table, title;
  final IconData icon;
  final List<SetupField> fields;
  final String? help;
}

const _kind = {
  'bill': 'Bill',
  'subscription': 'Subscription',
  'insurance': 'Insurance',
  'sip': 'SIP',
  'rent': 'Rent',
  'other': 'Other',
};
const setupSections = [
  SetupSection('account', 'Accounts', Icons.account_balance_outlined, [
    SetupField('name', 'Name', required: true),
    SetupField('institution', 'Bank', ref: 'institution'),
    SetupField(
      'min_reserve_paise',
      'Minimum to keep (₹)',
      type: 'money',
      required: true,
      initial: 0,
    ),
    SetupField(
      'balance_basis',
      'SMS balance means',
      options: {
        'available': 'Available balance',
        'ledger': 'Ledger balance',
        'unknown': 'Not sure',
      },
    ),
    SetupField('statement_day', 'Statement day', type: 'day'),
    SetupField('due_day', 'Payment due day', type: 'day'),
    SetupField(
      'due_gap_days',
      'Days after statement if due day is unknown',
      type: 'positive',
    ),
    SetupField('pay_from_account_id', 'Pay from', ref: 'funding'),
    SetupField(
      'limit_mode',
      'Card limit',
      options: {
        'shared': 'Shared by all cards',
        'perCard': 'Separate for each card',
      },
    ),
    SetupField(
      'limit_paise',
      'Limit (₹)',
      type: 'money',
      help: 'An overdraft works without it: 0 if not known',
    ),
  ]),
  SetupSection(
    'account_alias',
    'Account identifiers',
    Icons.numbers,
    [
      SetupField('account_id', 'Account', ref: 'account', required: true),
      SetupField(
        'mask',
        'Last digits or loan reference in SMS',
        required: true,
      ),
      SetupField('valid_from', 'Valid from', type: 'date'),
      SetupField('valid_to', 'Valid until', type: 'date'),
    ],
    help: 'Keep old identifiers with an end date when a bank changes your account number.',
  ),
  SetupSection('card', 'Cards on a bill', Icons.credit_card_outlined, [
    SetupField(
      'account_id',
      'Card bill account',
      ref: 'cardAccount',
      required: true,
    ),
    SetupField(
      'kind',
      'Card type',
      required: true,
      initial: 'main',
      options: {
        'main': 'Main',
        'rupay': 'RuPay',
        'addon': 'Add-on',
        'virtual': 'Virtual',
      },
    ),
    SetupField('last4', 'Last digits printed in SMS', type: 'digits'),
    SetupField('holder_name', 'Cardholder name'),
    SetupField('own_limit_paise', 'Separate card limit (₹)', type: 'money'),
    SetupField('valid_from', 'Valid from', type: 'date'),
    SetupField('valid_to', 'Valid until', type: 'date'),
  ]),
  SetupSection(
    'income_source',
    'Salary and income',
    Icons.payments_outlined,
    [
      SetupField('name', 'Name', required: true),
      SetupField(
        'fixed',
        'Include in monthly forecast',
        type: 'bool',
        initial: true,
        help: 'Expected income only. Turn off for uncertain income you do not want included in predictions.',
      ),
      SetupField(
        'amount_paise',
        'Estimated monthly amount (₹)',
        type: 'positiveMoney',
      ),
      SetupField(
        'date_rule',
        'Expected income date',
        type: 'payday',
        required: true,
        initial: 'last_working_day',
        help: 'Last working day, or a day from 1 to 31',
      ),
      SetupField(
        'account_id',
        'Expected into account',
        ref: 'funding',
        required: true,
      ),
    ],
    help: 'Salary, rent or another monthly income. This is a prediction only: saving it creates no transaction and changes no balance. Actual receipts are recorded separately.',
  ),
  SetupSection('emi', 'Loan EMIs', Icons.calendar_month_outlined, [
    SetupField('name', 'Name', required: true),
    SetupField('lender', 'Lender'),
    SetupField('loan_ref', 'Loan reference in SMS'),
    SetupField(
      'amount_paise',
      'Monthly EMI (₹)',
      type: 'positiveMoney',
      required: true,
    ),
    SetupField('day_of_month', 'Payment day', type: 'day', required: true),
    SetupField('debit_account_id', 'Pay from', ref: 'funding', required: true),
    SetupField('last_month', 'Final payment month', type: 'month'),
  ]),
  SetupSection('card_emi_plan', 'Card EMI plans', Icons.credit_score_outlined, [
    SetupField(
      'account_id',
      'Card bill account',
      ref: 'cardAccount',
      required: true,
    ),
    SetupField('purchase_txn_key', 'Original purchase', ref: 'purchase'),
    SetupField(
      'principal_paise',
      'Principal (₹)',
      type: 'positiveMoney',
      required: true,
    ),
    SetupField(
      'instalment_paise',
      'Monthly principal instalment (₹)',
      type: 'positiveMoney',
    ),
    SetupField('months_total', 'Number of months', type: 'positive'),
    SetupField('first_period', 'First billing month', type: 'month'),
    SetupField('rate_bps', 'Annual interest rate (%)', type: 'percent'),
    SetupField('fee_paise', 'Processing fee before GST (₹)', type: 'money'),
  ]),
  SetupSection(
    'recurring_item',
    'Bills and subscriptions',
    Icons.receipt_long_outlined,
    [
      SetupField('name', 'Name', required: true),
      SetupField(
        'kind',
        'Type',
        options: _kind,
        required: true,
        initial: 'bill',
      ),
      SetupField(
        'amount_paise',
        'Expected amount (₹)',
        type: 'money',
        required: true,
      ),
      SetupField(
        'frequency',
        'Repeats',
        required: true,
        initial: 'monthly',
        options: {
          'monthly': 'Monthly',
          'quarterly': 'Quarterly',
          'yearly': 'Yearly',
          'customDays': 'Every few days',
        },
      ),
      SetupField('every_days', 'Repeat every (days)', type: 'positive'),
      SetupField('next_due', 'Next due date', type: 'date', required: true),
      SetupField('pay_from_account_id', 'Pay from', ref: 'account'),
      SetupField('biller_ref', 'Consumer, policy or folio reference'),
      SetupField(
        'set_aside',
        'Save for this bill over time',
        type: 'bool',
        initial: false,
      ),
    ],
  ),
  SetupSection(
    'reserve_entry',
    'Money set aside',
    Icons.savings_outlined,
    [
      SetupField(
        'recurring_item_id',
        'Bill',
        ref: 'reserveBill',
        required: true,
      ),
      SetupField(
        'kind',
        'Action',
        required: true,
        initial: 'contribution',
        options: {
          'opening': 'Already saved',
          'contribution': 'Set aside more',
          'release': 'Release saved money',
        },
      ),
      SetupField(
        'amount_paise',
        'Amount (₹)',
        type: 'positiveMoney',
        required: true,
      ),
      SetupField('effective_on', 'Date', type: 'date', required: true),
    ],
    help: 'Setting money aside earmarks existing cash. It does not move money between banks.',
  ),
  SetupSection('mandate', 'AutoPay instructions', Icons.autorenew, [
    SetupField('merchant', 'Merchant', required: true),
    SetupField(
      'rail',
      'Payment method',
      required: true,
      initial: 'upi',
      options: {'upi': 'UPI', 'card': 'Card', 'nach': 'NACH', 'bbps': 'BBPS'},
    ),
    SetupField(
      'max_amount_paise',
      'Maximum authorised (₹)',
      type: 'positiveMoney',
    ),
    SetupField('account_id', 'Account', ref: 'account'),
    SetupField('recurring_item_id', 'Related bill', ref: 'recurring_item'),
    SetupField('emi_id', 'Related EMI', ref: 'emi'),
    SetupField('revoked_on', 'Cancelled on', type: 'date'),
  ], help: 'An AutoPay ceiling is not an additional bill.'),
  SetupSection('person', 'People', Icons.people_outline, [
    SetupField('name', 'Name', required: true),
  ]),
  SetupSection(
    'person_alias',
    'Names and UPI IDs',
    Icons.person_search_outlined,
    [
      SetupField('person_id', 'Person', ref: 'person', required: true),
      SetupField(
        'kind',
        'Identifier type',
        required: true,
        initial: 'vpa',
        options: {
          'name': 'Printed name',
          'vpa': 'UPI ID',
          'accountName': 'Bank account name',
        },
      ),
      SetupField('value', 'Name or UPI ID', required: true),
    ],
  ),
  SetupSection('udhaar', 'Money lent and borrowed', Icons.handshake_outlined, [
    SetupField('person_id', 'Person', ref: 'person', required: true),
    SetupField(
      'direction',
      'Direction',
      required: true,
      initial: 'given',
      options: {'given': 'I lent money', 'taken': 'I borrowed money'},
    ),
    SetupField(
      'amount_paise',
      'Amount (₹)',
      type: 'positiveMoney',
      required: true,
    ),
    SetupField(
      'term',
      'Term',
      required: true,
      initial: 'short',
      options: {'short': 'Short term', 'long': 'Long term'},
    ),
    SetupField(
      'return_now',
      'Must return now (borrowed money)',
      type: 'bool',
      initial: false,
    ),
    SetupField('opened_on', 'Started on', type: 'date', required: true),
    SetupField('expected_date', 'Expected repayment date', type: 'date'),
    SetupField(
      'funding_txn_key',
      'Existing payment for this loan',
      ref: 'transaction',
      help:
          'Leave empty for a historical debt; this record itself moves no cash',
    ),
    SetupField('note', 'Note'),
  ]),
  SetupSection(
    'share',
    'Shared purchases',
    Icons.group_outlined,
    [
      SetupField('txn_key', 'Purchase', ref: 'purchase', required: true),
      SetupField('person_id', 'Who owes you', ref: 'person', required: true),
      SetupField(
        'amount_paise',
        'Their share (₹)',
        type: 'positiveMoney',
        required: true,
      ),
      SetupField(
        'state',
        'Status',
        required: true,
        initial: 'open',
        options: {'open': 'To collect', 'writtenOff': 'Written off'},
      ),
    ],
    help: 'The full purchase still reduces spendable cash. Their share is collected separately.',
  ),
  SetupSection(
    'unbilled_adjustment',
    'Card unbilled totals',
    Icons.edit_calendar_outlined,
    [
      SetupField(
        'account_id',
        'Card bill account',
        ref: 'cardAccount',
        required: true,
      ),
      SetupField(
        'amount_paise',
        'Not billed yet (₹)',
        type: 'money',
        required: true,
      ),
      SetupField('event_on', 'As of date', type: 'date', required: true),
    ],
    help: 'An end-of-day correction to an unbilled total. Use Reconcile balances for what your card app shows now.',
  ),
  SetupSection('manual_entry', 'Card statements', Icons.article_outlined, [
    SetupField(
      'account_id',
      'Card bill account',
      ref: 'cardAccount',
      required: true,
    ),
    SetupField(
      'amount_paise',
      'Statement total (₹)',
      type: 'money',
      required: true,
    ),
    SetupField('event_on', 'Statement date', type: 'date', required: true),
    SetupField('min_due_paise', 'Minimum due (₹)', type: 'money'),
    SetupField('due_date', 'Due date', type: 'date'),
  ]),
];

List<DataClass> setupRows(Snapshot s, String table) => switch (table) {
  'account' => s.f.accounts,
  'account_alias' => s.f.aliases,
  'card' => s.f.cards,
  'emi' => s.f.emis,
  'card_emi_plan' => s.f.cardEmiPlans,
  'recurring_item' => s.f.recurring,
  'mandate' => s.f.mandates,
  'income_source' => s.f.income,
  'person' => s.f.persons,
  'person_alias' => s.f.personAliases,
  'udhaar' => s.f.udhaar,
  'share' => s.f.shares,
  'reserve_entry' => s.f.reserves,
  'manual_entry' =>
    s.f.manual.where((m) => m.kind == ManualKind.cardBill).toList(),
  'unbilled_adjustment' =>
    s.f.manual.where((m) => m.kind == ManualKind.unbilledAdjustment).toList(),
  _ => const [],
};
TableInfo<Table, DataClass> setupTable(LedgerDb db, String name) =>
    switch (name) {
      'account' => db.account,
      'account_alias' => db.accountAlias,
      'card' => db.card,
      'emi' => db.emi,
      'card_emi_plan' => db.cardEmiPlan,
      'recurring_item' => db.recurringItem,
      'mandate' => db.mandate,
      'income_source' => db.incomeSource,
      'person' => db.person,
      'person_alias' => db.personAlias,
      'udhaar' => db.udhaar,
      'share' => db.share,
      'reserve_entry' => db.reserveEntry,
      'manual_entry' || 'unbilled_adjustment' => db.manualEntry,
      _ => throw ConfigError('Unknown setup section'),
    };

Expression _sql(Object? v) => switch (v) {
  null => const Constant(null),
  int x => Variable<int>(x),
  bool x => Variable<bool>(x),
  String x => Variable<String>(x),
  _ => throw ConfigError('Invalid field value'),
};

Job saveSetupJob(String table, int? id, Map<String, Object?> values) =>
    (db, now) => db.transaction(() async {
      final spec = setupSections.firstWhere((s) => s.table == table);
      final allowed = spec.fields.map((f) => f.key).toSet();
      if (values.keys.any((k) => !allowed.contains(k))) {
        throw ConfigError('Unknown setup field');
      }
      final target = setupTable(db, table);
      final row = <String, Object?>{...values};
      final previous = id == null
          ? <String, dynamic>{}
          : ((await (db.select(target)
                      ..where((_) => target.columnsByName['id']!.equals(id)))
                    .getSingle()))
                .toJson();
      final merged = {...previous, ...row};
      validateSetupValues(table, merged);
      // The database needs a limit on every overdraft; 0 means not known (ADR 0004).
      if (table == 'account' &&
          merged['kind'] == 'od' &&
          merged['limit_paise'] == null) {
        row['limit_paise'] = 0;
      }
      if (table == 'manual_entry' && id == null) row['kind'] = 'cardBill';
      if (table == 'manual_entry' && values['event_on'] != null) {
        row['statement_date'] = values['event_on'];
      }
      if (table == 'unbilled_adjustment' && id == null) {
        row['kind'] = 'unbilledAdjustment';
      }
      if (id == null && target.columnsByName.containsKey('created_at')) {
        row['created_at'] = now.millisecondsSinceEpoch;
      }
      switch (table) {
        case 'account':
          await _saveTyped(db, db.account, id, row, now);
        case 'account_alias':
          await _saveTyped(db, db.accountAlias, id, row, now);
        case 'card':
          await _saveTyped(db, db.card, id, row, now);
        case 'income_source':
          await _saveTyped(db, db.incomeSource, id, row, now);
        case 'emi':
          await _saveTyped(db, db.emi, id, row, now);
        case 'card_emi_plan':
          await _saveTyped(db, db.cardEmiPlan, id, row, now);
        case 'recurring_item':
          await _saveTyped(db, db.recurringItem, id, row, now);
        case 'reserve_entry':
          await _saveTyped(db, db.reserveEntry, id, row, now);
        case 'mandate':
          await _saveTyped(db, db.mandate, id, row, now);
        case 'person':
          await _saveTyped(db, db.person, id, row, now);
        case 'person_alias':
          await _saveTyped(db, db.personAlias, id, row, now);
        case 'udhaar':
          await _saveTyped(db, db.udhaar, id, row, now);
        case 'share':
          await _saveTyped(db, db.share, id, row, now);
        case 'manual_entry':
          await _saveTyped(db, db.manualEntry, id, row, now);
        case 'unbilled_adjustment':
          await _saveTyped(db, db.manualEntry, id, row, now);
      }
      await rebuild(
        db,
        now,
      ); // Link changes must also produce a valid ledger or roll back.
    });

Future<void> _saveTyped<T extends Table, D extends DataClass>(
  LedgerDb db,
  TableInfo<T, D> table,
  int? id,
  Map<String, Object?> values,
  DateTime now,
) async {
  final row = RawValuesInsertable<D>({
    for (final e in values.entries) e.key: _sql(e.value),
  });
  if (id == null) {
    await addConfig(db, table, row);
  } else {
    await editConfig(db, table, id, row, now);
  }
}

void validateSetupValues(String table, Map<String, Object?> v) {
  if (table == 'account') {
    if (v['kind'] == 'card' &&
        (v['statement_day'] == null ||
            v['limit_mode'] == null ||
            v['due_day'] == null && v['due_gap_days'] == null)) {
      throw ConfigError(
        'A card needs a statement day, a due day or gap, and a limit mode',
      );
    }
  }
  if (table == 'income_source' &&
      v['fixed'] == true &&
      v['amount_paise'] == null) {
    throw ConfigError('Enter the estimated monthly income');
  }
  if (table == 'recurring_item' &&
      v['frequency'] == 'customDays' &&
      v['every_days'] == null) {
    throw ConfigError('Enter how many days between bills');
  }
  if (table == 'udhaar' &&
      v['return_now'] == true &&
      v['direction'] != 'taken') {
    throw ConfigError('Return now applies only to money you borrowed');
  }
  if (v['valid_from'] is String &&
      v['valid_to'] is String &&
      (v['valid_from'] as String).compareTo(v['valid_to'] as String) > 0) {
    throw ConfigError('Valid until must be on or after valid from');
  }
  if (table == 'manual_entry' &&
      v['due_date'] is String &&
      (v['due_date'] as String).compareTo(v['event_on'] as String) < 0) {
    throw ConfigError('Due date must be on or after the statement');
  }
  if (table == 'manual_entry' &&
      v['min_due_paise'] is int &&
      (v['min_due_paise'] as int) > (v['amount_paise'] as int)) {
    throw ConfigError('Minimum due cannot exceed the statement total');
  }
}

Job deleteSetupJob(String table, int id) =>
    (db, now) => db.transaction(() async {
      final (f, d) = await rebuild(db, now);
      final s = Snapshot(f, d, computeNumbers(f, d, now), [], [], null, now);
      final refs = {
        'account': {'account', 'funding', 'savings', 'cardAccount'},
        'person': {'person'},
        'recurring_item': {'recurring_item', 'reserveBill'},
        'emi': {'emi'},
      };
      for (final section in setupSections) {
        for (final field in section.fields.where(
          (x) => refs[table]?.contains(x.ref) ?? false,
        )) {
          for (final row in setupRows(s, section.table)) {
            final data = row.toJson();
            if (section.table == 'account_alias' &&
                data['valid_to'] is String &&
                (data['valid_to'] as String).compareTo(s.today) < 0) {
              continue;
            }
            if (data[field.key] == id &&
                !(section.table == table && data['id'] == id)) {
              throw ConfigError(
                'Update or remove the linked ${section.title.toLowerCase()} first',
              );
            }
          }
        }
      }
      if (table == 'account' &&
          f.manual.any((m) => m.accountId == id || m.counterAccountId == id)) {
        throw ConfigError('Remove linked hand entries and statements first');
      }
      await deleteConfig(db, setupTable(db, table), id, now);
      await rebuild(db, now);
    });

String setupRowLabel(Snapshot s, String table, DataClass row) {
  final v = row.toJson();
  if (v['name'] case final String name) return name;
  if (v['merchant'] case final String name) return name;
  if (table == 'card') {
    return '${accountName(s.f, v['account_id'] as int?)} · ${v['last4'] ?? 'Card'}';
  }
  if (table == 'account_alias') {
    return '${accountName(s.f, v['account_id'] as int?)} · ${v['mask']}';
  }
  if (table == 'person_alias') {
    return '${personName(s.f, v['person_id'] as int?)} · ${v['value']}';
  }
  if (table == 'share' || table == 'udhaar') {
    return '${personName(s.f, v['person_id'] as int?)} · ${money(v['amount_paise'] as int)}';
  }
  if (table == 'reserve_entry') {
    return '${s.f.recurring.where((r) => r.id == v['recurring_item_id']).firstOrNull?.name ?? 'Bill'} · ${money(v['amount_paise'] as int)}';
  }
  return '${accountName(s.f, v['account_id'] as int?)} · ${money((v['principal_paise'] ?? v['amount_paise'] ?? 0) as int)}';
}

Future<void> reviewSetupSuggestion(BuildContext context, Suggestion x) async {
  if ({'savings', 'od', 'card', 'salary'}.contains(x.kind)) {
    await addAccount(context, from: x);
    return;
  }
  final s = Model.of(context).snap!;
  final table = switch (x.kind) {
    'emi' => 'emi',
    'mandate' => 'mandate',
    _ => 'recurring_item',
  };
  final data = x.data;
  int? accountFor(Object? mask) => mask is String
      ? s.f.accounts
            .where((a) => s.f.masksOf(a.id).any((m) => masksMatch(m, mask)))
            .singleOrNull
            ?.id
      : null;
  final initial = <String, Object?>{
    'name': x.label,
    'amount_paise': data['amount'],
    if (table == 'emi') ...{
      'lender': data['lender'],
      'loan_ref': data['loanRef'],
      'day_of_month': data['day'],
      'debit_account_id': accountFor(data['payFromMask']),
    },
    if (table == 'recurring_item') ...{
      'kind': x.kind == 'insurance'
          ? 'insurance'
          : x.kind == 'sip'
          ? 'sip'
          : 'bill',
      'biller_ref': data['reference'] ?? data['policy'] ?? data['folio'],
      'next_due': data['nextDue'],
      'frequency': x.kind == 'insurance' ? 'yearly' : 'monthly',
    },
    if (table == 'mandate') ...{
      'merchant': data['merchant'],
      'max_amount_paise': data['max'],
    },
  };
  await openSetupEditor(
    context,
    setupSections.firstWhere((x) => x.table == table),
    initial: initial,
    messages: s.f.sms
        .where(
          (m) => (data['sourceSmsIds'] as List? ?? const []).contains(m.id),
        )
        .toList(),
  );
}

class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = Model.of(context).snap;
    return Scaffold(
      appBar: AppBar(title: const Text('Set up and edit')),
      body: s == null
          ? const SizedBox.shrink()
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'YOUR MONEY, YOUR RULES',
                  style: TextStyle(
                    letterSpacing: 1.6,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Keep your plan up to date',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                if (s.suggestions.isNotEmpty)
                  ExpansionTile(
                    title: const Text('Suggested from your SMS'),
                    subtitle: const Text(
                      'Check the received messages before adding',
                    ),
                    children: [
                      for (final x in s.suggestions)
                        ListTile(
                          title: Text(x.label),
                          subtitle: Text('Last seen ${day(x.lastSeen)}'),
                          trailing: RemoveSuggestionButton(x),
                          onTap: () => reviewSetupSuggestion(context, x),
                        ),
                    ],
                  ),
                for (final section in setupSections)
                  Card(
                    child: ListTile(
                      leading: Icon(section.icon),
                      title: Text(section.title),
                      subtitle: Text(
                        '${setupRows(s, section.table).length} saved',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => SetupListScreen(section),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

void openIncome(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) => SetupListScreen(
      setupSections.firstWhere((s) => s.table == 'income_source'),
    ),
  ),
);

Job primaryIncomeJob(int id) => (db, now) async {
  final income = await (db.select(
    db.incomeSource,
  )..where((i) => i.id.equals(id))).getSingleOrNull();
  if (income == null || income.deletedAt != null || !income.fixed) {
    throw ConfigError('Choose an income included in the forecast');
  }
  await setSetting(db, 'primary_income_id', '$id');
};

class SetupListScreen extends StatelessWidget {
  const SetupListScreen(this.section, {super.key});
  final SetupSection section;
  @override
  Widget build(BuildContext context) {
    final m = Model.of(context), s = Model.of(context).snap;
    if (s == null) return const SizedBox.shrink();
    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: m.busy
            ? null
            : () {
                if (section.table == 'account') {
                  addAccount(context);
                } else {
                  openSetupEditor(context, section);
                }
              },
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (section.help != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(section.help!),
            ),
          if (setupRows(s, section.table).isEmpty)
            const ListTile(
              title: Text('Nothing saved yet'),
              subtitle: Text('Tap Add to get started.'),
            ),
          if (section.table == 'income_source' && primaryIncome(s.f) != null)
            DropdownButtonFormField<int>(
              key: ValueKey('primary-income:${primaryIncome(s.f)!.id}'),
              initialValue: primaryIncome(s.f)!.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Income that sets your salary cycle',
                helperText: 'Other included income is added to the forecast on its own expected date.',
              ),
              items: [
                for (final i in s.f.income.where((i) => i.fixed))
                  DropdownMenuItem(value: i.id, child: Text(i.name)),
              ],
              onChanged: m.busy
                  ? null
                  : (id) async {
                      if (id != null &&
                          !await m.change(primaryIncomeJob(id)) &&
                          context.mounted) {
                        tell(context, m.error!);
                      }
                    },
            ),
          for (final row in setupRows(s, section.table))
            Card(
              child: ListTile(
                title: Text(setupRowLabel(s, section.table, row)),
                subtitle: row is IncomeSourceData
                    ? Text(
                        '${row.amountPaise == null ? 'Amount not estimated' : 'Estimated ${moneyExact(row.amountPaise!)}'} · monthly\n'
                        'Next scheduled ${day(nextExpectedIncomeDate(row, s.today))} · ${accountName(s.f, row.accountId)}\n'
                        '${row.fixed ? 'Included in forecast' : 'Excluded from forecast'}${primaryIncome(s.f)?.id == row.id ? ' · sets salary cycle' : ''}',
                      )
                    : null,
                trailing: const Icon(Icons.edit_outlined),
                onTap: m.busy
                    ? null
                    : () => openSetupEditor(context, section, row: row),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> openSetupEditor(
  BuildContext context,
  SetupSection section, {
  DataClass? row,
  Map<String, Object?> initial = const {},
  List<SmsData> messages = const [],
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        SetupEditor(section, row: row, initial: initial, messages: messages),
  ),
);

class SetupEditor extends StatefulWidget {
  const SetupEditor(
    this.section, {
    super.key,
    this.row,
    this.initial = const {},
    this.messages = const [],
  });
  final SetupSection section;
  final DataClass? row;
  final Map<String, Object?> initial;
  final List<SmsData> messages;
  @override
  State<SetupEditor> createState() => _SetupEditorState();
}

class _SetupEditorState extends State<SetupEditor> {
  final _form = GlobalKey<FormState>();
  final _fieldKeys = <String, GlobalKey>{};
  final _controllers = <String, TextEditingController>{};
  final _selected = <String, Object?>{};
  bool _saving = false;
  late final Map<String, dynamic> _old = widget.row?.toJson() ?? {};
  late final List<SetupField> _fields = widget.section.fields.where((f) {
    if (widget.section.table != 'account') return true;
    final kind = _old['kind'];
    if (kind != 'savings' && f.key == 'min_reserve_paise') return false;
    if (kind == 'card' && f.key == 'balance_basis') return false;
    if (kind != 'card' &&
        {
          'statement_day',
          'due_day',
          'due_gap_days',
          'limit_mode',
          'pay_from_account_id',
        }.contains(f.key)) {
      return false;
    }
    if (kind == 'savings' && f.key == 'limit_paise') return false;
    return true;
  }).toList();
  @override
  void initState() {
    super.initState();
    for (final f in _fields) {
      final v = _old.containsKey(f.key)
          ? _old[f.key]
          : widget.initial[f.key] ?? f.initial;
      _selected[f.key] = v;
      final text = v == null
          ? ''
          : {'money', 'positiveMoney', 'percent'}.contains(f.type)
          ? '${(v as int) ~/ 100}.${(v % 100).toString().padLeft(2, '0')}'
          : '$v';
      _controllers[f.key] = TextEditingController(text: text);
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> _options(SetupField field, Snapshot s) {
    if (field.options != null) return field.options!;
    final ref = field.ref;
    if (ref == 'institution') {
      return {for (final i in institutions.values) i.id: i.name};
    }
    if ({'account', 'funding', 'savings', 'cardAccount'}.contains(ref)) {
      return {
        for (final a in s.f.accounts.where(
          (a) =>
              ref == 'account' ||
              ref == 'funding' &&
                  (a.kind == AccountKind.savings || a.kind == AccountKind.od) ||
              ref == 'savings' && a.kind == AccountKind.savings ||
              ref == 'cardAccount' && a.kind == AccountKind.card,
        ))
          if (!(widget.section.table == 'account' && a.id == _old['id']))
            '${a.id}': a.name,
      };
    }
    if (ref == 'transaction' || ref == 'purchase') {
      return {
        for (final t in s.d.txns.values)
          if (ref != 'purchase' || t.kind == TxnKind.spend)
            t.key:
                '${day(t.date)} · ${t.merchant ?? kindWord(t.kind, inflow: inflow(t))} · ${money(t.amount)}',
      };
    }
    if (ref == 'reserveBill') {
      return {
        for (final r in s.f.recurring.where((r) => r.setAside))
          '${r.id}': r.name,
      };
    }
    if (ref != null) {
      return {
        for (final row in setupRows(s, ref))
          '${row.toJson()['id']}': setupRowLabel(s, ref, row),
      };
    }
    return {};
  }

  String? _validate(SetupField f, String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return f.required ? 'Enter ${f.label.toLowerCase()}' : null;
    if ({'money', 'positiveMoney', 'percent'}.contains(f.type)) {
      final p = RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v.replaceAll(',', ''))
          ? parsePaise(v)
          : null;
      return p == null || (f.type == 'positiveMoney' && p <= 0)
          ? 'Enter a valid ${f.type == 'positiveMoney' ? 'positive ' : ''}amount with up to two decimals'
          : null;
    }
    if (f.type == 'day' || f.type == 'positive') {
      final n = int.tryParse(v);
      return n == null || n < 1 || f.type == 'day' && n > 31
          ? f.type == 'day'
                ? 'Use a day from 1 to 31'
                : 'Use a positive whole number'
          : null;
    }
    if (f.type == 'digits' && !RegExp(r'^\d{3,}$').hasMatch(v)) {
      return 'Enter at least three digits';
    }
    if (f.type == 'date' &&
        (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v) ||
            DateTime.tryParse(v)?.toIso8601String().substring(0, 10) != v)) {
      return 'Use YYYY-MM-DD';
    }
    if (f.type == 'month' && !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(v)) {
      return 'Use YYYY-MM';
    }
    if (f.type == 'payday' &&
        v != 'last_working_day' &&
        !RegExp(r'^(?:day|calendar):([1-9]|[12]\d|3[01])$').hasMatch(v)) {
      return 'Choose an expected monthly income date';
    }
    return null;
  }

  Future<void> _save() async {
    final valid = _form.currentState!.validate();
    for (final field in _fields.where((f) => f.type != 'bool')) {
      final raw = field.ref != null || field.options != null
          ? _selected[field.key]?.toString()
          : _controllers[field.key]!.text;
      final error = _validate(field, raw);
      if (error != null) {
        final target = _fieldKeys[field.key]?.currentContext;
        if (target != null) {
          await Scrollable.ensureVisible(
            target,
            alignment: 0.1,
            duration: const Duration(milliseconds: 200),
          );
        }
        if (mounted) tell(context, error);
        return;
      }
    }
    if (!valid) {
      tell(context, 'Check the highlighted fields');
      return;
    }
    final m = Model.of(context);
    final values = <String, Object?>{};
    for (final f in _fields) {
      final raw = _controllers[f.key]!.text.trim();
      if (f.type == 'bool' || f.options != null || f.ref != null) {
        final v = _selected[f.key];
        values[f.key] =
            f.ref != null &&
                f.ref != 'institution' &&
                f.ref != 'transaction' &&
                f.ref != 'purchase' &&
                v != null
            ? int.parse('$v')
            : v;
      } else {
        values[f.key] = raw.isEmpty
            ? null
            : switch (f.type) {
                'money' || 'positiveMoney' || 'percent' => parsePaise(raw),
                'day' || 'positive' => int.parse(raw),
                _ => raw,
              };
      }
    }
    setState(() => _saving = true);
    final ok = await m.change(
      saveSetupJob(widget.section.table, _old['id'] as int?, values),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      if (Navigator.canPop(context)) Navigator.pop(context);
      tell(context, 'Saved');
    } else {
      tell(context, m.error!);
    }
  }

  Future<void> _remove() async {
    final m = Model.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove this item?'),
        content: const Text(
          'It will stop contributing to your current plan. Its saved history is kept. Linked items must be updated first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _saving = true);
    final ok = await m.change(
      deleteSetupJob(widget.section.table, _old['id'] as int),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      if (Navigator.canPop(context)) Navigator.pop(context);
      tell(context, 'Removed');
    } else {
      tell(context, m.error!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Model.of(context).snap!;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.row == null ? 'Add' : 'Edit'} · ${widget.section.title}',
        ),
      ),
      body: Form(
        key: _form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.section.help != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(widget.section.help!),
                ),
              if (widget.messages.isNotEmpty) SourceMessages(widget.messages),
              for (final f in _fields)
                Padding(
                  key: _fieldKeys.putIfAbsent(f.key, GlobalKey.new),
                  padding: const EdgeInsets.only(bottom: 18),
                  child: _field(f, s),
                ),
              FilledButton(
                onPressed: _saving || Model.of(context).busy ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save changes'),
              ),
              if (widget.row != null &&
                  !{
                    'account_alias',
                    'person_alias',
                  }.contains(widget.section.table))
                TextButton(
                  onPressed: _saving ? null : _remove,
                  child: const Text('Remove item'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(SetupField f, Snapshot s) {
    if (f.type == 'bool') {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(f.label),
        subtitle: f.help == null ? null : Text(f.help!),
        value: _selected[f.key] == true,
        onChanged: (v) => setState(() => _selected[f.key] = v),
      );
    }
    if (f.options != null || f.ref != null) {
      final options = _options(f, s);
      if (options.isEmpty &&
          {'account', 'funding', 'savings', 'cardAccount'}.contains(f.ref)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(f.label),
            const Text('Add an eligible account first, then choose it here.'),
            TextButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Add an account'),
              onPressed: Model.of(context).busy
                  ? null
                  : () => addAccount(context),
            ),
          ],
        );
      }
      final current = _selected[f.key]?.toString();
      if (current != null && !options.containsKey(current)) {
        options[current] = current == 'converted'
            ? 'Converted to money lent'
            : 'Previously saved choice';
      }
      return DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: current,
        decoration: InputDecoration(labelText: f.label, helperText: f.help),
        items: [
          if (!f.required)
            const DropdownMenuItem(value: '', child: Text('None')),
          for (final e in options.entries)
            DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        validator: (v) => f.required && (v == null || v.isEmpty)
            ? 'Choose ${f.label.toLowerCase()}'
            : null,
        onChanged: (v) => _selected[f.key] = v == '' ? null : v,
      );
    }
    if (f.type == 'payday') {
      final current = _controllers[f.key]!.text;
      final mode = current.startsWith('calendar:')
          ? 'calendar'
          : current.startsWith('day:')
          ? 'day'
          : 'last_working_day';
      final date = int.tryParse(current.split(':').last) ?? 1;
      return Column(
        children: [
          DropdownButtonFormField<String>(
            initialValue: mode,
            isExpanded: true,
            decoration: InputDecoration(labelText: f.label),
            items: const [
              DropdownMenuItem(
                value: 'last_working_day',
                child: Text('Last working day of each month'),
              ),
              DropdownMenuItem(
                value: 'calendar',
                child: Text('Same date each month'),
              ),
              DropdownMenuItem(
                value: 'day',
                child: Text('Same date, earlier if weekend'),
              ),
            ],
            onChanged: (v) => setState(
              () => _controllers[f.key]!.text = v == 'last_working_day'
                  ? v!
                  : '$v:$date',
            ),
          ),
          if (mode != 'last_working_day') ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              key: ValueKey('income-day:$mode'),
              initialValue: date,
              decoration: const InputDecoration(
                labelText: 'Day of month',
                helperText: 'Short months use their last day. Weekend adjustment does not include bank holidays.',
              ),
              items: [
                for (var i = 1; i <= 31; i++)
                  DropdownMenuItem(value: i, child: Text('Day $i')),
              ],
              onChanged: (v) =>
                  setState(() => _controllers[f.key]!.text = '$mode:$v'),
            ),
          ],
        ],
      );
    }
    return TextFormField(
      controller: _controllers[f.key],
      decoration: InputDecoration(
        labelText: f.label,
        helperText:
            f.help ??
            (f.type == 'date'
                ? 'YYYY-MM-DD'
                : f.type == 'month'
                ? 'YYYY-MM'
                : null),
        suffixIcon: f.type != 'date'
            ? null
            : IconButton(
                tooltip: 'Choose date',
                icon: const Icon(Icons.calendar_today_outlined),
                onPressed: () async {
                  final date = await showDatePicker(
                    context: context,
                    initialDate:
                        DateTime.tryParse(_controllers[f.key]!.text) ??
                        DateTime.parse(s.today),
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (date != null && mounted) {
                    setState(
                      () => _controllers[f.key]!.text = date
                          .toIso8601String()
                          .substring(0, 10),
                    );
                  }
                },
              ),
      ),
      keyboardType:
          {
            'money',
            'positiveMoney',
            'percent',
            'day',
            'positive',
            'digits',
          }.contains(f.type)
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      validator: (v) => _validate(f, v),
    );
  }
}
