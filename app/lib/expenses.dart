/// Expenses (FR-EXP): personal spending by month, and the To review queue (P22).
library;

import 'package:drift/drift.dart' show BooleanExpressionOperators, OrderingTerm;
import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'model.dart';
import 'store.dart';
import 'source_messages.dart';
import 'transactions.dart' show TxnScreen;
import 'setup_editor.dart';
import 'teach.dart' show openNotUnderstood, openMessageReview, unread;
import 'words.dart';

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class ExpensesTab extends StatefulWidget {
  const ExpensesTab(this.s, {super.key});
  final Snapshot s;
  @override
  State<ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends State<ExpensesTab> {
  late String _month = monthOf(widget.s.today);

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final from = '$_month-01';
    final (y, m) = yearMonth(_month);
    final list = expenses(
      s.f,
      s.d,
      from,
      dayOfMonth(y, m, 31),
    ).reversed.toList();
    final total = list.fold(0, (t, e) => t + e.personal);
    final categories = byCategory(list).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (s.reviews.isNotEmpty || unread(s).isNotEmpty)
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: ListTile(
              title: Text('To review: ${s.reviews.length}'),
              subtitle: const Text(
                'Check received messages and items that need attention',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openReview(context),
            ),
          ),
        Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => setState(() => _month = addMonths(_month, -1)),
            ),
            Expanded(
              child: Text(_monthName(_month), textAlign: TextAlign.center),
            ),
            IconButton(
              tooltip: 'Next month',
              icon: const Icon(Icons.chevron_right),
              onPressed: _month == monthOf(s.today)
                  ? null
                  : () => setState(() => _month = addMonths(_month, 1)),
            ),
          ],
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your spending',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  money(total),
                  style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  "Other people's shares and card bill payments are not included",
                ),
              ],
            ),
          ),
        ),
        if (categories.isNotEmpty)
          Card(
            child: ExpansionTile(
              initiallyExpanded: true,
              title: const Text('By category'),
              children: [
                for (final c in categories)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text(c.key)),
                            Text(money(c.value), style: _tabular),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            minHeight: 6,
                            value: total <= 0
                                ? 0
                                : (c.value / total).clamp(0.0, 1.0),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            'TRANSACTIONS',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        if (list.isEmpty)
          const ListTile(title: Text('No spending found this month')),
        for (final e in list)
          ListTile(
            title: Text(e.txn.merchant ?? 'Spending'),
            subtitle: Text(
              [
                day(e.txn.date),
                if (e.txn.category != null) e.txn.category!,
                if (e.txn.postings.isNotEmpty)
                  accountName(s.f, e.txn.postings.first.accountId),
                if (e.txn.eventKeys.any(
                  (k) => s.d.eventByKey[k]?.parsed.taughtAccountId != null,
                ))
                  'Counted by what you taught',
                if (e.needsReview) 'To review',
              ].join(' · '),
            ),
            trailing: Text(money(e.personal), style: _tabular),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => TxnScreen(e.txn.key)),
            ),
          ),
      ],
    );
  }
}

String _monthName(String month) {
  final label = day('$month-01');
  return '${label.substring(label.indexOf(' ') + 1)} ${month.substring(0, 4)}';
}

/// Questions with an answer on screen. The rest (messages not understood, balance gaps, cards
/// not set up) are notes: they need a parser fix or setup, not a tap.
bool answerable(Review r) => switch (r.kind) {
  ReviewKind.payeeType ||
  ReviewKind.largeCredit ||
  ReviewKind.foreignAmount ||
  ReviewKind.matchPayment => true,
  ReviewKind.paymentSource => r.subjectKey.startsWith('txn:'),
  ReviewKind.smsManualDiff => true,
  _ => false,
};

List<Review> questions(Snapshot s) => s.reviews.where(answerable).toList();

