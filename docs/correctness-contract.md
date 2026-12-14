# Financial correctness and recovery contract

Version 2.0 · 2026-10-14 · Local-first Android app (ADR 0002). The engine and app implement it; the probes in §9 are tests in `engine/test/contract_test.dart` and `app/test/`. What the app does as a whole is in [features.md](features.md).

This contract defines how financial evidence changes state. It supersedes earlier add-back, strict-watermark and assumed-payment rules. v1 provides cash-backed planning and tracked debts; it does not promise exact balances from SMS alone or a complete net-worth calculation.

## 1. Evidence, ledger and ownership

- Separate sanitized source evidence, typed events, economic transactions, account postings, obligation occurrences, snapshots, allocations and projections. Several messages can support one movement; a movement can have two postings (bank→card, bank→OD, bank→cash). Do not merge away either posting.
- All data belongs to the one person using the app and lives in app-private storage. Nothing is sent over the network. Data can leave only through explicit user actions: encrypted backup export, unencrypted CSV export, or sharing a sanitized message shape. Foreign keys keep every reference inside the database consistent.
- Stored facts are filtered SMS evidence, user entries and answers, and starting balances (the user's, or taken from a bank SMS with that provenance). Postings, balances, occurrences and projections are derived from them deterministically, so a replay or rebuild gives the same result.
- Money is integer paise; signed direction is explicit, currency retained. Conversion is an estimate with rate/time/source; unknown rates require review. Round at defined allocation boundaries, retain remainders and avoid drift.
- Each state-changing action is reversible through audited compensation. Replay/version upgrades replace derived effects rather than append a second effect; user-resolved overrides survive reprocessing. Reject split sums above the original spend; enforce repayment allocation ≤ incoming credit and remaining debt unless excess is explicitly classified.
- Configure per-account identifier aliases with effective dates. Same bank plus last three/four digits is not guaranteed unique. Ambiguous masks, new/replaced cards and issuer variants require confirmation.

## 2. Safe to spend, expected collections and total debt

N1 = sum(available-to-withdraw savings − configured minimum reserve). Negative per-account shortfalls stay visible; do not clamp them silently. A minimum reserve is a conservative planning floor; tracking monthly/quarterly average-balance compliance is outside v1.

N2 = N1 − full billed-unpaid card debt − full unbilled card debt − return-now personal debt. A positive card credit is not bank cash: retain it separately and apply it to card liabilities/purchases; add to N1 only after a confirmed bank refund.

N3 = N2 − remaining unique horizon commitments (OD interest is not estimated, so not among them) − funded unspent reserves − new unfunded reserve allocations. Exclude overlaps already represented by card debt, return-now debt, or a funded reserve. Show negative results as a deficit. Collections are never added until received.

Expected after collections = N3 + open collectible receivables. This is a forecast. Do not call it cash or use it to show All bills covered. Loan/OD withdrawals are borrowed funding, not income. OD principal may be excluded from N2 by the chosen default, but all planned/due repayments count as commitments and total debt is always visible.

N4 is the selected next-cycle plan: fixed expected income minus unique commitments, new reserve contributions, remaining annual-renewal funding shortfall and selected OD principal repayment. Opening cash is shown separately; do not count a receipt again if already included there. An additional collections scenario is separate from the base plan. A monthly contribution and annual payment backed by that reserve are not both fully deducted.

N5 is Own minus owe: tracked assets + unique receivables − full tracked liabilities. No claim of net worth while mortgage/other loan principal is excluded. Include deferred outstanding card-EMI principal exactly once; current-cycle instalment principal moves from deferred to billed, not a new liability. Interest/fees increase liability separately.

Personal expense reporting excludes someone else's assigned share. Tagging, converting a receivable to udhaar or writing it off does not move cash. Collection increases the actual destination account once and reduces receivables once. A write-off reduces tracked assets and reclassifies expense without a second cash deduction. A purchase refund updates the card and the linked receivable/personal share; confirmed collections in excess of the revised entitlement create a payable/refund review, not free income.

## 3. Opening positions and as-of anchors

An opening position is a balance with semantics and effective time per savings/OD, billed-unpaid/unbilled/card-credit positions per card, deferred EMI principal, existing person balances and funded annual reserves. Record provenance (user verified, bank verified, estimated). Accounts found in SMS are added with their latest dated SMS balance as the opening position, provenance bank verified (ADR 0004): a savings or OD balance at that SMS, a card's statement total as billed-unpaid at its cutoff with nothing unbilled. The screen names the SMS date; a user correction replaces it. Spendable needs an available balance for every savings account not left out, and an opening position for every card. While one is missing the headline is Incomplete and not shown; never a guessed or partial figure. A savings account may be left out of N1 instead (only lowers the headline); a card may not. An overdraft needs no opening position: its usage is excluded from N2 by default. Its figure is kept as the bank prints it: what is left to draw ("available", or an unlabelled positive balance) is converted to usage only with a limit (configured, or from the lender's limit SMS). A negative balance is minus usage. OD interest is not estimated: the lender's actual debit is the evidence. Closed/inactive history can be inspected but cannot silently change active balances.

