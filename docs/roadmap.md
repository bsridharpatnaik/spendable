# Roadmap: ready to share with friends

Status: 2026-10-17. The self-serve app work described in the original roadmap is largely implemented and a release APK has been installed and launched on the owner's Android phone. This is not a claim that every phone-specific flow or broad bank coverage has been validated. The roadmap now tracks remaining work; current behavior is described in [features.md](features.md).

## 1. Goal

**5–8 friends use the app daily for 3–4 weeks and report what is wrong.** The beta succeeds when each friend can set up without a computer file, reconcile their accounts, understand why a number is shown, and report issues without SMS text leaving their phone.

## 2. Current status

| Area | Implemented | Remaining |
|------|-------------|-----------|
| Setup and editing | In-app forms for accounts, identifiers, income, bills, EMIs, reserves, people, statements and related records, with validation and dependency checks. Setup-file import remains available. | Observe new users completing setup without help; refine validation from feedback. |
| Onboarding | Guided, resumable setup that never blocks; optional existing-SMS import that adds accounts, starting balances and salary by itself (ADR 0004); manual path after permission denial; optional income and commitments; final review. | Exercise the complete permission, resume and fresh-install flows on multiple devices. |
| Transactions and review | Transaction lists, manual entries, explicit confirmation for similar entries, SMS evidence with sender/received time, multi-message comparisons, and review-only generic SMS suggestions. | Search and richer transaction filters. Keep generic parsing conservative and review-only. |
| Balances and calculations | Reconciliation with correction history; source-linked calculation explanations; corrections do not become expenses. | Full phone validation against real bank apps and edge cases. |
| Forecasts | Expected income and recurring income schedules feed forecasts only; they create no transactions and do not change current balances or spendable money. | Validate forecast wording and planning-cycle choices with users. |
| Export | Account/date-filtered CSV with exact amounts, transfer rows, escaping and Android save dialog. Encrypted backup remains separate. | Exercise the native save flow on device and document user handling of unencrypted CSV. |
| SMS coverage | Verified institution templates plus generic review suggestions; taught formats and sanitized message-shape sharing. Moneyprism was evaluated but not integrated. | Add verified formats from tester evidence. No claim of all-bank or all-format support. |
| Spending categories | Manual/answer-driven categories; ATM withdrawals count once as Cash spending when no tracked cash account exists. | Automatic merchant categories and editable category rules. |
| Phone compatibility | APK installed and launched on the owner's connected Android phone. | Test SMS permission, file picker, biometrics, onboarding, notifications, lifecycle and large inbox behavior across several brands/Android versions. |
| Schema and upgrades | Schema version 1 remains unchanged; current additions use existing tables. | Define and test a migration path before making a schema change or distributing upgrades broadly. |
| Feedback and support | Local-first app; backup, CSV and sanitized message-shape export are explicit user actions. | In-app help, version display and privacy-filtered feedback/diagnostics. |
| Wallets and investments | Not included as usable cash accounts or tracked investment values. | Consider only with clear balance evidence and explicit accounting rules. |

## 3. Remaining work before a friend beta

### Must do

- Run the full engine, tools and app test suites on the final candidate code and resolve failures.
- Exercise the connected-device flows end to end: fresh install, optional SMS import, permission denial/manual setup, onboarding pause/resume, suggestion review, reconciliation, CSV saving and forecast-only income.
- Check installation over an existing version, retained user data, signing continuity, backup/restore, and current version code.
- Recruit a small first wave and observe at least two people setting up without help. Record where they hesitate and whether their balances match.
- Verify each added bank format against an actual tester-provided shape before describing that format as verified. Keep generic parser results in review until the user confirms them.
- Keep a migration and backup compatibility plan ready before changing schema version 1.

### Should do during the beta

- Add transaction search and date/account filters.
- Add optional automatic merchant categories with user-editable rules.
- Add in-app help for estimates, reconciliation, backup/restore and SMS privacy.
- Add a privacy-filtered feedback flow that excludes message text, names and amounts.
- Test notifications, file saving, app lock and large inbox reads on several Android brands.
- Consider scheduled backups only after a safe Android document-provider design is validated.

### Later

Statement PDF import, budgets and charts, a home-screen widget, regional-language SMS and investments remain out of scope for the initial beta.

## 4. Parser coverage and safety

The app uses reviewed institution-specific templates, taught formats and conservative generic extraction. Generic extraction creates a review suggestion and never posts a transaction by itself. A taught format is confirmed by the user and scoped to its sender. Coverage is specific to verified message shapes; a bank name in a list does not mean all of that bank's formats are supported.

Moneyprism was evaluated as an external parser but **was not integrated**. The current parser must not be replaced by it, and project documentation must not claim universal bank or format support. Continue using invented fixtures and sanitized shapes; never add real SMS or personal financial exports to the repository.

## 5. Distribution and privacy

Distribution remains the owner's choice. The app has no server, login or INTERNET permission. Data remains on the device unless the user explicitly exports an encrypted backup, unencrypted CSV, or a sanitized message shape through Android sharing. Treat each export as a separate user-controlled action and explain CSV's lack of encryption.

The repository is AGPL-3.0. PennyWise-derived templates are credited in the parser source. Do not copy build outputs, SDKs, local properties, generated plugin registration files or signing material into source changes.

## 6. Historical research

The competitor and parser comparison notes from 2026-10-16 are retained in [sms-analysis.md](sms-analysis.md) and the repository history. They are dated observations, not a current market survey or evidence of parser accuracy. The earlier M1–M17 milestone plan is superseded by the implementation/remaining-work status above.
