# What the app does

Status: 2026-10-24. The app, engine and Mac tool are implemented; a release APK was built, installed and launched on the owner's Android phone. This confirms installation and launch, not end-to-end validation of every phone-specific flow. The Home screen groups setup, expected income, reconciliation and CSV under one **Manage & export** action sheet. Work still to do is in [roadmap.md](roadmap.md). The exact money rules and acceptance probes are in [correctness-contract.md](correctness-contract.md); the code map is in [architecture.md](architecture.md).

Marks used below: **App** = on the phone screen. **File** = only through a setup file (applied in the app or by the Mac tool). **Engine** = the engine handles it, but nothing lets a user enter it yet. **No** = not built.

## 1. Principles

- **One person per phone.** No account, login or server. Friends install their own copy; nobody's data is shared.
- **No network.** The release app has no INTERNET permission and Android auto backup is off. Data leaves the phone only in a backup file or unencrypted CSV the user exports, or as message shapes the user shares after seeing them (digits, names and UPI IDs removed).
- **Cash-based.** "Spendable until salary" counts only money that is in the accounts. Money people owe you is shown separately and counts once it arrives. An unused overdraft limit is never spendable. The full card bill comes out of spendable money, even the part someone else owes you.
- **Starting balances.** Every account starts from a balance at a time: the latest balance its SMS printed, added by itself (ADR 0004), or one the user typed or fixed. SMS from before that time are history: they never change today's numbers or make them uncertain.
- **Nothing guessed.** An SMS that no reviewed format, and no format the user taught, understands becomes a note in To review. It never becomes a number by itself.
- **Counted once.** One payment can send several SMS and touch two accounts (bank → card). Fingerprints and matching make each real movement count once, and a re-read never adds anything twice.
- **Plain words on screen** (FR-UX-09): "Card bills", "Not billed yet", "Udhaar", "Minimum to keep". Internal terms (read position, posting, occurrence, receivable) never appear. All on-screen wording lives in `app/lib/words.dart` and the screen files.
- Money is whole paise with Indian formatting (₹1,23,456); dates follow the Asia/Kolkata calendar.

## 2. Screens

| Screen | Shows | User can |
|--------|-------|----------|
| Lock and first run | Phone's fingerprint, face or PIN on open and after 5 minutes away. First run explains privacy and offers **Start fresh** or **Restore from backup**. A phone with no screen lock is asked to set one | Unlock; start the guided setup; restore |
| Home | **Spendable until salary** with per-day amount, shown as soon as it can be worked out (during setup too). While a savings balance or a card's starting figure is missing: no figure, only "To see Spendable, add one more figure" listing each account with **Add balance** or **Add what I owe**, and **Leave it out** for a savings account; "How is this worked out?" (Usable cash → Free right now → Spendable, each line explained); Why this is an estimate; Needs attention; next bill; people and balances summaries; backup banner | Pull to read SMS again; open Review; **Manage & export** opens setup/edit, expected income, reconciliation and CSV actions |
| Bills | **Card bills** (billed, not billed yet, EMI still to come, credit on card; Due / Part paid / Overdue / Estimated bill / Paid), **Monthly & EMIs**, **Yearly** (with money set aside), **Next month** (salary minus planned dues: Funding gap or Left over) | View; open Set up and edit to manage |
| Expenses | Personal spending by month and by category; **To review** questions; "Also noticed" (items to compare with the bank or update in setup) | Answer questions with one tap, undo the last answer, add a person while answering |
| People | To collect (counted only when the money arrives); udhaar you took | View; open Set up and edit to manage |
| Accounts and settings | Each account's balance and whether it is Worked out, Estimate or Not known yet; **Found in your SMS**: accounts not added by themselves (not seen for six months, a card with no statement yet, or left unadded before ADR 0004) | Open an account (below); add a savings account, card or overdraft from SMS with its starting balance, or by hand (**Add an account**, for a bank the app can't read yet); add salary; use a setup file; turn SMS reading on; read all SMS again; open Messages not understood and Messages you taught; turn on spend notifications; allow screenshots; back up; restore; delete all data |
| An account | Its balance (a card's billed and not billed yet; an overdraft's used and left to draw), the transactions behind it newest first, its starting balance ("from your bank SMS" or "entered by you") and any balance you set. Each row says where it came from ("from your bank SMS of 14 Oct", "added by you", "from your card EMI plan") and its category; SMS from before the balance you confirmed are listed as "not counted" | **Fix balance**; change a savings account's minimum to keep; **Leave out of Spendable** / **Count in Spendable** (savings); **This is an overdraft** / **This is a savings account** (a bank account: starts again from its latest SMS balance); add a transaction; take back a balance you set |
| All transactions (list icon at the top) | Every transaction on every account, newest first, one row per movement ("ICICI Savings → ICICI card" for a payment between your accounts) | Add a transaction; open one |
| One transaction | Amount, date, category, each account it changed, and its source: the SMS text, or "Added by you" | Hand entries: edit (until an SMS confirms it), delete with Undo. Any: **Same as…** another one (counts once; "Count separately" undoes it). An SMS matched to your entry by itself: "Not the same". Bank SMS can't be changed |
| Messages not understood (from To review or Settings) | Money-looking SMS no format understands that could still count (see Unknown formats), grouped by sender with counts; "Same kind as before?" for a message one stretch of words away from one already taught | Paste an SMS to find it; teach one; share message shapes |
| Teach this message | Three numbered steps on one screen: the SMS shown once as tappable words with the amount and the shop or person highlighted (a number marks the amount, other words the shop or person, tap again to clear); money out or in; the account as choices. What the app could read itself is filled in to check: amount, direction, shop, and the account only when the message's digits name one at the same bank. "What will be counted" lists what is still missing, or the result ("₹1,250 out of ICICI Savings · QUICKMART", "This message and 12 more from XYZBNK", amounts, how many are from before the starting balance), and explains when only this exact message matches. Save stays at the bottom of the screen | Check or change the marks, direction and account (or add the account here, its last digits filled in from the SMS), save |
| Messages you taught (Settings) | Each taught format: sender, account, how many SMS it counted, each one marked "Counted by what you taught" | Change, delete (with Undo), "Not this one" on a counted SMS, share its shape |

