import 'dart:io';

import 'package:kitchen_hero_api/src/clock.dart';
import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart';

@immutable
class MigrationResult {
  const MigrationResult({
    required this.appliedVersions,
    required this.skippedVersions,
  });

  final List<String> appliedVersions;
  final List<String> skippedVersions;
}

class MigrationRunner {
  MigrationRunner({
    required this.migrationsDirectory,
    Clock? clock,
  }) : _clock = clock ?? systemClock;

  static const int _advisoryLockId = 842091731;

  final Directory migrationsDirectory;
  final Clock _clock;

  Future<MigrationResult> run(Pool<void> pool) async {
    final migrationFiles = _loadMigrationFiles();

    return pool.runTx((session) async {
      await session.execute(
        Sql.named('SELECT pg_advisory_xact_lock(@lockId)'),
        parameters: <String, Object?>{'lockId': _advisoryLockId},
      );

      await session.execute('''
        CREATE TABLE IF NOT EXISTS schema_migrations (
          version TEXT PRIMARY KEY,
          applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
        )
      ''');

      final existingRows = await session.execute(
        'SELECT version FROM schema_migrations ORDER BY version ASC',
      );
      final existingVersions =
          existingRows.map((row) => row[0]! as String).toSet();

      final applied = <String>[];
      final skipped = <String>[];

      for (final file in migrationFiles) {
        final version = _versionFromFile(file);
        if (existingVersions.contains(version)) {
          skipped.add(version);
          continue;
        }

        final sqlContent = await file.readAsString();
        final statements = _splitSqlStatements(sqlContent);
        for (final statement in statements) {
          await session.execute(statement);
        }

        await session.execute(
          Sql.named(
            'INSERT INTO schema_migrations (version, applied_at) '
            'VALUES (@version, @appliedAt)',
          ),
          parameters: <String, Object?>{
            'version': version,
            'appliedAt': _clock(),
          },
        );
        applied.add(version);
      }

      return MigrationResult(
        appliedVersions: applied,
        skippedVersions: skipped,
      );
    });
  }

  Future<List<String>> appliedVersions(Pool<void> pool) async {
    final rows = await pool.execute(
      'SELECT version FROM schema_migrations ORDER BY version ASC',
    );
    return rows.map((row) => row[0]! as String).toList(growable: false);
  }

  List<File> _loadMigrationFiles() {
    if (!migrationsDirectory.existsSync()) {
      throw StateError(
        'Migrations directory does not exist: ${migrationsDirectory.path}',
      );
    }

    final files = migrationsDirectory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.sql'))
        .toList()
      ..sort((a, b) => _versionFromFile(a).compareTo(_versionFromFile(b)));

    return files;
  }

  String _versionFromFile(File file) {
    final filename = file.uri.pathSegments.last;
    return filename.substring(0, filename.length - '.sql'.length);
  }

  List<String> _splitSqlStatements(String sql) {
    return sql
        .split(';')
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
  }
}
