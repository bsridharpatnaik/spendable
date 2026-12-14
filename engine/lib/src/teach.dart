/// Teaching the app a message (roadmap M2, §5a). The user marks one example SMS: money in or out,
/// which account, the amount and optionally the shop or person. The app turns it into a format for
/// that sender only, saved as a learned rule (the user's own fact, like an answer) and tried on every
/// rebuild after the bundled templates and before the low-confidence guess.
///
/// Decided 2026-10-16 (roadmap §8): matches count as soon as the user confirms the preview. To ask
/// for the first few instead, make [Taught.parse] return them below [reviewThreshold] until answered.
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import 'config.dart';
import 'db/ledger_db.dart';
import 'ledger/facts.dart';
import 'ledger/model.dart';
import 'parse/classify.dart';
import 'parse/extract.dart';
import 'parse/senders.dart';
import 'parse/templates.dart';

/// Character offsets in a message body.
typedef Span = ({int start, int end});

/// A run of text without spaces: what the teach screen lets the user tap.
typedef Word = ({int start, int end, String text});

List<Word> words(String body) => [
  for (final m in RegExp(r'\S+').allMatches(body)) (start: m.start, end: m.end, text: m[0]!),
];

/// "Not this one" (answer 'no'): no taught format counts this SMS.
String notThisOneKey(SmsData s) => 'sms:${s.fingerprint}:taught';

/// "Not the same kind": stop offering to widen a format for this SMS.
String notSameKindKey(SmsData s) => 'sms:${s.fingerprint}:sameKind';

class TaughtFormat {
  const TaughtFormat({
    this.id,
    required this.example,
    required this.accountId,
    required this.direction,
    required this.amount,
    this.merchant,
    this.wide = const [],
    required this.pattern,
  });

  /// The learned rule; null until saved.
  final int? id;
  final SmsData example;
  final int accountId;
  final Direction direction;

  /// In [example]'s body: the tapped amount word, the tapped shop or person words, and spans
  /// widened to any text by "Same kind as before?".
  final Span amount;
  final Span? merchant;
  final List<Span> wide;

  /// Template syntax (templates.dart), built by [teach].
  final String pattern;

  String get header => senderHeader(example.sender);
}

/// A format from one example. Throws [ConfigError] when the tapped word holds no amount.
TaughtFormat teach(
  Facts f,
  SmsData example, {
  int? id,
  required int accountId,
  required Direction direction,
  required Span amount,
  Span? merchant,
  List<Span> wide = const [],
}) {
  final account = f.account(accountId);
  if (account == null) throw ConfigError('Pick the account');
  final pattern = _generalise(
    example.body,
    amount,
    merchant,
    wide,
    f.masksOf(accountId),
    account.kind == AccountKind.card,
  );
  return TaughtFormat(
    id: id,
    example: example,
    accountId: accountId,
    direction: direction,
    amount: amount,
    merchant: merchant,
    wide: wide,
    pattern: pattern,
  );
}

Taught matcher(Facts f, TaughtFormat t) => Taught(
  t.id,
  t.header,
  t.pattern,
  type: taughtEventType(f.account(t.accountId)!.kind, t.direction),
  accountId: t.accountId,
  masks: f.masksOf(t.accountId),
);

/// Saved formats, oldest first.
List<TaughtFormat> taughtFormats(Facts f) {
  final rules = f.rules.where((r) => r.kind == RuleKind.taughtFormat).toList();
  if (rules.isEmpty) return const [];
  final sms = {for (final s in f.sms) 'sms:${s.fingerprint}': s};
  Span span(Object? j) => (start: (j as List)[0] as int, end: j[1] as int);
  final out = <TaughtFormat>[];
  for (final r in rules) {
    final match = jsonDecode(r.matchJson) as Map, action = jsonDecode(r.actionJson) as Map;
    final example = sms[match['example']];
    if (example == null) continue; // stored SMS are only removed with all data
    out.add(
      TaughtFormat(
        id: r.id,
        example: example,
        accountId: action['account'] as int,
        direction: Direction.values.byName(action['direction'] as String),
        amount: span(match['amount']),
        merchant: match['merchant'] == null ? null : span(match['merchant']),
        wide: [for (final w in match['wide'] as List? ?? const []) span(w)],
        pattern: match['pattern'] as String,
      ),
    );
  }
  return out;
}

/// What derive tries for each sender header: saved formats whose account still exists.
Map<String, List<Taught>> taughtBySender(Facts f) {
  final out = <String, List<Taught>>{};
  for (final t in taughtFormats(f)) {
    if (f.account(t.accountId) != null) (out[t.header] ??= []).add(matcher(f, t));
  }
  return out;
}

