/// Teaching the app a message (roadmap M2): messages not understood, the teach flow with its
/// preview, the messages taught so far, and sharing message shapes. The engine (teach.dart) builds
/// and applies the formats; this file only shows them.
library;

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'accounts.dart' show addAccount;
import 'expenses.dart' show answerJob, undoJob;
import 'model.dart';
import 'platform.dart' as platform;
import 'store.dart';
import 'words.dart';

final _unread = Expando<List<SmsData>>();
final _sameKind = Expando<List<(TaughtFormat, SmsData, TaughtFormat)>>();
final _suggestions = Expando<Map<int, Parsed>>();

/// Worked out once per snapshot.
List<SmsData> unread(Snapshot s) => _unread[s] ??= notUnderstood(s.f, s.d);
List<(TaughtFormat, SmsData, TaughtFormat)> sameKindAsks(Snapshot s) =>
    _sameKind[s] ??= sameKindQuestions(s.f, s.d);

Parsed? _suggestion(Snapshot s, SmsData sms) => (_suggestions[s] ??= {
  for (final e in s.d.events)
    if (e.smsId != null && e.parsed.templateId == 'generic') e.smsId!: e.parsed,
})[sms.id];

String _suggestionWords(Parsed p) =>
    '${moneyExact(p.amountPaise!)} · ${switch (p.type) {
      EventType.accountCredit || EventType.cardRefund => 'Money in',
      _ => 'Money out',
    }}';

/// Top-level jobs carry only their arguments into the background isolate.
Job saveFormatJob(TaughtFormat t) => (db, now) async {
  await saveFormat(db, t, now);
};

Job deleteFormatJob(int id, {bool undo = false}) =>
    (db, now) => deleteFormat(db, id, now, undo: undo);

/// 'Money out of ICICI Savings'; [lower] for the middle of a sentence.
String directionWords(Facts f, Direction d, int account, {bool lower = false}) {
  final words = d == Direction.outflow ? 'Money out of' : 'Money into';
  return '${lower ? words.toLowerCase() : words} ${accountName(f, account)}';
}

void openNotUnderstood(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const NotUnderstoodScreen()),
);

void openTaught(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const TaughtScreen()),
);

Future<void> _teach(
  BuildContext context,
  SmsData sms, {
  TaughtFormat? editing,
}) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => TeachScreen(sms, editing: editing)),
);

Future<void> openMessageReview(BuildContext context, SmsData sms) =>
    _teach(context, sms);

// ---------------------------------------------------------------- messages not understood

class NotUnderstoodScreen extends StatefulWidget {
  const NotUnderstoodScreen({super.key});
  @override
  State<NotUnderstoodScreen> createState() => _NotUnderstoodScreenState();
}

class _NotUnderstoodScreenState extends State<NotUnderstoodScreen> {
  final _paste = TextEditingController();

  void _find(Snapshot s, String text) {
    final found = findSms(s.f, text);
    _paste.clear(); // the pasted text is never kept
    if (found == null) {
      return tell(context, 'Not found among the bank messages on this phone');
    }
    if (!unread(s).contains(found)) {
      return tell(context, 'The app already reads this message');
    }
    _teach(context, found);
  }

