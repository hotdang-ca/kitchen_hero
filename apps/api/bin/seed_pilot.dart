import 'dart:io';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';

/// Standalone idempotent pilot initializer for The Restaurant.
///
/// Runs forward PostgreSQL migrations, ensures bistro settings and the
/// environment-configured bootstrap Admin exist, and seeds starter Stations,
/// Checklist Templates, Menu Items & Pack Rules, and an initial Vehicle — with
/// zero real Staff Member passwords or PINs committed in git.
Future<void> main() async {
  final config = ApiConfig.fromEnvironment(Platform.environment);
  final pool = createPostgresPool(config.postgres);

  try {
    final result = await PilotSeedService(
      pool: pool,
      config: config,
    ).run();

    stdout
      ..writeln(
        'Pilot seed complete for "${result.bistroName}" '
        '(${result.bistroTimezone}):',
      )
      ..writeln(
        '  - Migrations applied: ${result.appliedMigrationCount}',
      )
      ..writeln(
        '  - Stations: ${result.stationsCreated} created, '
        '${result.stationsExisting} already present',
      )
      ..writeln(
        '  - Checklist Templates: ${result.templatesCreated} created, '
        '${result.templatesExisting} already present',
      )
      ..writeln(
        '  - Menu Items: ${result.menuItemsCreated} created, '
        '${result.menuItemsExisting} already present',
      )
      ..writeln(
        '  - Vehicles: ${result.vehiclesCreated} created, '
        '${result.vehiclesExisting} already present',
      );
  } finally {
    await pool.close();
  }
}