/// Events a saved format counted in the last rebuild.
Iterable<Ev> countedBy(Derived d, int formatId) => d.events.where((e) => e.parsed.templateId == 'taught:$formatId');

/// The stored SMS [t] would count, newest first: every one of its shape from that sender that no
/// bundled format understands, except those the user said "Not this one" to.
List<(SmsData, Parsed)> preview(Facts f, TaughtFormat t) {
  final m = matcher(f, t);
  return [
    for (final s in f.sms.reversed)
      if (senderHeader(s.sender) == t.header && f.answers[notThisOneKey(s)] != 'no')
        if (classify(s.sender, s.body, taught: [m]).events.firstOrNull case final p? when p.templateId == m.templateId)
          (s, p),
  ];
}

/// Whether an SMS no format reads is worth a question. Not when it came before the starting
/// balance of the account it could belong to: older SMS never change today's balance (an account
/// closed long ago, years of history). Not for a shop, biller or wallet SMS with no clear money
/// movement (an offer, "payment initiated"): the bank's own SMS moves the money. With no account
/// added yet every money SMS can ask, so a bank the app can't read is added from its message.
/// Built once per [Facts]: call the result per SMS.
bool Function(SmsData s, [Parsed? p]) couldCount(Facts f) {
  final opened = <int, DateTime>{};
  for (final u in f.anchors.where((u) => u.kind == AnchorKind.opening)) {
    final t = opened[u.accountId];
    if (t == null || u.effectiveAt.isBefore(t)) opened[u.accountId] = u.effectiveAt;
  }
  final accounts = f.accounts.where((a) => opened.containsKey(a.id)).toList();
  return (s, [p]) {
    final inst = institutionFor(s.sender);
    final moneyHolder = inst?.channel == Channel.bank || inst?.channel == Channel.lender;
    if (!moneyHolder && p == null) return false;
    if (accounts.isEmpty) return true;
    final printed = {?p?.accountMask, ?p?.cardMask, ...masks(s.body)};
    // The account it names, else that bank's accounts (added by hand: no bank recorded), else
    // any: a bank not added yet asks only about SMS since tracking started.
    final byDigits = accounts.where((a) => f.masksOf(a.id).any((m) => printed.any((x) => masksMatch(m, x))));
    final byBank = accounts.where((a) => inst != null && a.institution == inst.id);
    final mine = byDigits.isNotEmpty ? byDigits : (byBank.isNotEmpty ? byBank : accounts);
    return mine.any((a) => !s.receivedAt.isBefore(opened[a.id]!));
  };
}

/// SMS that look like money but no format understood, newest first; only those that could count
/// ([couldCount]).
List<SmsData> notUnderstood(Facts f, Derived d) {
  final keys = <Object?, Parsed?>{
    for (final r in d.reviews.values)
      if (r.kind == ReviewKind.unknownFormat) r.payload['sms']: null,
    for (final e in d.events)
      if (e.parsed.templateId == 'generic') e.sourceKey: e.parsed,
  };
  final counts = couldCount(f);
  return [
    for (final s in f.sms.reversed)
      if (keys.containsKey('sms:${s.fingerprint}') && counts(s, keys['sms:${s.fingerprint}'])) s,
  ];
}

