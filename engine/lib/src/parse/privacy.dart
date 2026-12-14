/// Privacy filter (P05): runs before anything is stored or logged.
library;

import '../db/types.dart';
import 'senders.dart';

/// Either a body safe to store, or the reason it was dropped (counts only).
class Filtered {
  const Filtered.keep(String this.body) : reason = null;
  const Filtered.drop(IgnoreReason this.reason) : body = null;
  final String? body;
  final IgnoreReason? reason;
}

// A code tied to a secret keyword: "OTP 123456", "OTP for ... is 123456", "123456 is your OTP",
// "123456 is One-Time Password for INR 500", "1234 is your CRED verification OTP".
// Masked digits (XX6610), amounts and long refs/helplines don't qualify.
const _kw =
    r'(?:otp|one[- ]?time (?:\w+ ){0,3}?(?:password|code|number)|verification code|authentication code|passcode|password|pin|dac|cvv|secret code)';
const _code = r'(?<![Xx*\d.])(?<!\d,)\d{4,8}(?![\d,.]*\d)(?![A-Za-z])';
final _secretCode = RegExp(
  '\\b(?:$_kw|code)\\b[\\s:#=-]*(?:is\\s*)?[\\s:#=-]*$_code'
  '|\\b(?:$_kw|code)\\b[^\\n]{0,90}?\\bis\\s*:?\\s*$_code'
  '|$_code\\.?\\s+is\\s+(?:\\w+\\s+){0,3}?$_kw',
  caseSensitive: false,
);
// Gift-voucher PINs are letters and digits: any voucher code is treated as a secret.
final _alwaysSecret = RegExp(r'cardless cash|voucher code', caseSensitive: false);

// Reviewed redaction rules for mixed messages. Anything else with a secret is dropped whole.
final _redactions = [(RegExp(r'Share DAC \d{4,8}', caseSensitive: false), 'Share DAC [code removed]')];

final _promo = RegExp(
  r'pre-?approved|apply now|book your next|free cash|make a minimum|click to (?:drawdown|apply|avail)'
  r'|get \d+% cashback|lowest rates|limited period offer|interest rate upto',
  caseSensitive: false,
);
final _collect = RegExp(r'has requested (?:a )?(?:money|payment)|requested money from you', caseSensitive: false);
final _money = RegExp(r'(?<![A-Za-z])(?:Rs\.?|INR|₹|USD|EUR|GBP)\s*\d', caseSensitive: false);
final _personal = RegExp(r'^\+?\d[\dXx]{9,}$');

/// True if [text] still holds a secret code. Storage refuses such text (second check).
bool hasSecret(String text) => _alwaysSecret.hasMatch(text) || _secretCode.hasMatch(text);

/// Throws instead of letting secret-bearing text reach the database.
void assertNoSecret(String text) {
  if (hasSecret(text)) throw StateError('Refused to store text that holds a secret code');
}

Filtered filterSms({required String sender, required String body, bool sent = false}) {
  if (sent) return const Filtered.drop(IgnoreReason.sent);
  if (_personal.hasMatch(sender.replaceAll(' ', ''))) return const Filtered.drop(IgnoreReason.personal);
  if (sender.trim().toUpperCase().endsWith('-P')) return const Filtered.drop(IgnoreReason.promo);
  var text = body.trim();
  if (hasSecret(text)) {
    for (final (pattern, replacement) in _redactions) {
      text = text.replaceAll(pattern, replacement);
    }
    if (hasSecret(text)) return const Filtered.drop(IgnoreReason.otp);
  }
  if (_collect.hasMatch(text)) return const Filtered.drop(IgnoreReason.collectRequest);
  if (_promo.hasMatch(text)) return const Filtered.drop(IgnoreReason.promo);
  if (institutionFor(sender) == null && !_money.hasMatch(text)) return const Filtered.drop(IgnoreReason.nonFinance);
  return Filtered.keep(text);
}
