/// The backup file (FR-USR-06, D20): one passphrase-encrypted snapshot of the database.
///
/// Layout: `PFMBACK1` | header length (4 bytes, big-endian) | header JSON | AES-256-GCM
/// ciphertext | 16-byte tag. The header holds the Argon2id parameters, salt and nonce, and is
/// also the GCM associated data, so changing any byte of the file fails verification.
/// Plaintext: manifest length (4 bytes) | manifest JSON {app, schema, createdAt} | SQLite file.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:pfm_engine/pfm_engine.dart';

const appVersion = '0.1.0';
const backupExtension = 'pfmbackup';
final _magic = ascii.encode('PFMBACK1');

class BackupError implements Exception {
  const BackupError(this.message);
  final String message;
  @override
  String toString() => message;
}

const notABackup = BackupError("This file isn't a backup from this app.");
const wrongPassphrase = BackupError(
  'Wrong passphrase, or the file was changed or damaged. Nothing was replaced.',
);
const tooNew = BackupError(
  'This backup comes from a newer version of the app. Update the app, then restore.',
);

/// Argon2id cost: OWASP's minimum (19 MiB, 2 passes), about a second on a phone.
class KdfParams {
  const KdfParams({
    this.memoryKib = 19456,
    this.iterations = 2,
    this.parallelism = 1,
  });
  final int memoryKib, iterations, parallelism;
}

Future<SecretKey> _key(String passphrase, List<int> salt, KdfParams k) =>
    Argon2id(
      parallelism: k.parallelism,
      memory: k.memoryKib,
      iterations: k.iterations,
      hashLength: 32,
    ).deriveKey(secretKey: SecretKey(utf8.encode(passphrase)), nonce: salt);

Uint8List _u32(int n) => Uint8List(4)..buffer.asByteData().setUint32(0, n);

/// Encrypts [db] (a SQLite file) with its [manifest].
Future<Uint8List> seal(
  Uint8List db,
  Map<String, Object?> manifest,
  String passphrase, {
  KdfParams kdf = const KdfParams(),
}) async {
  final random = Random.secure();
  List<int> bytes(int n) => List.generate(n, (_) => random.nextInt(256));
  final salt = bytes(16), nonce = bytes(12);
  final header = utf8.encode(
    jsonEncode({
      'kdf': 'argon2id',
      'm': kdf.memoryKib,
      't': kdf.iterations,
      'p': kdf.parallelism,
      'salt': base64.encode(salt),
      'nonce': base64.encode(nonce),
    }),
  );
  final m = utf8.encode(jsonEncode(manifest));
  final plain = BytesBuilder(copy: false)
    ..add(_u32(m.length))
    ..add(m)
    ..add(db);
  final box = await AesGcm.with256bits().encrypt(
    plain.takeBytes(),
    secretKey: await _key(passphrase, salt, kdf),
    nonce: nonce,
    aad: header,
  );
  return (BytesBuilder(copy: false)
        ..add(_magic)
        ..add(_u32(header.length))
        ..add(header)
        ..add(box.cipherText)
        ..add(box.mac.bytes))
      .takeBytes();
}

/// Decrypts and verifies the whole file before anything is touched. Throws [BackupError].
Future<({Map<String, Object?> manifest, Uint8List db})> unseal(
  Uint8List file,
  String passphrase,
) async {
  if (file.length < 12 || !_same(file.sublist(0, 8), _magic)) throw notABackup;
  final view = ByteData.sublistView(file);
  final headerLength = view.getUint32(8);
  if (headerLength > 4096 || 12 + headerLength + 16 > file.length) {
    throw wrongPassphrase;
  }
  final header = file.sublist(12, 12 + headerLength);
  final Map<String, Object?> h;
  try {
    h = (jsonDecode(utf8.decode(header)) as Map).cast<String, Object?>();
  } on FormatException {
    throw wrongPassphrase;
  }
  final (m, t, p) = (h['m'], h['t'], h['p']);
  // Bounds stop a crafted file from asking for gigabytes of memory.
  if (h['kdf'] != 'argon2id' ||
      m is! int ||
      t is! int ||
      p is! int ||
      m > 262144 ||
      t > 10 ||
      p > 8) {
    throw wrongPassphrase;
  }
  final key = await _key(
    passphrase,
    base64.decode(h['salt'] as String),
    KdfParams(memoryKib: m, iterations: t, parallelism: p),
  );
  final body = file.sublist(12 + headerLength);
  final List<int> plain;
  try {
    plain = await AesGcm.with256bits().decrypt(
      SecretBox(
        body.sublist(0, body.length - 16),
        nonce: base64.decode(h['nonce'] as String),
        mac: Mac(body.sublist(body.length - 16)),
      ),
      secretKey: key,
      aad: header,
    );
  } on SecretBoxAuthenticationError {
    throw wrongPassphrase;
  }
  final bytes = plain is Uint8List ? plain : Uint8List.fromList(plain);
  final ml = ByteData.sublistView(bytes).getUint32(0);
  final manifest = (jsonDecode(utf8.decode(bytes.sublist(4, 4 + ml))) as Map)
      .cast<String, Object?>();
  return (manifest: manifest, db: bytes.sublist(4 + ml));
}

bool _same(List<int> a, List<int> b) =>
    a.length == b.length &&
    Iterable.generate(a.length).every((i) => a[i] == b[i]);

/// A consistent copy of the open database, encrypted, written to [out].
Future<void> exportBackup(
  LedgerDb db,
  String cacheDir,
  String out,
  String passphrase,
  DateTime now,
) async {
  final snapshot = File('$cacheDir/snapshot.sqlite');
  if (snapshot.existsSync()) snapshot.deleteSync();
  try {
    await db.customStatement('VACUUM INTO ?', [snapshot.path]);
    final sealed = await seal(snapshot.readAsBytesSync(), {
      'app': appVersion,
      'schema': db.schemaVersion,
      'createdAt': now.toUtc().toIso8601String(),
    }, passphrase);
    File(out).writeAsBytesSync(sealed, flush: true);
  } finally {
    if (snapshot.existsSync()) snapshot.deleteSync();
  }
}

/// Verifies [file] fully, migrates an older schema in a temporary copy, then swaps it in for
/// the database at [dbPath] in one rename. The live database must be closed. Throws
/// [BackupError] and leaves [dbPath] untouched on any failure (C31).
Future<Map<String, Object?>> restoreBackup(
  String file,
  String passphrase,
  String dbPath,
  String cacheDir,
) async {
  final (:manifest, :db) = await unseal(
    File(file).readAsBytesSync(),
    passphrase,
  );
  final current = LedgerDb(NativeDatabase.memory());
  final schema = current.schemaVersion;
  await current.close();
  if (manifest['schema'] is! int) throw notABackup;
  if ((manifest['schema'] as int) > schema) throw tooNew;
  final tmp = File('$cacheDir/restore.sqlite');
  tmp.writeAsBytesSync(db, flush: true);
  try {
    final check = LedgerDb(NativeDatabase(tmp));
    try {
      final ok = await check.customSelect('PRAGMA integrity_check').getSingle();
      if (ok.data.values.first != 'ok') throw wrongPassphrase;
      await check.select(check.account).get(); // opens it: runs any migration
    } finally {
      await check.close();
    }
    tmp.renameSync(dbPath);
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
  return manifest;
}
