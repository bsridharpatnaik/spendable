# Architecture and code map

How the code is put together and how to change it safely. What the app does is in [features.md](features.md); the money rules and acceptance probes are in [correctness-contract.md](correctness-contract.md); decisions are in [adr/](adr/).

## Repository

| Folder | What | Language | Tests |
|--------|------|----------|-------|
| `engine/` | The money engine: privacy filter, SMS parser, ledger, numbers, plan, alerts, review, setup suggestions. No Flutter dependency | Dart | `dart test` (in-memory SQLite, synthetic data) |
| `app/` | The Android app: screens, inbox reading, app lock, backup, notifications. Uses the engine; never computes money itself | Flutter + a little Kotlin | `flutter test` |
| `tools/` | Mac command-line tool: import an SMS export, apply a setup file, print a report | Dart | `dart test` |
| `docs/` | This documentation, ADRs, correctness contract, SMS analysis | Markdown | — |
| `.githooks/` | Pre-commit secret scan (gitleaks) | shell | — |

The app depends on `engine` and on `tools` (it reuses the setup-file reader and rupee formatting).

## Engine pipeline

```
SMS (inbox or XML)
  → parse/privacy.dart      drop OTPs, personal, sent, promo, collect requests (counts only)
  → intake.dart             fingerprint, store filtered SMS once (sms table), advance read position
  → parse/senders.dart      DLT header → institution
  → parse/classify.dart     institution's templates (parse/templates.dart), then formats the user taught for that
                            sender (teach.dart, stored as learned_rule) → typed events; else a low-confidence guess
  → ledger/facts.dart       load every fact (config, anchors, answers, SMS)
  → ledger/derive.dart      events → economic transactions and postings; dedupe and merge; entity resolution; reviews
  → ledger/balances.dart    per-account balances from starting balances and SMS balances (an OD's left to draw without a limit); card bills and EMI plans; gap checks
  → ledger/occurrences.dart bills, EMIs, notices, udhaar dues; paid/late status
  → ledger/persist.dart     write derived tables in one transaction (rebuild)
  → numbers.dart            N1–N5, horizon, confidence and reasons
  → plan.dart               projections, payday checklist, expenses
  → alerts.dart, review.dart, setup.dart
  → entries.dart            the transaction list: every posting behind a balance, with its source
```

`rebuild(db, now)` returns `(Facts, Derived)`; `computeNumbers(f, d, now)` turns them into what screens show. A rebuild is deterministic: the same facts give the same numbers.

### Data model (`engine/lib/src/db/schema.drift`)

- **Facts** (never rebuilt): `setting`, `read_position`, `sms` (filtered text only), `ignored_count`; configuration `account`, `account_alias`, `card`, `emi`, `card_emi_plan`, `recurring_item`, `mandate`, `income_source`, `person`, `person_alias`, `share`, `udhaar`, `reserve_entry`, `balance_anchor` (starting balances and corrections), `manual_entry`, `user_answer`, `learned_rule`, `config_history`.
- **Derived** (cleared and rebuilt from facts): `economic_txn`, `event`, `posting`, `balance_snapshot`, `hold`, `occurrence`, `allocation`, `review_item`.
- Facts point at derived rows only through stable text keys (`sms:<fingerprint>`, `txn:<key>:purpose`, `txn:<key>:same` for "Same as"), never derived ids, so a rebuild can't orphan an answer. A balance fix is a `balance_anchor` of kind `correction`; a hand entry is a `manual_entry` edited in place (history in `config_history`).
- Money is INTEGER paise; instants are INTEGER UTC milliseconds; calendar dates are TEXT `YYYY-MM-DD` in Asia/Kolkata. Config rows are soft-deleted and every edit appends the old row to `config_history` (`engine/lib/src/config.dart`: `addConfig`, `editConfig`, `deleteConfig`, which also validate links).
- Generated code: `engine/lib/src/db/ledger_db.g.dart` (committed; CI checks it is current).

## App (`app/`)

