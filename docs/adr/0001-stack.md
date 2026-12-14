# ADR 0001: Technology stack and SMS input

Status: **Superseded by [ADR 0002: Local-first Android app](0002-local-first-android.md)** · 2026-10-14. Kept for history. The server, web app, sign-in, hosting and push-notification choices below no longer apply; the on-phone SMS reading and the Drive rejection still do.

## Context

- The system must read bank SMS automatically, for me and for friends, with each user's data private (D1). Android only (D2).
- It must work on the phone (daily glance) and on desktop (weekly review).
- I'm comfortable with Spring Boot, React and Flutter (see my Expense-Tracker repo). I'm not an Android developer.
- First design: phone backs up SMS to Google Drive daily → server reads the export. Problems found:
  - Reading backup files through a Drive integration introduces scope/consent/verification design work. The seven-day refresh-token expiry applies to external OAuth apps in Testing with scope exceptions; it is not a universal unverified-app rule. See [Google OAuth documentation](https://developers.google.com/identity/protocols/oauth2/).
  - Daily latency, a third-party backup app to install and schedule, and the whole export (including OTPs and personal SMS) passing through Drive and the server.

## Options considered

| | A. Android app only, on-device data | B. Web app + SMS export via Drive | **C. Android app reads SMS + web app + small server** |
|--|--|--|--|
| Freshness | Live | Daily | **Live** |
| Desktop | No | Yes | **Yes** |
| Friend setup | Install app | Backup app + schedule + Drive | **Install app, sign in** |
| Privacy | Best | Weakest | **OTP/personal SMS dropped on the phone** |
| Google hurdles | Play SMS policy | Restricted Drive scope | Play SMS policy (avoided by sideloading the APK) |

## Decision: Option C

| Part | Choice |
|------|--------|
| App (Android + desktop web) | **Flutter**, one codebase built for Android and web |
| SMS reading | Kotlin platform code inside the Flutter Android app (or a maintained Flutter SMS plugin), WorkManager for catch-up |
| Server | **Spring Boot** (Java/Kotlin). Financial event parsing runs here; secret/personal filtering and XML sanitization run on the source device first. New financial templates can be server-updated, but privacy-filter changes may require a client release |
| Database | **PostgreSQL**, with row-level security per user |
| Sign-in | Google Sign-In (basic profile only, no Drive scopes) |
| Notifications | Firebase Cloud Messaging push to the Android app (bill reminders); web push optional |
| Hosting | One small VPS running Docker Compose (Spring Boot + PostgreSQL + reverse proxy), ~₹500–1,000/month |
| Distribution | Signed **APK** (sideload) for me and friends. Play Store later, if ever (needs an SMS-permission declaration) |
| SMS input | **On-phone reader** (primary, live). **XML export upload** in the web app (optional: one-time history import or testing). **Google Drive sync dropped** |

## Build phases

| Phase | What | Android work |
|-------|------|--------------|
| 1 | Security/ledger foundations + core parser/calculations, fed by **locally sanitized XML** and verified opening snapshots; raw exports stay local | None |
| 2 | Core web screens; compare daily against verified bank/card/OD positions and pass requirements G1–G3 plus contract C01–C30 | None |
| 3 | Flutter **Android app with the SMS reader** (P04b), sending to the same API | Native queue, filtering, lifecycle and device validation required |
| 4 | Android screens (same Flutter code as web), APK to friends | – |

## Who does what

- **Claude (coding agent):** writes all code, including Flutter UI, the Kotlin SMS reader, the server, tests and APK builds, from `docs/implementation-prompts.md`.
- **Me:** install Flutter + Android Studio on the Mac; connect my Android phone with USB debugging; grant permissions on the phone; test daily use; host and deploy.

## Consequences

- Near-real-time capture when Android permits execution, with durable queue, rescan and explicit degraded freshness; Drive integration is not required.
- Two deliverables (app + server), but the business logic exists only on the server.
- Some OEMs (Xiaomi, Oppo, Vivo) kill background apps. The reader catches up with source cursor overlap and fingerprint deduplication on every app open, and asks for a battery-optimisation exemption.
- Flutter web is slightly less polished than a pure web app on desktop. That's acceptable for the weekly review.

## Revised architecture constraints

- Keep the selected Flutter/Spring Boot/PostgreSQL stack. Core v1 is cash, cards, OD, EMIs, commitments/reserves, people and reconciliation; investment/property/wallet valuation and advanced learning are deferred.
- Raw XML never goes to the hosted server. A bounded browser/local parser filters secrets and sends sanitized finance records to the shared API. Declining unsupported formats is preferable to bypassing privacy.
- Server correctness uses evidence → events → transactions/postings → snapshots/allocations → projections. Cursors optimize source reading and never reject unseen older records. Parser replay preserves manual resolutions.
- RLS/runtime-role isolation, token validation and a basic encrypted backup start before real data. A tested restore drill and key recovery are required before friends join (phase 4), not before the owner's own use. One VPS cost is an estimate; capacity, backup storage and operational costs require deployment measurement.
- One-minute background freshness is an observed target under available execution/network, not a guarantee. Force-stop/OEM restrictions need recovery on reopening. Android distribution requirements must be checked at release; sideloading avoids Play listing review but is not a permanent exemption from OS installation/permission policies.
- XML import is a supported first-version input. Native reader release is gated by real-phone queue, privacy, account-switch and recovery tests; it is not assumed easy because code is generated.
