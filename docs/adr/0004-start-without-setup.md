# ADR 0004: Start without setup; overdrafts without a figure

Status: **Accepted** · 2026-10-24 · Amends [ADR 0002](0002-local-first-android.md) (setup) and the starting-balance rule in [correctness-contract.md](../correctness-contract.md) §3

## Context

- Using the app on the owner's own phone, the worst part was setup: before anything showed, every account needed a starting balance typed or confirmed, and every card its billed and not-billed-yet amounts. Guided setup couldn't finish until that was done, and Home hid Spendable meanwhile.
- The engine already used the latest balance a bank SMS printed. The user's starting balance added two things: an account status of "Worked out", and a cut-off before which old SMS are history.
- Banks show overdrafts in different ways. PNB prints what is left to draw (a ₹1,00,000 balance that falls as you borrow). Bajaj Flexi texts drawdowns and repayments and sometimes "limit X, available Y". Others print a signed balance ("₹25,000 DR"). The app needed a limit and an amount used for every overdraft, and estimated its interest from a rate.
- An overdraft's amount used never comes out of Spendable (the default), so the headline never needed it. The lender charges interest itself, and the owner knows the payment (Bajaj Flexi texts it as an EMI).

## Decision

| Part | Choice |
|------|--------|
| Accounts | After each read the app adds every savings account, overdraft and card found in SMS that was seen in the last six months, and the salary into one of them (`autoAddAccounts`, `engine/lib/src/setup.dart`). Each suggestion is added once: one the user removes stays removed. A card needs its bill day from a statement SMS; without one it stays a suggestion. An install set up before this keeps what it left unadded as suggestions |
| Starting balance | Taken from the latest balance its SMS printed, stored as a starting balance with provenance `bankVerified` and the SMS it came from. It works like one the user typed: older SMS are history. A card starts at its latest statement's cutoff: the statement total billed, nothing unbilled, later spends on top. The screen says "Starting balance from SMS of 22 Oct"; **Fix balance** replaces it |
| Spendable | Shown as soon as it can be worked out, during setup too. It needs a balance for every savings account and a starting figure for every card (`Numbers.missing`). While one is missing Home shows no figure, only "To see Spendable, add one more figure" with each account's **Add balance** or **Add what I owe**. A savings account can be **left out** instead (`left_out_accounts` setting): leaving cash out can only make Spendable smaller. A card can't be left out, since its debt would go uncounted. Guided setup can finish with nothing confirmed |
| Savings or overdraft | An SMS can't tell which a bank account is: a negative balance is added as an overdraft, anything else as savings. **This is an overdraft** / **This is a savings account** on the account screen switches it and starts it again from its latest SMS balance (`setBankKind`) |
| Overdraft figures | An overdraft needs no figure and never blocks Spendable. The app shows what the bank prints: "Avl"/"available", or an unlabelled positive balance, is **left to draw**. A balance below zero is **minus what is used**. The lender's "limit X, available Y" SMS (`odLimit` event, Bajaj Flexi) gives used = X − Y. With a limit (set, or from that SMS) the app shows both: "₹25,000 used of ₹1,00,000 · ₹75,000 left to draw". A limit of 0 means not known: schema v1 needs one on every overdraft, so this avoids a migration. Own minus owe lists an overdraft whose amount used is unknown as "used (not known)" |
| OD interest | Not estimated. The lender's own debit moves the money when it is charged. A known monthly payment is entered as an EMI. The rate, interest day and pay-from fields are gone from the screens. Their columns stay in schema v1, unused |

## Consequences

- A new user sees their accounts and, usually, Spendable straight after the first read, with no typing.
- A wrong guess is visible and one tap to fix. A bank OD found as savings counts its "available" as cash until switched, and its status names the SMS its balance came from. Mitigations: the setup step and the account screen say how to switch it; setup asks the user to check their accounts.
- An SMS balance is the bank's own figure, so it counts as Worked out. It can be stale if later movements were never texted (charges); balance gaps and **Fix balance** cover that, as before.
- Auto-add reuses the suggestions the read already worked out and rebuilds again only when it added something.
- G2's next-month plan no longer carries ≈ ₹616 of estimated OD interest (−₹10,826 became −₹10,210).