| File | What |
|------|------|
| `lib/main.dart` | Start-up, tabs, and `smsArrived`, the entry point the background job runs |
| `lib/store.dart` | All database work as jobs in one long-lived background isolate, one at a time: inbox reading (with overlap), rebuild, every user change. The isolate lives as long as the `Store`, so the engine's parse cache (`_parsed` in `ledger/derive.dart`: each stored SMS is parsed once per app run, not on every save) survives between jobs. Returns a `Snapshot` worked out by the engine. Saves Home after each rebuild (`home_view.dart`) |
| `lib/home.dart`, `bills.dart`, `expenses.dart`, `people.dart`, `accounts.dart` | Screens |
| `lib/transactions.dart` | Transaction lists (all accounts, one account), a transaction's source, hand entries, "Same as…", fix balance, and their jobs |
| `lib/teach.dart` | Messages not understood, the teach flow, messages taught, sharing message shapes |
| `lib/words.dart` | All on-screen wording for engine items (FR-UX-09) |
| `lib/lock.dart` | App lock and first run |
| `lib/backup.dart` | The `.pfmbackup` format and restore checks |
| `lib/notify.dart` | Which movements a background read tells about |
| `lib/setup_editor.dart` | Metadata-driven in-app setup/edit forms, typed links, validation and audited engine jobs |
| `lib/reconciliation.dart` | Bank comparisons recorded as answers plus balance corrections; gap and correction history |
| `lib/csv_export.dart` | Account/date selection and file-picker export with temporary-file cleanup |
| `lib/source_messages.dart` | Received SMS evidence for suggestions/reviews, sender and IST time, paged display |
| `lib/design.dart` | Shared light/dark Material theme and summary-card styling |
| `lib/model.dart`, `platform.dart` | App state and the platform channel |
| `android/.../MainActivity.kt` | Permissions, file picker, `FLAG_SECURE` when screenshots are turned off |
| `android/.../Bridge.kt` | Inbox query, the process-wide database hold, notifications (shared by both Flutter engines) |
| `android/.../SmsJob.kt` | `SMS_RECEIVED` receiver (priority 999, disabled until notifications are on) and the JobScheduler job that runs `smsArrived` |
| `tool/check_backup.dart` | Checks a backup file on the Mac |
| `tool/make-signing-key.sh` | Makes the signing key in `~/pfm-keys` (outside the repo) |

Rules: pass store jobs as top-level functions so they carry only their arguments. The app screen and the background job are two Flutter engines in one process; `Bridge` holds the database so only one job runs at a time. Logs never carry amounts, SMS text or names.

## Mac tool (`tools/`)

`bin/pfm.dart` dispatches `import` (`lib/import.dart`, `lib/xml_export.dart`), `suggest`, `config` (`lib/config_file.dart`, the setup-file reader the app also uses) and `report` (`lib/report.dart`). It refuses private files inside the repo. See [tools/README.md](../tools/README.md).

## Tests

