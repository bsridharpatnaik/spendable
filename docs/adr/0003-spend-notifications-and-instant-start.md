# ADR 0003: Spend notifications and instant start

Status: **Accepted** · 2026-10-16 · Amends [ADR 0002](0002-local-first-android.md) (SMS reading, notifications)

## Context

- Daily use on the owner's phone (~25k stored bank SMS): a cold start waited for the whole ledger rebuild (about 5 s of engine work on the Mac, more on the phone) before showing anything.
- The owner now wants a notification when a bank SMS arrives, even with the app closed: what moved and the new spendable amount. This reverses D21 ("no notifications, no background work").
- Unchanged: no INTERNET permission, no server, OTPs and personal SMS dropped before storage, all money logic in the Dart engine.

## Decision

| Part | Choice |
|------|--------|
| Instant start | After every successful rebuild the app saves what Home shows (`home.json`, a few hundred bytes, app-private, not in backups). A start shows it at once, labelled "Numbers from 10:42 · updating…", while the inbox is read and the ledger rebuilt in the background; the new numbers then replace it. Other tabs wait for the rebuild. No saved Home (first run, after restore or delete all): progress as before. Never a placeholder zero |
| New-SMS trigger | A manifest `SmsReceiver` for `SMS_RECEIVED` (`RECEIVE_SMS`, sender must hold `BROADCAST_SMS`). It is **disabled** until the owner turns on notifications and reads nothing itself: it schedules an expedited `JobScheduler` job (`SmsJob`), no WorkManager |
| Background work | `SmsJob` starts a Flutter engine at Dart's `smsArrived`, which runs the same `Store.run` as opening the app: read the inbox (the inbox is still the only source: the broadcast's own copy of the SMS is never used, so fingerprints match), rebuild, save Home. It waits up to 10 s for the SMS to reach the inbox. SMS arriving during a pass make it read once more |
| One database user | The app screen and the job are two Flutter engines in one process. A process-wide hold (`Bridge` `holdDb`/`releaseDb`) lets one Store job run at a time, so two rebuilds never deadlock |
| What is told | Only money movements the engine applied whose SMS are **all new in that pass** (`IngestResult.fingerprints`). The overlap re-read, a second SMS about the same payment, a hand entry confirmed by SMS, and anything the app read itself (opening, Read all SMS again, after a restore) are never told. One notification per pass, replacing the last: "₹450 on HDFC card · Spendable now ₹12,340", or "3 new bank transactions" with one line each |
| Privacy | Notification visibility private; the lock-screen version says only "A new bank SMS was counted". Logs carry no amounts, SMS text or names |
| Owner setting | "Notify me about new bank SMS" in Accounts and settings, off by default; turning it on asks for `RECEIVE_SMS` and `POST_NOTIFICATIONS`. Off disables the receiver, so nothing runs in the background |

## Consequences

- Two more permissions in the release manifest (`RECEIVE_SMS`, `POST_NOTIFICATIONS`); still no INTERNET. `app/test/manifest_test.dart` checks the merged manifest.
- Each notified SMS costs one full rebuild in the background (seconds of CPU). Fine for a few bank SMS a day. `ponytail:` per-account or incremental rebuilds if battery use shows up.
- A notification can be missed (the phone kills the job, the SMS never reaches the inbox within 10 s, the app reads it first); it is never sent twice. The SMS is still counted on the next read.
- The saved Home can be up to one rebuild old; its time is always on screen until it is replaced.
