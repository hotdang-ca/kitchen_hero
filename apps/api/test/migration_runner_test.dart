import 'dart:io';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

void main() {
  late Pool<void> pool;
  late MutableClock clock;

  setUpAll(() async {
    final config = ApiConfig.fromEnvironment(
      Platform.environment,
      defaultDatabase: 'kitchen_hero_test',
      defaultBucket: 'kitchen-hero-media-test',
    );
    pool = createPostgresPool(config);
  });

  tearDownAll(() async {
    await pool.close();
  });

  setUp(() async {
    clock = MutableClock(DateTime.utc(2026, 12, 6, 14, 30));
    await pool.execute(
      'DROP TABLE IF EXISTS bistro_settings, schema_migrations CASCADE',
    );
  });

  group('MigrationRunner', () {
    test('applies forward SQL migrations idempotently and tracks versions',
        () async {
      final runner = MigrationRunner(
        migrationsDirectory: Directory('migrations'),
        clock: clock.nowUtc,
      );

      final firstRun = await runner.run(pool);
      expect(
        firstRun.appliedVersions,
        equals(<String>['0001_initial_bistro_settings']),
      );
      expect(firstRun.skippedVersions, isEmpty);

      final secondRun = await runner.run(pool);
      expect(secondRun.appliedVersions, isEmpty);
      expect(
        secondRun.skippedVersions,
        equals(<String>['0001_initial_bistro_settings']),
      );

      final tracked = await runner.appliedVersions(pool);
      expect(tracked, equals(<String>['0001_initial_bistro_settings']));
    });

    test(
      'persists configured bistro name and IANA timezone with UTC timestamps',
      () async {
        final runner = MigrationRunner(
          migrationsDirectory: Directory('migrations'),
          clock: clock.nowUtc,
        );
        await runner.run(pool);

        final store = BistroSettingsStore(pool: pool, clock: clock.nowUtc);
        await store.ensureConfigured(
          bistroName: "Shelly's Indigenous Bistro",
          bistroTimezone: 'America/Winnipeg',
        );

        final stored = await store.getSettings();
        expect(stored.bistroName, "Shelly's Indigenous Bistro");
        expect(stored.bistroTimezone, 'America/Winnipeg');
        expect(stored.createdAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 30)));
        expect(stored.createdAtUtc.isUtc, isTrue);
        expect(stored.updatedAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 30)));
        expect(stored.updatedAtUtc.isUtc, isTrue);

        // Re-configuring updates settings and advances updatedAtUtc while
        // preserving createdAtUtc.
        clock.advance(const Duration(minutes: 5));
        await store.ensureConfigured(
          bistroName: "Shelly's Indigenous Bistro",
          bistroTimezone: 'America/Toronto',
        );

        final updated = await store.getSettings();
        expect(updated.bistroTimezone, 'America/Toronto');
        expect(updated.createdAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 30)));
        expect(updated.updatedAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 35)));
      },
    );

    test('rejects invalid IANA timezone names', () async {
      final runner = MigrationRunner(
        migrationsDirectory: Directory('migrations'),
        clock: clock.nowUtc,
      );
      await runner.run(pool);

      final store = BistroSettingsStore(pool: pool, clock: clock.nowUtc);
      await expectLater(
        () => store.ensureConfigured(
          bistroName: "Shelly's Indigenous Bistro",
          bistroTimezone: 'Not/A_Real_Timezone',
        ),
        throwsA(isA<InvalidTimezoneException>()),
      );
    });
  });
}