Opening the app shows the numbers saved after the last rebuild at once ("Numbers from 10:42 · updating…"), then reads new SMS and swaps in fresh numbers (ADR 0003).

## 3. The numbers

| Number | On screen | Rule |
|--------|-----------|------|
| N1 | Usable cash | Savings available balances minus each account's minimum to keep and money on hold |
| N2 | Free right now | N1 minus every card's full debt (billed and not billed yet) minus udhaar to return now. Card credit never adds to cash; money owed to you is not added |
| N3 | **Spendable until salary** (headline) | N2 minus every unpaid bill, EMI and notice due before the next salary (overdue ones included), minus money set aside for yearly bills. Shown per day when the salary date is known |
| — | If people pay you back | N3 plus money people owe you. A forecast, never counted as cash |
| N4 | Next month | Included expected monthly incomes minus next cycle's card bills, EMIs, bills and set-asides |
| N5 | Own minus owe (loans not included) | Cash plus money owed to you, minus card debt (including EMI principal still to come), overdraft used ("used (not known)" when the bank prints only what is left and no limit is set) and udhaar you owe. Never called net worth |

- **Horizon:** until the next salary (learned rule such as "last working day", or day N); "salary today" and "salary late" are handled; without a salary it is a labelled 30 days.
- **Confidence:** each figure is Worked out, Estimate or Incomplete. Incomplete means a savings account (not left out) has no balance or a card has no starting figure; Home then shows no figure. Reasons are listed: money SMS not understood, open review items with money at stake, a payment whose source is unknown, an estimated card bill. Only evidence dated after the starting balances counts.
- The overdraft's unused limit is shown as a buffer, never added to spendable. An overdraft never makes Spendable incomplete: its amount used isn't deducted by default.

## 4. Reading SMS

- **Sources:** the phone's inbox (app) and an "SMS Backup & Restore" XML export (Mac tool). The app reads on open and on refresh; with notifications on, a new SMS starts the same read in the background.
- **Read once:** each source remembers where it got to and re-reads a small overlap. "Read all SMS again" re-reads everything. A fingerprint (sender, received time, filtered text) stops any SMS from being stored or applied twice. Older SMS seen for the first time are still accepted.
- **Privacy filter before storage:** one-time passwords and secret codes, personal SMS (10-digit senders), sent SMS, collect requests, promotions and non-finance SMS are dropped and only counted. A money SMS that contains a code is cleaned or dropped. Nothing dropped reaches the database, backup file or logs.
- **Understanding:** the sender's DLT header (e.g. `AD-ICICIT-S` → `ICICIT`) names the institution; that institution's reviewed formats (regular expressions with named fields) turn the text into typed events with amount, account or card digits, merchant, balance, available limit, due date and so on. Formats are data in `engine/lib/src/parse/templates.dart`.
- **Unknown formats:** bank-independent extraction proposes an exact INR amount and direction for completed-looking messages, including deducted/charged/withdrawn wording. Failed, pending, ambiguous multiple-amount and foreign-currency messages remain raw for review. A balance or limit is not used as the transaction amount. Every suggestion, including the first message from a new sender, has a review item and changes no ledger number. A message only asks when it could count: messages from before the starting balance of the account they could belong to (matched by digits, then bank, then any account) never ask, nor do offers from shops, billers and wallets that show no money movement. They stay stored. With no account added yet every money message asks, so a bank the app can't read is added from its message. The received text, sender and time remain visible; the teach screen fills in amount, direction and shop from the suggestion and the account only when the message's digits name one at the same bank, and nothing counts until the user presses Save on the preview. Three or more from one unknown sender become one "unknown sender" question.
- **Taught formats** (roadmap M2): from one example the user marks (money out or in, the account, the amount, optionally the shop or person), the engine builds a format for that sender header only (`engine/lib/src/teach.dart`). The amount and the account's digits become slots, dates a date, the shop or person any text; other numbers, UPI IDs and AM/PM match anything; every other word stays fixed and spaces are flexible. If the account's digits aren't printed, any digits printed stay fixed, so another account's SMS of the same shape isn't counted for this one. A taught format is tried after the bundled formats and before the guess, on every rebuild, so earlier SMS of that shape are counted too (those before the starting balance stay history). It only records money out of or into the chosen account (a card's money in counts as a refund); balances in the text aren't used. A copy from another sender or a promotional (`-P`) sender counts nothing, a bundled format wins once one exists, and "Not this one" keeps one SMS out. Matches count as soon as the user confirms the preview (decided 2026-10-16). "Same kind as before?" widens a format when a later SMS from that sender differs in one stretch of words (at most a third of them, never the amount, shop or account). Taught formats are stored as learned rules, so they are in the backup; editing or deleting one changes the numbers on the next rebuild.
- **Message shapes:** "Share message shapes" (not-understood messages, or one taught format) shows the text first, then opens Android's share sheet. Digits become `#`, UPI IDs and e-mail addresses `<upi>`, and every word that isn't common bank wording `<word>`, so names never leave the phone.
- **Counted once:** a payment and its receipt, a bank debit and the card's "payment received", a lender's two SMS for one drawdown, CRED repeating an issuer's bill, the bank's and Paytm's notices for one AutoPay, and a notice followed by its debit are linked as one movement.

