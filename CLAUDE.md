# Personal Finance Manager project guide

## Purpose and status

A personal tracker of cash and debts: an Android app ("Spendable", formerly "Money") for me, which friends may later install as their own copy. Data is local by default: no server, login or hosting. Users can explicitly export an encrypted backup, unencrypted CSV or sanitized message shape. An optional on-phone notification tells the owner about each new bank SMS (ADR 0003). The headline is **Spendable until salary**, worked out only from money actually in the accounts. Money people owe me is shown separately.

Status 2026-10-17: the engine (`engine/`), Mac tool (`tools/`) and Android app (`app/`) are implemented in the current working tree. A release APK was built, installed and launched on the owner's connected Android phone. This confirms install and launch, not every device flow. Do not infer branch merge or commit status from this guide. See [docs/roadmap.md](docs/roadmap.md) for remaining beta work. The repo is public and open source under AGPL-3.0 (`LICENSE`).

## Read first

1. `docs/features.md`: what the app does today, screen by screen, banks covered, what's missing, and the meaning of every requirement ID cited in code (FR-…, BR-…, NFR-…, D…, P…, G1–G3).
2. `docs/architecture.md`: code map, data model, tests, and how to add a bank format, a screen or a schema change.
3. `docs/correctness-contract.md`: exactly how each kind of money event changes the numbers; privacy, backup and recovery rules; acceptance probes C01–C32.
4. `docs/roadmap.md` for the work you're asked to do; `docs/adr/` for decisions (0002 local-first app, 0003 notifications and instant start, 0004 start without setup; 0001 is superseded history).

If code and these documents disagree, find out which is right, then fix the other in the same change. The old requirements, solution concept, UX design, mockup and build prompts were retired on 2026-10-16; they are in git history if you need the reasoning behind an ID.

## Rules

