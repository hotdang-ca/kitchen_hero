import 'dart:io';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

void main() {
  late Pool<void> pool;
  late MutableClock clock;

  setUpAll(() async {
    final config = ApiConfig.forTests(Platform.environment);
    pool = createPostgresPool(config.postgres);
  });

  tearDownAll(() async {
    await pool.close();
  });

  setUp(() async {
    clock = MutableClock(DateTime.utc(2026, 12, 6, 14, 30));
    await pool.execute(
      'DROP TABLE IF EXISTS refresh_tokens, staff_member_roles, '
      'staff_members, roles, bistro_settings, schema_migrations CASCADE',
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
        equals(<String>[
          '0001_initial_bistro_settings',
          '0002_individual_auth_and_roles',
        ]),
      );
      expect(firstRun.skippedVersions, isEmpty);

      final secondRun = await runner.run(pool);
      expect(secondRun.appliedVersions, isEmpty);
      expect(
        secondRun.skippedVersions,
        equals(<String>[
          '0001_initial_bistro_settings',
          '0002_individual_auth_and_roles',
        ]),
      );

      final tracked = await runner.appliedVersions(pool);
      expect(
        tracked,
        equals(<String>[
          '0001_initial_bistro_settings',
          '0002_individual_auth_and_roles',
        ]),
      );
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

    test(
      'idempotently seeds the five canonical roles and initial active Admin '
      'Staff Member with salted bcrypt password hash',
      () async {
        final runner = MigrationRunner(
          migrationsDirectory: Directory('migrations'),
          clock: clock.nowUtc,
        );
        await runner.run(pool);

        const passwordHasher = PasswordHasher(cost: 4);
        final bootstrap = AuthBootstrapService(
          pool: pool,
          passwordHasher: passwordHasher,
          clock: clock.nowUtc,
        );

        await bootstrap.ensureBootstrapped(
          adminName: 'Shelly Admin',
          adminEmail: 'Admin@ShellysBistro.local',
          adminPassword: 'initial-bootstrap-password',
        );

        final firstStaffRows = await pool.execute(
          Sql.named(
            'SELECT id, display_name, email, password_hash, is_active '
            'FROM staff_members WHERE LOWER(email) = @email',
          ),
          parameters: <String, Object?>{'email': 'admin@shellysbistro.local'},
        );
        expect(firstStaffRows, hasLength(1));
        final adminId = firstStaffRows.first[0]! as String;
        final initialPasswordHash = firstStaffRows.first[3]! as String;
        expect(firstStaffRows.first[1], 'Shelly Admin');
        expect(firstStaffRows.first[2], 'admin@shellysbistro.local');
        expect(firstStaffRows.first[4], isTrue);
        expect(initialPasswordHash, isNot('initial-bootstrap-password'));
        expect(initialPasswordHash, startsWith(r'$2'));
        expect(
          passwordHasher.verify(
            'initial-bootstrap-password',
            initialPasswordHash,
          ),
          isTrue,
        );

        final roleRows = await pool.execute(
          'SELECT name, display_name FROM roles ORDER BY name',
        );
        expect(
          roleRows.map((row) => row[0]! as String).toSet(),
          equals(StaffRole.values.map((role) => role.wireValue).toSet()),
        );

        final assignedRoleRows = await pool.execute(
          Sql.named(
            'SELECT role_name FROM staff_member_roles '
            'WHERE staff_member_id = @id',
          ),
          parameters: <String, Object?>{'id': adminId},
        );
        expect(
          assignedRoleRows.map((row) => row[0]! as String).toList(),
          equals(<String>[StaffRole.admin.wireValue]),
        );

        // Re-running bootstrap is idempotent and preserves the existing Admin
        // Staff Member record and password hash.
        await bootstrap.ensureBootstrapped(
          adminName: 'Different Name',
          adminEmail: 'admin@shellysbistro.local',
          adminPassword: 'different-password',
        );

        final secondStaffRows = await pool.execute(
          'SELECT id, password_hash FROM staff_members',
        );
        expect(secondStaffRows, hasLength(1));
        expect(secondStaffRows.first[0], adminId);
        expect(secondStaffRows.first[1], initialPasswordHash);
      },
    );
  });
}
