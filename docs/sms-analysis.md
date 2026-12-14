# SMS Backup Analysis

Status: 2026-10-13 · Source: one multi-year Android SMS backup (tens of thousands of messages). The file stays outside the repo and is never committed. (In production, the app reads the phone's inbox instead; see ADR 0002. The findings apply either way.)

This document keeps **general findings only**: no account numbers, card digits, amounts, people's names, or which banks the backup's owner uses. Message formats live in `engine/lib/src/parse/templates.dart`, with synthetic examples in `engine/test/fixtures.dart`; coverage is summarised in [features.md](features.md) §4.

## 1. What a backup contains

- Roughly one in eight messages is an OTP; these must be dropped, never stored.
- Messages from 10-digit numbers are personal. Some 5–6 digit numbers are business short codes and must be treated as businesses.
- Over half of business SMS carry an amount. Fewer than one in five carry an available balance.
- The backup format is `<smsall><sms><id/><threadId/><address/><person/><date/>(epoch ms)<body/><type/><read/></sms>…`.

## 2. Kinds of money SMS, most common first

Card spends and alerts; account credits; account debits; other (FASTag, wallets, bills, information); EMI and loan; charges and interest; card statements; mandates and AutoPay; card payments; refunds and reversals; insurance; investments. (Keyword-based first pass, so the order is indicative, not exact.)

## 3. Who sends what

| Kind | Notes |
|------|-------|
| Banks (savings) | Most debit/credit SMS include the available balance |
| Credit cards | One bill can cover two card numbers (e.g. a main card plus a RuPay card); add-on cards name the holder; some issuers send no statement SMS at all |
| Aggregators (e.g. CRED) | Repeat issuer "bill generated" messages, so these must be de-duplicated |
| Lenders | EMI due reminders often **name the debit account**; flexi loans (overdrafts) send an SMS for every drawdown and part-payment |
| Utilities / telecom / gas | Bill generated with amount + due date, and payment confirmation |
| Insurers | Premium paid, policy issued, renewal due |
| Investments | AMCs (SIP processed / rejected), exchanges (trades, broker balance), EPFO (passbook balance): activity evidence, not a current valuation |
| Wallets / apps | Many are promotions or requests, not money movement |

Sender IDs: one institution often uses several (e.g. ICICIT/ICICIB/ICICIO).

## 4. Patterns found

- **Salary** can arrive on the **last working day** of the month, not a fixed date.
- **Statements:** some issuers send statement SMS every month, others rarely or never, so statements must sometimes be estimated.
- **Payments:** some cards send fewer payment SMS than statements, so the bank-side debit (to CRED/BBPS) is needed as a second signal.
- **Card add-on:** spend SMS name the add-on holder.
- **Card purchase → EMI** conversions and foreign-currency spends occur.
- **Declines:** low limit, blocked card, international usage off, online limit too low, insufficient balance. They must never count as spends.
- **Own transfers:** counterparty shows the user's own name, which makes them candidates requiring confirmed own-account evidence.
- **Promotions with amounts** (pre-approved loans, offers, FD rates, "free cash") and **collect requests** (no money moves) are common.
- **Pre-debit notices** for e-mandates announce future debits (useful for the timeline).

## 5. What this changed in the design

- Data input is SMS-first, with a review queue for what can't be decided.
- Setup can be **suggested from history** (cards, accounts, loans + pay-from, salary rule, bills, insurance, SIPs).
- Bill reminders and automatic "paid" marking are possible (§12, §12.1).
- False positives (declines, promotions with amounts, collect requests, OTPs inside money SMS) are handled by the privacy filter and the formats; see [features.md](features.md) §4.

## 6. Privacy handling

- The backup and any analysis output stay outside the repo (`.gitignore` blocks SMS backups).
- OTPs, secret codes and personal SMS are dropped before storage. Only counts are kept.
- Shared knowledge across users is limited to message **formats** (no names, numbers or amounts).

## 7. Review limitations (2026-10-14)

These are exploratory keyword counts, not independently labelled accuracy results. They do not prove that all transactions, current balances, posting dates or payment sources are present. Setup needs verified opening snapshots, and ongoing reconciliation needs independent balance evidence. A future template is not correct merely because it parses without review.

Investment trades do not establish market value. Available limit does not establish card debt. Refund initiated/cashback earned does not establish settled credit. Person names do not establish account ownership or payment purpose. Secret filtering applies before network upload, including browser/local XML parsing and mixed bill/DAC messages. The revised acceptance rules are in correctness-contract.md.
