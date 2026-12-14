// The release app's merged manifest (NFR-SEC-02, C29): no network, no Android backup; the
// new-SMS receiver only takes the phone's SMS broadcasts and starts off (ADR 0003).
// Needs `flutter build apk --release` first; it reads what Gradle actually merged.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const dir = 'build/app/intermediates/merged_manifests/release/processReleaseManifest';

/// One merged manifest, or one per ABI after `--split-per-abi`.
final merged = [
  for (final f in Directory(dir).existsSync() ? Directory(dir).listSync(recursive: true) : <FileSystemEntity>[])
    if (f is File)
      if (f.path.endsWith('AndroidManifest.xml')) f,
];

void main() {
  test('release manifest: no INTERNET, allowBackup off, nothing extracted, receiver locked down', () {
    for (final xml in merged.map((f) => f.readAsStringSync())) {
      checkManifest(xml);
    }
    final rules = File('android/app/src/main/res/xml/data_extraction_rules.xml').readAsStringSync();
    for (final section in ['cloud-backup', 'device-transfer']) {
      final body = RegExp('<$section>(.*?)</$section>', dotAll: true).firstMatch(rules)![1]!;
      for (final domain in ['root', 'file', 'database', 'sharedpref', 'external']) {
        expect(body, contains('<exclude domain="$domain"/>'), reason: '$section $domain');
      }
    }
  }, skip: merged.isEmpty ? 'Run flutter build apk --release first' : false);
}

void checkManifest(String xml) {
  expect(xml, isNot(contains('android.permission.INTERNET')));
  final permissions = RegExp(r'uses-permission[^>]*android:name="([^"]+)"').allMatches(xml).map((m) => m[1]).toSet();
  expect(
    permissions.difference({
      'android.permission.READ_SMS',
      'android.permission.RECEIVE_SMS',
      'android.permission.POST_NOTIFICATIONS',
      'android.permission.USE_BIOMETRIC', // local_auth
      'android.permission.USE_FINGERPRINT',
      'dev.pfm.pfm_app.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION', // androidx.core
    }),
    isEmpty,
  );
  final receiver = RegExp(r'<receiver[^>]*SmsReceiver[^>]*>', dotAll: true).firstMatch(xml)![0]!;
  expect(receiver, contains('android:permission="android.permission.BROADCAST_SMS"'));
  expect(receiver, contains('android:enabled="false"'));
  // Ahead of apps that abort the ordered SMS broadcast.
  expect(RegExp(r'SmsReceiver.*?<intent-filter[^>]*android:priority="999"', dotAll: true).hasMatch(xml), isTrue);
  expect(RegExp(r'<service[^>]*SmsJob[^>]*>', dotAll: true).firstMatch(xml)![0], contains('BIND_JOB_SERVICE'));
  expect(xml, contains('android:allowBackup="false"'));
  expect(xml, contains('android:label="Spendable"'));
  expect(xml, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
}