History before each opening cutoff is for discovery/history, not reapplied to current cash. A snapshot establishes state at its effective instant; retain event history around it. Later effective events apply once. Older-arriving snapshots must not replace newer anchors. Later-arriving old transactions reconcile the historical window without a second reduction of current verified balances. A manual balance correction is an anchor/adjustment, not an unexplained income/expense.

Store event time, SMS received time, app read time, snapshot effective time and uncertainty separately. A report with only a date does not prove transaction order within that day; review or retain an estimated interval. A user-resolved snapshot conflict stays resolved; a newer verified report can anchor future state.

## 4. SMS discovery, privacy and idempotency

Use per-source read positions (phone inbox, each imported file) as reading optimizations, not acceptance gates. Read with overlap at the boundary and support an explicit full re-read. Accept all unseen eligible messages even if timestamp ≤ read position. Source record IDs help ordering; fingerprints identify repeats across the inbox, imported files and a restored inbox. New inbox messages cannot block older file records. Do not trust global XML order or device clocks.

The phone's SMS inbox is the queue; nothing is copied elsewhere before filtering. Commit source evidence, derived effects and the read position in one local transaction, with unique keys. Killing the app, a corrupt XML tail or a changed read position cannot duplicate accepted postings or lose unapplied records. Read status states the last durable read position and pending/error counts. A future-dated message cannot block reading. Rebuild derived state from accepted evidence when out-of-order input matters.

The financial source fingerprint is a hash of normalized sender + received timestamp + filtered text; store source identifiers (inbox message ID, file record position) as well. Distinguish repeated messages from repeated real transactions. Strong issuer/rail references scoped to account and date support economic matches. Amount, merchant, name and proximity alone are candidates. Same account, same amount within two minutes may be two legitimate purchases.

Filter secrets, sent messages and personal text before anything is stored. The XML reader (Mac tool) supports both shapes, disables DTD/external entity resolution and limits record/body size. Mixed financial messages with OTP/PIN/DAC/secret text must be redacted using reviewed rules or discarded entirely; the code never reaches an evidence body, template, error, log or backup file. A second check before every database write rejects residual secrets. Dropped messages produce counts only; no secret-derived fingerprints are stored. An alphanumeric sender alone is not evidence of payment.

98% automatic handling is not a correctness proof. Report labelled held-out recall, exact fields/entity/currency/direction accuracy, false automatic application and review rate, with denominators. Mandatory negative/privacy fixtures permit zero false financial applications and zero secrets stored/logged/backed up. Review old/new parser versions against deterministic replay before shipping an update. Template changes are developer-reviewed and ship with the app; personal corrections stay on the phone and never change bundled templates.

## 5. Balances, gaps and pending money

