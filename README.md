# Spendable

> [!WARNING]
> **Made with zero manual code: 100% written by Claude (Anthropic's AI).** I directed the work, but no line of code here was written by hand. It has automated tests, but it has not been reviewed or audited by a professional. **Use it at your own risk.** It handles money and reads your SMS, so check its numbers against your bank apps before you rely on them. It is not financial advice, and it comes with no warranty (see [LICENSE](LICENSE)).

An Android app (shown as **Spendable** on the phone) that answers one question: **how much can I really spend until my next salary?** It reads bank and card SMS on the phone and works out card bills (billed and not billed yet), EMIs, monthly and yearly bills, overdrafts and udhaar. The figure counts only money that is actually in your accounts. Money people owe you is shown separately.

Everything stays on the phone: there is no server, no login and no INTERNET permission. Data leaves only when you export it yourself: an encrypted backup, a CSV, or a message shape with the digits and names removed.

## The problem, in one example month

*All names and numbers below are invented.*

Salary is ₹95,000 on the 1st. Today is the 19th, so salary is 12 days away. The bank apps add up to **₹1,70,000**. The money really mine to spend is **₹18,400**.

### Where ₹1,70,000 becomes ₹18,400

| | Amount | Left |
|---|---:|---:|
| What the bank apps show (₹62,000 + ₹41,000 + ₹17,000 in savings, ₹50,000 overdraft "available") | ₹1,70,000 | ₹1,70,000 |
| Overdraft "available" is borrowed money, not mine | −₹50,000 | ₹1,20,000 |
| Card bills due before salary (₹22,000 on the 22nd, ₹12,500 on the 25th, ₹4,000 on the 28th) | −₹38,500 | ₹81,500 |
| Card spends not billed yet (₹9,300 + ₹8,000 + ₹4,000) | −₹21,300 | ₹60,200 |
| EMIs and auto-debits (loan EMI ₹15,200, SIP ₹5,000, electricity ₹3,000, mobile ₹1,600) | −₹24,800 | ₹35,400 |
| Udhaar to return (Rohit, by the 30th) | −₹10,000 | ₹25,400 |
| Kept aside for health insurance (₹21,000 due in March) | −₹7,000 | ₹18,400 |
| **Really mine to spend, about ₹1,530 a day** | | **₹18,400** |
| Friends owe me (counted only when it arrives) | +₹14,500 | shown separately |

### Money spread over 14 places

| Group | Details |
|---|---|
| In my accounts | Salary account ₹62,000 · Savings 2 ₹41,000 · Savings 3 ₹17,000 · Overdraft: ₹50,000 used of a ₹1,00,000 limit |
| On my cards | Card 1 ₹31,300 · Card 2 ₹20,500 · Card 3 ₹8,000 |
| Friends owe me ₹14,500 | Arjun ₹3,200 and Karan ₹3,200 (Goa trip) · Neha ₹1,600 (paid half) · Sameer ₹1,500 (birthday dinner) · Vikram ₹5,000 (lent ₹20,000 in June) |
| I owe ₹50,000 | Rohit ₹10,000 by the 30th · Brother ₹40,000, no date |

### Before salary, ₹73,300 leaves in 8 payments

| Date | Payment | Amount |
|---|---|---:|
| 22nd | Card 1 bill | ₹22,000 |
| 24th | Electricity | ₹3,000 |
| 25th | Loan EMI | ₹15,200 |
| 25th | Card 2 bill | ₹12,500 |
| 27th | Mobile | ₹1,600 |
| 28th | SIP | ₹5,000 |
| 28th | Card 3 bill | ₹4,000 |
| 30th | Pay Rohit back | ₹10,000 |
| 1st | **Salary arrives** | **+₹95,000** |

### Where it goes wrong without the app

- **₹1,70,000 makes me feel rich.** A ₹25,000 phone looks affordable, but it puts me ₹6,600 into next month.
- **₹8,000 of friends' shares is still out.** I paid ₹12,800 for a Goa trip for four. My card bill counts all of it, but my own spending was only a quarter.
- **₹50,000 shows as "available" but it is the overdraft:** borrowed money.
- **Udhaar with 7 people lives in my head.** Who owes what, and since when, gets forgotten.
- **One ₹22,000 card payment shows up twice** (bank debit and card credit), so it looks like ₹44,000.
- **Yearly bills ambush me.** The ₹21,000 insurance comes once a year and finds no money waiting.

### What the app does about it

- Reads bank SMS by itself. An SMS it can't read goes to **To review**: it asks, never guesses.
- Shows one number, **Spendable until salary**, and a per-day figure, with every deduction explained.
- Sets aside the full card bills (billed and not billed yet), EMIs, auto-debits, udhaar to return and a monthly share of yearly bills.
- Keeps the overdraft as a backup, never as spendable money.
- Keeps friends' shares out of my spending, and lists who owes what, with reminders.
- Counts each payment once, even when the bank and the card both send an SMS.

## How to test

### 1. Automated tests (no phone needed)

Needs [Flutter 3.47](https://docs.flutter.dev/get-started/install) (it includes Dart). From the repo root:

```bash
(cd engine && dart pub get && dart test && dart analyze --fatal-infos)
(cd tools && dart pub get && dart test && dart analyze --fatal-infos)
(cd app && flutter pub get && flutter test && flutter analyze)
```

- `engine/` is the money logic: SMS parsing, the ledger and the numbers. Its tests include the golden scenarios G1–G3, the acceptance probes C01–C32 from the [correctness contract](docs/correctness-contract.md), and a 25,000-SMS speed test. Every test SMS is invented (`engine/test/fixtures.dart`).
- `tools/` is the Mac command-line tool.
- `app/` is the Flutter app's screen tests. One manifest test is skipped until you build a release APK, because it checks the built file (for example, that there is no INTERNET permission).

All suites run in memory on synthetic data. CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs them, builds the release APK and scans for secrets.

### 2. Try it on your own SMS on a Mac (optional)

The Mac tool reads an "SMS Backup & Restore" XML export and prints a report to compare with your bank apps. **Keep private files outside this folder**: the tool refuses paths inside it.

```bash
cd tools
dart run bin/pfm.dart import  --db ~/pfm-private/ledger.sqlite --xml ~/pfm-private/sms.xml
dart run bin/pfm.dart suggest --db ~/pfm-private/ledger.sqlite
cp ~/pfm-private/ledger.sqlite ~/pfm-private/preview.sqlite
dart run bin/pfm.dart config  --db ~/pfm-private/preview.sqlite --file ~/pfm-private/config.json
dart run bin/pfm.dart report  --db ~/pfm-private/preview.sqlite --file ~/pfm-private/config.json
```

Start `config.json` from [tools/example-config.json](tools/example-config.json). Full details are in [tools/README.md](tools/README.md).

### 3. On an Android phone

Needs the Android SDK and JDK 21. Build and install (full steps in [app/README.md](app/README.md)):

```bash
cd app
JAVA_HOME=$(/usr/libexec/java_home -v 21) flutter build apk --release --split-per-abi
~/Library/Android/sdk/platform-tools/adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

Then check by hand:

1. **Start:** open the app, unlock with fingerprint, face or PIN, and allow SMS. Accounts found in SMS are added by themselves, each starting from its latest SMS balance.
2. **Balances:** compare each account and card with your bank apps. Fix any that differ under **Manage & export** on Home.
3. **Spendable:** on Home, open "How is this worked out?". Every step from usable cash to Spendable is explained. Check that it matches what you'd work out yourself.
4. **To review:** answer the questions there. An SMS the app couldn't read must not have changed any number.
5. **Udhaar:** add a friend's share of a card spend (Set up and edit → Shared purchases). Spendable stays the same, and the friend appears under People.
6. **Backup:** make an encrypted backup, uninstall, reinstall and restore. Every number must come back the same.
7. **Notifications (optional):** turn them on in settings. A new bank SMS should give one notification.

Building without your own signing key uses the debug key. That APK can't be installed over a copy signed with another key: back up in the app first, uninstall, install, then restore.

## Documents

| Document | What it covers |
|----------|----------------|
| [Features](docs/features.md) | What the app does today, screen by screen; banks covered; what's missing; IDs used in code |
| [Architecture](docs/architecture.md) | Code map, data model, tests, and how to add a bank format, a screen or a schema change |
| [Correctness contract](docs/correctness-contract.md) | Exact money rules and the acceptance probes C01–C32 |
| [Roadmap](docs/roadmap.md) | Remaining work |
| [SMS analysis](docs/sms-analysis.md) | What a real SMS export contains (general findings only) |
| [ADR 0002](docs/adr/0002-local-first-android.md), [ADR 0003](docs/adr/0003-spend-notifications-and-instant-start.md), [ADR 0004](docs/adr/0004-start-without-setup.md) | Local-first Android app; spend notifications and instant start; start without setup. [ADR 0001](docs/adr/0001-stack.md) is superseded history |

## Contributing

Enable the secret scan once per clone: `brew install gitleaks`, then `git config core.hooksPath .githooks`. Never commit real SMS, exports, backup files (`*.pfmbackup`), the signing key or `key.properties`. Test messages must be invented: no real text, amounts, names or account numbers. New bank formats go in `engine/lib/src/parse/templates.dart`, each with a synthetic example in `engine/test/fixtures.dart`.

## Licence

[GNU AGPL-3.0](LICENSE). Anyone who receives the app can get its source, and changed versions must stay open. Most bank SMS formats are ported from [PennyWise](https://github.com/sarim2000/pennywiseai-tracker)'s parsers (also AGPL-3.0, © PennyWise contributors) and credited in `engine/lib/src/parse/templates.dart`; its test messages were rewritten with invented values as our fixtures.
