import 'package:kitchen_hero_api/src/auth/password_hasher.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

/// Idempotently seeds canonical Roles and the initial active Admin Staff Member
/// from environment bootstrap credentials.
class AuthBootstrapService {
  AuthBootstrapService({
    required Pool<void> pool,
    required PasswordHasher passwordHasher,
    Clock? clock,
  })  : _pool = pool,
        _passwordHasher = passwordHasher,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final PasswordHasher _passwordHasher;
  final Clock _clock;

  Future<void> ensureBootstrapped({
    required String adminName,
    required String adminEmail,
    required String adminPassword,
  }) async {
    final normalizedEmail = adminEmail.trim().toLowerCase();
    final trimmedName = adminName.trim();
    if (normalizedEmail.isEmpty ||
        trimmedName.isEmpty ||
        adminPassword.isEmpty) {
      throw const FormatException(
        'Bootstrap Admin name, email, and password must all be non-empty.',
      );
    }

    final nowUtc = _clock().toUtc();

    await _pool.runTx((session) async {
      for (final role in StaffRole.values) {
        await session.execute(
          Sql.named('''
            INSERT INTO roles (name, display_name, created_at)
            VALUES (@name, @displayName, @createdAt)
            ON CONFLICT (name) DO NOTHING
          '''),
          parameters: <String, Object?>{
            'name': role.wireValue,
            'displayName': role.displayName,
            'createdAt': nowUtc,
          },
        );
      }

      final existing = await session.execute(
        Sql.named('''
          SELECT id
          FROM staff_members
          WHERE LOWER(email) = @email
          LIMIT 1
        '''),
        parameters: <String, Object?>{'email': normalizedEmail},
      );

      final String adminStaffId;
      if (existing.isEmpty) {
        final passwordHash = _passwordHasher.hash(adminPassword);
        final inserted = await session.execute(
          Sql.named('''
            INSERT INTO staff_members (
              display_name,
              email,
              password_hash,
              is_active,
              created_at,
              updated_at
            )
            VALUES (
              @displayName,
              @email,
              @passwordHash,
              TRUE,
              @createdAt,
              @updatedAt
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'displayName': trimmedName,
            'email': normalizedEmail,
            'passwordHash': passwordHash,
            'createdAt': nowUtc,
            'updatedAt': nowUtc,
          },
        );
        adminStaffId = inserted.first[0]! as String;
      } else {
        adminStaffId = existing.first[0]! as String;
      }

      await session.execute(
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
          'staffMemberId': adminStaffId,
          'roleName': StaffRole.admin.wireValue,
          'assignedAt': nowUtc,
        },
      );
    });
  }
}
