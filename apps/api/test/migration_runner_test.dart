import 'dart:io';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

List<String> _discoverMigrationVersions(Directory migrationsDir) {
  final files = migrationsDir
      .listSync()
      .whereType<File>()
      .where((file) => file.path.endsWith('.sql'))
      .map((file) {
    final name = file.uri.pathSegments.last;
    return name.substring(0, name.length - 4);
  }).toList()
    ..sort();
  return files;
}

Future<void> _dropAllPublicTables(Pool<void> pool) async {
  final rows = await pool.execute('''
    SELECT tablename
    FROM pg_tables
    WHERE schemaname = 'public'
  ''');
  if (rows.isEmpty) return;
  final quoted = rows.map((row) => '"${row[0]! as String}"').join(', ');
  await pool.execute('DROP TABLE IF EXISTS $quoted CASCADE');
}

void main() {
  late Pool<void> pool;
  late MutableClock clock;
  late Directory migrationsDir;

  setUpAll(() async {
    final config = ApiConfig.forTests(Platform.environment);
    pool = createPostgresPool(config.postgres);
    migrationsDir = ApiDependencies.resolveDefaultMigrationsDirectory();
  });

  tearDownAll(() async {
    await pool.close();
  });

  setUp(() async {
    clock = MutableClock(DateTime.utc(2026, 12, 6, 14, 30));
    await _dropAllPublicTables(pool);
  });

  group('MigrationRunner', () {
    test('applies forward SQL migrations idempotently and tracks versions',
        () async {
      final expectedVersions = _discoverMigrationVersions(migrationsDir);
      expect(expectedVersions, isNotEmpty);

      final runner = MigrationRunner(
        migrationsDirectory: migrationsDir,
        clock: clock.nowUtc,
      );

      final firstRun = await runner.run(pool);
      expect(firstRun.appliedVersions, equals(expectedVersions));
      expect(firstRun.skippedVersions, isEmpty);

      final secondRun = await runner.run(pool);
      expect(secondRun.appliedVersions, isEmpty);
      expect(secondRun.skippedVersions, equals(expectedVersions));

      final tracked = await runner.appliedVersions(pool);
      expect(tracked, equals(expectedVersions));
    });

    test(
      'persists configured bistro name and IANA timezone with UTC timestamps',
      () async {
        final runner = MigrationRunner(
          migrationsDirectory: migrationsDir,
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
        expect(stored.defaultColdLeadMinutes, 60);
        expect(stored.defaultHotLeadMinutes, 30);
        expect(stored.createdAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 30)));
        expect(stored.createdAtUtc.isUtc, isTrue);
        expect(stored.updatedAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 30)));
        expect(stored.updatedAtUtc.isUtc, isTrue);

        // Re-configuring updates settings and advances updatedAtUtc while
        // preserving createdAtUtc and custom lead-time offsets.
        clock.advance(const Duration(minutes: 5));
        await store.ensureConfigured(
          bistroName: "Shelly's Indigenous Bistro",
          bistroTimezone: 'America/Toronto',
          defaultColdLeadMinutes: 90,
          defaultHotLeadMinutes: 45,
        );

        final updated = await store.getSettings();
        expect(updated.bistroTimezone, 'America/Toronto');
        expect(updated.defaultColdLeadMinutes, 90);
        expect(updated.defaultHotLeadMinutes, 45);
        expect(updated.createdAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 30)));
        expect(updated.updatedAtUtc, equals(DateTime.utc(2026, 12, 6, 14, 35)));

        // Re-configuring without explicit lead times preserves stored offsets.
        clock.advance(const Duration(minutes: 5));
        await store.ensureConfigured(
          bistroName: "Shelly's Indigenous Bistro",
          bistroTimezone: 'America/Winnipeg',
        );

        final preserved = await store.getSettings();
        expect(preserved.bistroTimezone, 'America/Winnipeg');
        expect(preserved.defaultColdLeadMinutes, 90);
        expect(preserved.defaultHotLeadMinutes, 45);
      },
    );

    test(
      'enforces positive Cold and Hot lead-time offset minutes in store and '
      'PostgreSQL constraints',
      () async {
        final runner = MigrationRunner(
          migrationsDirectory: migrationsDir,
          clock: clock.nowUtc,
        );
        await runner.run(pool);

        final store = BistroSettingsStore(pool: pool, clock: clock.nowUtc);
        await expectLater(
          () => store.ensureConfigured(
            bistroName: "Shelly's Indigenous Bistro",
            bistroTimezone: 'America/Winnipeg',
            defaultColdLeadMinutes: 0,
          ),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          () => store.ensureConfigured(
            bistroName: "Shelly's Indigenous Bistro",
            bistroTimezone: 'America/Winnipeg',
            defaultHotLeadMinutes: -10,
          ),
          throwsA(isA<ArgumentError>()),
        );

        await store.ensureConfigured(
          bistroName: "Shelly's Indigenous Bistro",
          bistroTimezone: 'America/Winnipeg',
        );

        await expectLater(
          () => pool.execute(
            'UPDATE bistro_settings SET default_cold_lead_minutes = 0 '
            'WHERE id = 1',
          ),
          throwsA(isA<ServerException>()),
        );
        await expectLater(
          () => pool.execute(
            'UPDATE bistro_settings SET default_hot_lead_minutes = -5 '
            'WHERE id = 1',
          ),
          throwsA(isA<ServerException>()),
        );
      },
    );

    test('rejects invalid IANA timezone names', () async {
      final runner = MigrationRunner(
        migrationsDirectory: migrationsDir,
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
          migrationsDirectory: migrationsDir,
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

    test(
      'creates stations table with view check constraint and 60s default idle '
      'timeout',
      () async {
        final runner = MigrationRunner(
          migrationsDirectory: migrationsDir,
          clock: clock.nowUtc,
        );
        await runner.run(pool);

        final inserted = await pool.execute(
          Sql.named('''
            INSERT INTO stations (name, default_view)
            VALUES (@name, @defaultView)
            RETURNING
              id,
              idle_timeout_seconds,
              pairing_code_hash,
              pairing_code_expires_at,
              device_token_hash,
              paired_at,
              revoked_at
          '''),
          parameters: const <String, Object?>{
            'name': 'Main Kitchen',
            'defaultView': 'kitchen',
          },
        );

        expect(inserted, hasLength(1));
        expect(inserted.first[1], 60);
        expect(inserted.first[2], isNull);
        expect(inserted.first[3], isNull);
        expect(inserted.first[4], isNull);
        expect(inserted.first[5], isNull);
        expect(inserted.first[6], isNull);

        await expectLater(
          () => pool.execute(
            Sql.named('''
              INSERT INTO stations (name, default_view)
              VALUES (@name, @defaultView)
            '''),
            parameters: const <String, Object?>{
              'name': 'Invalid View Station',
              'defaultView': 'driver',
            },
          ),
          throwsA(isA<ServerException>()),
        );
      },
    );

    test(
      'creates checklist tables, check constraints, and unique partial index '
      'preventing duplicate scheduled runs per bistro date',
      () async {
        final runner = MigrationRunner(
          migrationsDirectory: migrationsDir,
          clock: clock.nowUtc,
        );
        await runner.run(pool);

        final tableRows = await pool.execute('''
          SELECT tablename
          FROM pg_tables
          WHERE schemaname = 'public'
        ''');
        final tableNames = tableRows.map((r) => r[0]! as String).toSet();
        expect(
          tableNames,
          containsAll(<String>[
            'checklist_templates',
            'checklist_template_roles',
            'checklist_template_items',
            'checklist_runs',
            'checklist_run_items',
            'checklist_run_item_photos',
            'checklist_item_events',
          ]),
        );

        // Valid scheduled template succeeds with version = 1 and active true.
        final templateRows = await pool.execute(
          Sql.named('''
            INSERT INTO checklist_templates (
              title,
              schedule_type,
              open_time,
              due_time
            )
            VALUES (@title, 'daily', @openTime, @dueTime)
            RETURNING id, version, is_active
          '''),
          parameters: <String, Object?>{
            'title': 'Opening Kitchen',
            'openTime': TypedValue(Type.time, Time(7)),
            'dueTime': TypedValue(Type.time, Time(9)),
          },
        );
        expect(templateRows, hasLength(1));
        final templateId = templateRows.first[0]! as String;
        expect(templateRows.first[1], 1);
        expect(templateRows.first[2], isTrue);

        // Reversed open_time >= due_time violates schedule CHECK constraint.
        await expectLater(
          () => pool.execute(
            Sql.named('''
              INSERT INTO checklist_templates (
                title,
                schedule_type,
                open_time,
                due_time
              )
              VALUES ('Bad Schedule', 'daily', @openTime, @dueTime)
            '''),
            parameters: <String, Object?>{
              'openTime': TypedValue(Type.time, Time(10)),
              'dueTime': TypedValue(Type.time, Time(9)),
            },
          ),
          throwsA(isA<ServerException>()),
        );

        // Checkbox item with measurement_unit violates item CHECK constraint.
        await expectLater(
          () => pool.execute(
            Sql.named('''
              INSERT INTO checklist_template_items (
                template_id,
                sort_order,
                label,
                item_type,
                measurement_unit
              )
              VALUES (@templateId, 0, 'Bad Checkbox', 'checkbox', '°C')
            '''),
            parameters: <String, Object?>{'templateId': templateId},
          ),
          throwsA(isA<ServerException>()),
        );

        // Measurement item with min_value > max_value violates CHECK.
        await expectLater(
          () => pool.execute(
            Sql.named('''
              INSERT INTO checklist_template_items (
                template_id,
                sort_order,
                label,
                item_type,
                measurement_unit,
                min_value,
                max_value
              )
              VALUES (@templateId, 0, 'Bad Range', 'measurement', '°C', 10, 4)
            '''),
            parameters: <String, Object?>{'templateId': templateId},
          ),
          throwsA(isA<ServerException>()),
        );

        // Scheduled run succeeds once per (template_id, scheduled_date).
        final scheduledDate = DateTime.utc(2026, 12, 9);
        final dueAt = DateTime.utc(2026, 12, 9, 15);
        await pool.execute(
          Sql.named('''
            INSERT INTO checklist_runs (
              template_id,
              template_version,
              title,
              assigned_roles,
              run_type,
              scheduled_date,
              due_at
            )
            VALUES (
              @templateId,
              1,
              'Opening Kitchen',
              @roles,
              'scheduled',
              @scheduledDate,
              @dueAt
            )
          '''),
          parameters: <String, Object?>{
            'templateId': templateId,
            'roles': TypedValue(Type.textArray, <String>['cook']),
            'scheduledDate': TypedValue(Type.date, scheduledDate),
            'dueAt': dueAt,
          },
        );

        // Second scheduled run for same (template_id, scheduled_date) fails
        // the unique partial index.
        await expectLater(
          () => pool.execute(
            Sql.named('''
              INSERT INTO checklist_runs (
                template_id,
                template_version,
                title,
                assigned_roles,
                run_type,
                scheduled_date,
                due_at
              )
              VALUES (
                @templateId,
                1,
                'Opening Kitchen',
                @roles,
                'scheduled',
                @scheduledDate,
                @dueAt
              )
            '''),
            parameters: <String, Object?>{
              'templateId': templateId,
              'roles': TypedValue(Type.textArray, <String>['cook']),
              'scheduledDate': TypedValue(Type.date, scheduledDate),
              'dueAt': dueAt,
            },
          ),
          throwsA(isA<UniqueViolationException>()),
        );

        // Multiple ad_hoc runs for the same template and date are allowed.
        for (var i = 0; i < 2; i++) {
          await pool.execute(
            Sql.named('''
              INSERT INTO checklist_runs (
                template_id,
                template_version,
                title,
                assigned_roles,
                run_type,
                scheduled_date
              )
              VALUES (
                @templateId,
                1,
                'Opening Kitchen',
                @roles,
                'ad_hoc',
                @scheduledDate
              )
            '''),
            parameters: <String, Object?>{
              'templateId': templateId,
              'roles': TypedValue(Type.textArray, <String>['cook']),
              'scheduledDate': TypedValue(Type.date, scheduledDate),
            },
          );
        }
      },
    );
  });
}