/// Notes grouped by kind, one line each: '16 bank messages were not understood…'.
List<String> notes(Snapshot s) {
  final counts = <ReviewKind, int>{};
  for (final r in s.reviews.where((r) => !answerable(r))) {
    counts.update(r.kind, (n) => n + 1, ifAbsent: () => 1);
  }
  String many(int n, String one, String more) =>
      n == 1 ? one : more.replaceAll('#', '$n');
  final unread =
      (counts.remove(ReviewKind.unknownFormat) ?? 0) +
      (counts.remove(ReviewKind.lowConfidence) ?? 0);
  final cards =
      (counts.remove(ReviewKind.newCard) ?? 0) +
      (counts.remove(ReviewKind.ambiguousCard) ?? 0);
  return [
    if (unread > 0)
      many(
        unread,
        'A bank message was not understood, so it is not counted.',
        '# bank messages were not understood, so they are not counted.',
      ),
    if (counts.remove(ReviewKind.missingTxn) case final n?)
      many(
        n,
        'A balance in SMS differs from what the messages add up to: money moved without an SMS.',
        '# times a balance in SMS differed from what the messages add up to: money moved without an SMS.',
      ),
    if (cards > 0)
      many(
        cards,
        'A card in your SMS is not set up.',
        '# cards in your SMS are not set up.',
      ),
    if (counts.remove(ReviewKind.newAccount) case final n?)
      many(
        n,
        'An account in your SMS is not set up.',
        '# accounts in your SMS are not set up.',
      ),
    if (counts.remove(ReviewKind.unknownSender) case final n?)
      many(
        n,
        'A sender is not a known bank yet.',
        '# senders are not known banks yet.',
      ),
    for (final r in s.reviews.where(
      (r) => !answerable(r) && counts.containsKey(r.kind),
    ))
      _describe(s, r),
  ];
}

void openReview(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const ReviewScreen()),
);

// ---------------------------------------------------------------- review (P22)

/// Jobs are top-level so they carry only their arguments into the background isolate.
Job answerJob(String key, Object? value) => (db, now) async {
  await answerReview(db, key, value, now);
};

Job undoJob(String key) => (db, now) async {
  final last =
      await (db.select(db.userAnswer)
            ..where((a) => a.subjectKey.equals(key) & a.undoneAt.isNull())
            ..orderBy([(a) => OrderingTerm.desc(a.id)])
            ..limit(1))
          .getSingleOrNull();
  if (last != null) await undoAnswer(db, last.id, now);
};

/// Lending or borrowing: the payment becomes udhaar with [person] (an id, or a new name).
Job udhaarJob(Txn t, TxnKind purpose, Object person) => (db, now) async {
  final id = person is int
      ? person
      : await addConfig(
          db,
          db.person,
          PersonCompanion.insert(name: person as String, createdAt: now),
        );
  await classifyTxn(db, t, purpose, now, personId: id, term: UdhaarTerm.long);
};

Job undoUdhaarJob(String txnKey) => (db, now) async {
  for (final u in await (db.select(
    db.udhaar,
  )..where((u) => u.fundingTxnKey.equals(txnKey))).get()) {
    if (u.deletedAt == null) await deleteConfig(db, db.udhaar, u.id, now);
  }
};

