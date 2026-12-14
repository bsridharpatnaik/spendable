/// Bank-independent hints for review. These are never trusted ledger events.
library;

import '../db/types.dart';
import 'extract.dart';

class MoneySuggestion {
  const MoneySuggestion(this.type, this.amount, {this.accountMask, this.cardMask, this.merchant});
  final EventType type;
  final Amount amount;
  final String? accountMask, cardMask, merchant;
}

// A completion word elsewhere in these messages does not prove that money moved.
final _notCompleted = RegExp(
  r'\b(?:failed|failure|declined|unsuccessful|pending|processing|initiated|scheduled|requested|request|'
  r'approve|approval|authori[sz]ation|otp|passcode|due|reminder|will|would)\b'
  r'|\bnot\s+(?:been\s+)?(?:debited|credited|processed|completed|successful)\b'
  r'|\bto\s+be\s+(?:debited|credited|paid)\b|one.time\s+password',
  caseSensitive: false,
);

// Match verbs and explicit ledger abbreviations, not nouns such as "credit card".
final _movement = RegExp(
  r'\b(?:(?<in>credited|received|deposited|refunded|reversed|cr|paid\s+to\s+your|transferred\s+to\s+your)'
  r'|(?<out>debited|deducted|spent|paid|sent|withdrawn|withdrawal|charged|dr|transferred\s+to))\b',
  caseSensitive: false,
);
final _creditCard = RegExp(r'\bcredit\s+card\b|\bcc\b', caseSensitive: false);
final _account = RegExp(
  r'\b(?:a/c|acct|account|ac)\s*(?:number|no\.?)?\s*[:#-]?\s*[Xx*.\s-]*(\d{3,})(?!\d)',
  caseSensitive: false,
);
final _card = RegExp(
  r'\bcard\s*(?:number|no\.?|ending(?:\s+with)?)?\s*[:#-]?\s*[Xx*.\s-]*(\d{4})(?!\d)',
  caseSensitive: false,
);
final _merchant = RegExp(
  r'\b(?:at|to|towards)\s+(.+?)(?=\s+(?:on|via|ref|utr|rrn|umrn|bal|available)\b|[;\n]|$)',
  caseSensitive: false,
);

String? _lastDigits(RegExp pattern, String text) {
  final digits = pattern.firstMatch(text)?.group(1);
  return digits == null || digits.length <= 4 ? digits : digits.substring(digits.length - 4);
}

/// A conservative suggestion from any sender. A single INR movement amount and
/// a nearby completion verb are required. Ambiguous/unfinished messages stay raw
/// for review. Bank names in the body never establish sender trust.
MoneySuggestion? suggestMoney(String body) {
  if (_notCompleted.hasMatch(body)) return null;
  final candidates = amounts(body)
      .where((a) => a.role == AmountRole.txn && a.currency == 'INR' && a.paise > 0)
      .toList();
  if (candidates.isEmpty || candidates.map((a) => a.paise).toSet().length != 1) return null;
  final movements = _movement.allMatches(body).toList();
  if (movements.isEmpty) return null;
  final pairs = [
    for (final a in candidates)
      for (final m in movements)
        (
          amount: a,
          inflow: m.namedGroup('in') != null,
          distance: m.end <= a.start
              ? a.start - m.end
              : a.end <= m.start
              ? m.start - a.end
              : 0,
        ),
  ]..sort((a, b) => a.distance.compareTo(b.distance));
  final best = pairs.first;
  if (best.distance > 100 || pairs.any((p) => p.distance == best.distance && p.inflow != best.inflow)) return null;
  final isCard = _creditCard.hasMatch(body);
  final type = best.inflow
      ? (isCard ? EventType.cardRefund : EventType.accountCredit)
      : (isCard ? EventType.cardSpend : EventType.accountDebit);
  var accountMask = _lastDigits(_account, body);
  var cardMask = _lastDigits(_card, body);
  final found = masks(body).toSet();
  if (accountMask == null && cardMask == null && found.length == 1) {
    if (isCard) {
      cardMask = found.single;
    } else {
      accountMask = found.single;
    }
  }
  String? merchant;
  for (final m in _merchant.allMatches(body)) {
    final name = m.group(1)!.trim().replaceFirst(RegExp(r'[.,]+$'), '');
    if (!RegExp(r'^(?:your\b|a/c\b|account\b|card\b|rs\b|inr\b)', caseSensitive: false).hasMatch(name)) {
      merchant = name;
      break;
    }
  }
  return MoneySuggestion(type, best.amount, accountMask: accountMask, cardMask: cardMask, merchant: merchant);
}