  Future<void> _same(TaughtFormat widened, SmsData sms, bool yes) async {
    final m = Model.of(context);
    final ok = await m.change(
      yes ? saveFormatJob(widened) : answerJob(notSameKindKey(sms), 'no'),
    );
    if (mounted) {
      tell(
        context,
        ok ? (yes ? 'Counted like the message you taught' : 'Noted') : m.error!,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final s = m.snap!;
    final bySender = <String, List<SmsData>>{};
    for (final x in unread(s)) {
      (bySender[senderHeader(x.sender)] ??= []).add(x);
    }
    final senders = bySender.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Messages not understood'),
        actions: [
          if (senders.isNotEmpty)
            IconButton(
              tooltip: 'Share message shapes',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => shareShapes(context, _shapes(senders)),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const Text(
            "These look like bank messages, but the app can't read them yet, so they are not counted. "
            'Teach it one and it counts every message like it from that sender.',
          ),
          TextField(
            controller: _paste,
            decoration: InputDecoration(
              labelText: 'Paste a message to find it',
              suffixIcon: IconButton(
                tooltip: 'Find',
                icon: const Icon(Icons.search),
                onPressed: () => _find(s, _paste.text),
              ),
            ),
            onSubmitted: (t) => _find(s, t),
          ),
          for (final (t, sms, widened) in sameKindAsks(s))
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Same kind as before?',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(sms.body),
                    const SizedBox(height: 8),
                    Text(
                      'Count it like the message you taught from ${t.header} '
                      '(${directionWords(s.f, t.direction, t.accountId, lower: true)})?',
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: m.busy
                              ? null
                              : () => _same(widened, sms, true),
                          child: const Text('Yes, count it'),
                        ),
                        OutlinedButton(
                          onPressed: m.busy
                              ? null
                              : () => _same(widened, sms, false),
                          child: const Text('No'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (senders.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text('Every bank message is understood.'),
            ),
          for (final MapEntry(key: header, value: list) in senders)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(header),
              subtitle: Text(
                list.length == 1 ? '1 message' : '${list.length} messages',
              ),
              children: [
                for (final x in list.take(50))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      x.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        when(x.receivedAt, s.today),
                        if (_suggestion(s, x) case final p?)
                          'Suggested: ${_suggestionWords(p)}',
                      ].join('\n'),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _teach(context, x),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Up to three different shapes per sender, most frequent senders first.
String _shapes(List<MapEntry<String, List<SmsData>>> senders) => [
  'Bank messages the app could not read. Digits, names and UPI IDs are removed.',
  for (final MapEntry(key: header, value: list) in senders.take(20)) ...[
    '',
    'From $header (${list.length})',
    ...list.map((x) => messageShape(x.body)).toSet().take(3),
  ],
].join('\n');

/// Shows exactly what would be shared, then Android's share sheet.
Future<void> shareShapes(BuildContext context, String text) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Share message shapes'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This text is all that is shared, so the app can learn to read these messages in a new version. '
              'Nothing else leaves the phone.',
            ),
            const SizedBox(height: 12),
            SelectableText(text),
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
          child: const Text('Share'),
        ),
      ],
    ),
  );
  if (ok == true) await platform.share(text);
}

// ---------------------------------------------------------------- teach one message

/// One screen, top to bottom: the message (tap a number for the amount, words for the shop or
/// person), money out or in, the account, then what saving would count. What the app could read
/// itself is filled in to check, never saved without the user pressing Save.
class TeachScreen extends StatefulWidget {
  const TeachScreen(this.sms, {super.key, this.editing});
  final SmsData sms;

  /// The saved format being changed, if any.
  final TaughtFormat? editing;
  @override
  State<TeachScreen> createState() => _TeachScreenState();
}

class _TeachScreenState extends State<TeachScreen> {
  late Direction? _direction = widget.editing?.direction;
  late int? _account = widget.editing?.accountId;
  late Span? _amount = widget.editing?.amount;
  late Span? _merchant = widget.editing?.merchant;
  bool _filled = false;

  /// Preview for the current choices, kept while they don't change.
  (Object, TaughtFormat?, List<(SmsData, Parsed)>)? _preview;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filled || widget.editing != null) return;
    _filled = true;
    final s = Model.of(context).snap!;
    final body = widget.sms.body;
    if (_suggestion(s, widget.sms) case final p?) {
      _direction = switch (p.type) {
        EventType.accountCredit || EventType.cardRefund => Direction.inflow,
        _ => Direction.outflow,
      };
      if (p.amountStart case final start?) {
        _amount = _wordsOver(start, p.amountEnd!);
      }
      final i = p.merchant == null ? -1 : body.indexOf(p.merchant!);
      if (i >= 0) _merchant = _wordsOver(i, i + p.merchant!.length);
    }
    // The account the message's digits name at this bank; never a guess across banks.
    final inst = institutionFor(widget.sms.sender)?.id;
    final printed = masks(body);
    final named = s.f.accounts.where(
      (a) =>
          a.institution == inst &&
          s.f.masksOf(a.id).any((m) => printed.any((x) => masksMatch(m, x))),
    );
    if (named.length == 1) _account = named.single.id;
  }

  /// The whole words covering [start, end): what a tap would have marked.
  Span? _wordsOver(int start, int end) {
    final hit = words(widget.sms.body)
        .where((w) => w.start < end && start < w.end);
    return hit.isEmpty ? null : (start: hit.first.start, end: hit.last.end);
  }

  (TaughtFormat?, List<(SmsData, Parsed)>) _draft(Snapshot s) {
    final key = (s, _direction, _account, _amount, _merchant);
    if (_preview case (final k, final t, final list) when k == key) {
      return (t, list);
    }
    TaughtFormat? t;
    if (_direction != null && _account != null && _amount != null) {
      try {
        t = teach(
          s.f,
          widget.sms,
          id: widget.editing?.id,
          accountId: _account!,
          direction: _direction!,
          amount: _amount!,
          merchant: _merchant,
          wide: widget.editing?.wide ?? const [],
        );
      } on ConfigError {
        t = null;
      }
    }
    final list = t == null ? <(SmsData, Parsed)>[] : preview(s.f, t);
    _preview = (key, t, list);
    return (t, list);
  }

