# Personal Finance Manager

An Android app that answers one question: **how much can I spend until my next salary?** It reads bank and card SMS on the phone and works out card bills (billed and not billed yet), minimum balances, EMIs, monthly and yearly bills, overdrafts and udhaar. The figure counts only money that is actually in your accounts; money people owe you is shown separately.

Data stays in app-private storage: there is no server, login or INTERNET permission. The user can explicitly export a passphrase-encrypted backup, an unencrypted transaction CSV, or a privacy-filtered message shape after reviewing it.

**Status (2026-10-17):** the app has been built and installed on the owner's connected Android phone. Setup/editing, reconciliation, CSV export, reviewed generic SMS suggestions, forecast-only expected income and resumable onboarding are implemented. This confirms installation and launch, not a full device validation of every permission, import and restore flow. Bank formats are verified for specific message shapes; this is not all-bank or all-format coverage. See [roadmap.md](docs/roadmap.md) for remaining work.

## What it does

- **Spendable until salary**, with every deduction explained, plus Free right now, Next month and Own minus owe.
- **Card bills** per card, including RuPay and add-on cards on one bill and card EMIs with interest and GST.
- **Bills and EMIs**, AutoPay notices, yearly bills set aside monthly, overdraft interest.
- **To review:** questions the app can't answer by itself (what a payment was, a missing transaction, a new card). It never guesses money.
- **Setup and reconciliation:** edit accounts and related records in the app, compare balances with bank figures, and keep correction history without recording corrections as spending.
- **CSV export:** select account and date range; exports are unencrypted reports, separate from encrypted backups.
- **Forecasts:** expected income schedules affect projections only; they never create transactions or increase current balances or spendable cash.
- **Guided setup:** optional SMS import, manual path after permission denial, confirmed balances, optional income/commitments, saved progress and resume.
- **Alerts** inside the app, and an optional notification after each new bank SMS.
- **App lock** with the phone's fingerprint, face or PIN; encrypted backup and restore; delete all.

Full detail, including what isn't built yet: [docs/features.md](docs/features.md).

## Documents

| Document | What it covers |
|----------|----------------|
| [Features](docs/features.md) | What the app does today, screen by screen; banks covered; what's missing; IDs used in code |
| [Architecture](docs/architecture.md) | Code map, data model, tests, and how to add a bank format, a screen or a schema change |
| [Correctness contract](docs/correctness-contract.md) | Exact money rules and the acceptance probes C01–C32 |
| [Roadmap](docs/roadmap.md) | Features needed before sharing with friends, and the plan |
| [SMS analysis](docs/sms-analysis.md) | What a real SMS export contains (general findings only) |
| [ADR 0002](docs/adr/0002-local-first-android.md), [ADR 0003](docs/adr/0003-spend-notifications-and-instant-start.md) | Local-first Android app; spend notifications and instant start. [ADR 0001](docs/adr/0001-stack.md) is superseded history |

## Get it on a phone

Build and install instructions are in [app/README.md](app/README.md). In short: Flutter 3.47, the Android SDK and JDK 21; `flutter build apk --release --split-per-abi`; `adb install -r` the arm64 APK. Installing over an existing copy keeps its data.

## Run your SMS export on a Mac

The Mac tool reads an "SMS Backup & Restore" XML export, applies a setup file and prints a report you can compare with your bank apps. See [tools/README.md](tools/README.md). Keep every private file outside this folder; the tool refuses paths inside it.

## Development

```bash
(cd engine && dart test && dart analyze --fatal-infos)
(cd tools && dart test && dart analyze --fatal-infos)
(cd app && flutter test && flutter analyze)
```

Enable the secret scan once per clone: `brew install gitleaks`, then `git config core.hooksPath .githooks`. CI runs all three suites, builds the release APK and scans the full history. The repository is public: never commit real SMS, exports, backup files (`*.pfmbackup`), the signing key or `key.properties`.

## Licence

[GNU AGPL-3.0](LICENSE). Anyone who receives the app can get its source, and changed versions must stay open. Most bank SMS formats are ported from [PennyWise](https://github.com/sarim2000/pennywiseai-tracker)'s parsers (also AGPL-3.0, © PennyWise contributors) and credited in `engine/lib/src/parse/templates.dart`; its test messages were rewritten with invented values as our fixtures.

## History

Requirements v1.0–v2.0 (2026-10-13 to 10-14) planned a server and web app, then moved to a local-first Android app (ADR 0002). Phase 1 (engine and Mac tool) and phase 2 (the app) were built on 2026-10-14 to 10-16. The planning documents (requirements, solution concept, UX design, mockup, build prompts) were retired on 2026-10-16 in favour of the documents above; they remain in git history.