### Banks and formats covered (326 formats)

| Institution | Formats | Covers |
|-------------|---------|--------|
| ICICI Bank | 46 | Savings debits and credits (UPI, IMPS, salary, government, interest, reversals), holds, loan EMI reminders, AutoPay mandates, pre-debit notices and debits, FASTag; card spends (incl. UPI on card and foreign currency), refunds, declines, statements, payments, cashback, EMI conversions |
| Federal Bank (Scapia card and savings) | 20 | Scapia card spends (RuPay, Visa, add-on), refunds, payments, fuel surcharge waiver (information only; Scapia's statement SMS carries no amount); savings UPI and NEFT debits, IMPS, cash-machine and other credits, debit card spends and declines, e-mandate debits and declines; other Federal credit cards |
| HDFC Bank | 20 | Savings debits and credits, UPI sent, NetBanking payments, cheques, debit-card withdrawal with a linked savings alias, UMRN payment alerts; card spends (incl. PIXEL), reversals, declines, statements, payments |
| PNB | 18 | Savings and OD debits and credits, UPI and IMPS both ways, debit card spends and ATM withdrawals, charges, EMI debited and received; credit card spends and payments |
| AU Small Finance Bank | 16 | Savings debits, credits, interest, charges, failed UPI; card spends, payments, cashback, reminders, declines, blocks |
| Kotak | 15 | UPI sent (both senders) and received, debits, IMPS and NEFT credits, cashback, failed debit, EMI due, mandates; card spends, refunds, due reminders |
| IndusInd | 11 | UPI, IMPS and ACH debits and credits, debit card purchases; card spends and refunds |
| Axis Bank | 10 | Card spends (rupee and foreign, both layouts), debit card spends, account debits, credit balance, AutoPay setup |
| HSBC | 10 | Card spends (foreign-currency spends ask for the rupee amount), payments; NEFT credits, payments out and debit card spends on the account |
| Bank of Baroda (incl. BOBCARD) | 10 | Transfers, debits, UPI and IMPS credits, cash deposits; BOBCARD spends and payments |
| slice | 10 | Account UPI sent and received, NEFT credits, AutoPay debits and cancellations, card-on-account spends; credit card spends and declines |
| Indian Bank | 8 | UPI sent and received, NEFT credits, deposits, ATM withdrawals |
| IDFC First | 7 | Savings debits, credits, interest; card spends (incl. foreign currency) |
| Bajaj Finance / Bajaj Housing | 6 / 2 | Flexi OD drawdowns and repayments, and the "limit X, available Y" update (used = X − Y) / EMI due and received |
| Airtel, electricity (TGSPDCL), Indane gas, ACT Fibernet | 6, 2, 2, 2 | Bill generated, bill paid |
| Paytm AutoPay | 6 | UPI AutoPay notices (a due, merged with the bank's own notice for the same debit) and setups; confirmations are information only, the bank's debit moves the money |
| SBI / SBI Card | 5 / 2 | UPI debits and credits, debit card spends, YONO cash, debits / card spends and payments |
| Canara, South Indian Bank | 5 each | UPI debits, NEFT/RTGS/IMPS credits, debits and credits; South Indian debit card spends |
| Bank of India, City Union, Bandhan, Dhanlaxmi, SIB OneCard | 4 each | UPI debits and credits, transfers, cash deposits, interest; OneCard card spends and refunds |
| IDBI, Central Bank, UCO, Karnataka Bank, Jio Payments Bank, CRED | 3 each | Debits and credits (IDBI AutoPay debits); CRED repeats of issuer bills and payments (supporting only) |
| Union, Yes, Standard Chartered, Indian Overseas, Punjab & Sind, Kerala Bank, Kerala Gramin, Saraswat, Equitas, Jana, J&K Bank, Airtel Payments Bank, India Post Payments Bank, NSDL Payments Bank, Post Office Savings | 2 each | Debits and credits; Yes Bank card spends and due reminders |
| American Express, Jupiter Edge card | 1 each | Card spends |
| Others | 1–2 each | Star Health, United India, ICICI Prudential and Axis MF, NSE, BSE, EPFO, Swiggy, PhonePe, a pharmacy |

A first set of formats was written from one person's SMS (shapes only, values invented). Every other bank, and the shapes PennyWise had that this first set lacked, are ported from [PennyWise](https://github.com/sarim2000/pennywiseai-tracker)'s parsers (AGPL-3.0, credited in `templates.dart`): its regular expressions rewritten as templates, its test messages rewritten with invented values as fixtures. A few shapes had no sample message there and were rebuilt from its per-field patterns (India Post Payments Bank, Airtel and Jio payments banks, IDBI, J&K Bank, SBI's YONO cash, Canara's "paid thru", Union credits, Central Bank and Karnataka Bank account messages, Indian Overseas debits); check those against a tester's real SMS with `report --skeletons`. PennyWise reads transactions only, so card statements, EMI reminders and AutoPay notices for the newly covered banks still need testers' shapes. **No formats yet for** RBL (PennyWise has none), Utkarsh SuperCard (no sample), Citi India (PennyWise's Citi formats are American), pay-later lines such as LazyPay, and wallets (Paytm Balance, Amazon Pay, JioPay, Pluxee meal cards): their SMS end up in To review. Investment, wallet and FASTag SMS are understood but information only.

## 5. Accounts

| Kind | Starting balance | What the engine does | Add | Edit or remove |
|------|------------------|----------------------|-----|----------------|
| Savings | Available balance at a time: the latest SMS balance, added by itself | Debits, credits, holds, interest, charges, reversals. Every SMS carrying a balance checks the chain: a difference of ₹1 or more becomes a "missing transaction" question | App (from SMS or by hand) | Edit in Set up and edit; fix or compare the balance in Reconcile balances |
| Credit card (one bill) | Billed not paid, and not billed yet, at a time: the latest statement (its total billed at its cutoff), added by itself; none without a statement | One bill can hold several cards (main, RuPay, add-on, virtual). Spends, refunds, cashback credited, payments; statement SMS set the bill; cards that send no statement get an "Estimated bill" on statement day; due date from the due day; available-limit chain checks | App (from SMS or by hand; one card per bill) | Edit account settings and cards on a bill in Set up and edit; compare all balance components in Reconcile balances |
| Overdraft (bank OD, cash credit, Bajaj flexi) | Optional: what the bank prints (left to draw, or a signed balance), the lender's limit SMS, or amount used typed | Drawdowns and repayments. Needs no figure and never blocks Spendable. "Avl"/"available" or an unlabelled positive balance is **left to draw**; a balance below zero is minus what is **used**; Bajaj's "limit X, available Y" gives used = X − Y. With a limit (typed, or from that SMS) both show: "₹X used of ₹Y · ₹Z left to draw"; without one only what the bank printed. A limit of 0 means not known. A bank account found in SMS is added as an overdraft when its balance is negative, else as savings (switch it on the account screen). By hand or from a leftover suggestion the sheet asks Savings or Overdraft; for an overdraft the limit and "used now" are optional ("used now" fills in as limit minus the SMS's available amount). Interest is not estimated: the lender's debit moves the money; enter a known monthly payment as an EMI | App (from SMS or by hand) | Edit in Set up and edit; compare usage in Reconcile balances |
| Cash | — | Supported by the engine; not offered by decision (a withdrawal is spending) | No | No |

**Adding by hand.** **Add an account** (Accounts and settings, or Teach the app when no account fits) is for a bank no bundled format reads, so nothing is found in the SMS: kind, name, last digits as the SMS shows them (optional; on a card they are the card's digits), the starting balance, and for a card the bill day, due day and paying account. The account has no bank attached, so only formats the user teaches for it move its money (section 4). The starting balance applies from now, or from the start of an earlier day the user picks (Asia/Kolkata), so messages from that day on are counted on top of it and older ones stay history.

**Card cycles.** A card's "bill day" is the last spending day that lands on that bill. Most banks put spends made on the statement date itself on the next bill (seen on ICICI, Scapia and HDFC), so the bill day is usually the day before the date printed on the statement. Spends after the bill day are "Not billed yet".

**Card EMIs.** An EMI conversion SMS moves the purchase out of the current bill and keeps it as "EMI still to come". With a plan (months, monthly instalment, first billed month; optionally the yearly rate and processing fee) each instalment joins its bill from the start of that bill day; with a rate, 18% GST on that month's interest is billed too, the processing fee and its GST join the first instalment, and the principal follows the bank's split. Without a plan the engine asks ("EMI schedule") and invents nothing. Plans can be added, edited and removed in **Set up and edit → Card EMI plans**, or supplied in a setup file.

**Charges banks don't text** (fees, GST, a markup on rupee payments to merchants abroad, fuel surcharges, quarterly SMS charges) are missing until the user fixes the balance or adds them by hand. **Fix balance** stores what the bank or card app shows as the account's balance from that moment: SMS from before it stay history (listed, not counted, and their gap questions no longer asked), later SMS add on top, and a fix never raises a "missing transaction" question itself. On a card it sets billed and not billed yet, replacing an estimated bill for that cycle. A fix can be taken back. The `foreign_markup_bps` setting exists but nothing uses it. Fuel surcharge waivers are information only, since the surcharge they cancel is never texted.

## 6. Bills, EMIs and other dues

- **Card bills:** due amount, minimum, due date; paid from SMS (the card's receipt, or the bank debit to CRED/BBPS/the card) with each payment counted once; Part paid, Overdue.
- **EMIs** (App and File): name, lender, loan reference, amount, day, debit account, optional last month. Reminder, debit and receipt link to one occurrence; a changed amount in a reminder asks; "EMI not seen yet" two days after the date. Loan outstanding is not tracked.
- **Recurring and yearly bills** (App and File): monthly, quarterly, yearly or every N days; bill generated and bill paid SMS link to them. Yearly bills can be set aside monthly (a reserve kept from cycle to cycle) or paid from that month.
- **AutoPay mandates and pre-debit notices:** a notice links to the nearest bill with that name, updates its amount, and the debit then pays it. A mandate's maximum is a ceiling, not a bill. A cancelled AutoPay asks whether the payment ended.
- **OD interest:** not estimated (ADR 0004). The lender's own debit moves the money when it is charged; a known monthly payment (Bajaj Flexi's interest EMI) is entered as an EMI.
- **Payday checklist:** for each account that would drop below its minimum before salary, how much to move and from where (only from an account that can fund it).

## 7. Income, people and udhaar

- **Salary:** learned from history ("last working day" if salary landed there at least 80% of the time, else day N); App can add it. Large unknown credits ask what they were.
- **People:** names, UPI IDs and name aliases as banks print them. Answering a question can add a person (App); people and aliases can be managed in Set up and edit.
- **Udhaar** (App and File): money lent or borrowed with a person, short or long term. Payments to or from that person are classified by the user's answers (lent, paid back, borrowed); an answer can be remembered as a rule.
- **Spent for other** (App): a share of a purchase owed by someone else, kept out of personal spending and collected later. Add, edit or remove a share in Set up and edit → Shared purchases.

## 8. Expenses

Personal spending by month and category, excluding card payments, own transfers, OD draws, lending and collections. ATM withdrawals without a tracked cash pocket count once as **Cash** spending. Legacy transfers into a tracked cash pocket remain transfers; spending from that pocket counts when paid. **Categories exist only when a hand entry or an answer sets them**: there is no automatic categorisation, so most spending shows as "Other". **Hand entries** (App): money out or in on a bank account, card or overdraft, with amount, date, what it was and a category: a fee or charge the bank never texted, or a payment whose SMS never came. An SMS with the same account, direction and amount within 3 days is only a candidate (FR-MAN-04). Even one candidate needs explicit confirmation. Bank movements remain counted; a possible duplicate outgoing hand entry stays counted conservatively, while a possible duplicate incoming hand credit waits for an answer. Choosing None keeps the movements separate. Confirming a transfer preserves both account movements. An entry can be edited until an SMS confirms it, and deleted (Undo brings it back). There are no cash accounts (decided 2026-10-16). **SMS transactions are never edited** (decided 2026-10-16): when one payment was texted twice and counted twice, **Same as…** makes the repeat count once, stored as an answer that survives a full re-read and a backup, and "Count separately" undoes it. It is offered for the same amount on the same account and direction within 7 days. Historical unbilled totals and actual card statements are managed in Set up and edit, or supplied through a setup file (`cardBills`).

## 9. To review

Questions the app couldn't answer itself, money at stake first: missing transaction (balance gap), what a payment was (expense, lent, own transfer, paid back…), large unknown credit, which card or account, new card or account in SMS, unknown sender or format, low confidence, changed EMI, EMI schedule missing, payment source, matching a payment, foreign amount in rupees, estimated bill to confirm, which SMS is a hand entry (answerable: one of them, or none), cancelled AutoPay. Questions about money from before the starting balances are kept as history and not shown. Answers can be undone. "Decided by itself" lists what the engine linked automatically, so nothing is silent.

## 10. Alerts and notifications

**In-app alerts** (Home, Needs attention): top up an account below its minimum; card bill due (5, 2 and 0 days before by default) and overdue; card payment sent but not confirmed; EMI not seen; salary not seen; money owed to you overdue, ask for it back; card bill due before a shared purchase is paid back; yearly bill due soon; no balance in SMS for a while; next month short of salary; a new card or account in SMS; card status changed; investment refund (check KYC); backup older than 7 days.

**Spend notifications** (ADR 0003, off by default): after a new bank SMS, one notification with what moved and the new spendable amount; the lock-screen version shows no amounts. Only SMS that are new in that pass are told; nothing is told twice. The receiver runs at priority 999 because some bank apps cancel the SMS broadcast for lower-priority apps. Confirmed working on the owner's phone: not yet.

## 11. Setup and changes

| Item | App | Setup file key |
|------|-----|----------------|
| Savings account, card bill, overdraft | Added by themselves after each read from what the SMS show (seen in the last six months; a card once a statement gives its bill day), each once; leftover suggestions added with one sheet, or by hand for a bank the app can't read (section 5). One account whose SMS print both XX731 and XX0731 is one suggestion. **Remove** (bin icon, after a confirmation) stops a suggestion for good, e.g. a closed account; its SMS stay saved and it can still be added by hand | `accounts` |
| Minimum to keep | Edit (savings) | `accounts` |
| Account name, identifiers, bill/due day, pay-from, removal | Edit in Set up and edit; linked items must be updated before removal | `accounts` (add only) |
| More cards on one bill (RuPay, add-on) | Add, edit, remove | `accounts[].cards` |
| Salary and recurring monthly income | Add/edit expected dates and estimated amounts; choose the source defining the planning cycle; include/exclude each source from forecasts. Schedules never create transactions or change cash balances | `income` |
| EMIs | Add, edit, remove; review SMS suggestions | `emis` |
| Recurring and yearly bills | Add, edit, remove; money set aside has its own entries | `recurring` |
| Card EMI plans | Add, edit, remove | `cardEmis` |
| Actual card bills | Add, edit, remove | `cardBills` |
| People | Add, edit, remove; manage printed names and UPI IDs | `people` |
| Udhaar | Add, edit, remove | `udhaar` |
| Balance correction ("my bank app says…") | Fix balance on an account | No |
| Hand-entered transaction | Add, edit, delete | No |
| A payment counted twice | Same as… | No |
| Settings | A few toggles | No |

A setup file is the Mac tool's JSON format ([tools/README.md](../tools/README.md), [tools/example-config.json](../tools/example-config.json)). It can be applied once per database. Every configuration change keeps history and deletes are soft.

**Settings defaults:** planning cycle salary to salary; OD used not deducted from Free right now; yearly payments set aside monthly; short-term udhaar given counted once received; spent for other kept separate; card bill reminders 5, 2, 0 days; collect reminders after 3 days then every 7, write-off suggested after 60; stale balance after 7 days; backup reminder after 7 days; app lock after 5 minutes; currency INR (`defaultSettings` in `engine/lib/src/db/ledger_db.dart`).

## 12. Safety

- **Saving:** every change the user makes (adding an account, a balance, a format, any setting) covers the screen with "Saving…" until it is done, so taps wait; reading SMS stays in the background with its own progress. A save rebuilds the ledger; each stored SMS is parsed once per app run and remembered (a save on the owner's 25.5k SMS: ~3.8 s → ~0.9 s on the Mac after the first).
- **App lock:** see Screens. Screenshots, screen sharing and the app-switcher preview are allowed from the start (the numbers are already in the owner's SMS); turning off "Allow screenshots and screen sharing" blocks them.
- **Backup:** one `.pfmbackup` file holding everything (configuration, starting balances, filtered SMS evidence, answers, settings), encrypted with AES-256-GCM using an Argon2id key from a passphrase that is never stored. Saved and opened through Android's file picker. Restore checks the whole file and passphrase before replacing anything, refuses a file from a newer app version, then reads the inbox again (nothing is counted twice). `app/tool/check_backup.dart` checks a backup file on the Mac.
- **Delete all data** wipes the database, settings and read positions after confirmation.
- **Signing:** the owner's key lives in `~/pfm-keys`, outside the repo. A build signed with another key can't install over the app without uninstalling it (and losing its data unless restored from backup).

## 13. Mac tool

`tools/`: `import` an SMS XML export, `suggest` setup from history, `config` (apply a setup file), `report` (accounts, numbers, review counts; `--file` compares with the `verify` figures from your apps; `--skeletons` prints message shapes with digits and IDs removed). Private files must live outside the repo; the tool refuses paths inside it. See [tools/README.md](../tools/README.md).

## 14. Not in the app

iPhone; investments, property and wallet values; loan outstanding; email or PDF statements; budgets and insights; a desktop view; Play Store distribution; languages other than English; any network feature. Planned work toward sharing with friends is in [roadmap.md](roadmap.md).

## 15. Glossary

| Term | Meaning |
|------|---------|
| Starting balance | The balance an account starts from (its latest SMS balance, or one the user typed); SMS before it are history |
| Left out | A savings account not counted in Spendable, so its balance isn't needed |
| Left to draw | What an overdraft still lends (limit minus used) |
| Minimum to keep | Money a savings account must never go below; not spendable |
| Billed / Not billed yet | Card spends already on a bill / since the last bill day |
| Estimated bill | A bill the app worked out because no statement SMS came |
| EMI still to come | Card EMI principal not yet billed |
| Pay-from account | The savings account that pays a card bill, EMI or bill |
| Udhaar | Money lent to or borrowed from a person |
| Spent for other | Part of a purchase someone else owes you |
| Set aside | Money kept back each month for a yearly bill |
| Read position | Where reading a source got to (internal; never on screen) |
| Fingerprint | Hash of sender, received time and filtered text; one per stored SMS |
| Backup file | The one encrypted file holding all app data |

## 16. IDs used in code and tests

Code comments and test names cite these IDs. The original requirements document was retired on 2026-10-16 (it is in git history before that date); this table keeps what each cited ID means.

**Numbers and rules:** BR-01 N1 usable cash · BR-05 N5 own minus owe · BR-10 each unpaid EMI through the horizon, overdue included; 30-day horizon without salary · BR-13 paise, Indian formatting, Asia/Kolkata. N1–N5: section 3.

| ID | Meaning |
|----|---------|
| FR-BILL-01 | Bills and card bills marked paid from SMS: receipt or bank debit, one payment |
| FR-BILL-03 | Mark paid by hand with amount, date and source |
| FR-CARD-03 | Estimated bill on statement day; actual statement replaces it |
| FR-CARD-06 | The user can override a bill's total, minimum and due date |
| FR-CARD-07 | Cards that never send a statement stay "Estimated bill" until entered |
| FR-CARD-09 | Card EMI conversion keeps principal and schedule; instalments move into bills; fees and interest separate |
| FR-CFG-11 | Configuration can change any time; history kept |
| FR-EMI-01 | EMI suggested from SMS and confirmed once; a changed amount asks |
| FR-EXP-02 | A purchase counts once; transfers, card payments, OD draws, lending are not expenses |
| FR-EXP-03 | Spending uses the personal share after refunds |
| FR-GAP-01 | Balance chain check: a difference of ₹1 or more is a missing transaction |
| FR-GAP-02 | Gap checks for savings/OD balances and card available limits |
| FR-INC-03 | Large unknown credits go to review |
| FR-MAN-02 | A card's unbilled amount can be edited as an adjustment |
| FR-MAN-04 | A later SMS confirms a hand entry instead of adding a second |
| FR-OD-04 | Retired 2026-10-24 (ADR 0004): OD interest is not estimated |
| FR-PARSE-07 | Resolve SMS to one owned account or card; collisions go to review |
| FR-PLAN-01 | Next-month plan with OD put-back |
| FR-PLAN-02 | Payday checklist: per-account top-ups from a source that can fund them |
| FR-REC-03 | Yearly-bill reserve kept from cycle to cycle |
| FR-REC-04 | A mandate maximum is a ceiling; a revoked mandate asks |
| FR-REC-05 | Pre-debit notices become dated dues matched to the debit |
| FR-REV-01 | The review list and its question kinds |
| FR-REV-02 | One-tap answers with undo; rules only by explicit opt-in |
| FR-REV-03 | "Decided by itself" list |
| FR-SET-02 | Accounts found in SMS added by themselves from their latest SMS balance (ADR 0004); a missing figure makes Spendable Incomplete, never guessed |
| FR-SFO-05 | Uncollected shared purchase before the bill is due; convert or write off after 60 days |
| FR-TL-02 | Projected balance per account and the date it falls below its minimum |
| FR-UDH-02 | People recognised by aliases/UPI IDs; purpose per transaction |
| FR-USR-05 | Delete all data |
| FR-USR-06 | Backup and restore |
| FR-USR-07 | App lock |
| FR-UX-09 | Plain screen words |
| NFR-PERF-01 | Instant start on saved numbers |
| NFR-PERF-02 | First full read of ~40k SMS in minutes with progress |
| NFR-REL-01 | Reading is resumable; nothing lost or applied twice |
| NFR-SEC-01 | Secret, personal and sent SMS dropped before storage in every path |
| NFR-SEC-02 | No network; no Android backup |
| NFR-SEC-03 | At rest: app-private storage, device encryption, app lock; backup encrypted |
| NFR-SEC-04 | No real data in the repo |

**Decisions:** D6 cash-backed defaults · D14 estimated bill on statement day · D15 OD interest estimated from usage (retired, ADR 0004) · D17 core cash and debts only; investments, wallets and insights deferred · D20 backup is a manual encrypted file, Android backup off · D21 in-app alerts plus optional spend notifications (ADR 0003) · D23 public repo, no real data or keys.

**Build steps** (test group names): P02 lock, backup, delete all · P03 configuration · P04 SMS intake · P05 privacy filter · P06 sender registry · P07 field extractors · P08 classifier · P09 reviewed formats · P12 savings · P13 cards · P15 EMIs and OD · P16 recurring, mandates, notices · P17 income · P18 udhaar · P20 numbers and projections · P21 alerts · P22 review · P23 setup suggestions · P24 app shell · P30 setup screens · P31 accuracy harness.

**Scenarios and probes:** G1–G3 are the synthetic golden scenarios in `engine/test/golden_test.dart` (G1 spendable on 13 Oct 2026, G2 next-month plan, G3 a minimum-to-keep shortfall fixed by a transfer). C01–C32 are the acceptance probes in [correctness-contract.md](correctness-contract.md) §9.

## 17. Setup, reconciliation, export and UI refresh (working tree)

- **Set up and edit**, reachable from Home and Accounts: accounts and identifiers, cards sharing a bill, income, loan EMIs, card EMI plans, bills, set-aside entries, AutoPay instructions, people and identities, loans, shares, actual statements and historical unbilled totals. Savings/card/OD creation from a sheet keeps its per-account starting balance; accounts found in SMS are added by themselves (ADR 0004). Required links use pickers; financial amounts use paise; changes use engine validation and history. Identifiers retain their old row: account identifiers can be end-dated. Removal is blocked while active items depend on a record.
- **Reconcile balances**: compare app and bank figures before saving; confirm savings available balance, OD usage or all card balance components. The comparison stores before/reported figures and time, then creates a balance anchor. It does not invent an expense. The screen shows the last confirmation, active SMS gaps with their messages, recent comparison records and correction history. Older comparisons and corrections remain in the database and backups.
- **CSV export**: all accounts or one account, all dates or a selected date range; Android's Save dialog uses text/csv. Each account movement gets a row, with stable transaction ID, IST date, currency, signed rupees, type, merchant, category, source type and whether it counts after the latest opening/correction. Transfers have two rows. Opening/correction balances and raw SMS bodies are excluded. Labels are escaped against spreadsheet formulas; temporary plaintext is removed after the picker finishes. CSV is unencrypted and is not a restorable backup.
- **Received messages**: setup suggestions and each review question show the linked stored messages, sender and IST receipt time. Multi-message comparisons retain both sources. Matching questions show each candidate's message beside its choice. No-message questions say they come from setup or an estimate. Long evidence lists show the newest 20 first, with Show more.
- **Refund correctness**: cumulative refund allocations stop at the purchase value, so neither personal expense nor the assigned proportion becomes negative from an over-refund. Extra real credits stay in the account and raise a review question. No real credit is discarded to make the report fit.
- **Visual refresh**: light/dark green-and-neutral theme, stronger Home headline, separate cash figures, compact **Manage & export** action sheet, category proportions, clearer bill/people cards and structured forms. The two reported HDFC formats were added with invented regression fixtures. Budgets, automatic categories and other deferred features remain outside this update.

Verification boundary: the release APK was built, installed and launched on the connected Android phone. Current validation passes: 542 engine tests, 9 tools tests and 72 app tests; `dart analyze --fatal-infos` and `flutter analyze` are clean. Full on-device checks of SMS permission/import, onboarding resume, reconciliation, CSV picker and forecast-only income remain outstanding. These features use existing tables (schema v2 adds only an index).


## 18. Final usability review (2026-10-16)

The calculation screen now explains usable cash → free right now → spendable with signed amounts and totals. Tap the headline, either cash card or daily guide to open its calculation. Each contributing line links to its account, saved setup, related payment or received SMS where available. Unknown balances are labelled unknown. Home rounds to rupees; calculations, SMS suggestions and reconciliation show exact paise. Predicted next-cycle income is displayed separately from current spendable money.

Expected monthly income can be added from Home → Expected income, Accounts and settings → Salary and recurring income, or Set up and edit → Salary and income. Choose a receiving account, estimated amount, monthly date rule, whether to include it in forecasts, and which included source sets the salary cycle. Exact calendar dates and weekend-adjusted dates are separate choices; short months use their last day. Saving, changing, deleting or restoring a schedule never creates a transaction. Multiple sources and the chosen cycle survive encrypted backup/restore.

| Journey / risk | Probe and result |
| --- | --- |
| Discover review items | One SMS from an unfamiliar sender with no answerable question remains reachable from Expenses → To review → Messages not understood → sender → message. Home and tab badges count all review items. |
| Understand an amount | Open the spendable headline, check the three signed calculations and daily division, then open an account line → View account and transactions. Flutter interaction test passes. |
| Expected income vs cash | Add salary and monthly rent estimates, switch the planning source, edit an amount and restore a backup. Forecasts change; transaction and posting tables remain empty and available cash is unchanged. |
| Invalid values in long forms | Enter `not-a-number` as Monthly EMI, scroll to Save and submit. The amount field is brought into view and nothing is saved. Every field is validated even when initially offscreen. |
| Missing prerequisites | Required account selectors with no eligible account provide an Add an account action. They no longer strand the user at an empty picker. |
| Small screen and large text | Render Home, Bills, People, Expenses, expected-income form, export, message review and calculations at phone sizes including 320 px width and 2x text. No layout exceptions in the exercised states. |
| Reconciliation / recovery | Bank comparison preserves previous and reported values, creates a correction rather than an expense, retains history and survives backup/restore. |
| Export / privacy | CSV goes through the file-picker bridge; temporary plaintext is removed. Export includes numeric paise-accurate amounts and no SMS body. OTP/personal/sent SMS remain filtered before storage. |

Source: `app/test/visual_review_test.dart`, `app/test/setup_and_reconciliation_test.dart`, `app/test/teach_test.dart`, `engine/test/generic_suggestions_test.dart`, `engine/test/income_forecast_test.dart` and the existing engine/app suites. Optional PNGs of actual Flutter widgets can be generated by setting `PFM_PREVIEW_DIR` and `PFM_FONT_DIR` (the SDK's `bin/cache/artifacts/material_fonts`) when running the visual review test. The fixture data is invented.

Boundary: these checks establish code and Flutter-rendered behaviour, not defect-free behaviour on a phone. APK installation and launch are confirmed; Android SMS permissions, native document picker, biometric unlock, real keyboard behaviour and full on-device lifecycle/layout checks remain pending.

Current local result: 542 engine tests, 9 Mac-tool tests and 72 app tests pass; app, engine and tools static analysis is clean. The release APK was installed and launched, but SMS permissions, native file picker, biometric unlock, real keyboard behavior and complete on-device lifecycle/layout flows still need device validation. Schema v2 (2026-10-24) adds one index, `economic_txn_reverses`, so a save on a 25k-SMS history takes about 1.7 s on the Mac instead of about 9 s; an older database or backup gets it on opening. Dependency declarations/locks and the Android release manifest remain unchanged.


## 19. Guided onboarding

A fresh install starts a five-step flow: read existing SMS (optional), check your accounts, add expected income (optional), add bills/EMIs/reserves (optional), and check a final summary. SMS permission is requested only when Read existing SMS is tapped. Refusal leaves manual setup available; scan failures have a retry/manual path. Reading adds the accounts found, each from its latest SMS balance, and the salary (ADR 0004): "N accounts found and added". Check your accounts lists them (a warning on any whose figure Spendable still needs) with the leftover suggestions; tapping one opens it to fix its balance, mark it as an overdraft or leave it out. Every step can be skipped.

Progress is saved after every step and survives app restarts. Reopening the app during setup shows the saved step, accounts and suggestions at once with a "Reading your messages…" bar, then the full screen once the inbox is read (nothing can be tapped until then). Finish later pauses the guide and shows a Continue setup prompt on Home ("Add your salary, EMIs and yearly bills so Spendable counts them"). Home shows Spendable meanwhile whenever it can be worked out; spend notifications are suppressed until setup is done, and say "Add a balance to see Spendable" instead of an amount while a figure is missing. Completing needs only the acknowledgement that the desired accounts and commitments were checked. Optional income uses a labelled 30-day horizon when absent; schedules still create no transactions.

Settings → Guided setup can reopen the guide. Existing users and older backups without onboarding settings keep their current Home behaviour. The guide uses `onboarding_state` and `onboarding_step` settings; it makes no stored-schema change. Starting balances, income, bills and review answers continue to use the existing engine paths. Tests cover permission refusal, actual inbox reading and the accounts it adds, the missing-figure prompt and Leave it out, manual setup to completion, restart/resume, completion guards, older cached views and 320 px/2x-text renders of all five steps.
