import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:pfm_engine/pfm_engine.dart';

import 'model.dart';
import 'platform.dart' as platform;
import 'store.dart';

Future<String> _renderCsv(Snapshot s, int? account, String? from, String? to) =>
    Isolate.run(
      () => transactionsCsv(s.f, s.d, account: account, from: from, to: to),
    );

Future<void> exportCsv(BuildContext context, {int? account}) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => CsvExportScreen(account: account)),
    );

class CsvExportScreen extends StatefulWidget {
  const CsvExportScreen({super.key, this.account});
  final int? account;
  @override
  State<CsvExportScreen> createState() => _CsvExportScreenState();
}

class _CsvExportScreenState extends State<CsvExportScreen> {
  DateTimeRange? _range;
  bool _saving = false;
  Future<void> _save(Snapshot s, String cache) async {
    setState(() => _saving = true);
    Directory? tmp;
    try {
      final account = widget.account;
      final from = _range?.start.toIso8601String().substring(0, 10);
      final to = _range?.end.toIso8601String().substring(0, 10);
      final csv = await _renderCsv(s, account, from, to);
      tmp = await Directory(cache).createTemp('csv-');
      final file = File('${tmp.path}/transactions.csv');
      await file.writeAsString(csv, flush: true);
      final saved = await platform.saveFile(
        file.path,
        'money-transactions-${s.today}.csv',
      );
      if (mounted) {
        tell(
          context,
          saved ? 'CSV saved' : 'Export cancelled or could not be saved',
        );
      }
    } catch (_) {
      if (mounted) tell(context, 'Could not export transactions. Try again.');
    } finally {
      if (tmp != null && await tmp.exists()) await tmp.delete(recursive: true);
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = Model.of(context), s = Model.of(context).snap;
    return Scaffold(
      appBar: AppBar(title: const Text('Export transactions as CSV')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  widget.account == null
                      ? 'All accounts'
                      : s.f.account(widget.account)?.name ?? 'Account',
                ),
                const Text(
                  'Each row is a movement on one account. Transfers have two rows. Earlier history is marked as not counted. Starting balances are not transactions. The CSV is unencrypted and contains your financial details, but no SMS text.',
                ),
                ListTile(
                  title: Text(
                    _range == null
                        ? 'All dates'
                        : '${_range!.start.toIso8601String().substring(0, 10)} to ${_range!.end.toIso8601String().substring(0, 10)}',
                  ),
                  trailing: const Icon(Icons.date_range),
                  onTap: _saving
                      ? null
                      : () async {
                          final picked = await showDateRangePicker(
                            context: context,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.parse(s.today),
                            initialDateRange: _range,
                          );
                          if (picked != null && mounted) {
                            setState(() => _range = picked);
                          }
                        },
                ),
                if (_range != null)
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _range = null),
                    child: const Text('Use all dates'),
                  ),
                FilledButton(
                  onPressed: _saving || m.busy
                      ? null
                      : () => _save(s, m.store.cache),
                  child: Text(_saving ? 'Saving…' : 'Save CSV'),
                ),
              ],
            ),
    );
  }
}
