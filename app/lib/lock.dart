/// App lock (FR-USR-07, C32) and the first-run choice (restore or start fresh).
library;

import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import 'accounts.dart' show restoreFlow;
import 'model.dart';
import 'platform.dart' as platform;
import 'onboarding.dart';

/// The phone's fingerprint, face or PIN on cold start and after [after] in the background.
/// Nothing behind it is built while locked.
class AppLock extends StatefulWidget {
  const AppLock({
    super.key,
    required this.child,
    this.after = const Duration(minutes: 5),
    this.auth,
  });
  final Widget child;
  final Duration after;
  final LocalAuthentication? auth;
  @override
  State<AppLock> createState() => _AppLockState();
}

enum _Lock { locked, checking, noScreenLock, open }

class _AppLockState extends State<AppLock> {
  late final _auth = widget.auth ?? LocalAuthentication();
  var _state = _Lock.locked;
  DateTime? _leftAt;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onHide: () => _leftAt ??= DateTime.now(),
      onShow: () {
        final left = _leftAt;
        _leftAt = null;
        if (left != null &&
            DateTime.now().difference(left) >= widget.after &&
            _state == _Lock.open) {
          setState(() => _state = _Lock.locked);
          _unlock();
        }
      },
    );
    _unlock();
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_state == _Lock.checking) return;
    setState(() => _state = _Lock.checking);
    var next = _Lock.locked;
    try {
      if (!await _auth.isDeviceSupported()) {
        next = _Lock.noScreenLock;
      } else if (await _auth.authenticate(localizedReason: 'Unlock Spendable')) {
        next = _Lock.open;
      }
    } on LocalAuthException catch (e) {
      if (e.code == LocalAuthExceptionCode.noCredentialsSet) {
        next = _Lock.noScreenLock;
      }
    }
    if (mounted) setState(() => _state = next);
  }

  @override
  Widget build(BuildContext context) {
    if (_state == _Lock.open) return widget.child;
    final noLock = _state == _Lock.noScreenLock;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                Icons.lock_outline,
                size: 48,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'Spendable',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                noLock
                    ? 'This phone has no screen lock. Set a PIN, pattern, fingerprint or face unlock '
                          'so only you can open your money details.'
                    : 'Unlock with your fingerprint, face or phone PIN.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              if (noLock)
                FilledButton(
                  onPressed: platform.openSecuritySettings,
                  child: const Text('Open phone settings'),
                ),
              const SizedBox(height: 8),
              FilledButton.tonal(
                onPressed: _state == _Lock.checking ? null : _unlock,
                child: Text(noLock ? 'I have set a screen lock' : 'Unlock'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// First run: restore from a backup file or start fresh (FR-USR-06).
class FirstRun extends StatelessWidget {
  const FirstRun({super.key, required this.onStarted});
  final VoidCallback onStarted;

  Future<void> _fresh(BuildContext context) async {
    final m = Model.of(context);
    onStarted();
    await m.change(beginSetupJob());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 48),
          Text('Spendable', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 16),
          const Text(
            'Works out what you can spend until your next salary from your bank and card SMS.\n\n'
            'Everything stays on this phone. The app has no internet access. '
            'One-time passwords and personal messages are never stored.',
          ),
          const SizedBox(height: 32),
          if (Model.of(context).error case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          FilledButton(
            onPressed: Model.of(context).busy ? null : () => _fresh(context),
            child: const Text('Start fresh'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () async {
              if (await restoreFlow(context)) onStarted();
            },
            child: const Text('Restore from backup'),
          ),
          const SizedBox(height: 16),
          Text(
            'Start fresh reads your bank SMS, which adds your accounts and their balances by itself. Salary and bills are optional. You can skip SMS and add accounts yourself.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}
