/// Event classifier (P08): a filtered SMS becomes zero or more typed events.
library;

import '../db/types.dart';
import 'extract.dart';
import 'generic.dart';
import 'senders.dart';
import 'templates.dart';

/// Below this an event is kept for review and never applied to the numbers.
const reviewThreshold = 0.7;

/// One parsed event. Card and OD balances use the asset
/// convention: negative = owed.
class Parsed {
  Parsed(this.type, {required this.confidence, required this.templateId});
  final EventType type;
  final double confidence;
  final String templateId;
  int? amountPaise;
  String currency = 'INR';
  int? fxAmountMinor;
  String? fxCurrency;
  String? txnDate;
  DateTime? txnAt;
  String? accountMask, cardMask, cardVariant, holderName;
  String? counterpartyRaw, counterpartyVpa, merchant, refNo, detail;
  int? balancePaise, availableLimitPaise, totalDuePaise, minDuePaise, maxAmountPaise;
  String? dueDate, period, loanRef, billerRef;

  /// Suggested amount's offsets in the source body; review UI only, never stored as a fact.
  int? amountStart, amountEnd;

  /// Set by a taught format: the account the user chose for it.
  int? taughtAccountId;

  bool get needsReview => confidence < reviewThreshold;
}

class Outcome {
  const Outcome(this.events, {this.unknownFormat = false});

  /// Empty with [unknownFormat] false = information only (moves no money).
  final List<Parsed> events;

  /// Money-looking text no template understood: goes to review, never guessed.
  final bool unknownFormat;
}

// "Rs..50" (UCO, Bank of Baroda) is fifty paise.
const _amountFrag = r'(?:Rs[.:]?|INR|₹)\s*(?<NAME>\d[\d,]*(?:\.\d+)?|\.\d+)';
// "XX6610", "*XX1234", "...3827", "201***123456", "XXXXXXX1234": the digits after the mask.
const _maskFrag = r'(?:\d*[Xx*.]+[- ]?)?(?<NAME>\d{3,})';
const _dateFrag =
    r'(?<NAME>\d{1,2}[-/ ][A-Za-z]{3,9}[-/ ]\d{2,4}|\d{1,2}[-/]\d{1,2}[-/]\d{2,4}|20\d\d-\d\d-\d\d(?:[: ]\d\d:\d\d:\d\d)?|[A-Za-z]{3,9}\.? \d{1,2},? 20\d\d|\d{1,2}[A-Za-z]{3}(?:20)?\d\d)';

// Banks pad with extra spaces ("INR 500.00  on"): a space in a template is any run of spaces, " ?" any or none.
String _expand(String pattern) =>
    pattern.replaceAll(' ?', r'\s*').replaceAll(' ', r'\s+').replaceAllMapped(RegExp(r'\{([a-z]+)\}'), (m) {
      final name = m[1]!;
      return switch (name) {
        'bal' => '${_amountFrag.replaceFirst('NAME', name)}(?:\\s*(?<sign>CR|DR)\\b)?',
        'amt' || 'avl' || 'total' || 'min' || 'max' || 'owed' => _amountFrag.replaceFirst('NAME', name),
        'card' || 'acct' => _maskFrag.replaceFirst('NAME', name),
        'loan' => r'[Xx*]*(?<loan>[A-Za-z0-9_]+)',
        'date' || 'due' => _dateFrag.replaceFirst('NAME', name),
        'anydate' => _dateFrag.replaceFirst('(?<NAME>', '(?:'),
        _ => throw ArgumentError('Unknown placeholder {$name}'),
      };
    });

final _compiled = {for (final t in templates) t: RegExp(_expand(t.pattern), caseSensitive: false, dotAll: true)};

String? _clean(String? s) {
  if (s == null) return null;
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim().replaceAll(RegExp(r'[.,;:]+$'), '').trim();
  return t.isEmpty ? null : t;
}

String _digits(String s) {
  final d = s.replaceAll(RegExp(r'\D'), '');
  return d.length > 4 ? d.substring(d.length - 4) : d;
}