- **Money:** whole paise, with currency and direction (in/out) explicit. Store UTC times; apply Asia/Kolkata calendar rules.
- **Cards:** the full card bill comes out of spendable money, even the part someone else owes me. Money owed to me counts only once it arrives. My spending reports leave out other people's shares.
- **Starting balances:** accounts found in SMS are added by themselves, each starting from its latest SMS balance (a card from its latest statement); the user can fix it, leave a savings account out of Spendable, or switch savings ↔ overdraft (ADR 0004). Old SMS from before the starting balance never change today's balance or make it an estimate. Spendable is shown only when every savings balance (not left out) and every card's starting figure is known; never a partial figure. Money saved for yearly bills stays set aside from cycle to cycle.
- **Overdrafts:** need no figure and never block Spendable. Keep what the bank prints (left to draw, or a signed balance); convert to used only with a limit (typed, or the lender's limit SMS; 0 = not known). OD interest is not estimated.
- **No double counting:** one real payment can produce several SMS and two account entries (e.g. bank → card). One bill or EMI occurrence links its schedule, AutoPay mandate, notice, bill and payment.
- **Never guess money:** an SMS no reviewed format understands goes to review; it never changes a number by itself. It asks only when it could count: not when it came before the starting balance of the account it could belong to, and not for a non-bank offer with no money movement (it stays stored; `couldCount` in `engine/lib/src/teach.dart`).
- **Reading SMS:** the app reads the inbox when it opens; with notifications on, a new SMS starts the same read in the background (ADR 0003). The inbox is the only source. Each source (inbox, imported file) remembers where it got to, re-reads a little overlap, and can do a full re-read. Older SMS that haven't been seen are still accepted. Fingerprints make sure nothing is applied twice.
- **Privacy:** OTPs, secret codes, personal and sent SMS are dropped before storage: never in the database, backup file or logs. A money SMS that contains a code is cleaned or dropped. Never commit real financial data.
- **No network:** the release app has no INTERNET permission; Android auto backup is off. Data leaves only in a backup file or unencrypted CSV the user exports, or as message shapes (digits, names and UPI IDs removed) the user shares after seeing them.
- **Backup file:** one passphrase-encrypted file (AES-256-GCM, Argon2id key). Restore verifies the whole file before changing anything. A backup → reinstall → restore round trip must reproduce the same ledger (C30, C31).
- **App lock:** the phone's fingerprint/face/PIN on open and after 5 minutes in the background. There's no login.
- **Engine:** the money logic is a pure Dart package with no Flutter dependency, tested with `dart test` on the Mac. The app and the Mac tool only call it.
- **Real data on a phone:** the owner's data is on schema v2 (v1 plus one index, 2026-10-24). Never edit a released version again: every schema change bumps `schemaVersion` with a migration step in `ledger_db.dart`, and old backups must still restore. Installs must keep the same signing key and a version code ≥ 2001 (see `app/README.md`).
- **Public repo (AGPL-3.0):** credit PennyWise (AGPL-3.0) wherever its parsers are ported. Never commit real SMS/exports, backup files (`*.pfmbackup`), the signing keystore or `key.properties`. The secret scan must stay clean. Fixtures are invented: no real text, amounts, names or account numbers.
- **Loans:** only EMIs are tracked; scheduled repayments still count in planning. The assets-minus-debts figure is labelled "Own minus owe (loans not included)", never "Net worth".
- **Not built:** investment and property values, wallet balances, loan outstanding, advanced insights, desktop view and iPhone. Setup/editing, reconciliation, CSV export and source-message UI are implemented. A release APK is installed and launched; full phone-flow validation remains outstanding. SMS transactions are never edited by the user: similar entries require explicit confirmation and duplicate SMS can be linked; balance corrections do not become expenses. No cash accounts: an ATM withdrawal is Cash spending. English only. Learning a format from the user's own example is built (`engine/lib/src/teach.dart`); learning shared between users stays out. Expected income schedules are forecast-only and never create transactions or change current balances/spendable cash. Keep deferred fixtures marked as deferred.
- **Screens use plain words** (FR-UX-09, `app/lib/words.dart`). Internal terms like read position, posting, occurrence or receivable never appear on screen.
- **Tests:** every change has tests. G1–G3 and C01–C32 must keep passing. Never claim a test passed because a document says so.
- **Docs:** when behaviour changes, update `docs/features.md` (and `docs/architecture.md` if the structure changes) in the same commit.

## Commands

Engine (`engine/`) and Mac tool (`tools/`):
- `dart test`: all tests (in-memory SQLite, synthetic data). `dart analyze --fatal-infos` must stay clean.
- `dart run build_runner build`: regenerate `ledger_db.g.dart` after editing `lib/src/db/schema.drift`. Generated code is committed; CI checks it is current.
- Schema change: edit `schema.drift`, bump `schemaVersion`, add the `onUpgrade` step, run build_runner and `dart run drift_dev make-migrations`, keep the generated upgrade tests passing.
- Bank SMS formats are data in `lib/src/parse/templates.dart`; add one with a synthetic fixture in `test/fixtures.dart`.
- Mac tool (private files must live outside the repo; it refuses paths inside it): `dart run bin/pfm.dart import|suggest|config|report --db ~/pfm-private/ledger.sqlite ...`. `config` applies once per database: copy `ledger.sqlite` (SMS only) to `preview.sqlite`, then `config` and `report --file config.json` on the copy. See `tools/README.md`.

App (`app/`, Flutter):
- `flutter test` (the manifest test needs `flutter build apk --release` first), `flutter analyze`.
- It uses the engine and never re-implements money logic. Database work runs in `lib/store.dart` jobs (one long-lived background isolate, which keeps the engine's parse cache between saves); pass jobs as top-level functions so they carry only their arguments.
- Build with JDK 21 (`JAVA_HOME=$(/usr/libexec/java_home -v 21)`; the owner's default is Java 8): `flutter build apk --release --split-per-abi`, then `~/Library/Android/sdk/platform-tools/adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (keeps data). adb isn't on PATH and needs the sandbox off.

Secret scan: `git config core.hooksPath .githooks` once per clone (needs `gitleaks`); CI scans the full history.