Normalize snapshots to available-to-withdraw once. Ledger balance requires subtraction of active holds/unavailable credits; available balance may already exclude them. Track semantics per source. Unknown semantics → review; never subtract twice. Compare snapshot chains only when basis/time/order are compatible.

An account gap is an unexplained reconciliation adjustment, not proof of expense, income or EMI settlement. A verified account snapshot can update the balance and record the residual explanation once; do not set the balance and also deduct the residual. Several unseen transactions can explain one gap; a late event may partly consume it. Monetary changes cannot be dismissed away with Ignore.

Card available limit measures capacity, not debt. Holds, limit changes, EMI principal blocking and released authorizations can change capacity. Do not immediately add a spend to debt from a capacity discrepancy. A verified outstanding snapshot can anchor liability with an unexplained adjustment. Downgrade monetary confidence when material uncertainty remains.

A failed transaction notice alone never cancels a posted debit. Debit → disputed/pending → confirmed reversal is distinct from decline-before-debit. Preserve both debit and credited reversal for chronology and audit. Refund initiated/cashback earned/SIP rejected are informational until settled. Cashback cap/mandate max/verification amount must not create an invented balance.

## 6. Card cycles, payments and EMIs

On statement day create a provisional bill; do not claim transaction-date cutoff equals issuer posting cutoff. Actual statement total confirms a snapshot, not item membership. Preserve unmatched purchases in the uncertainty reconciliation; identify a specific late-posted item only from supporting evidence. Due dates without evidence stay estimated.

Store statement total at cutoff separately from payments/credits after cutoff and outstanding now. When a new bill rolls forward unpaid debt, historical unpaid is superseded for current-liability aggregation; never sum two cumulative statements. Actual statement arriving after payment preserves the payment. A due reminder may be stale and cannot reopen an already settled bill without new evidence.

Payment initiated/pending, confirmed, failed/reversed, partly settled, minimum covered and fully settled are separate facts. Remaining balance = total at cutoff plus valid adjustments minus allocated settled payments/credits; excess is card credit, not savings. Retain full-balance reminders after partial/minimum-only payment; minimum reminder stops only when covered. A pending payment has a settlement-check reminder; a reversal restores the relevant obligation/reminder.

Source-aware payment: savings→card posts both once; other-card→card transfers liability; cash→card reduces cash if tracked; someone else's payment requires gift, debt or receivable-settlement classification. Receipt-only confirms destination settlement but cannot guess the source debit. Unknown funding makes position Estimated until resolved; do not silently increase safe-to-spend. Bank-debit-only keeps destination pending and flags settlement uncertainty instead of deducting two confirmed liabilities in the base ledger.

Card EMI conversion retains outstanding principal and records instalment schedule. Missing tenor, rate/fees or instalment amount is review, not fabrication. If an instalment is already in the card bill, do not create an additional cash commitment. Planned bank-loan EMI is one occurrence even when reminder, debit, receipt and mandate all appear. Gap equal to EMI amount only suggests a match.

## 7. Unique commitments, reserves and timing

Create one obligation occurrence for an item/period. Recurring schedule, mandate, pre-debit notice, generated bill, purchase and receipt link to that occurrence. Actual replaces estimate; mandate max is not expected bill. Revocation stops the payment rail, not necessarily the obligation. Cancellation of obligation needs confirmation.

Reserve ledger tracks opening funded allocation, subsequent allocation, release and purchase/payment. Contributions reclassify existing cash; they do not create cash. Funded reserve cannot exceed backing cash, and backing already unavailable for another purpose cannot be reused. Contribution = remaining unfunded target / remaining contribution periods, with rounding remainder. A near-term renewal shortfall is reserved once. Payment consumes/release earmark once; future renewal starts a new target.

Horizon includes unpaid overdue occurrences and scheduled long-term repayments. If salary absent, use labelled 30-day mode; if expected salary is late, retain overdue commitments and extend projection using a defined rolling horizon until arrival. Same-day debit-before-salary must be covered without assuming incoming salary already exists. Multiple income sources require a chosen primary planning cycle. Per-day allowance requires N3 ≥ 0 and positive known day count; otherwise show Deficit / Salary due / Awaiting salary.

