# ADR 0002: Local-first Android app

Status: **Accepted** · 2026-10-14 · Supersedes [ADR 0001](0001-stack.md) · Amended by [ADR 0003](0003-spend-notifications-and-instant-start.md) (2026-10-16: spend notifications, instant start)

## Context

- Personal use. Friends may install their own copy, but nobody shares data (D1).
- This is the owner's first Android app. The ADR 0001 design (Spring Boot server, PostgreSQL with row-level security, Firebase login, push notifications, a VPS with HTTPS) added hosting, login and multi-user isolation work. None of it improves the money logic.
- Notifications aren't wanted; the owner opens the app to check.
- The owner must be able to uninstall, reinstall and get everything back from one simple file.
- The repository is public and open source (D23).

## Decision

| Part | Choice |
|------|--------|
| App | **Flutter**, Android phone only (D2, D22) |
| Money engine | A pure **Dart** package (no Flutter dependency): privacy filter, parser, ledger, calculations. The app uses it, and so does a small Mac command-line tool for phase 1 |
| Storage | **SQLite** through drift, in app-private storage. One database file |
| SMS reading | A small **Kotlin** platform channel that queries the phone's SMS inbox (`READ_SMS`). It runs when the app opens and on pull-to-refresh; the inbox itself is the queue. Since ADR 0003 a new SMS can also start the same read in the background, when the owner turns on notifications |
| Login | None. The **app lock** uses the phone's own biometric/PIN (`local_auth`) on open and after 5 minutes in the background. `FLAG_SECURE` hides the app-switcher preview |
| Network | None. The release build declares **no INTERNET permission**, so data can't leave the phone through the app |
| Backup | **One passphrase-encrypted file** (`.pfmbackup`): a consistent database snapshot plus a manifest (app version, schema version, created time), encrypted with AES-256-GCM using a key derived from the passphrase with Argon2id. Saved and opened through Android's share sheet / file picker (no storage permission). Restore verifies the whole file before replacing anything (D20) |
| Android Auto Backup | **Off**: `allowBackup="false"` and data-extraction rules exclude everything (D20) |
| Notifications | Alerts show inside the app when it opens. Since ADR 0003, one optional notification per new bank SMS (what moved, new spendable), amounts hidden on the lock screen (D21) |
| Derived numbers | Stored facts: filtered SMS evidence, the user's entries and answers, and confirmed starting balances. Balances, bills, occurrences and projections are rebuilt deterministically from those facts, from the starting-balance date forward, inside one SQLite transaction after each read or edit |
| Distribution | Signed **APK** (sideload). The signing keystore lives outside the repo, with its own backup |

## Build phases

| Phase | What | Phone needed |
|-------|------|--------------|
| 1 | Dart engine: privacy filter, parser, ledger, calculations. `dart test` on the Mac with synthetic fixtures; the Mac tool runs the owner's real SMS export (kept outside the repo) against verified starting balances | No |
| 2 | Android app: screens, inbox reading on open, app lock, backup/restore, delete all | Yes |
| 3 | Daily use for a few weeks; fix until the numbers match the bank, card and OD apps. Then the APK to friends, if wanted | Yes |

## Options considered

| | **A. Local-first Flutter app (chosen)** | B. ADR 0001: app + server + web | C. Native Kotlin + Jetpack Compose |
|--|--|--|--|
| Work outside the money logic | App lock, backup file | Server, database isolation, login, hosting, push, HTTPS | Same as A |
| Running cost | ₹0 | ₹500–1,000/month VPS | ₹0 |
| Privacy | No automatic network egress; the user can explicitly export an encrypted backup, unencrypted CSV or sanitized message shape | SMS evidence on a server | Same as A |
| Desktop view | No (deferred) | Yes | No |
| Fits the owner | Knows Flutter; engine tests run on the Mac | Knows Spring Boot, but hosting and ops are extra | Kotlin and Android-native are new to the owner |

## Consequences

- No server code, hosting, login, multi-user database isolation or push notifications to build or run.
- **Losing the phone without a recent backup loses manual entries and answers.** SMS can be re-read if the inbox was restored on the new phone. Mitigation: a "Last backup N days ago" banner once a backup is older than 7 days.
- **A forgotten passphrase makes that backup unreadable.** The export screen says so.
- SMS deleted from the inbox before the app reads them can't be recovered; balance gap detection flags the difference.
- Parser and privacy-filter fixes ship as a new APK. Installing over the existing app keeps the data. A changed signing key would force an uninstall, so a restore from backup would be needed.
- The first full inbox read (~40k SMS) runs on the phone in the background with progress; later reads are small.
- No desktop view. The same Flutter code could later show a backup file read-only on the Mac (D22).
- Bill reminders show only when the app is opened.
- The local database isn't separately encrypted. It relies on app-private storage, Android device encryption and the app lock. `ponytail:` add SQLCipher if the phone's threat model changes (e.g. rooted device).
- Rebuilding derived numbers grows with history. `ponytail:` fine for one person's few thousand transactions a year; switch to per-account rebuilds if a rebuild exceeds ~2 s on the phone.