class ReviewScreen extends StatelessWidget {
  const ReviewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Model.of(context).snap!;
    final items = questions(s);
    final other = notes(s);
    return Scaffold(
      appBar: AppBar(title: const Text('To review')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (items.isEmpty && other.isEmpty && unread(s).isEmpty)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'No questions. This does not mean every balance is confirmed: check Balances for that.',
              ),
            ),
          for (final r in items) ReviewCard(s, r),
          if (unread(s).isNotEmpty)
            Card(
              child: ListTile(
                title: Text('Messages not understood: ${unread(s).length}'),
                subtitle: const Text('Teach the app to read them'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openNotUnderstood(context),
              ),
            ),
          if (other.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Also noticed'),
              subtitle: const Text(
                'Check these against your bank or update your setup',
              ),
              children: [
                for (final text in other)
                  ListTile(dense: true, title: Text(text)),
                ExpansionTile(
                  title: const Text('Details and received messages'),
                  children: [
                    for (final r in s.reviews.where((r) => !answerable(r)))
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_describe(s, r)),
                            SourceMessages(reviewMessages(s, r)),
                            TextButton(
                              onPressed: () {
                                if (r.kind == ReviewKind.lowConfidence ||
                                    r.kind == ReviewKind.unknownFormat) {
                                  final messages = reviewMessages(s, r);
                                  if (messages.isNotEmpty) {
                                    openMessageReview(context, messages.last);
                                  }
                                } else if (r.kind == ReviewKind.unknownSender) {
                                  openNotUnderstood(context);
                                } else {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const SetupScreen(),
                                    ),
                                  );
                                }
                              },
                              child: Text(
                                r.kind == ReviewKind.lowConfidence ||
                                        r.kind == ReviewKind.unknownFormat
                                    ? 'Review message'
                                    : r.kind == ReviewKind.unknownSender
                                    ? 'Review messages'
                                    : 'Open setup',
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class ReviewCard extends StatelessWidget {
  const ReviewCard(this.s, this.r, {super.key});
  final Snapshot s;
  final Review r;

  /// Stores [value] as the answer under [key] (this question's own by default), with Undo.
  Future<void> _answer(
    BuildContext context,
    Object? value,
    String said, {
    String? key,
  }) async {
    final m = Model.of(context);
    final subject = key ?? r.subjectKey;
    if (await m.change(answerJob(subject, value))) {
      if (context.mounted) {
        tell(context, said, undo: () => m.change(undoJob(subject)));
      }
    } else if (context.mounted) {
      tell(context, m.error!);
    }
  }

  Future<void> _udhaar(BuildContext context, Txn t, TxnKind purpose) async {
    final m = Model.of(context);
    final person = await pickPerson(context, s.f);
    if (person == null || !context.mounted) return;
    if (await m.change(udhaarJob(t, purpose, person))) {
      if (context.mounted) {
        tell(
          context,
          purpose == TxnKind.lending
              ? 'Recorded as money lent'
              : 'Recorded as money borrowed',
          undo: () => m.change(undoUdhaarJob(t.key)),
        );
      }
    } else if (context.mounted) {
      tell(context, m.error!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = r.payload;
    final t = s.d.txns[p['txn']];
    final amount = money(p['amount'] as int? ?? t?.amount ?? 0);
    final when = t == null ? '' : ' on ${day(t.date)}';
    final account = t == null || t.postings.isEmpty
        ? ''
        : ' · ${accountName(s.f, t.postings.first.accountId)}';
    final busy = Model.of(context).busy;

    Widget choice(String label, VoidCallback onTap) =>
        OutlinedButton(onPressed: busy ? null : onTap, child: Text(label));

    final (String question, List<Widget> answers) = switch (r.kind) {
      ReviewKind.payeeType when p['direction'] == 'out' => (
        'You paid $amount to ${p['vpa'] ?? personName(s.f, p['person'] as int?)}$when$account. What was it?',
        [
          choice(
            'Spending',
            () => _answer(context, {'purpose': 'spend'}, 'Counted as spending'),
          ),
          choice(
            'To my own account',
            () => _answer(context, {
              'purpose': 'transfer',
            }, 'Counted as your own transfer'),
          ),
          if (t != null)
            choice('Lent money', () => _udhaar(context, t, TxnKind.lending)),
          choice(
            'Paid back what I owed',
            () => _answer(context, {
              'purpose': 'repayment',
            }, 'Counted as paying back'),
          ),
        ],
      ),
      ReviewKind.payeeType || ReviewKind.largeCredit => (
        'You received $amount from ${p['vpa'] ?? p['from'] ?? personName(s.f, p['person'] as int?)}$when$account. '
            'What was it?',
        [
          choice(
            'Income',
            () => _answer(context, {'purpose': 'income'}, 'Counted as income'),
          ),
          choice(
            'From my own account',
            () => _answer(context, {
              'purpose': 'transfer',
            }, 'Counted as your own transfer'),
          ),
          if (t != null)
            choice('Borrowed', () => _udhaar(context, t, TxnKind.borrowing)),
          choice(
            'Paid back to me',
            () => _answer(context, {
              'purpose': 'collection',
            }, 'Counted as money paid back'),
          ),
          choice(
            'Refund',
            () =>
                _answer(context, {'purpose': 'refund'}, 'Counted as a refund'),
          ),
        ],
      ),
      ReviewKind.foreignAmount => (
        'A card payment of ${p['currency']} ${((p['amountMinor'] as int? ?? 0) / 100).toStringAsFixed(2)}. '
            'How much was it in rupees? Your card app shows it.',
        [
          choice('Enter rupee amount', () async {
            final paise = await askAmount(context, 'Amount in rupees');
            if (paise != null && context.mounted) {
              await _answer(context, paise, 'Rupee amount saved');
            }
          }),
        ],
      ),
      ReviewKind.paymentSource
          when r.subjectKey.endsWith(':source') &&
              r.subjectKey.startsWith('txn:') =>
        (
          'A card bill payment of $amount$when. Which account paid it?',
          [
            for (final a in s.f.accounts.where(
              (a) => a.kind == AccountKind.savings,
            ))
              choice(
                a.name,
                () =>
                    _answer(context, {'account': a.id}, 'Paid from ${a.name}'),
              ),
            choice(
              'Not from my accounts',
              () => _answer(context, 'other', 'Noted'),
            ),
          ],
        ),
      ReviewKind.paymentSource when r.subjectKey.endsWith(':thirdParty') => (
        'Someone else paid $amount to your card$when. Noted?',
        [choice('Yes, noted', () => _answer(context, 'noted', 'Noted'))],
      ),
      ReviewKind.matchPayment => (
        'A card bill payment of ${money(t?.amount ?? 0)}$when. Is it the same as one of these bank debits?',
        [
          for (final k in (p['candidates'] as List).cast<String>())
            if (s.d.txns[k] case final c?)
              choice(
                '${day(c.date)} · ${c.postings.isEmpty ? '' : accountName(s.f, c.postings.first.accountId)}',
                () => _answer(context, k, 'Linked as one payment'),
              ),
          choice(
            'No, different',
            () => _answer(context, 'none', 'Kept separate'),
          ),
        ],
      ),
      ReviewKind.smsManualDiff => (
        'You added $amount by hand. A bank SMS could be the same money. Confirm a match or keep them separate. '
            '${p['manualPending'] == true ? 'Until then, only the bank credit is counted.' : 'Until then, both are counted.'}',
        [
          for (final (i, k) in (p['candidates'] as List).cast<String>().indexed)
            SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Candidate ${i + 1}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  SourceMessages(
                    s.d.txns[k] == null
                        ? const []
                        : s.f.sms
                              .where(
                                (m) => smsOf(
                                  s.d,
                                  s.d.txns[k]!,
                                ).any((e) => e.smsId == m.id),
                              )
                              .toList(),
                  ),
                  choice(
                    'SMS of ${day((p['dates'] as List)[i] as String)}',
                    () => _answer(
                      context,
                      p['manual'],
                      'Matched to your entry',
                      key: sameKey(k),
                    ),
                  ),
                ],
              ),
            ),
          choice(
            'None of these',
            () => _answer(context, 'none', 'Counted separately'),
          ),
        ],
      ),
      _ => (_describe(s, r), const <Widget>[]),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(question),
            if (r.kind != ReviewKind.smsManualDiff)
              SourceMessages(reviewMessages(s, r)),
            if (answers.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: answers),
            ],
          ],
        ),
      ),
    );
  }
}

