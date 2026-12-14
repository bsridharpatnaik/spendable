# Spendable: the Android app

Flutter app for Android phones, shown as **Spendable** on the phone (package `dev.pfm.pfm_app`, kept from when it was called Money so updates install over it and keep its data). The money logic is the [`engine/`](../engine) package; this app reads the SMS inbox, stores everything in one SQLite file in app-private storage and shows the engine's numbers. No INTERNET permission in the release build, Android backup off, phone lock on open (ADR 0002). It opens on the numbers saved after the last rebuild while it reads new SMS, and can notify about each new bank SMS (ADR 0003). What each screen does: [docs/features.md](../docs/features.md).

## Build and install

Needs Flutter 3.47, the Android SDK and JDK 21 for the release build. On the owner's Mac the default `JAVA_HOME` is Java 8, so pass JDK 21 per command.

**Signing.** `tool/make-signing-key.sh` makes `~/pfm-keys/pfm-release.jks` and `key.properties` (outside the repo; keep a backup of both). Gradle signs debug and release builds with it when present, so either installs over the other. Without it (CI, a fresh clone) builds use the debug key, and such an APK can't be installed over a copy signed with the owner's key.

```bash
flutter test
JAVA_HOME=$(/usr/libexec/java_home -v 21) flutter build apk --release --split-per-abi
```

Build with `--split-per-abi`: the arm64 APK gets version code 2001, and Android refuses to install a lower version code over a higher one (a plain `flutter build apk` gives version code 1).

Phone: turn on Developer options (Settings → About phone → tap Build number 7 times), then USB debugging, connect it by USB and allow this computer. Then:

```bash
~/Library/Android/sdk/platform-tools/adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

Installing over the existing app keeps its data. An APK signed with a different key can't be installed over it: back up in the app, uninstall, install, restore.

## First run

First run offers guided setup. Reading existing SMS is optional and permission is requested only when chosen; if permission is denied, continue with manual account setup. Confirm each account and starting balance, then optionally add expected income and commitments before reviewing and finishing. Progress is saved, and **Finish later** resumes from Home. Expected income is forecast-only. The Accounts and settings screen remains available for editing all supported records; setup-file import remains available for compatibility with the Mac tool format ([`tools/example-config.json`](../tools/example-config.json)).

## Layout

| File | What |
|------|------|
| `lib/store.dart` | Inbox reading, rebuild and every change, one job at a time in a background isolate; saves Home (`home_view.dart`) after each rebuild |
| `lib/notify.dart` | Spend notifications: what a background read added, told once |
| `lib/backup.dart` | The `.pfmbackup` file: AES-256-GCM, Argon2id key, verified before restore |
| `lib/lock.dart` | App lock and the first-run choice |
| `lib/home.dart`, `bills.dart`, `expenses.dart`, `people.dart`, `accounts.dart` | Screens |
| `lib/words.dart` | Plain screen words (FR-UX-09) |
| `lib/onboarding.dart`, `setup_editor.dart` | Guided setup and in-app record editing |
| `lib/reconciliation.dart`, `calculations.dart` | Balance comparison/history and inspectable calculations |
| `lib/csv_export.dart`, `source_messages.dart` | Filtered CSV saving and source-message evidence for review |
| `lib/design.dart` | Shared light/dark theme and small-screen styling |
| `android/.../MainActivity.kt` | SMS and notification permissions, file picker; FLAG_SECURE when the owner turns screenshots off |
| `android/.../Bridge.kt` | Inbox query, database hold and notifications, for both Flutter engines |
| `android/.../SmsJob.kt` | New-SMS receiver (priority 999, off until notifications are on) and the job that runs Dart's `smsArrived` |
| `tool/check_backup.dart` | Checks a `.pfmbackup` file on the Mac |
| `tool/make-signing-key.sh` | Makes the signing key outside the repo |

`flutter test` includes `test/manifest_test.dart`, which reads the manifest Gradle merged: run `flutter build apk --release` once first. It checks there is no INTERNET permission and Android backup is off.

Screenshots of synthetic data only: build with `--dart-define=PFM_SCREENSHOTS=true` (allows screenshots and logs full errors). Never use it with real data.
