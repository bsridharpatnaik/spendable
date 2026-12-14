/// Spend notifications (ADR 0003). When a new SMS arrives, SmsJob.kt starts a Flutter engine at
/// `smsArrived` (main.dart): it reads the inbox and rebuilds exactly as opening the app does,
/// then tells the owner what that read added. The engine does all the money work; this file
/// only picks the words.
library;

import 'package:pfm_engine/pfm_engine.dart';

import 'platform.dart';
import 'store.dart';
import 'words.dart';

/// The owner's setting: 'true' once turned on in Accounts and settings.
const notifySetting = 'spend_notifications';

class Note {
  const Note(this.title, this.text, this.lines);
  final String title, text;

  /// Each movement on its own line when there are several, else null.
  final String? lines;
}

/// '₹450 on HDFC card', '₹500 from ICICI', '₹50,000 into ICICI', '₹10,000 from ICICI to HDFC card'.
String movement(Facts f, Txn t) {
  String name(Post p) => accountName(f, p.accountId);
  final out = t.postings.where((p) => p.amount < 0);
  final into = t.postings.where((p) => p.amount > 0);
  final amount = money(t.amount.abs());
  final card = out.any((p) => f.account(p.accountId)?.kind == AccountKind.card);
  return switch ((out.map(name).firstOrNull, into.map(name).firstOrNull)) {
    (final a?, final b?) => '$amount from $a to $b',
    (final a?, null) => '$amount ${card ? 'on' : 'from'} $a',
    (null, final b?) => '$amount into $b',
    _ => amount,
  };
}

/// One notification for everything a background read added, or null if it added no money
/// movement. A movement counts only if every SMS behind it is new in this read, so nothing is
/// told twice: not on the overlap re-read, not for a second SMS about a payment already seen,
/// and not for anything the app read itself (opening it, Read all SMS again, after a restore).
Note? spendNote(Snapshot s) {
  if ({'active', 'later'}.contains(s.f.settings['onboarding_state'])) {
    return null;
  }
  final fresh = {for (final fp in s.fresh) 'sms:$fp'};
  final txns = <String, Txn>{};
  for (final e in s.d.events) {
    final t = s.d.txns[e.txnKey];
    if (t == null ||
        e.status != EventStatus.active ||
        !fresh.contains(e.sourceKey)) {
      continue;
    }
    if (t.key.startsWith('manual:')) {
      continue; // the SMS confirms what the owner entered by hand
    }
    if (t.postings.isEmpty ||
        t.status == TxnStatus.failed ||
        t.status == TxnStatus.reversed) {
      continue;
    }
    if (t.postings.every((p) => s.d.history(p.accountId, t.at))) {
      continue; // before the starting balance
    }
    if (t.eventKeys.every(
      (k) => fresh.contains(s.d.eventByKey[k]?.sourceKey),
    )) {
      txns[t.key] = t;
    }
  }
  if (txns.isEmpty || !s.setUp) return null;
  final order = txns.values.toList()
    ..sort(
      (a, b) => a.at.compareTo(b.at) != 0
          ? a.at.compareTo(b.at)
          : a.key.compareTo(b.key),
    );
  bool taught(Txn t) =>
      t.eventKeys.any((k) => s.d.eventByKey[k]?.parsed.taughtAccountId != null);
  final lines = [
    for (final t in order)
      '${movement(s.f, t)}${taught(t) ? ' (counted by what you taught)' : ''}',
  ];
  // A figure Spendable needs is missing: no amount that looks real (as on Home).
  final text = s.n.missing.isNotEmpty
      ? 'Add a balance to see Spendable'
      : 'Spendable now ${money(s.n.safe.amount)}${s.n.confidence == Confidence.complete ? '' : ' (estimate)'}';
  return lines.length == 1
      ? Note(lines.single, text, null)
      : Note('${lines.length} new bank transactions', text, lines.join('\n'));
}

/// The SMS job: read and rebuild, notify once, and go again while more SMS arrived meanwhile.
/// Nothing is logged: logs never carry money (NFR-SEC-03). A failed pass loses nothing; the next
/// read stores the same SMS.
Future<void> readInBackground() async {
  do {
    try {
      final p = await paths();
      final store = Store(p.files, p.cache);
      if (!store.exists) continue;
      final s = await store.run(null, readSms: true, waitForSms: true);
      if (s.f.settings[notifySetting] != 'true') continue;
      if (spendNote(s) case final n?) await notify(n.title, n.text, n.lines);
    } catch (_) {}
  } while (await jobMore());
}
