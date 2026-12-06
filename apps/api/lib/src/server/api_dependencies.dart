import 'dart:io';

import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/config/api_config.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
import 'package:kitchen_hero_api/src/database/migration_runner.dart';
import 'package:kitchen_hero_api/src/health/health_service.dart';
import 'package:kitchen_hero_api/src/storage/object_storage_client.dart';
import 'package:postgres/postgres.dart';

class ApiDependencies {
  ApiDependencies._({
    required this.config,
    required this.clock,
    required this.pool,
    required this.migrationRunner,
    required this.bistroSettingsStore,
    required this.objectStorage,
    required this.healthService,
  });

  final ApiConfig config;
  final Clock clock;
  final Pool<void> pool;
  final MigrationRunner migrationRunner;
  final BistroSettingsStore bistroSettingsStore;
  final ObjectStorageClient objectStorage;
  final HealthService healthService;

  static Future<ApiDependencies> bootstrap(
    ApiConfig config, {
    Clock? clock,
    Directory? migrationsDirectory,
    bool skipDatabaseBootstrap = false,
  }) async {
    final resolvedClock = clock ?? systemClock;
    final pool = createPostgresPool(config);
    final resolvedMigrationsDir =
        migrationsDirectory ?? resolveDefaultMigrationsDirectory();
    final migrationRunner = MigrationRunner(
      migrationsDirectory: resolvedMigrationsDir,
      clock: resolvedClock,
    );
    final bistroSettingsStore = BistroSettingsStore(
      pool: pool,
      clock: resolvedClock,
    );
    final objectStorage = ObjectStorageClient(
      endpoint: config.minioEndpoint,
      accessKey: config.minioAccessKey,
      secretKey: config.minioSecretKey,
      bucket: config.minioBucket,
      region: config.minioRegion,
    );
    final healthService = HealthService(
      pool: pool,
      bistroSettingsStore: bistroSettingsStore,
      objectStorage: objectStorage,
      clock: resolvedClock,
    );

    if (!skipDatabaseBootstrap) {
      await migrationRunner.run(pool);
      await bistroSettingsStore.ensureConfigured(
        bistroName: config.bistroName,
        bistroTimezone: config.bistroTimezone,
      );
    }

    return ApiDependencies._(
      config: config,
      clock: resolvedClock,
      pool: pool,
      migrationRunner: migrationRunner,
      bistroSettingsStore: bistroSettingsStore,
      objectStorage: objectStorage,
      healthService: healthService,
    );
  }

  static Directory resolveDefaultMigrationsDirectory() {
    final candidates = <Directory>[
      Directory('migrations'),
      Directory('apps/api/migrations'),
      Directory('/app/migrations'),
    ];
    for (final candidate in candidates) {
      if (candidate.existsSync()) {
        return candidate;
      }
    }
    return Directory('migrations');
  }

  Future<void> dispose() async {
    objectStorage.close();
    await pool.close();
  }
}
