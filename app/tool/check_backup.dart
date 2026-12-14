/// Checks a backup file on the computer before you rely on it, e.g. before an uninstall:
/// asks for the passphrase (not shown), verifies the whole file and prints counts only.
///
///   dart run tool/check_backup.dart ~/pfm-private/backups/money-2026-10-16.pfmbackup
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:pfm_app/backup.dart';
import 'package:pfm_engine/pfm_engine.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: dart run tool/check_backup.dart FILE.$backupExtension');
    exit(64);
  }
  stdout.write('Backup passphrase: ');
  if (stdin.hasTerminal) stdin.echoMode = false;
  final pass = stdin.readLineSync() ?? '';
  if (stdin.hasTerminal) stdin.echoMode = true;
  stdout.writeln();
  try {
    final (:manifest, :db) = await unseal(File(args[0]).readAsBytesSync(), pass);
    final tmp = Directory.systemTemp.createTempSync('pfm-check');
    try {
      final ledger = LedgerDb(NativeDatabase(File('${tmp.path}/check.sqlite')..writeAsBytesSync(db)));
      final accounts = (await ledger.select(ledger.account).get()).length;
      final sms = (await ledger.select(ledger.sms).get()).length;
      await ledger.close();
      stdout.writeln(
        'Backup OK: made ${manifest['createdAt']}, schema ${manifest['schema']}, '
        '$accounts accounts, $sms stored bank SMS.',
      );
    } finally {
      tmp.deleteSync(recursive: true);
    }
  } on BackupError catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  }
}