Internal-transfer suggestions use max projected deficit below account floor across the horizon, not total debits subtracted twice. Check funding account coverage too; if insufficient, show overall shortage. Sum confirmed partial transfers and recompute remaining coverage before auto-tick. OD repayment reduces cash and debt, so it is not neutral like savings-to-savings transfer. Cash item due date does not prove payment.

## 8. Trust and recovery UX

Show last successful SMS read, pending/parse-error counts, last verified balance by account, estimated bill status and last backup date independently. A fresh read with unreviewed monetary evidence is Estimated/Incomplete. Never show All bills covered when required opening data, ambiguous funding, projected deficits or material unresolved liabilities remain. Preserve negative signs, partial-payment reminders and explainable adjustments. Provide full re-read, manual correction and undo without requiring silent deletion of history.

Backup export writes one consistent snapshot of all data and encrypts it with the user's passphrase; it contains no secret, personal or sent SMS. Restore verifies the whole file before changing anything. A wrong passphrase, a damaged, truncated or edited file, or a file from a newer app version leaves existing data untouched and says why; a file from an older version is migrated. A successful restore replaces all data, then reads the inbox again; already-applied SMS add nothing. Delete all data removes the database, settings and read positions. The app lock hides financial screens; it never changes data. A tested backup → reinstall → restore round trip on the real phone is required before daily reliance.

## 9. Executable acceptance probes

Use synthetic data only. Execute through the engine's configuration, intake, review and payment functions and the app UI once implemented. Read back persisted postings, snapshots, occurrences, allocations, reminders and displayed numbers. No runtime pass is claimed by this document.

