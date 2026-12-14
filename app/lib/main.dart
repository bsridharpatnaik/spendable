import 'package:flutter/material.dart';

import 'home.dart';
import 'design.dart';
import 'lock.dart';
import 'model.dart';
import 'notify.dart';
import 'platform.dart' as platform;
import 'store.dart';
import 'onboarding.dart';

/// Screenshots of synthetic data only: `--dart-define=PFM_SCREENSHOTS=true`.
const _screenshots = bool.fromEnvironment('PFM_SCREENSHOTS');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_screenshots) await platform.secureScreen(false);
  final p = await platform.paths();
  runApp(
    MoneyApp(
      model: AppModel(
        Store(p.files, p.cache),
        secure: _screenshots ? (_) async {} : null,
      ),
    ),
  );
}

/// Started by SmsJob.kt in a Flutter engine of its own when a new SMS arrives, app open or not.
@pragma('vm:entry-point')
Future<void> smsArrived() async {
  WidgetsFlutterBinding.ensureInitialized();
  await readInBackground();
}

ThemeData theme(Brightness b) => moneyTheme(b);

class MoneyApp extends StatelessWidget {
  const MoneyApp({super.key, required this.model, this.lock = true});
  final AppModel model;

  /// Tests switch the app lock off; the app itself never does.
  final bool lock;

  @override
  Widget build(BuildContext context) => Model(
    model: model,
    child: MaterialApp(
      title: 'Spendable',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      builder: (context, child) => SavingOverlay(child: child!),
      home: lock ? const AppLock(child: Root()) : const Root(),
    ),
  );
}

/// First run (restore or start fresh), loading, then the tabs. Once Home was worked out before,
/// the tabs show at once on those numbers while the inbox is read again.
class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final m = Model.of(context);
    if (!_started && m.store.exists && m.snap == null && !m.busy) {
      _started = true;
      m.refresh(); // reading the inbox on open
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context);
    if (!m.store.exists && m.snap == null) {
      return FirstRun(onStarted: () => setState(() => _started = true));
    }
    // During setup: the last saved setup at once, while the inbox is read again.
    final setup = m.home?.setup;
    if (m.snap == null && setup != null && m.error == null) {
      return SetupPreviewScreen(setup, progress: m.progress);
    }
    if (m.home == null || (m.snap == null && m.home!.setupPending)) {
      return Loading(progress: m.progress, error: m.error);
    }
    if (m.snap?.f.settings[setupStateKey] == 'active') {
      return const OnboardingScreen();
    }
    return const Shell();
  }
}

/// A stable screen while the numbers are worked out: never a temporary zero.
class Loading extends StatelessWidget {
  const Loading({super.key, this.progress, this.error});
  final int? progress;
  final String? error;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error == null) const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              error ??
                  (progress == null
                      ? 'Working out your numbers…'
                      : 'Reading SMS… $progress read'),
              textAlign: TextAlign.center,
            ),
            if (error != null)
              TextButton(
                onPressed: () => Model.of(context).refresh(),
                child: const Text('Try again'),
              ),
          ],
        ),
      ),
    ),
  );
}