/// A date in any of the shapes [_dateFrag] knows, at the start of [text] after [start]; its end.
int? dateEnd(String text, int start) =>
    RegExp(_dateFrag.replaceFirst('(?<NAME>', '(?:'), caseSensitive: false).matchAsPrefix(text, start)?.end;

/// What a taught format records: money out of or into the chosen account.
EventType taughtEventType(AccountKind kind, Direction direction) => switch ((kind, direction)) {
  (AccountKind.card, Direction.outflow) => EventType.cardSpend,
  // ponytail: money into a card counts as a refund (no "payment from where?" question); a "bill
  // payment" choice can come when users need card payments linked to the bank debit.
  (AccountKind.card, Direction.inflow) => EventType.cardRefund,
  (_, Direction.outflow) => EventType.accountDebit,
  (_, Direction.inflow) => EventType.accountCredit,
};

/// A format the user taught from one example (teach.dart, roadmap §5a). Tried after the bundled
/// templates, only for the sender header it was taught from, and it moves money only in [accountId].
class Taught {
  Taught(this.id, this.header, this.pattern, {required this.type, required this.accountId, this.masks = const []})
    : _template = Template('taught:${id ?? 'new'}', '', pattern, [type], confidence: 0.9),
      _re = RegExp(_expand(pattern), caseSensitive: false, dotAll: true);

  /// The learned rule's id; null for a format not saved yet.
  final int? id;
  final String header;

  /// Template syntax ([Template.pattern]), built by teach.dart.
  final String pattern;
  final EventType type;
  final int accountId;

  /// The account's digits: an account slot holding other digits is another account.
  final List<String> masks;
  final Template _template;
  final RegExp _re;

  String get templateId => _template.id;

  /// The text has this format's shape (whatever its amount and digits).
  bool fits(String body) => _re.hasMatch(body);

  Parsed? parse(String sender, String body) {
    // Same header only: a copy from another sender, or a promotional (-P) one, counts nothing.
    if (senderHeader(sender) != header || sender.trim().toUpperCase().endsWith('-P')) return null;
    final m = _re.firstMatch(body);
    if (m == null) return null;
    final p = _fromMatch(type, _template, m, body);
    final mask = p.accountMask ?? p.cardMask;
    if ((p.amountPaise ?? 0) <= 0 || (mask != null && !masks.any((x) => masksMatch(x, mask)))) return null;
    // Balances and limits in the text aren't used by taught formats yet (roadmap §5a).
    return p
      ..taughtAccountId = accountId
      ..balancePaise = null
      ..availableLimitPaise = null;
  }
}

/// Classifies [body] (already filtered) from [sender]: bundled templates first, then formats the
/// user [taught], then a low-confidence guess.
Outcome classify(String sender, String body, {Iterable<Taught> taught = const []}) {
  final inst = institutionFor(sender);
  if (inst != null) {
    for (final t in templates) {
      if (t.institution != inst.id) continue;
      final m = _compiled[t]!.firstMatch(body);
      if (m != null) return Outcome([for (final type in t.types) _fromMatch(type, t, m, body)]);
    }
  }
  for (final t in taught) {
    final p = t.parse(sender, body);
    if (p != null) return Outcome([p]);
  }
  return _generic(inst, body);
}

