# pfm: the Mac tool

Runs the money engine on a Mac against an "SMS Backup & Restore" XML export, so formats and numbers can be checked without a phone. The app reuses this package's setup-file reader (`lib/config_file.dart`) and rupee formatting (`lib/report.dart`).

**Private files live outside the repo** (e.g. `~/pfm-private`); the tool refuses paths inside it. The database it writes holds filtered SMS (no OTPs or personal messages), but it is still private.

## Commands

Run in `tools/`:

```bash
dart run bin/pfm.dart import  --db ~/pfm-private/ledger.sqlite --xml ~/pfm-private/sms.xml
dart run bin/pfm.dart suggest --db ~/pfm-private/ledger.sqlite
dart run bin/pfm.dart config  --db ~/pfm-private/preview.sqlite --file ~/pfm-private/config.json
dart run bin/pfm.dart report  --db ~/pfm-private/preview.sqlite --file ~/pfm-private/config.json
```

- `import` stores the export's SMS through the privacy filter; importing again (or a newer export) adds only new messages.
- `suggest` lists accounts, cards, loans, salary, bills and mandates found in the SMS history.
- `config` applies a setup file. **It applies once per database**, so keep `ledger.sqlite` as SMS only and check numbers on a copy: `cp ledger.sqlite preview.sqlite`, then `config` and `report` on the copy.
- `report` prints counts and amounts only, never SMS text: accounts with their worked-out balance, the numbers, why they are estimates, and review counts. With `--file`, each account is compared with the `verify` figures. `--skeletons` adds message shapes (digits and UPI IDs removed) for formats no template understands yet. `--now 2026-10-14T18:00:00+05:30` fixes "today" for repeatable reports.

## Setup file

JSON with amounts in rupees and times as ISO with offset. Start from the synthetic [example-config.json](example-config.json) copied outside the repo. The app's **Use a setup file** reads the same format. Every list is optional.

| Key | Fields |
|-----|--------|
| `accounts` | `key` (used by other entries), `kind` (`savings`, `card`, `od`, `cash`), `name`, `institution` (an id from `engine/lib/src/parse/senders.dart`), `masks` (account digits), `minReserve`; cards: `statementDay` (last spending day on a bill), `dueDay` or `dueGapDays`, `payFrom`, `limitMode`, `cards` (`kind`: `main`/`rupay`/`addon`/`virtual`, `last4`, `holder`); overdrafts: `limit` (optional; interest isn't estimated, so older files' `rateBps`, `interestDay` and `interestTo` are ignored); `balanceBasis`; `opening`: `at` plus `available` (savings), `outstanding` (OD) or `billedUnpaid` and `unbilled` (card) |
| `cardEmis` | `card`, `principal`, `instalment`, `months`, `firstPeriod` (`YYYY-MM` of the first billed instalment); optional `rateBps` (yearly) and `fee` (processing fee before GST) |
| `cardBills` | `card`, `on` (the bill's date), `total`, `minDue`, `dueDate`: an actual bill when no statement SMS came |
| `emis` | `name`, `lender`, `loanRef`, `amount`, `day`, `debitAccount`, optional `lastMonth` |
| `recurring` | `name`, `kind` (`bill`, `subscription`, `insurance`, `sip`, `rent`, `other`), `amount`, `frequency` (`monthly`, `quarterly`, `yearly`, `customDays` with `everyDays`), `nextDue`, `payFrom`, `billerRef`, `setAside` and `saved` for yearly bills |
| `income` | `name`, `fixed`, `amount`, `rule` (`last_working_day` or `day:N`), `account` |
| `people` | `name`, `vpas` |
| `udhaar` | `person`, `direction` (`given` or `taken`), `amount`, `term` (`short` or `long`), `openedOn`, `expectedDate`, `note` |
| `verify` | Report only: account name → the balance your bank, card or lender app shows (owed amounts positive) |

Unknown keys are ignored, so notes like `"_check"` can sit next to the values they explain. The exception is `opening`: every key there other than `at` must be a balance type, or `config` stops with an error.

## Tests

`dart test` and `dart analyze --fatal-infos`.