  /// A number marks the amount; other words mark the shop or person (tap again to clear).
  void _tap(Word w) => setState(() {
    if (RegExp(r'\d').hasMatch(w.text) && !_inside(w, _merchant)) {
      _amount = (start: w.start, end: w.end);
      return;
    }
    final m = _merchant;
    if (m == null) {
      _merchant = (start: w.start, end: w.end);
    } else if (w.start >= m.start && w.end <= m.end) {
      _merchant = null;
    } else {
      _merchant = (
        start: w.start < m.start ? w.start : m.start,
        end: w.end > m.end ? w.end : m.end,
      );
    }
  });

  static bool _inside(Word w, Span? span) =>
      span != null && w.start < span.end && span.start < w.end;

  /// For a bank the app has no account for yet: its digits from this message, then picked here.
  Future<void> _addAccount() async {
    final id = await addAccount(
      context,
      digits: masks(widget.sms.body).firstOrNull ?? '',
    );
    if (id != null && mounted) setState(() => _account = id);
  }

  Future<void> _save(TaughtFormat t) async {
    final m = Model.of(context);
    if (await m.change(saveFormatJob(t))) {
      if (!mounted) return;
      Navigator.pop(context);
      tell(context, 'Saved. Messages like it are counted by what you taught.');
    } else if (mounted) {
      tell(context, m.error!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    final s = m.snap!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = widget.sms.body;
    final header = senderHeader(widget.sms.sender);
    final (draft, matches) = _draft(s);
    final earlier = matches
        .where((x) => s.d.history(_account, x.$1.receivedAt))
        .length;
    Widget heading(String n, String text) => Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      child: Text('$n  $text', style: theme.textTheme.titleMedium),
    );
    Widget swatch(Color c, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: c,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(child: Text(label, style: theme.textTheme.bodySmall)),
      ],
    );
    final missing = [
      if (_amount == null) 'Tap the amount in the message',
      if (_direction == null) 'Choose money out or money in',
      if (_account == null) 'Choose the account',
    ];
    final amountText = _amount == null
        ? null
        : body.substring(_amount!.start, _amount!.end);
    final merchantText = _merchant == null
        ? null
        : body.substring(_merchant!.start, _merchant!.end);
    final ready = draft != null && matches.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.editing == null
              ? 'Teach this message'
              : 'Change what you taught',
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: !ready || m.busy ? null : () => _save(draft),
            child: Text(
              matches.length > 1 ? 'Save and count them' : 'Save and count it',
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Text(
            "Show the app what this message means. It will then read every message like it from $header.",
          ),
          heading('1', 'Tap the amount and who it was with'),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$header · ${when(widget.sms.receivedAt, s.today)}',
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 2,
                    runSpacing: 6,
                    children: [
                      for (final w in words(body))
                        Material(
                          key: ValueKey('word:${w.start}'),
                          color: _inside(w, _amount)
                              ? colors.primaryContainer
                              : _inside(w, _merchant)
                              ? colors.tertiaryContainer
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => _tap(w),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 6,
                              ),
                              child: Text(
                                w.text,
                                style:
                                    _inside(w, _amount) || _inside(w, _merchant)
                                    ? const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      swatch(colors.primaryContainer, 'Amount'),
                      swatch(
                        colors.tertiaryContainer,
                        'Shop or person (optional)',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Tap a number for the amount. Tap the words of the shop or person, so messages with other names count too.',
            style: theme.textTheme.bodySmall,
          ),
          heading('2', 'Money out or money in?'),
          SegmentedButton<Direction>(
            emptySelectionAllowed: true,
            segments: const [
              ButtonSegment(
                value: Direction.outflow,
                icon: Icon(Icons.arrow_upward),
                label: Text('Money out'),
              ),
              ButtonSegment(
                value: Direction.inflow,
                icon: Icon(Icons.arrow_downward),
                label: Text('Money in'),
              ),
            ],
            selected: {?_direction},
            onSelectionChanged: (v) =>
                setState(() => _direction = v.firstOrNull),
          ),
          heading('3', 'Which account?'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in s.f.accounts)
                ChoiceChip(
                  label: Text(a.name),
                  selected: _account == a.id,
                  onSelected: (on) =>
                      setState(() => _account = on ? a.id : null),
                ),
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: Text(
                  s.f.accounts.isEmpty ? 'Add the account' : 'Add an account',
                ),
                onPressed: m.busy ? null : _addAccount,
              ),
            ],
          ),
          const SizedBox(height: 24),
          Card(
            margin: EdgeInsets.zero,
            color: ready ? colors.secondaryContainer : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'What will be counted',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (missing.isNotEmpty)
                    for (final x in missing)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.radio_button_unchecked,
                              size: 18,
                              color: colors.outline,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(x)),
                          ],
                        ),
                      )
                  else if (draft == null || matches.isEmpty)
                    const Text(
                      'Nothing yet: the app already reads this message, or the marked amount does not fit it. Tap the amount again.',
                    )
                  else ...[
                    Text(
                      [
                        '${amountText!} ${_direction == Direction.outflow ? 'out of' : 'into'} ${accountName(s.f, _account)}',
                        ?merchantText,
                      ].join(' · '),
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${matches.length == 1 ? 'Only this message' : 'This message and ${matches.length - 1} more'} '
                      'from ${draft.header}: ${directionWords(s.f, draft.direction, draft.accountId, lower: true)}.',
                    ),
                    if (matches.length == 1 && _merchant == null)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Only messages with exactly these words match. Tap the shop or person in the message so messages with other names count too.',
                        ),
                      ),
                    if (earlier > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          '$earlier of them are from before the starting balance: kept, but they do not change your numbers.',
                        ),
                      ),
                    for (final (x, p) in matches.take(4))
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          [
                            moneyExact(p.amountPaise ?? 0),
                            ?p.merchant,
                          ].join(' · '),
                        ),
                        subtitle: Text(day(kolkataDate(x.receivedAt))),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- messages taught