| ID | Setup and action | Required assertion |
|---|---|---|
| C01 | ₹30k usable, ₹40k card debt, tag ₹20k for Ravi | N2 remains −₹10k; expected-after-collection +₹10k |
| C02 | Collect ₹5k into savings against C01 | N2 −₹5k; receivable ₹15k; income unchanged; retry neutral |
| C03 | Commit message at timestamp T, then different unseen message at T | Both events/postings persist; read position doesn't reject second |
| C04 | Import descending XML, then read an inbox holding a newer message; re-read the overlap | Same final state as clean chronological input |
| C05 | Kill the app before and after the commit of a read; reopen and read again | Exactly one durable effect per message; read continues from the stored position |
| C06 | Opening savings ₹50k today, confirmed or taken from today's SMS; import last year's ₹10k debit | Today's balance ₹50k, historical evidence preserved |
| C07 | Ledger ₹1L, hold ₹20k; available snapshot ₹80k, floor ₹10k | Usable ₹70k, not ₹50k; release not income |
| C08 | Card limit falls ₹20k due to confirmed hold/EMI blocking | No new ₹20k debt/spend; capacity change only |
| C09 | Bank ₹100 → debit ₹10 with available ₹80; late missing ₹10 arrives | Anchor ₹80 remains; one residual replaced, not deducted twice |
| C10 | Two real ₹500 purchases, same card/merchant within two minutes, different refs | Both survive; repeated evidence for either doesn't add a third |
| C11 | ₹20k card bill; confirmed ₹500 minimum payment | ₹19,500 remains; minimum-covered true; full-balance reminders active |
| C12 | Initiate card payment then failure/reversal | Cash/destination pending states explicit; settled reversal restores obligation |
| C13 | Pay ₹10k after cutoff, then delayed ₹20k statement | Remaining ₹10k; one source debit; payment not lost |
| C14 | ₹1k schedule + mandate + pre-debit + card purchase + statement | One obligation; instalment/purchase counted once |
| C15 | Carry unpaid ₹5k into a new statement with ₹2k new spend | Current liability ₹7k, not ₹12k |
| C16 | Reserve ₹60k funded; next cycle starts | Entire ₹60k remains excluded; doesn't reset to monthly share |
| C17 | Target ₹1.2L, reserve ₹60k, six periods left; fund ₹10k; pay from reserve | Contribution ₹10k, funded ₹70k; consume correctly; no duplicated premium |
| C18 | ₹38k renewal, reserve ₹6,708, next contribution ₹6,708 | Remaining shortfall ₹24,584 appears once in plan |
| C19 | ₹24,999 EMI conversion with absent tenor | Principal remains tracked; schedule incomplete; no invented instalment |
| C20 | Due loan EMI ₹5k; unrelated balance gap ₹5k | EMI not auto-paid; match question raised |
| C21 | Same Ravi VPA: loan repayment, dinner share and gift | Identity reused; purposes/debt allocations distinct |
| C22 | Card purchase ₹3k, assigned ₹2k, then refund ₹1k | Card/receivable allocation reconciled; no double cash benefit |
| C23 | Incoming ₹5k allocated ₹3k+₹2k across debts; attempt extra ₹1 | Allocation overflow rejected; receipt applied once |
| C24 | Outstanding receivable converted to udhaar/written off | One asset; N3 unaffected; write-off tracked position changes once |
| C25 | Pay from another card / friend / unknown funding | Liability transfer or explicit debt/gift choice; uncertain funding not guessed |
| C26 | No salary, overdue salary, salary and debit same day | Defined horizon, no division by zero/negative day count; no assumed early cash |
| C27 | No tracked cash account: withdraw ₹2k from bank | Bank −₹2k; Cash expense ₹2k exactly once; no cash balance is created |
| C28 | Need ₹2,440; transfers ₹1k then ₹1,440; source cannot fund a later suggestion | Auto-tick after actual coverage; show source shortfall, no impossible instruction |
| C29 | Read inbox and XML with OTP/DAC/personal/sent records; spoof sender; export a backup | No secret stored, logged or in the backup file; spoof unconfirmed; release APK declares no INTERNET permission |
| C30 | Replay parser after a template change; export backup, uninstall, reinstall, restore, read inbox again | Manual resolutions retained; restored ledger identical to the exported one; re-read adds nothing |
| C31 | Restore with wrong passphrase, truncated file, one changed byte, file from a newer app version; then a valid file from an older version | First four change nothing and say why; older file migrates and matches its ledger |
| C32 | Cold start, return after more than 5 min in background, phone without a screen lock, app-switcher view | No financial data until the phone's biometric/PIN passes; no-lock phone stays locked; preview hidden; data unchanged |

## 10. References and verification boundaries

- [Features](features.md) (including the meaning of requirement IDs), [Architecture](architecture.md), [ADR 0002](adr/0002-local-first-android.md), [ADR 0003](adr/0003-spend-notifications-and-instant-start.md), [ADR 0004](adr/0004-start-without-setup.md).
- Android SMS reading, app lock and backup behaviour vary by phone brand and Android version; C05, C29, C30 and C32 need a real-phone run, not only an emulator.

## 11. Working-tree implementation clarifications

- Hand-entry/SMS similarity proposes a match; it never confirms one. Unanswered outgoing candidates count conservatively, incoming hand credits wait when an existing bank credit may already represent them. Established SMS effects are retained, and explicit matches preserve both sides of transfers. None keeps all distinct movements.
- Refund allocations across all credits cannot exceed one purchase's amount. Unallocated excess credit remains a real bank/card movement and raises review; it cannot make the original expense negative.
- Without a cash pocket, an ATM withdrawal is Cash spending exactly once. Existing cash-pocket transfers stay transfers.
- Reconciliation records before/bank amounts and time, then anchors the confirmed balance; it creates no income or expense. CSV exports are readable reports, not backups.
- These clarifications have regression coverage in source. Current validation passes 542 engine tests, 9 tools tests and 72 app tests; static analysis is clean. APK installation and launch are confirmed, while full device-flow validation remains outstanding.
