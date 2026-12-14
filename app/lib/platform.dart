/// The Kotlin side (MainActivity.kt, Bridge.kt, SmsJob.kt): SMS inbox, its permissions, the file
/// picker, settings and spend notifications.
library;

import 'package:flutter/services.dart';

const _ch = MethodChannel('pfm/platform');

/// App-private folders: `files` holds the database, `cache` holds temporary backup files.
Future<({String files, String cache})> paths() async {
  final p = (await _ch.invokeMapMethod<String, String>('paths'))!;
  return (files: p['files']!, cache: p['cache']!);
}

Future<bool> smsAllowed() async =>
    await _ch.invokeMethod<bool>('smsAllowed') ?? false;

/// Shows Android's permission dialog when needed: reading the inbox, and new SMS for notifications.
Future<bool> askSms() async => await _ch.invokeMethod<bool>('askSms') ?? false;

/// Up to [limit] inbox rows with an id above [after], oldest first: {id, address, date, body}.
/// Works from a background isolate too.
Future<List<Map<Object?, Object?>>> readInboxRows(int after, int limit) async =>
    (await _ch.invokeListMethod<Map<Object?, Object?>>('readInbox', {
      'after': after,
      'limit': limit,
    }))!;

/// Lets the user pick where to save the file at [path]; false if they cancelled.
Future<bool> saveFile(String path, String name) async =>
    await _ch.invokeMethod<bool>('saveFile', {'path': path, 'name': name}) ??
    false;

/// Android's share sheet with [text] (message shapes only, never SMS text or amounts).
Future<void> share(String text) => _ch.invokeMethod('share', {'text': text});

/// Lets the user pick a file and copies it to [path]; false if they cancelled.
Future<bool> openFile(String path) async =>
    await _ch.invokeMethod<bool>('openFile', {'path': path}) ?? false;

Future<void> openAppSettings() =>
    _ch.invokeMethod('openSettings', {'what': 'app'});

Future<void> openSecuritySettings() =>
    _ch.invokeMethod('openSettings', {'what': 'security'});

/// FLAG_SECURE: on keeps the screen out of screenshots, screen sharing and the recent-apps view.
Future<void> secureScreen(bool on) =>
    _ch.invokeMethod('secureScreen', {'on': on});

/// Waits until no other Flutter engine of this app (the screen or the SMS job) is using the
/// database, then holds it until [releaseDb].
Future<void> holdDb() => _ch.invokeMethod('holdDb');

Future<void> releaseDb() => _ch.invokeMethod('releaseDb');

/// Asks for new-SMS and notification permissions; true if both are allowed.
Future<bool> askNotify() async =>
    await _ch.invokeMethod<bool>('askNotify') ?? false;

/// Turns the new-SMS receiver on or off: off, nothing runs in the background.
Future<void> watchSms(bool on) => _ch.invokeMethod('watchSms', {'on': on});

/// One notification, replacing the last one. [text] and [lines] show only with the phone unlocked;
/// the lock screen shows a version without amounts.
Future<void> notify(String title, String text, String? lines) =>
    _ch.invokeMethod('notify', {'title': title, 'text': text, 'lines': lines});

/// SMS job only: true if another SMS arrived during this pass (read again), else the job ends.
Future<bool> jobMore() async =>
    await _ch.invokeMethod<bool>('jobMore') ?? false;