/// Questions the app can't answer on screen yet: say what happened in plain words.
String _describe(Snapshot s, Review r) {
  final p = r.payload;
  String acct() => accountName(s.f, p['account'] as int?);
  return switch (r.kind) {
    ReviewKind.missingTxn =>
      '${acct()}: the balance in SMS differs from what the messages add up to. '
          'Unexplained difference ${money((p['difference'] ?? p['amount'] ?? 0) as int)}.',
    ReviewKind.snapshotConflict =>
      '${acct()}: the bill in SMS differs from the starting balance you entered.',
    ReviewKind.confirmEstimatedBill =>
      '${acct()}: this bill is an estimate. Check it against your card app.',
    ReviewKind.emiSchedule =>
      '${acct()}: a purchase was converted to EMI. Add its plan in Set up and edit.',
    ReviewKind.emiChanged => 'An EMI amount changed this month.',
    ReviewKind.emiMatch => 'An EMI payment could belong to more than one loan.',
    ReviewKind.newCard ||
    ReviewKind.ambiguousCard => 'A card in your SMS is not set up yet.',
    ReviewKind.newAccount => 'An account in your SMS is not set up yet.',
    ReviewKind.unknownSender =>
      'Messages from ${p['sender'] ?? 'a sender'} are not from a known bank yet.',
    ReviewKind.unknownFormat || ReviewKind.lowConfidence =>
      'A message from ${p['sender'] ?? 'your bank'} was not understood, so it is not counted.',
    ReviewKind.smsManualDiff =>
      'A bank SMS may match something you added by hand.',
    ReviewKind.mandateRevoked => 'An AutoPay was cancelled.',
    ReviewKind.odRate =>
      '${acct()}: the interest rate is not known, so its interest is an estimate.',
    ReviewKind.matchCollection => 'Money paid back is more than what was owed.',
    ReviewKind.refundAllocation => 'A refund exceeds the remaining purchase amount. Check the refund and purchase; the extra credit is not subtracted from spending.',
    _ => 'Something needs checking.',
  };
}

/// An existing person's id, or a new person's name.
Future<Object?> pickPerson(BuildContext context, Facts f) {
  final name = TextEditingController();
  return showDialog<Object>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Who?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final p in f.persons)
              ListTile(
                title: Text(p.name),
                onTap: () => Navigator.pop(context, p.id),
              ),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Someone new'),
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
          onPressed: () => Navigator.pop(
            context,
            name.text.trim().isEmpty ? null : name.text.trim(),
          ),
          child: const Text('Add person'),
        ),
      ],
    ),
  );
}

/// Rupees typed by the user, in paise; null if cancelled.
Future<int?> askAmount(BuildContext context, String label, {int? initial}) {
  final c = TextEditingController(
    text: initial == null ? '' : (initial / 100).toStringAsFixed(2),
  );
  return showDialog<int>(
    context: context,
    builder: (context) => AlertDialog(
      content: TextField(
        controller: c,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, prefixText: '₹ '),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, parsePaise(c.text.trim())),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
