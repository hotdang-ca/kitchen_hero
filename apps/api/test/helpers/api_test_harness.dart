import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:http/http.dart' as http;
import 'package:kitchen_hero_api/kitchen_hero_api.dart';

/// Seam 1 canonical backend integration harness:
/// Boots the real Dart Frog HTTP server wired to real migrated PostgreSQL and
/// real MinIO, with an injectable clock and clean per-test state reset.
class ApiTestHarness {
  ApiTestHarness._({
    required this.server,
    required this.clock,
    required this.dependencies,
    required this.httpClient,
    required this.skipDatabaseBootstrap,
    required this.skipBucketReset,
  });

  final HttpServer server;
  final MutableClock clock;
  final ApiDependencies dependencies;
  final http.Client httpClient;
  final bool skipDatabaseBootstrap;
  final bool skipBucketReset;

  Uri get baseUrl => Uri(
        scheme: 'http',
        host: server.address.address,
        port: server.port,
      );

  Uri uri(String path) => baseUrl.resolve(path);

  static Future<ApiTestHarness> start({
    ApiConfig Function(ApiConfig defaultConfig)? configOverride,
    DateTime? initialTimeUtc,
    bool skipDatabaseBootstrap = false,
    bool skipBucketReset = false,
  }) async {
    final baseConfig = ApiConfig.fromEnvironment(
      Platform.environment,
      defaultDatabase: 'kitchen_hero_test',
      defaultBucket: 'kitchen-hero-media-test',
    );
    final config =
        configOverride != null ? configOverride(baseConfig) : baseConfig;
    final clock = MutableClock(
      initialTimeUtc ?? DateTime.utc(2026, 12, 6, 12),
    );

    final dependencies = await ApiDependencies.bootstrap(
      config,
      clock: clock.nowUtc,
      skipDatabaseBootstrap: skipDatabaseBootstrap,
    );

    final server = await serve(
      createApiHandler(dependencies),
      InternetAddress.loopbackIPv4,
      0,
    );

    return ApiTestHarness._(
      server: server,
      clock: clock,
      dependencies: dependencies,
      httpClient: http.Client(),
      skipDatabaseBootstrap: skipDatabaseBootstrap,
      skipBucketReset: skipBucketReset,
    );
  }

  /// Resets mutable database rows (preserving schema migrations) and clears
  /// objects from the MinIO test bucket between tests.
  Future<void> resetState() async {
    if (!skipDatabaseBootstrap) {
      final tableRows = await dependencies.pool.execute('''
        SELECT tablename
        FROM pg_tables
        WHERE schemaname = 'public'
          AND tablename <> 'schema_migrations'
      ''');

      if (tableRows.isNotEmpty) {
        final quotedTables =
            tableRows.map((row) => '"${row[0]! as String}"').join(', ');
        await dependencies.pool.execute(
          'TRUNCATE TABLE $quotedTables RESTART IDENTITY CASCADE',
        );
      }

      await dependencies.bistroSettingsStore.ensureConfigured(
        bistroName: dependencies.config.bistroName,
        bistroTimezone: dependencies.config.bistroTimezone,
      );
    }

    if (!skipBucketReset) {
      await dependencies.objectStorage.clearBucket();
    }
  }

  Future<void> dispose() async {
    httpClient.close();
    await server.close(force: true);
    await dependencies.dispose();
  }
}
