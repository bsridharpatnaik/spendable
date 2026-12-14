/// Field extractors (P07): pure functions over SMS text. No I/O.
library;

/// "1,48,400.00" → 14840000 paise; ".28" → 28. Null if not a plain number.
int? parsePaise(String raw) {
  final m = RegExp(r'^(\d*)(?:\.(\d{1,2})\d*)?$').firstMatch(raw.replaceAll(',', ''));
  if (m == null || (m[1]!.isEmpty && m[2] == null)) return null;
  return int.parse(m[1]!.isEmpty ? '0' : m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

enum AmountRole { txn, balance, availableLimit, totalDue, minDue, cashback, cap, maxLimit }

class Amount {
  const Amount(this.paise, this.currency, this.role, this.start, this.end, {this.sign = 1});
  final int paise;
  final String currency;
  final AmountRole role;
  final int start;
  final int end;

  /// −1 for a "DR" balance (overdrawn / owed), else 1.
  final int sign;
}

final _amount = RegExp(
  r'(?<![A-Za-z/])(?<cur>Rs\.?|INR|₹|USD|EUR|GBP|AED|SGD)\s*(?<num>\d[\d,]*(?:\.\d+)?)(?<sign>\s*(?:CR|DR)\b)?',
  caseSensitive: false,
);

// Checked in order against the text just before an amount; first hit wins.
final _roles = <(AmountRole, RegExp)>[
  (
    AmountRole.availableLimit,
    RegExp(r'(?:avl|available)\.?\s*(?:limit|lmt)|limit available|available limit is', caseSensitive: false),
  ),
  (AmountRole.minDue, RegExp(r'minimum of|min\.?\s*due|min due amt of|minimum (?:amount )?due', caseSensitive: false)),
  (AmountRole.totalDue, RegExp(r'total (?:of|due|amount)|total due amt|\bdue\b', caseSensitive: false)),
  (AmountRole.balance, RegExp(r'(?:avl|available)\.?\s*bal|\bbal(?:ance)?\b|balance is', caseSensitive: false)),
  (AmountRole.cashback, RegExp(r'cashback of', caseSensitive: false)),
  (AmountRole.cap, RegExp(r'capping of|up ?to', caseSensitive: false)),
  (AmountRole.maxLimit, RegExp(r'max(?:imum)? limit', caseSensitive: false)),
];

/// Every currency amount in [text], with its role taken from the label just before it.
List<Amount> amounts(String text) {
  final out = <Amount>[];
  var prevEnd = 0;
  for (final m in _amount.allMatches(text)) {
    final num = parsePaise(m.namedGroup('num')!);
    if (num == null) continue;
    final from = m.start - 24 < prevEnd ? prevEnd : m.start - 24;
    final before = text.substring(from < 0 ? 0 : from, m.start);
    final role = _roles.firstWhere((r) => r.$2.hasMatch(before), orElse: () => (AmountRole.txn, RegExp(''))).$1;
    var cur = m.namedGroup('cur')!.toUpperCase();
    if (cur.startsWith('RS') || cur == '₹') cur = 'INR';
    final sign = (m.namedGroup('sign') ?? '').trim().toUpperCase() == 'DR' ? -1 : 1;
    out.add(Amount(num, cur, role, m.start, m.end, sign: sign));
    prevEnd = m.end;
  }
  return out;
}

const _monthNames = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

int? monthNumber(String name) {
  final n = name.toLowerCase();
  return n.length < 3 ? null : _monthNames[n.substring(0, 3)];
}

class DateHit {
  const DateHit(this.iso, this.start, this.end, {this.time});
  final String iso; // YYYY-MM-DD, Asia/Kolkata calendar
  final String? time; // HH:MM:SS, Asia/Kolkata
  final int start;
  final int end;

  /// UTC instant when a time of day is known.
  DateTime? get instant => time == null ? null : DateTime.parse('${iso}T$time+05:30').toUtc();
}

final _datePatterns = [
  RegExp(r'(?<!\d)(?<y>20\d\d)-(?<m>\d\d)-(?<d>\d\d)(?:[: ](?<H>\d\d):(?<M>\d\d):(?<S>\d\d))?'),
  RegExp(r'(?<!\d)(?<d>\d{1,2})[-/ ](?<mon>[A-Za-z]{3,9})[-/ ](?<y>\d{4}|\d{2})(?!\d)'),
  RegExp(r'(?<![\d/-])(?<d>\d{1,2})[-/](?<m>\d{1,2})[-/](?<y>\d{4}|\d{2})(?!\d)(?![/-]\d)'),
  RegExp(r'\b(?<mon>[A-Za-z]{3,9})\.? (?<d>\d{1,2}),? (?<y>20\d\d)\b'),
  // SBI, BOI and Federal write "13Sep25" / "18AUG2024".
  RegExp(r'(?<![\dA-Za-z])(?<d>\d{1,2})(?<mon>[A-Za-z]{3})(?<y>20\d\d|\d\d)(?![\dA-Za-z])'),
];
final _time = RegExp(r'^\s*(?<H>\d{1,2}):(?<M>\d\d)(?::(?<S>\d\d))?\s*(?<ap>[AP]M)?', caseSensitive: false);

String? _iso(int y, int m, int d) {
  if (y < 100) y += 2000;
  if (m < 1 || m > 12 || d < 1) return null;
  final date = DateTime.utc(y, m, d);
  if (date.month != m) return null;
  return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
}

/// Every date in [text], in order, with the time of day when one follows it.
List<DateHit> dates(String text) {
  final hits = <DateHit>[];
  for (final p in _datePatterns) {
    for (final m in p.allMatches(text)) {
      if (hits.any((h) => m.start < h.end && h.start < m.end)) continue;
      final g = m.groupNames.toSet();
      final month = g.contains('mon') ? monthNumber(m.namedGroup('mon')!) : int.parse(m.namedGroup('m')!);
      if (month == null) continue;
      final iso = _iso(int.parse(m.namedGroup('y')!), month, int.parse(m.namedGroup('d')!));
      if (iso == null) continue;
      String? time;
      var end = m.end;
      if (g.contains('H') && m.namedGroup('H') != null) {
        time = '${m.namedGroup('H')}:${m.namedGroup('M')}:${m.namedGroup('S')}';
      } else {
        final t = _time.firstMatch(text.substring(m.end));
        if (t != null) {
          var h = int.parse(t.namedGroup('H')!);
          final ap = t.namedGroup('ap')?.toUpperCase();
          if (ap == 'PM' && h < 12) h += 12;
          if (ap == 'AM' && h == 12) h = 0;
          if (h < 24) {
            time = '${h.toString().padLeft(2, '0')}:${t.namedGroup('M')}:${t.namedGroup('S') ?? '00'}';
            end += t.end;
          }
        }
      }
      hits.add(DateHit(iso, m.start, end, time: time));
    }
  }
  return hits..sort((a, b) => a.start.compareTo(b.start));
}

/// First date in [text] as YYYY-MM-DD.
String? firstDate(String text) {
  final all = dates(text);
  return all.isEmpty ? null : all.first.iso;
}

/// A billing month: "October'26", "(OCT 2026)", "Sep-26" → YYYY-MM.
String? period(String text) {
  final m = RegExp(r"\b(?<mon>[A-Za-z]{3,9})['’ -](?<y>20\d\d|\d\d)\b").firstMatch(text);
  if (m == null) return null;
  final month = monthNumber(m.namedGroup('mon')!);
  if (month == null) return null;
  var y = int.parse(m.namedGroup('y')!);
  if (y < 100) y += 2000;
  return '$y-${month.toString().padLeft(2, '0')}';
}

final _masks = [
  RegExp(r'(?<![A-Za-z0-9])[Xx*]+[- ]?(?<d>\d{3,4})(?!\d)'),
  RegExp(r'ending (?:with )?(?<d>\d{3,4})\b', caseSensitive: false),
  RegExp(r'\bCard (?:no\.? )?(?<d>\d{4})\b', caseSensitive: false),
  RegExp(r'\ba/c (?<d>\d{6,})\b', caseSensitive: false),
];

/// Where masked digits are printed, in order: "XX6610" whole, else just the digits after
/// "ending" or "a/c". [digits] are as printed.
List<({int start, int end, String digits})> maskSpans(String text) {
  final hits = <({int start, int end, String digits})>[];
  for (final (i, p) in _masks.indexed) {
    for (final m in p.allMatches(text)) {
      final d = m.namedGroup('d')!;
      hits.add((start: i == 0 ? m.start : m.end - d.length, end: m.end, digits: d));
    }
  }
  return hits..sort((a, b) => a.start.compareTo(b.start));
}

/// Masked account/card digits as printed ("XX6610" → "6610"; "a/c 000000000512" → "0512").
List<String> masks(String text) => [
  for (final h in maskSpans(text)) h.digits.length > 4 ? h.digits.substring(h.digits.length - 4) : h.digits,
];

/// Masks match when the shorter is a suffix of the longer ("512" ~ "0512" ~ "XX512").
bool masksMatch(String a, String b) {
  final x = a.replaceAll(RegExp(r'\D'), ''), y = b.replaceAll(RegExp(r'\D'), '');
  if (x.length < 3 || y.length < 3) return false;
  return x.endsWith(y) || y.endsWith(x);
}

final _refs = [
  RegExp(r'UPI/(?:DR|CR)/(?<r>\d{9,})'),
  RegExp(r'UPI\s*(?:Ref(?:erence)?(?:\s*No)?)?[\s.:]*(?<r>\d{9,})', caseSensitive: false),
  RegExp(r'MBS:(?<r>\d{9,})'),
  RegExp(r'UTR(?:\s*Ref)?\.?\s*(?<r>[A-Z0-9]{10,22})', caseSensitive: false),
  RegExp(r'RRN\s*(?<r>\d{9,})'),
  RegExp(r'(?:txn no\.?|Transaction ref no|Retrieval Ref No\.?|Ref No\.?)\s*(?<r>\d{9,})', caseSensitive: false),
  RegExp(r'NEFT-(?<r>[A-Z0-9]{10,})'),
];

/// Strongest transaction reference (UPI ref, UTR, RRN, txn no.).
String? reference(String text) {
  for (final p in _refs) {
    final m = p.firstMatch(text);
    if (m != null) return m.namedGroup('r');
  }
  return null;
}

final _vpa = RegExp(r'(?<![\w.@-])(?<v>[A-Za-z0-9][A-Za-z0-9._-]{1,})@(?<h>[A-Za-z]{2,})(?![\w.])');

/// UPI ID ("ravi.k@ybl"); emails are not UPI IDs.
String? vpa(String text) => _vpa.firstMatch(text)?.group(0)?.toLowerCase();
