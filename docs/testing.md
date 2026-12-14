# How to test Spendable

Three levels: automated tests on a computer, your own SMS export on a Mac, and the app on an Android phone.

## 1. Automated tests (no phone needed)

Needs [Flutter 3.47](https://docs.flutter.dev/get-started/install) (it includes Dart). From the repo root:

```bash
(cd engine && dart pub get && dart test && dart analyze --fatal-infos)
(cd tools && dart pub get && dart test && dart analyze --fatal-infos)
(cd app && flutter pub get && flutter test && flutter analyze)
```

- `engine/` is the money logic: SMS parsing, the ledger and the numbers. Its tests include the golden scenarios G1–G3, the acceptance probes C01–C32 from the [correctness contract](correctness-contract.md), and a 25,000-SMS speed test. Every test SMS is invented (`engine/test/fixtures.dart`).
- `tools/` is the Mac command-line tool.
- `app/` is the Flutter app's screen tests. One manifest test is skipped until you build a release APK, because it checks the built file (for example, that there is no INTERNET permission).

All suites run in memory on synthetic data. CI ([.github/workflows/ci.yml](../.github/workflows/ci.yml)) runs them, builds the release APK and scans for secrets.

## 2. Try it on your own SMS on a Mac (optional)

The Mac tool reads an "SMS Backup & Restore" XML export and prints a report to compare with your bank apps. **Keep private files outside this folder**: the tool refuses paths inside it.

```bash
cd tools
dart run bin/pfm.dart import  --db ~/pfm-private/ledger.sqlite --xml ~/pfm-private/sms.xml
dart run bin/pfm.dart suggest --db ~/pfm-private/ledger.sqlite
cp ~/pfm-private/ledger.sqlite ~/pfm-private/preview.sqlite
dart run bin/pfm.dart config  --db ~/pfm-private/preview.sqlite --file ~/pfm-private/config.json
dart run bin/pfm.dart report  --db ~/pfm-private/preview.sqlite --file ~/pfm-private/config.json
```

Start `config.json` from [tools/example-config.json](../tools/example-config.json). Full details are in [tools/README.md](../tools/README.md).

## 3. On an Android phone

Needs the Android SDK and JDK 21. Build and install (full steps in [app/README.md](../app/README.md)):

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

