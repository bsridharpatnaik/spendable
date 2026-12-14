import 'package:drift_dev/api/migrations_native.dart';
import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'generated/schema.dart';

// After a schema change: bump schemaVersion, run `dart run drift_dev make-migrations`,
// and it generates step-by-step upgrade tests next to this file.
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('every saved schema version migrates to the current schema', () async {
    for (final version in GeneratedHelper.versions) {
      final schema = await verifier.schemaAt(version);
      final db = LedgerDb(schema.newConnection());
      await verifier.migrateAndValidate(db, db.schemaVersion);
      await db.close();
    }
  });
}