Parsed _fromMatch(EventType type, Template t, RegExpMatch m, String body) {
  final p = Parsed(type, confidence: t.confidence, templateId: t.id)..detail = t.detail;
  String? g(String name) => m.groupNames.contains(name) ? m.namedGroup(name) : null;
  int? money(String name) => g(name) == null ? null : parsePaise(g(name)!);

  p.amountPaise = money('amt') ?? money('max');
  p.maxAmountPaise = money('max');
  p.totalDuePaise = money('total');
  p.minDuePaise = money('min');
  p.availableLimitPaise = money('avl');
  final bal = money('bal');
  if (bal != null) p.balancePaise = g('sign')?.toUpperCase() == 'DR' ? -bal : bal;
  if (money('owed') != null) p.balancePaise = -money('owed')!;
  if (type == EventType.cardCreditBalance) p.balancePaise = p.amountPaise;

  if (g('card') != null) p.cardMask = _digits(g('card')!);
  if (g('acct') != null) p.accountMask = _digits(g('acct')!);
  if (g('acctlong') != null) p.accountMask = _digits(g('acctlong')!);
  if (g('loan') != null) p.loanRef = g('loan')!.replaceFirst(RegExp(r'_\d+$'), '');

  for (final (name, set) in [('date', true), ('due', false)]) {
    final raw = g(name);
    if (raw == null) continue;
    final at = body.indexOf(raw, m.start);
    final hits = dates(body.substring(at < 0 ? 0 : at));
    if (hits.isEmpty) continue;
    if (set) {
      p.txnDate = hits.first.iso;
      p.txnAt = hits.first.instant;
    } else {
      p.dueDate = hits.first.iso;
    }
  }
  if (type == EventType.mandateCreated) p.dueDate = null; // mandate end, not a due date

  final merchant = _clean(g('merchant'));
  final payee = _clean(g('payee'));
  p.merchant = merchant ?? payee;
  p.counterpartyRaw = payee ?? merchant;
  final upiCr = RegExp(r'UPI/CR/\d+/(?<n>.+)$').firstMatch(merchant ?? '');
  if (upiCr != null) p.counterpartyRaw = p.merchant = _clean(upiCr.namedGroup('n'));
  p.counterpartyVpa = g('vpa')?.toLowerCase() ?? vpa(body);
  if (p.counterpartyVpa != null && p.merchant == null) p.counterpartyRaw = p.counterpartyVpa;
  p.holderName = _clean(g('holder'));
  p.cardVariant = g('variant') ?? (g('holder') != null ? 'addon' : null);
  p.refNo = g('ref') ?? reference(body);
  p.billerRef = g('consumer') ?? g('policy') ?? g('mandateRef');
  if (g('period') != null) p.period = period(g('period')!);
  if (g('fx') != null) {
    p.fxCurrency = g('fx')!.toUpperCase();
    p.fxAmountMinor = parsePaise(g('fxamt')!);
  }
  _fillFromRoles(p, body);
  if (type == EventType.cardStatus || type == EventType.mandateRevoked) p.amountPaise = null;
  return p;
}

// Balance, limit and due amounts by their labels, when the template didn't name them.
void _fillFromRoles(Parsed p, String body) {
  for (final a in amounts(body)) {
    if (a.currency != 'INR') continue;
    switch (a.role) {
      case AmountRole.balance:
        p.balancePaise ??= a.paise * a.sign;
      case AmountRole.availableLimit:
        p.availableLimitPaise ??= a.paise;
      default:
    }
  }
}

/// No reviewed template: a low-confidence guess kept for review, never applied.
Outcome _generic(Institution? inst, String body) {
  final txn = amounts(body).where((a) => a.role == AmountRole.txn).toList();
  if (txn.isEmpty) return const Outcome([]);
  final suggestion = suggestMoney(body);
  if (suggestion == null) return const Outcome([], unknownFormat: true);
  final date = dates(body).firstOrNull;
  final p = Parsed(suggestion.type, confidence: inst == null ? 0.4 : 0.6, templateId: 'generic')
    ..amountPaise = suggestion.amount.paise
    ..amountStart = suggestion.amount.start
    ..amountEnd = suggestion.amount.end
    ..accountMask = suggestion.accountMask
    ..cardMask = suggestion.cardMask
    ..merchant = suggestion.merchant
    ..counterpartyRaw = suggestion.merchant
    ..currency = suggestion.amount.currency
    ..txnDate = firstDate(body)
    ..txnAt = date?.instant
    ..refNo = reference(body)
    ..counterpartyVpa = vpa(body);
  _fillFromRoles(p, body);
  return Outcome([p]);
}
