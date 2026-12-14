/// Resumable setup guidance. Progress is a setting; financial facts stay in the engine.
library;

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart' hide Card;

import 'accounts.dart' show RemoveSuggestionButton, addAccount;
import 'calculations.dart';
import 'expenses.dart' show openReview;
import 'home_view.dart' show SetupPreview;
import 'model.dart';
import 'platform.dart' as platform;
import 'reconciliation.dart';
import 'setup_editor.dart';
import 'store.dart';
import 'transactions.dart' show TransactionsScreen;
import 'words.dart';

const setupStateKey = 'onboarding_state';
const setupStepKey = 'onboarding_step';

bool setupPending(Snapshot s) =>
    {'active', 'later'}.contains(s.f.settings[setupStateKey]);
int setupStep(Snapshot s) =>
    (int.tryParse(s.f.settings[setupStepKey] ?? '') ?? 0).clamp(0, 4);

Job beginSetupJob() =>
    (db, now) => db.transaction(() async {
      final old = await (db.select(
        db.setting,
      )..where((s) => s.key.equals(setupStateKey))).getSingleOrNull();
      if (old == null || old.value == 'done') {
        await setSetting(db, setupStepKey, '0');
      }
      await setSetting(db, setupStateKey, 'active');
    });

Job setupStepJob(int step) => (db, now) async {
  if (step < 0 || step > 4) throw ConfigError('Choose a setup step');
  await setSetting(db, setupStepKey, '$step');
};

Job pauseSetupJob() =>
    (db, now) => setSetting(db, setupStateKey, 'later');

/// Nothing has to be complete to finish: Spendable says itself what it still needs (ADR 0004).
Job finishSetupJob(bool checked) => (db, now) async {
  if (!checked) throw ConfigError('Check your setup summary first');
  await setSetting(db, setupStateKey, 'done');
};

Future<void> openGuidedSetup(BuildContext context) async {
  final m = Model.of(context), nav = Navigator.of(context);
  if (await m.change(beginSetupJob())) {
    nav.popUntil((route) => route.isFirst);
  } else if (context.mounted) {
    tell(context, m.error!);
  }
}

const _titles = [
  'Read existing messages',
  'Check your accounts',
  'Expected income',
  'Bills and commitments',
  'Check your setup',
];

