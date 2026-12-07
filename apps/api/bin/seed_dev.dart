import 'dart:io';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

class _DevStaffSeed {
  const _DevStaffSeed({
    required this.displayName,
    required this.roles,
    this.email,
    this.password,
    this.pin,
  });

  final String displayName;
  final List<StaffRole> roles;
  final String? email;
  final String? password;
  final String? pin;
}

const List<_DevStaffSeed> _devStaffSeeds = <_DevStaffSeed>[
  _DevStaffSeed(
    displayName: 'Sam Cook',
    email: 'sam@shellysbistro.local',
    pin: '4829',
    roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
  ),
  _DevStaffSeed(
    displayName: 'Maya Prep',
    pin: '1357',
    roles: <StaffRole>[StaffRole.cook],
  ),
  _DevStaffSeed(
    displayName: 'Jordan Manager',
    email: 'manager@shellysbistro.local',
    password: 'manager-dev-password',
    pin: '2468',
    roles: <StaffRole>[StaffRole.manager],
  ),
  _DevStaffSeed(
    displayName: 'Devon Driver',
    email: 'driver@shellysbistro.local',
    password: 'driver-dev-password',
    roles: <StaffRole>[StaffRole.driver],
  ),
];

/// Opt-in local development CLI that idempotently seeds sample Staff Members
/// (with known dev PINs and passwords) for manual review of Station and
/// individual auth flows. Never run automatically in production or tests.
Future<void> main() async {
  final config = ApiConfig.fromEnvironment(Platform.environment);
  final pool = createPostgresPool(config.postgres);
  final hasher = PasswordHasher(cost: config.auth.bcryptCost);
  final nowUtc = DateTime.now().toUtc();

  try {
    final runner = MigrationRunner(
      migrationsDirectory: ApiDependencies.resolveDefaultMigrationsDirectory(),
    );
    await runner.run(pool);
    await BistroSettingsStore(pool: pool).ensureConfigured(
      bistroName: config.bistroName,
      bistroTimezone: config.bistroTimezone,
    );
    await AuthBootstrapService(
      pool: pool,
      passwordHasher: hasher,
    ).ensureBootstrapped(
      adminName: config.auth.bootstrapAdminName,
      adminEmail: config.auth.bootstrapAdminEmail,
      adminPassword: config.auth.bootstrapAdminPassword,
    );

    var createdCount = 0;
    var existingCount = 0;

    for (final seed in _devStaffSeeds) {
      final existing = seed.email != null
          ? await pool.execute(
              Sql.named('''
                SELECT id
                FROM staff_members
                WHERE LOWER(email) = @email
                LIMIT 1
              '''),
              parameters: <String, Object?>{
                'email': seed.email!.toLowerCase(),
              },
            )
          : await pool.execute(
              Sql.named('''
                SELECT id
                FROM staff_members
                WHERE LOWER(display_name) = @displayName
                LIMIT 1
              '''),
              parameters: <String, Object?>{
                'displayName': seed.displayName.toLowerCase(),
              },
            );

      final String staffId;
      if (existing.isNotEmpty) {
        staffId = existing.first[0]! as String;
        existingCount += 1;
      } else {
        final inserted = await pool.execute(
          Sql.named('''
            INSERT INTO staff_members (
              display_name,
              email,
              password_hash,
              pin_hash,
              is_active,
              created_at,
              updated_at
            )
            VALUES (
              @displayName,
              @email,
              @passwordHash,
              @pinHash,
              TRUE,
              @createdAt,
              @updatedAt
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'displayName': seed.displayName,
            'email': seed.email?.toLowerCase(),
            'passwordHash':
                seed.password == null ? null : hasher.hash(seed.password!),
            'pinHash': seed.pin == null ? null : hasher.hash(seed.pin!),
            'createdAt': nowUtc,
            'updatedAt': nowUtc,
          },
        );
        staffId = inserted.first[0]! as String;
        createdCount += 1;
      }

      for (final role in seed.roles) {
        await pool.execute(
          Sql.named('''
            INSERT INTO staff_member_roles (
              staff_member_id,
              role_name,
              assigned_at
            )
            VALUES (@staffMemberId, @roleName, @assignedAt)
            ON CONFLICT (staff_member_id, role_name) DO NOTHING
          '''),
          parameters: <String, Object?>{
            'staffMemberId': staffId,
            'roleName': role.wireValue,
            'assignedAt': nowUtc,
          },
        );
      }
    }

    stdout.writeln(
      'Dev seed complete: $createdCount created, $existingCount already '
      'present.',
    );
    for (final seed in _devStaffSeeds) {
      final creds = <String>[
        if (seed.email != null) 'email=${seed.email}',
        if (seed.password != null) 'password=${seed.password}',
        if (seed.pin != null) 'pin=${seed.pin}',
      ].join(', ');
      final roles = seed.roles.map((r) => r.displayName).join('/');
      stdout.writeln('  - ${seed.displayName} ($roles): $creds');
    }
  } finally {
    await pool.close();
  }
}