class TaughtScreen extends StatelessWidget {
  const TaughtScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Model.of(context).snap!;
    final list = taughtFormats(s.f);
    return Scaffold(
      appBar: AppBar(title: const Text('Messages you taught')),
      body: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          if (list.isEmpty)
            const ListTile(
              title: Text(
                'Nothing yet. Teach the app from Messages not understood.',
              ),
            ),
          for (final t in list)
            ListTile(
              title: Text('From ${t.header}'),
              subtitle: Text(
                '${directionWords(s.f, t.direction, t.accountId)} · ${countedBy(s.d, t.id!).length} counted',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => TaughtDetailScreen(t.id!)),
              ),
            ),
        ],
      ),
    );
  }
}

class TaughtDetailScreen extends StatelessWidget {
  const TaughtDetailScreen(this.id, {super.key});
  final int id;

  Future<void> _notThisOne(BuildContext context, SmsData sms) async {
    final m = Model.of(context);
    final key = notThisOneKey(sms);
    final ok = await m.change(answerJob(key, 'no'));
    if (context.mounted) {
      tell(
        context,
        ok ? 'Not counted' : m.error!,
        undo: ok ? () => m.change(undoJob(key)) : null,
      );
    }
  }

  Future<void> _delete(BuildContext context) async {
    final m = Model.of(context);
    final ok = await m.change(deleteFormatJob(id));
    if (!context.mounted) return;
    if (ok) Navigator.pop(context);
    tell(
      context,
      ok ? 'Deleted. Its messages are not counted any more.' : m.error!,
      undo: ok ? () => m.change(deleteFormatJob(id, undo: true)) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = Model.of(context).snap!;
    final t = taughtFormats(s.f).where((t) => t.id == id).firstOrNull;
    if (t == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Deleted')),
      );
    }
    final sms = {for (final x in s.f.sms) x.id: x};
    final counted = countedBy(s.d, id).toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    final busy = Model.of(context).busy;
    return Scaffold(
      appBar: AppBar(title: Text('From ${t.header}')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(directionWords(s.f, t.direction, t.accountId)),
          Card(
            margin: const EdgeInsets.symmetric(vertical: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(t.example.body),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => _teach(context, t.example, editing: t),
                child: const Text('Change'),
              ),
              OutlinedButton(
                onPressed: () => shareShapes(
                  context,
                  'A bank message taught on the phone. Digits, names and UPI IDs are removed.\n\n'
                  'From ${t.header}: ${t.direction == Direction.outflow ? 'money out of' : 'money into'} '
                  '${switch (s.f.account(t.accountId)?.kind) {
                    AccountKind.card => 'a card',
                    AccountKind.od => 'an overdraft',
                    _ => 'a bank account',
                  }}\n'
                  '${messageShape(t.example.body, amount: t.amount, merchant: t.merchant)}',
                ),
                child: const Text('Share its shape'),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => _delete(context),
                child: const Text('Delete'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 4),
            child: Text(
              'Counted by what you taught (${counted.length})',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          for (final e in counted.take(50))
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text([money(e.amount), ?e.parsed.merchant].join(' · ')),
              subtitle: Text(
                [
                  day(e.date),
                  if (s.d.history(e.accountId, e.at))
                    'before the starting balance',
                ].join(' · '),
              ),
              trailing: sms[e.smsId] == null
                  ? null
                  : TextButton(
                      onPressed: busy
                          ? null
                          : () => _notThisOne(context, sms[e.smsId]!),
                      child: const Text('Not this one'),
                    ),
            ),
        ],
      ),
    );
  }
}
