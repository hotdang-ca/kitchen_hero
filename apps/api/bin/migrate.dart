import 'dart:io';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';

/// Standalone CLI runner that applies pending forward PostgreSQL migrations
/// idempotently and persists configured bistro settings.
Future<void> main() async {
  final config = ApiConfig.fromEnvironment(Platform.environment);
  final pool = createPostgresPool(config.postgres);

  try {
    final runner = MigrationRunner(
      migrationsDirectory: ApiDependencies.resolveDefaultMigrationsDirectory(),
    );
    final result = await runner.run(pool);
    final settings = await BistroSettingsStore(pool: pool).ensureConfigured(
      bistroName: config.bistroName,
      bistroTimezone: config.bistroTimezone,
    );

    stdout.writeln(
      'Migrations complete: ${result.appliedVersions.length} applied, '
      '${result.skippedVersions.length} already applied. '
      'Bistro settings configured for "${settings.bistroName}" '
      '(${settings.bistroTimezone}).',
    );
  } finally {
    await pool.close();
  }
}