| Suite | Where | Covers |
|-------|-------|--------|
| Parser | `engine/test/parse_test.dart` + `fixtures.dart` | Every synthetic SMS fixture (F01…F366; from F172 the shapes of PennyWise's test messages) parses to the expected type and fields; privacy filter |
| Ledger | `engine/test/ledger_test.dart`, `ledger_db_test.dart` | Balances, cards, holds, dedupe, schema |
| Contract | `engine/test/contract_test.dart` | Acceptance probes C01–C32 (engine side) |
| Features | `engine/test/features_test.dart` | Configuration, OD, alerts, review, notices, setup suggestions (P-numbered groups) |
| Transactions | `engine/test/entries_test.dart` | The list, hand entries, "Same as", balance fixes; each survives a full re-read and a copy of the database |
| Golden | `engine/test/golden_test.dart` | G1–G3 synthetic scenarios: the headline, the plan and a top-up |
| Scale | `engine/test/scale_test.dart` | 25k transactions ingest and rebuild in seconds |
| Migration | `engine/test/drift/` | Saved schema versions and upgrade tests |
| Tool | `tools/test/import_test.dart` | Import, setup file, report, refusing in-repo paths |
| App | `app/test/` | Store jobs, screens, notifications, accounts, the merged Android manifest (no INTERNET, backup off) |

Fixtures are invented: never real SMS text, amounts, names or account numbers. `test/support.dart` builds a synthetic user through the engine's own config and intake functions.

## How to change things

**Add or fix a bank SMS format.** Add a `Template` in `engine/lib/src/parse/templates.dart` (id `institution.kind.variant`, the institution id, a pattern using `{amt}`, `{card}`, `{acct}`, `{date}`, `{bal}`, `{avl}`… placeholders, the event types it produces, optional `detail`). A new sender header goes in `parse/senders.dart`. Add a synthetic fixture to `engine/test/fixtures.dart` with the expected fields, and a ledger test when the format changes money. Order matters: the first matching template of an institution wins. Formats ported from PennyWise (AGPL-3.0) keep its credit at the top of `templates.dart`; mark a shape rebuilt without a sample message as such. A real message's shape can be printed without its digits by the Mac tool's `report --skeletons`.

**Change the schema.** Schema v2 is in use on the owner's phone, so **released versions can no longer be edited**. Edit `schema.drift`, bump `schemaVersion` in `ledger_db.dart`, run `dart run build_runner build` and `dart run drift_dev make-migrations` (it saves `drift_schemas/ledger/drift_schema_vN.json`, regenerates `ledger_db.steps.dart` and the test schemas), add the `fromNToN+1` step to `stepByStep` in the `MigrationStrategy`, and keep `test/drift/ledger/migration_test.dart` passing. v1 → v2 only creates `economic_txn_reverses`: clearing `economic_txn` on every rebuild otherwise checked its self-reference by scanning the table for each row (25k SMS: ~9 s per save, 1.7 s with it). A backup made by an older version must still restore. A backup made by an older version must still restore.

**Add a screen or an action.** Put the database work in a `Store` job (`app/lib/store.dart`) that calls engine functions (`addConfig`, `editConfig`, `answerReview`…), never money logic in the app. Words go through `words.dart` and follow FR-UX-09.

**Release a build to the phone.** See [app/README.md](../app/README.md): build with JDK 21, `--split-per-abi`, install the arm64 APK with `adb install -r` (keeps data).

## CI and checks

`.github/workflows` runs on every push: engine (build_runner must leave generated code unchanged, `dart analyze --fatal-infos`, `dart test`), tools (analyze, test) and app (`flutter analyze --fatal-infos`, `flutter build apk --release`, `flutter test`). gitleaks scans the full history. Locally, `git config core.hooksPath .githooks` once per clone runs gitleaks before each commit. `.gitignore` blocks SMS exports, `*.sqlite`, `*.pfmbackup`, keystores and `key.properties`.

Implemented in the current source: `engine/lib/src/export.dart` renders escaped CSV from account movements; `ledger/refunds.dart` caps cumulative purchase allocations and identifies excess credits. Review payloads and setup suggestions carry source SMS IDs. No stored-schema change is required. `app/lib/calculations.dart` renders engine-owned formulas and source links; `parse/generic.dart` proposes review-only hints. Expected income stays in existing `income_source` rows; `primary_income_id` is a backed-up setting. Multiple included monthly sources affect forecasts only; no transaction is generated. The schema is v2 (2026-10-24: one index, no table change). A release APK was built, installed and launched on the connected Android phone; full device-flow validation remains outstanding. The latest Home action-sheet change passed `flutter analyze`; see [features.md](features.md) for the test boundary.

`app/lib/onboarding.dart` coordinates a resumable five-step setup using existing account/configuration/review screens; nothing in it blocks. Settings record active/later/done and the current step. After every inbox read `Store.run` calls the engine's `autoAddAccounts` (`setup.dart`) with the suggestions that snapshot already worked out, and rebuilds again only when it added an account (ADR 0004). `Numbers.missing` lists accounts whose figure Spendable needs; `HomeView` caches it (backward-compatible) so a cold start shows the same prompt instead of a figure. Existing data without these settings bypasses the guide. The guide never creates transactions from expected income.
