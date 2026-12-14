// A change the user asked for shows "Saving…" over every screen until it is done.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pfm_app/model.dart';
import 'package:pfm_app/store.dart';

void main() {
  testWidgets('a save covers the screen with "Saving…" and blocks taps until it finishes', (t) async {
    final dir = Directory.systemTemp.createTempSync('pfm-saving');
    addTearDown(() => dir.deleteSync(recursive: true));
    final m = AppModel(
      Store(dir.path, dir.path, inBackground: false),
      smsCheck: () async => false,
      secure: (_) async {},
      watch: (_) async {},
    );
    var taps = 0;
    await t.pumpWidget(
      Model(
        model: m,
        child: MaterialApp(
          builder: (context, child) => SavingOverlay(child: child!),
          home: Scaffold(
            body: Center(child: TextButton(onPressed: () => taps++, child: const Text('Tap me'))),
          ),
        ),
      ),
    );
    expect(find.text('Saving…'), findsNothing);

    final gate = Completer<void>();
    late Future<bool> saved;
    await t.runAsync(() async {
      saved = m.change((db, now) => gate.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(find.text('Saving…'), findsOneWidget);
    await t.tap(find.text('Tap me'), warnIfMissed: false);
    expect(taps, 0, reason: 'the screen waits while saving');

    await t.runAsync(() async {
      gate.complete();
      expect(await saved, isTrue);
    });
    await t.pump();
    expect(find.text('Saving…'), findsNothing);
    await t.tap(find.text('Tap me'));
    expect(taps, 1);
  });
}