/// The stored SMS a pasted text is, newest first; null if none. The pasted text is never stored.
SmsData? findSms(Facts f, String pasted) {
  String norm(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  final p = norm(pasted);
  if (p.length < 10) return null;
  for (final s in f.sms.reversed) {
    final b = norm(s.body);
    if (b == p || b.contains(p) || p.contains(b)) return s;
  }
  return null;
}

/// "Same kind as before?": [sms] from [t]'s sender differs from its example in one span of words
/// (at most a third of them, never the amount, shop or account). Returns [t] widened to cover both,
/// or null.
TaughtFormat? sameKind(Facts f, TaughtFormat t, SmsData sms) {
  if (senderHeader(sms.sender) != t.header || f.account(t.accountId) == null) return null;
  final body = t.example.body;
  if (matcher(f, t).fits(sms.body)) return null; // its shape already: nothing to widen
  final ws = words(body);
  final n = ws.length;
  TaughtFormat widened(int from, int to) => teach(
    f,
    t.example,
    id: t.id,
    accountId: t.accountId,
    direction: t.direction,
    amount: t.amount,
    merchant: t.merchant,
    wide: [...t.wide, (start: ws[from].start, end: ws[to - 1].end)],
  );
  bool fits(int from, int to) => matcher(f, widened(from, to)).fits(sms.body);
  var same = n - 1; // words that match from the start
  while (same > 0 && !fits(same, n)) {
    same--;
  }
  var tail = n - 1; // words that match from the end
  while (tail > 0 && !fits(0, n - tail)) {
    tail--;
  }
  final (from, to) = (same, n - tail);
  if (from >= to || (to - from) * 3 > n) return null;
  final span = (start: ws[from].start, end: ws[to - 1].end);
  final kept = [_amountIn(body, t.amount).$1, ?t.merchant, ..._digits(body, f.masksOf(t.accountId)).fixed];
  if (kept.any((k) => k.start < span.end && span.start < k.end)) return null;
  final w = widened(from, to);
  return matcher(f, w).parse(sms.sender, sms.body) == null ? null : w;
}

/// Messages not understood that are one span of words away from a taught format, with that format
/// widened. Looks at the 10 newest per format.
List<(TaughtFormat, SmsData, TaughtFormat)> sameKindQuestions(Facts f, Derived d) {
  final formats = taughtFormats(f).where((t) => f.account(t.accountId) != null).toList();
  if (formats.isEmpty) return const [];
  final tried = <int?, int>{};
  final out = <(TaughtFormat, SmsData, TaughtFormat)>[];
  for (final s in notUnderstood(f, d)) {
    if (f.answers[notSameKindKey(s)] != null || f.answers[notThisOneKey(s)] == 'no') continue;
    for (final t in formats.where((t) => t.header == senderHeader(s.sender))) {
      if ((tried[t.id] = (tried[t.id] ?? 0) + 1) > 10) continue;
      if (sameKind(f, t, s) case final w?) {
        out.add((t, s, w));
        break;
      }
    }
  }
  return out;
}

/// Saves [t], replacing the format it edits, and returns its id. Rebuild afterwards.
Future<int> saveFormat(LedgerDb db, TaughtFormat t, DateTime now) => db.transaction(() async {
  if (t.id != null) await deleteFormat(db, t.id!, now);
  List<int> span(Span s) => [s.start, s.end];
  return db
      .into(db.learnedRule)
      .insert(
        LearnedRuleCompanion.insert(
          kind: RuleKind.taughtFormat,
          matchJson: jsonEncode({
            'sender': t.header,
            'pattern': t.pattern,
            'example': 'sms:${t.example.fingerprint}',
            'amount': span(t.amount),
            if (t.merchant case final m?) 'merchant': span(m),
            'wide': [for (final w in t.wide) span(w)],
          }),
          actionJson: jsonEncode({'account': t.accountId, 'direction': t.direction.name}),
          createdAt: now,
        ),
      );
});

/// Deleting removes the format's effect on the next rebuild; [undo] brings it back.
Future<void> deleteFormat(LedgerDb db, int id, DateTime now, {bool undo = false}) =>
    (db.update(db.learnedRule)..where((r) => r.id.equals(id) & r.kind.equalsValue(RuleKind.taughtFormat))).write(
      LearnedRuleCompanion(deletedAt: Value(undo ? null : now)),
    );

// ---------------------------------------------------------------- generalising one example

final _number = RegExp(r'\d[\d,]*(?:\.\d+)?');
final _currencyBefore = RegExp(r'(?:Rs\.?|INR|₹)\s*$', caseSensitive: false);

/// The amount in the tapped word, reaching back over a currency word just before it.
(Span, bool currency) _amountIn(String body, Span tapped) {
  final m = _number.firstMatch(body.substring(tapped.start, tapped.end));
  if (m == null) throw ConfigError('Tap the amount');
  final start = tapped.start + m.start;
  final cur = _currencyBefore.firstMatch(body.substring(0, start));
  return ((start: cur?.start ?? start, end: tapped.start + m.end), cur != null);
}

/// The account's digits in [body], or, when they aren't printed, every masked number there: those
/// stay fixed, so another account's messages of the same shape aren't counted for this one.
({({int start, int end, String digits})? own, List<Span> fixed}) _digits(String body, List<String> masks) {
  final spans = maskSpans(body);
  final own = spans.where((d) => masks.any((m) => masksMatch(m, d.digits))).firstOrNull;
  return (
    own: own,
    fixed: [
      for (final d in own == null ? spans : [own]) (start: d.start, end: d.end),
    ],
  );
}

/// The example as a template pattern: the amount and the account's digits become their slots,
/// dates a date, the shop or person and widened spans any text; every other word stays fixed,
/// other numbers, UPI IDs and AM/PM become "any", and spaces are flexible.
String _generalise(String body, Span amount, Span? merchant, List<Span> wide, List<String> masks, bool card) {
  final slots = <(int, int, String)>[];
  bool add(int start, int end, String piece) {
    if (start >= end || slots.any((s) => start < s.$2 && s.$1 < end)) return false;
    slots.add((start, end, piece));
    return true;
  }

  for (final w in wide) {
    add(w.start, w.end, '.+?'); // first: while sameKind searches, they may cover other slots
  }
  final (amt, currency) = _amountIn(body, amount);
  add(amt.start, amt.end, currency ? '{amt}' : r'(?<amt>\d[\d,]*(?:\.\d+)?)');
  if (merchant != null) add(merchant.start, merchant.end, '(?<merchant>.+?)');
  final digits = _digits(body, masks);
  if (digits.own case final own?) {
    final group = card ? 'card' : 'acct';
    add(own.start, own.end, own.digits.length <= 4 ? '{$group}' : '\\d*(?<$group>\\d{4})');
  } else {
    for (final d in digits.fixed) {
      add(d.start, d.end, RegExp.escape(body.substring(d.start, d.end)));
    }
  }
  var dated = false;
  for (final h in dates(body)) {
    final end = dateEnd(body, h.start);
    if (end != null && add(h.start, end, dated ? '{anydate}' : '{date}')) dated = true;
  }
  slots.sort((a, b) => a.$1.compareTo(b.$1));
  final out = StringBuffer('^ ?');
  var at = 0;
  for (final (start, end, piece) in slots) {
    out
      ..write(_literal(body.substring(at, start)))
      ..write(piece);
    at = end;
  }
  return (out
        ..write(_literal(body.substring(at)))
        ..write(r' ?$'))
      .toString();
}

final _variable = RegExp(
  r'(?<vpa>[A-Za-z0-9][\w.-]*@[A-Za-z]{2,})|(?<num>\d(?:[\d,.]*\d)?)|\b(?<ap>[AP]M)\b',
  caseSensitive: false,
);

/// Fixed text, escaped; a space is any run of spaces (templates.dart).
String _literal(String text) {
  final t = text.replaceAll(RegExp(r'\s+'), ' ');
  final out = StringBuffer();
  var at = 0;
  for (final m in _variable.allMatches(t)) {
    out
      ..write(RegExp.escape(t.substring(at, m.start)))
      ..write(
        m.namedGroup('vpa') != null
            ? r'[\w.-]+@[A-Za-z]+'
            : m.namedGroup('num') != null
            ? r'\d[\d,.]*'
            : '[AP]M',
      );
    at = m.end;
  }
  return (out..write(RegExp.escape(t.substring(at)))).toString();
}

// ---------------------------------------------------------------- message shapes

/// Words that may appear in a shared shape: the bundled formats' own words, bank names and common
/// bank-SMS wording. Every other word could be a name.
final _vocabulary = {
  for (final t in templates)
    for (final m in RegExp(
      r'[A-Za-z]{2,}',
    ).allMatches(t.pattern.replaceAll(RegExp(r'\\[A-Za-z]|\(\?<\w+>|\{\w+\}|\[[^\]]*\]'), ' ')))
      m[0]!.toLowerCase(),
  for (final i in institutions.values) ...i.name.toLowerCase().split(RegExp('[^a-z]+')),
  ...('dear customer user sir madam hi if not call please contact helpline immediately report fraud regards team '
          'thanks transferred transfer trf withdrawn deposit cash atm pos ecom net banking mob app link txn trans '
          'refno ref no date time amount bal total limit avl available due payment paid received credited debited '
          'debit credit card upi imps neft rtgs nach ach mandate autopay bill emi loan account savings current '
          'jan feb mar apr may jun jul aug sep sept oct nov dec january february march april june july august '
          'september october november december')
      .split(' '),
};

final _shapeParts = RegExp(r'(?<upi>[\w.-]+@[\w.-]+)|(?<word>[\p{L}\p{M}]+)|\d', unicode: true);

/// A message's shape, safe to share (roadmap §5a): digits become `#`, UPI IDs and e-mail addresses
/// `<upi>`, and every word that isn't common bank wording `<word>`, so names never leave the phone.
/// The tapped [amount] and [merchant] are marked.
String messageShape(String body, {Span? amount, Span? merchant}) {
  String plain(String t) => t.replaceAllMapped(_shapeParts, (match) {
    final m = match as RegExpMatch;
    if (m.namedGroup('upi') != null) return '<upi>';
    final w = m.namedGroup('word');
    if (w == null) return '#';
    return w.length == 1 || _vocabulary.contains(w.toLowerCase()) ? w : '<word>';
  });
  final marks = [if (amount != null) (amount, '<amount>'), if (merchant != null) (merchant, '<name>')]
    ..sort((a, b) => a.$1.start.compareTo(b.$1.start));
  final out = StringBuffer();
  var at = 0;
  for (final (s, label) in marks) {
    if (s.start < at) continue;
    out
      ..write(plain(body.substring(at, s.start)))
      ..write(label);
    at = s.end;
  }
  return (out..write(plain(body.substring(at)))).toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}