/// Setup as last saved, at once on start while the inbox is read again; the real screen
/// replaces it when the numbers are ready. Nothing on it can be changed.
class SetupPreviewScreen extends StatelessWidget {
  const SetupPreviewScreen(this.setup, {super.key, this.progress});
  final SetupPreview setup;
  final int? progress;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Set up your money')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Card(
              color: theme.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      progress == null
                          ? 'Updating with your latest messages…'
                          : 'Reading your messages… $progress read',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 10),
                    const Text(
                      'Your setup is below. You can continue in a moment.',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Step ${setup.step + 1} of 5',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (setup.step + 1) / 5,
              minHeight: 6,
              borderRadius: BorderRadius.circular(6),
            ),
            const SizedBox(height: 20),
            Text(_titles[setup.step], style: theme.textTheme.headlineSmall),
            const SizedBox(height: 12),
            for (final a in setup.accounts)
              Card(
                child: ListTile(
                  enabled: false,
                  leading: Icon(
                    a.confirmed
                        ? Icons.check_circle_outline
                        : Icons.warning_amber_outlined,
                  ),
                  title: Text(a.name),
                  subtitle: Text(a.status),
                ),
              ),
            if (setup.step == 1)
              for (final label in setup.suggestions)
                Card(
                  child: ListTile(
                    enabled: false,
                    title: Text(label),
                    subtitle: const Text('Suggested from your SMS'),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _requesting = false, _checked = false;
  String? _permissionNote;
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _change(Job job) async {
    final m = Model.of(context);
    if (!await m.change(job) && mounted) tell(context, m.error!);
  }

  Future<void> _move(int step) async {
    await _change(setupStepJob(step));
    if (mounted) {
      setState(() => _checked = false);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  Future<void> _read() async {
    final m = Model.of(context);
    setState(() => _requesting = true);
    try {
      final allowed = m.smsAllowed || await platform.askSms();
      if (!allowed) {
        if (mounted) {
          setState(
            () => _permissionNote = 'SMS access is off. You can add accounts yourself or allow access in app settings.',
          );
        }
        return;
      }
      await m.refresh(full: true);
      if (mounted) setState(() => _permissionNote = null);
    } catch (_) {
      if (mounted) {
        setState(
          () => _permissionNote =
              'Could not read SMS. Try again or continue with manual setup.',
        );
      }
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context), s = m.snap!;
    final step = setupStep(s), busy = m.busy || _requesting;
    final unadded = s.suggestions
        .where((x) => {'savings', 'card', 'od'}.contains(x.kind))
        .length;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Set up your money',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Finish later',
            onPressed: busy ? null : () => _change(pauseSetupJob()),
            icon: const Icon(Icons.close_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text(
              'Step ${step + 1} of 5',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (step + 1) / 5,
              minHeight: 6,
              borderRadius: BorderRadius.circular(6),
            ),
            const SizedBox(height: 20),
            Text(
              _titles[step],
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            if (step == 0) ...[
              const Text(
                'Existing bank SMS can help find your accounts and payments. Everything stays on this phone. OTPs and personal messages are not stored.',
              ),
              const SizedBox(height: 16),
              if (s.inbox != null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.check_circle_outline),
                    title: Text(
                      '${s.f.sms.length} financial ${s.f.sms.length == 1 ? 'message' : 'messages'} saved',
                    ),
                    subtitle: Text(
                      '${s.f.accounts.length} ${s.f.accounts.length == 1 ? 'account' : 'accounts'} found and added, each from its latest SMS balance. Messages already read are not counted twice.',
                    ),
                  ),
                ),
              if (s.readError != null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Reading SMS did not finish. Try again or continue with the messages already read.',
                  ),
                ),
              if (busy)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    m.progress == null
                        ? 'Preparing your messages…'
                        : 'Reading SMS… ${m.progress} read',
                  ),
                ),
              if (_permissionNote != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(_permissionNote!),
                ),
              FilledButton.icon(
                onPressed: busy ? null : _read,
                icon: const Icon(Icons.sms_outlined),
                label: Text(
                  s.inbox == null ? 'Read existing SMS' : 'Read SMS again',
                ),
              ),
              if (_permissionNote != null)
                TextButton(
                  onPressed: platform.openAppSettings,
                  child: const Text('Open app settings'),
                ),
            ],
            if (step == 1) ...[
              const Text(
                'Accounts found in your SMS are added with the latest balance their SMS showed; earlier messages are history. '
                'Tap one to fix its balance, mark it as an overdraft, or leave it out of Spendable. Add any account the app did not find.',
              ),
              for (final a in s.f.accounts)
                Card(
                  child: ListTile(
                    leading: Icon(
                      s.n.missing.contains(a.id)
                          ? Icons.warning_amber_outlined
                          : Icons.check_circle_outline,
                    ),
                    title: Text(a.name),
                    subtitle: Text(accountStatus(s, a)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TransactionsScreen(account: a.id),
                      ),
                    ),
                  ),
                ),
              for (final suggestion in s.suggestions.where(
                (x) => {'savings', 'card', 'od'}.contains(x.kind),
              ))
                Card(
                  child: ListTile(
                    title: Text(suggestion.label),
                    subtitle: const Text(
                      'Suggested from your SMS — tap to check and add',
                    ),
                    trailing: RemoveSuggestionButton(suggestion),
                    onTap: busy
                        ? null
                        : () => addAccount(context, from: suggestion),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => addAccount(context),
                icon: const Icon(Icons.add),
                label: const Text('Add an account yourself'),
              ),
              if (s.n.missing.isNotEmpty)
                const Text(
                  'Spendable needs a balance for the accounts marked. Tap one to add it, or leave a savings account out. You can also do this later.',
                ),
            ],
            if (step == 2) ...[
              const Text(
                'Add your estimated monthly salary, rent or other recurring income. Choose the income that sets your planning cycle. These are predictions: saving a schedule creates no transaction and adds no cash.',
              ),
              for (final income in s.f.income)
                Card(
                  child: ListTile(
                    title: Text(income.name),
                    subtitle: Text(
                      '${income.amountPaise == null ? 'Amount not estimated' : 'Estimated ${moneyExact(income.amountPaise!)}'} · next ${day(nextExpectedIncomeDate(income, s.today))}',
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: busy ? null : () => openIncome(context),
                icon: const Icon(Icons.payments_outlined),
                label: const Text('Add or edit expected income'),
              ),
              if (primaryIncome(s.f) == null)
                const Text(
                  'Optional. Without an included income, the app shows a labelled 30-day spending horizon.',
                ),
            ],
            if (step == 3) ...[
              const Text(
                'Add payments that SMS may not reveal, including EMIs and yearly bills. A card’s outstanding balance is already covered by its account; do not add the card bill again as a recurring bill.',
              ),
              for (final table in [
                'recurring_item',
                'emi',
                'card_emi_plan',
                'reserve_entry',
              ])
                Card(
                  child: ListTile(
                    leading: Icon(
                      setupSections.firstWhere((x) => x.table == table).icon,
                    ),
                    title: Text(
                      setupSections.firstWhere((x) => x.table == table).title,
                    ),
                    subtitle: Text('${setupRows(s, table).length} saved'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SetupListScreen(
                          setupSections.firstWhere((x) => x.table == table),
                        ),
                      ),
                    ),
                  ),
                ),
              const Text(
                'Optional if none apply. You can change these later in Set up and edit.',
              ),
            ],
            if (step == 4) ...[
              const Text(
                'Your totals depend on the accounts and commitments you include. Check them against your bank apps before relying on the spendable amount.',
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${s.f.accounts.length} accounts · ${s.f.income.length} income schedules',
                      ),
                      Text(
                        '${s.f.recurring.length} recurring bills · ${s.f.emis.length} loan EMIs · ${s.f.cardEmiPlans.length} card EMI plans',
                      ),
                      Text('${s.reviews.length} items to review'),
                      if (unadded > 0)
                        Text(
                          '$unadded account suggestions are not added. Check whether they are accounts you need.',
                        ),
                      if (primaryIncome(s.f) == null)
                        const Text(
                          'No planning income selected: using a 30-day horizon.',
                        ),
                    ],
                  ),
                ),
              ),
              OutlinedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const ReconciliationScreen(),
                  ),
                ),
                child: const Text('Compare balances with bank'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => CalculationScreen(s)),
                ),
                child: const Text('Preview the calculation'),
              ),
              if (s.reviews.isNotEmpty)
                TextButton(
                  onPressed: () => openReview(context),
                  child: const Text('Check review items'),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'I have checked the accounts and commitments I want to track.',
                ),
                value: _checked,
                onChanged: busy
                    ? null
                    : (v) => setState(() => _checked = v ?? false),
              ),
            ],
            if (m.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(m.error!),
              ),
            const SizedBox(height: 24),
            if (step > 0)
              OutlinedButton(
                onPressed: busy ? null : () => _move(step - 1),
                child: const Text('Back'),
              ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: busy || (step == 4 && !_checked)
                  ? null
                  : () => step == 4
                        ? _change(finishSetupJob(_checked))
                        : _move(step + 1),
              child: Text(
                step == 4
                    ? 'Finish setup'
                    : step == 0 && s.inbox == null
                    ? 'Continue with manual setup'
                    : step == 2 && primaryIncome(s.f) == null
                    ? 'Continue with 30-day horizon'
                    : 'Continue',
              ),
            ),
            TextButton(
              onPressed: busy ? null : () => _change(pauseSetupJob()),
              child: const Text('Finish later'),
            ),
          ],
        ),
      ),
    );
  }
}
