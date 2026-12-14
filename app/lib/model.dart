import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' show ConfigError;

import 'home_view.dart';
import 'notify.dart' show notifySetting;
import 'platform.dart' as platform;
import 'store.dart';

/// The app's state: the latest engine snapshot, and whether a read or change is running.
class AppModel extends ChangeNotifier {
  AppModel(
    this.store, {
    Future<bool> Function()? smsCheck,
    Future<void> Function(bool on)? secure,
    Future<void> Function(bool on)? watch,
  }) : _smsCheck = smsCheck ?? platform.smsAllowed,
       _secure = secure ?? platform.secureScreen,
       _watch = watch ?? platform.watchSms;
  final Store store;
  final Future<bool> Function() _smsCheck;
  final Future<void> Function(bool on) _secure, _watch;

  /// The owner's setting: screenshots are allowed unless it is 'false' (the owner's choice: the
  /// numbers are already in their own SMS).
  static const captureSetting = 'allow_screen_capture';

  /// The latest engine snapshot; setting it sets [home] from it.
  Snapshot? get snap => _snap;
  set snap(Snapshot? s) {
    _snap = s;
    home = s == null ? null : HomeView.of(s);
  }

  Snapshot? _snap;

  /// Home from [snap], or as saved after the last rebuild until [snap] arrives (instant start).
  late HomeView? home = store.cached;
  bool busy = false;

  /// A change the user asked for is running: every screen shows "Saving…" over it ([SavingOverlay]).
  /// SMS reads stay in the background with their own progress.
  bool saving = false;

  /// Messages read so far during an inbox read.
  int? progress;
  bool smsAllowed = false;

  /// Plain-words failure of the last read or change; never amounts or message text.
  String? error;

  /// Reads new SMS (when allowed) and works out the numbers again.
  Future<void> refresh({bool full = false}) async {
    smsAllowed = await _smsCheck();
    final port = ReceivePort()
      ..listen((n) {
        progress = n as int;
        notifyListeners();
      });
    await _do(
      () => store.run(
        null,
        readSms: smsAllowed,
        full: full,
        progress: port.sendPort,
      ),
    );
    port.close();
  }

  /// Applies a change and rebuilds. Returns false (with [error] set) if it failed.
  Future<bool> change(Job job) async {
    saving = true;
    try {
      return await _do(() => store.run(job));
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<bool> _do(Future<Snapshot> Function() fn) async {
    busy = true;
    notifyListeners();
    try {
      snap = await fn();
      error = null;
      await _secure(snap!.f.settings[captureSetting] == 'false');
      await _watch(snap!.f.settings[notifySetting] == 'true');
      return true;
    } catch (e, st) {
      // Full errors only in builds for synthetic screenshots: logs never carry real data.
      if (const bool.fromEnvironment('PFM_SCREENSHOTS')) debugPrint('$e\n$st');
      error = e is ConfigError
          ? e.message
          : 'Something went wrong. Nothing was saved.';
      return false;
    } finally {
      busy = false;
      progress = null;
      notifyListeners();
    }
  }

  /// After restore or delete all: the old snapshot belongs to data that is gone.
  void forget() {
    snap = null;
    _secure(false);
    _watch(
      false,
    ); // on again after the next read, if the restored data has it on
    notifyListeners();
  }
}

/// Covers the app while a change saves: taps wait, and the user sees it is working.
class SavingOverlay extends StatelessWidget {
  const SavingOverlay({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final saving = Model.of(context).saving;
    return Stack(
      children: [
        child,
        if (saving) ...[
          const ModalBarrier(dismissible: false, color: Colors.black26),
          Center(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 20,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                    const SizedBox(width: 16),
                    Text(
                      'Saving…',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Gives every screen the [AppModel] and rebuilds them when it changes.
class Model extends InheritedNotifier<AppModel> {
  const Model({super.key, required AppModel model, required super.child})
    : super(notifier: model);

  static AppModel of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Model>()!.notifier!;
}

/// Shows [text] with an optional Undo.
void tell(BuildContext context, String text, {VoidCallback? undo}) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          action: undo == null
              ? null
              : SnackBarAction(label: 'Undo', onPressed: undo),
        ),
      );
