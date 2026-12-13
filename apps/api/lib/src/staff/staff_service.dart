import 'package:kitchen_hero_api/src/auth/password_hasher.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/staff/staff_exceptions.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Callback invoked when a Staff Member's individual sessions are forcefully
/// revoked (password reset, Role change, or account deactivation).
typedef StaffSessionRevokedCallback = Future<void> Function(
  String staffMemberId, {
  String code,
  String reason,
});

/// Manages Staff Member administration: listing, creation, profile & Role
/// updates, direct PIN and password resets, and deactivation/reactivation
/// with immediate session revocation and self/last-Admin safety guards.
class StaffService {
  StaffService({
    required Pool<void> pool,
    required PasswordHasher passwordHasher,
    StaffSessionRevokedCallback? onStaffSessionRevoked,
    Clock? clock,
  })  : _pool = pool,
        _passwordHasher = passwordHasher,
        _onStaffSessionRevoked = onStaffSessionRevoked,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final PasswordHasher _passwordHasher;
  final StaffSessionRevokedCallback? _onStaffSessionRevoked;
  final Clock _clock;

  /// Lists all active and deactivated Staff Members in deterministic order
  /// (active first, then case-insensitive display name, then ID).
  Future<List<StaffMemberSummary>> listStaffMembers() async {
    final rows = await _pool.execute('''
      SELECT
        s.id,
        s.display_name,
        s.email,
        s.is_active,
        s.password_hash IS NOT NULL AS has_password,
        s.pin_hash IS NOT NULL AS has_pin,
        s.created_at,
        s.updated_at,
        r.role_name
      FROM staff_members s
      LEFT JOIN staff_member_roles r ON r.staff_member_id = s.id
      ORDER BY s.is_active DESC, LOWER(s.display_name) ASC, s.id ASC
    ''');

    final builders = <String, _StaffRowAccumulator>{};
    for (final row in rows) {
      final id = row[0]! as String;
      final acc = builders.putIfAbsent(
        id,
        () => _StaffRowAccumulator(
          id: id,
          displayName: row[1]! as String,
          email: row[2] as String?,
          isActive: row[3]! as bool,
          hasPassword: row[4]! as bool,
          hasPin: row[5]! as bool,
          createdAtUtc: (row[6]! as DateTime).toUtc(),
          updatedAtUtc: (row[7]! as DateTime).toUtc(),
        ),
      );
      final rawRole = row[8] as String?;
      if (rawRole != null) {
        final parsed = StaffRole.tryFromWireValue(rawRole);
        if (parsed != null) {
          acc.roles.add(parsed);
        }
      }
    }

    return builders.values
        .map((acc) => acc.toSummary())
        .toList(growable: false);
  }

  /// Creates a new active Staff Member with validated Roles and credentials.
  Future<StaffMemberSummary> createStaffMember(
    CreateStaffMemberRequest request,
  ) async {
    final displayName = request.displayName.trim();
    if (displayName.isEmpty) {
      throw StaffException.validation('Display name is required.');
    }

    final canonicalRoles = _canonicalizeRoles(request.roles);
    if (canonicalRoles.isEmpty) {
      throw StaffException.validation('At least one Role is required.');
    }

    final normalizedEmail = _normalizeOptionalEmail(request.email);
    if (normalizedEmail != null && !isValidStaffEmail(normalizedEmail)) {
      throw StaffException.validation('Email address is not valid.');
    }

    final normalizedPassword = _normalizeOptionalPassword(request.password);
    if (normalizedPassword != null &&
        normalizedPassword.length < minStaffPasswordLength) {
      throw StaffException.validation(
        'Password must be at least $minStaffPasswordLength characters.',
      );
    }

    final normalizedPin = _normalizeOptionalPin(request.pin);
    if (normalizedPin != null && !isValidStaffPin(normalizedPin)) {
      throw StaffException.validation('PIN must be exactly 4 digits.');
    }

    if (rolesRequireEmailPassword(canonicalRoles)) {
      if (normalizedEmail == null || normalizedPassword == null) {
        throw StaffException.validation(
          'Admin, Manager, and Driver Staff Members require both an email '
          'address and a password.',
        );
      }
    } else if (normalizedPin == null &&
        (normalizedEmail == null || normalizedPassword == null)) {
      throw StaffException.validation(
        'Cook and Packager Staff Members require either a 4-digit PIN or an '
        'email and password.',
      );
    }

    final passwordHash = normalizedPassword == null
        ? null
        : _passwordHasher.hash(normalizedPassword);
    final pinHash =
        normalizedPin == null ? null : _passwordHasher.hash(normalizedPin);
    final nowUtc = _clock().toUtc();

    try {
      return await _pool.runTx<StaffMemberSummary>((session) async {
        if (normalizedEmail != null) {
          final conflict = await session.execute(
            Sql.named('''
              SELECT id
              FROM staff_members
              WHERE LOWER(email) = @email
              LIMIT 1
            '''),
            parameters: <String, Object?>{'email': normalizedEmail},
          );
          if (conflict.isNotEmpty) {
            throw StaffException.emailAlreadyInUse();
          }
        }

        final inserted = await session.execute(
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
            'displayName': displayName,
            'email': normalizedEmail,
            'passwordHash': passwordHash,
            'pinHash': pinHash,
            'createdAt': nowUtc,
            'updatedAt': nowUtc,
          },
        );
        final staffId = inserted.first[0]! as String;

        for (final role in canonicalRoles) {
          await session.execute(
            Sql.named('''
              INSERT INTO staff_member_roles (
                staff_member_id,
                role_name,
                assigned_at
              )
              VALUES (@staffMemberId, @roleName, @assignedAt)
            '''),
            parameters: <String, Object?>{
              'staffMemberId': staffId,
              'roleName': role.wireValue,
              'assignedAt': nowUtc,
            },
          );
        }

        return StaffMemberSummary(
          id: staffId,
          displayName: displayName,
          email: normalizedEmail,
          roles: canonicalRoles,
          isActive: true,
          hasPassword: passwordHash != null,
          hasPin: pinHash != null,
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        );
      });
    } on ServerException catch (error) {
      if (error.code == '23505') {
        throw StaffException.emailAlreadyInUse();
      }
      rethrow;
    }
  }

  /// Updates a Staff Member's display name, optional email, and assigned Roles.
  ///
  /// Rejects removing the `Admin` Role from the last active `Admin` with
  /// `last_admin_required`, rejects duplicate case-insensitive emails with
  /// `email_already_in_use`, and immediately revokes active refresh tokens and
  /// drops live individual WebSocket connections whenever Roles change.
  Future<StaffMemberSummary> updateStaffMember({
    required String staffMemberId,
    required UpdateStaffMemberRequest request,
  }) async {
    final normalizedId = _requireStaffUuid(staffMemberId);
    final displayName = request.displayName.trim();
    if (displayName.isEmpty) {
      throw StaffException.validation('Display name is required.');
    }

    final canonicalRoles = _canonicalizeRoles(request.roles);
    if (canonicalRoles.isEmpty) {
      throw StaffException.validation('At least one Role is required.');
    }

    final normalizedEmail = _normalizeOptionalEmail(request.email);
    if (normalizedEmail != null && !isValidStaffEmail(normalizedEmail)) {
      throw StaffException.validation('Email address is not valid.');
    }

    final nowUtc = _clock().toUtc();

    final ({StaffMemberSummary summary, bool rolesChanged}) result;
    try {
      result = await _pool
          .runTx<({StaffMemberSummary summary, bool rolesChanged})>(
              (session) async {
        final existingRows = await session.execute(
          Sql.named('''
            SELECT
              id,
              is_active,
              password_hash IS NOT NULL AS has_password,
              pin_hash IS NOT NULL AS has_pin,
              created_at
            FROM staff_members
            WHERE id = @id
            LIMIT 1
            FOR UPDATE
          '''),
          parameters: <String, Object?>{'id': normalizedId},
        );
        if (existingRows.isEmpty) {
          throw StaffException.notFound();
        }

        final existing = existingRows.first;
        final isActive = existing[1]! as bool;
        final hasPassword = existing[2]! as bool;
        final hasPin = existing[3]! as bool;
        final createdAtUtc = (existing[4]! as DateTime).toUtc();

        if (rolesRequireEmailPassword(canonicalRoles)) {
          if (normalizedEmail == null) {
            throw StaffException.validation(
              'Admin, Manager, and Driver Staff Members require an email '
              'address.',
            );
          }
          if (!hasPassword) {
            throw StaffException.validation(
              'Set a password for this Staff Member before assigning Admin, '
              'Manager, or Driver Roles.',
            );
          }
        } else if (!hasPin && (normalizedEmail == null || !hasPassword)) {
          throw StaffException.validation(
            'Staff Member must have either a configured PIN or an email '
            'address and password.',
          );
        }

        if (normalizedEmail != null) {
          final conflict = await session.execute(
            Sql.named('''
              SELECT id
              FROM staff_members
              WHERE LOWER(email) = @email
                AND id <> @id
              LIMIT 1
            '''),
            parameters: <String, Object?>{
              'email': normalizedEmail,
              'id': normalizedId,
            },
          );
          if (conflict.isNotEmpty) {
            throw StaffException.emailAlreadyInUse();
          }
        }

        final currentRoles = await _loadRoles(session, normalizedId);
        final removingAdminFromActive = isActive &&
            currentRoles.contains(StaffRole.admin) &&
            !canonicalRoles.contains(StaffRole.admin);
        if (removingAdminFromActive) {
          final activeAdminCount = await _lockAndCountActiveAdmins(session);
          if (activeAdminCount <= 1) {
            throw StaffException.lastAdminRequired();
          }
        }

        final rolesChanged = !_roleListsEqual(currentRoles, canonicalRoles);

        await session.execute(
          Sql.named('''
            UPDATE staff_members
            SET display_name = @displayName,
                email = @email,
                updated_at = @updatedAt
            WHERE id = @id
          '''),
          parameters: <String, Object?>{
            'displayName': displayName,
            'email': normalizedEmail,
            'updatedAt': nowUtc,
            'id': normalizedId,
          },
        );

        if (rolesChanged) {
          await session.execute(
            Sql.named('''
              DELETE FROM staff_member_roles
              WHERE staff_member_id = @staffMemberId
            '''),
            parameters: <String, Object?>{'staffMemberId': normalizedId},
          );
          for (final role in canonicalRoles) {
            await session.execute(
              Sql.named('''
                INSERT INTO staff_member_roles (
                  staff_member_id,
                  role_name,
                  assigned_at
                )
                VALUES (@staffMemberId, @roleName, @assignedAt)
              '''),
              parameters: <String, Object?>{
                'staffMemberId': normalizedId,
                'roleName': role.wireValue,
                'assignedAt': nowUtc,
              },
            );
          }
          await _revokeAllRefreshTokens(
            session,
            staffMemberId: normalizedId,
            nowUtc: nowUtc,
          );
        }

        return (
          summary: StaffMemberSummary(
            id: normalizedId,
            displayName: displayName,
            email: normalizedEmail,
            roles: canonicalRoles,
            isActive: isActive,
            hasPassword: hasPassword,
            hasPin: hasPin,
            createdAtUtc: createdAtUtc,
            updatedAtUtc: nowUtc,
          ),
          rolesChanged: rolesChanged,
        );
      });
    } on ServerException catch (error) {
      if (error.code == '23505') {
        throw StaffException.emailAlreadyInUse();
      }
      rethrow;
    }

    if (result.rolesChanged) {
      await _notifySessionRevoked(
        normalizedId,
        code: ApiErrorCodes.tokenRevoked,
        reason: 'Staff Member Roles were updated.',
      );
    }

    return result.summary;
  }

  /// Directly sets or resets a Staff Member's 4-digit Station PIN without
  /// enforcing global PIN uniqueness across active Staff Members.
  Future<StaffMemberSummary> resetPin({
    required String staffMemberId,
    required ResetStaffPinRequest request,
  }) async {
    final normalizedId = _requireStaffUuid(staffMemberId);
    final pin = request.pin.trim();
    if (!isValidStaffPin(pin)) {
      throw StaffException.validation('PIN must be exactly 4 digits.');
    }

    final pinHash = _passwordHasher.hash(pin);
    final nowUtc = _clock().toUtc();

    return _pool.runTx<StaffMemberSummary>((session) async {
      final rows = await session.execute(
        Sql.named('''
          UPDATE staff_members
          SET pin_hash = @pinHash,
              updated_at = @updatedAt
          WHERE id = @id
          RETURNING
            id,
            display_name,
            email,
            is_active,
            password_hash IS NOT NULL AS has_password,
            pin_hash IS NOT NULL AS has_pin,
            created_at,
            updated_at
        '''),
        parameters: <String, Object?>{
          'pinHash': pinHash,
          'updatedAt': nowUtc,
          'id': normalizedId,
        },
      );
      if (rows.isEmpty) {
        throw StaffException.notFound();
      }
      final roles = await _loadRoles(session, normalizedId);
      return _mapStaffSummaryRow(rows.first, roles);
    });
  }

  /// Directly sets or resets a Staff Member's password and immediately revokes
  /// all active refresh tokens and live individual WebSocket connections.
  Future<StaffMemberSummary> resetPassword({
    required String staffMemberId,
    required ResetStaffPasswordRequest request,
  }) async {
    final normalizedId = _requireStaffUuid(staffMemberId);
    if (request.password.length < minStaffPasswordLength) {
      throw StaffException.validation(
        'Password must be at least $minStaffPasswordLength characters.',
      );
    }

    final passwordHash = _passwordHasher.hash(request.password);
    final nowUtc = _clock().toUtc();

    final summary = await _pool.runTx<StaffMemberSummary>((session) async {
      final rows = await session.execute(
        Sql.named('''
          UPDATE staff_members
          SET password_hash = @passwordHash,
              updated_at = @updatedAt
          WHERE id = @id
          RETURNING
            id,
            display_name,
            email,
            is_active,
            password_hash IS NOT NULL AS has_password,
            pin_hash IS NOT NULL AS has_pin,
            created_at,
            updated_at
        '''),
        parameters: <String, Object?>{
          'passwordHash': passwordHash,
          'updatedAt': nowUtc,
          'id': normalizedId,
        },
      );
      if (rows.isEmpty) {
        throw StaffException.notFound();
      }
      await _revokeAllRefreshTokens(
        session,
        staffMemberId: normalizedId,
        nowUtc: nowUtc,
      );
      final roles = await _loadRoles(session, normalizedId);
      return _mapStaffSummaryRow(rows.first, roles);
    });

    await _notifySessionRevoked(
      normalizedId,
      code: ApiErrorCodes.tokenRevoked,
      reason: 'Staff Member password was reset.',
    );

    return summary;
  }

  /// Deactivates a Staff Member, revoking all active refresh tokens and
  /// dropping live individual WebSocket connections while preserving historical
  /// audit records. Rejects self-deactivation (`cannot_deactivate_self`) and
  /// deactivating the last active Admin (`last_admin_required`).
  Future<StaffMemberSummary> deactivateStaffMember({
    required String staffMemberId,
    required String actingAdminId,
  }) async {
    final normalizedId = _requireStaffUuid(staffMemberId);
    if (normalizedId == actingAdminId) {
      throw StaffException.cannotDeactivateSelf();
    }

    final nowUtc = _clock().toUtc();

    final summary = await _pool.runTx<StaffMemberSummary>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT id, is_active
          FROM staff_members
          WHERE id = @id
          LIMIT 1
          FOR UPDATE
        '''),
        parameters: <String, Object?>{'id': normalizedId},
      );
      if (existingRows.isEmpty) {
        throw StaffException.notFound();
      }

      final isCurrentlyActive = existingRows.first[1]! as bool;
      final roles = await _loadRoles(session, normalizedId);
      if (isCurrentlyActive && roles.contains(StaffRole.admin)) {
        final activeAdminCount = await _lockAndCountActiveAdmins(session);
        if (activeAdminCount <= 1) {
          throw StaffException.lastAdminRequired();
        }
      }

      final updatedRows = await session.execute(
        Sql.named('''
          UPDATE staff_members
          SET is_active = FALSE,
              updated_at = @updatedAt
          WHERE id = @id
          RETURNING
            id,
            display_name,
            email,
            is_active,
            password_hash IS NOT NULL AS has_password,
            pin_hash IS NOT NULL AS has_pin,
            created_at,
            updated_at
        '''),
        parameters: <String, Object?>{
          'updatedAt': nowUtc,
          'id': normalizedId,
        },
      );

      await _revokeAllRefreshTokens(
        session,
        staffMemberId: normalizedId,
        nowUtc: nowUtc,
      );

      return _mapStaffSummaryRow(updatedRows.first, roles);
    });

    await _notifySessionRevoked(
      normalizedId,
      code: ApiErrorCodes.staffDeactivated,
      reason: 'This Staff Member account has been deactivated.',
    );

    return summary;
  }

  /// Reactivates a previously deactivated Staff Member, restoring login and
  /// Station roster eligibility without duplicating accounts.
  Future<StaffMemberSummary> reactivateStaffMember({
    required String staffMemberId,
  }) async {
    final normalizedId = _requireStaffUuid(staffMemberId);
    final nowUtc = _clock().toUtc();

    return _pool.runTx<StaffMemberSummary>((session) async {
      final rows = await session.execute(
        Sql.named('''
          UPDATE staff_members
          SET is_active = TRUE,
              updated_at = @updatedAt
          WHERE id = @id
          RETURNING
            id,
            display_name,
            email,
            is_active,
            password_hash IS NOT NULL AS has_password,
            pin_hash IS NOT NULL AS has_pin,
            created_at,
            updated_at
        '''),
        parameters: <String, Object?>{
          'updatedAt': nowUtc,
          'id': normalizedId,
        },
      );
      if (rows.isEmpty) {
        throw StaffException.notFound();
      }
      final roles = await _loadRoles(session, normalizedId);
      return _mapStaffSummaryRow(rows.first, roles);
    });
  }

  Future<int> _lockAndCountActiveAdmins(Session session) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT s.id
        FROM staff_members s
        INNER JOIN staff_member_roles r ON r.staff_member_id = s.id
        WHERE s.is_active = TRUE
          AND r.role_name = @adminRole
        FOR UPDATE OF s
      '''),
      parameters: <String, Object?>{'adminRole': StaffRole.admin.wireValue},
    );
    return rows.length;
  }

  Future<void> _revokeAllRefreshTokens(
    Session session, {
    required String staffMemberId,
    required DateTime nowUtc,
  }) async {
    await session.execute(
      Sql.named('''
        UPDATE refresh_tokens
        SET revoked_at = @nowUtc
        WHERE staff_member_id = @staffMemberId
          AND revoked_at IS NULL
      '''),
      parameters: <String, Object?>{
        'nowUtc': nowUtc,
        'staffMemberId': staffMemberId,
      },
    );
  }

  Future<void> _notifySessionRevoked(
    String staffMemberId, {
    required String code,
    required String reason,
  }) async {
    final callback = _onStaffSessionRevoked;
    if (callback != null) {
      await callback(staffMemberId, code: code, reason: reason);
    }
  }

  Future<List<StaffRole>> _loadRoles(
    Session session,
    String staffMemberId,
  ) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT role_name
        FROM staff_member_roles
        WHERE staff_member_id = @staffMemberId
      '''),
      parameters: <String, Object?>{'staffMemberId': staffMemberId},
    );
    final assigned = rows
        .map((row) => StaffRole.tryFromWireValue(row[0]! as String))
        .whereType<StaffRole>()
        .toSet();
    return StaffRole.values.where(assigned.contains).toList(growable: false);
  }

  StaffMemberSummary _mapStaffSummaryRow(
    ResultRow row,
    List<StaffRole> roles,
  ) {
    return StaffMemberSummary(
      id: row[0]! as String,
      displayName: row[1]! as String,
      email: row[2] as String?,
      isActive: row[3]! as bool,
      hasPassword: row[4]! as bool,
      hasPin: row[5]! as bool,
      createdAtUtc: (row[6]! as DateTime).toUtc(),
      updatedAtUtc: (row[7]! as DateTime).toUtc(),
      roles: roles,
    );
  }

  String _requireStaffUuid(String staffMemberId) {
    final normalizedId = staffMemberId.trim();
    if (!_uuidPattern.hasMatch(normalizedId)) {
      throw StaffException.notFound();
    }
    return normalizedId;
  }

  List<StaffRole> _canonicalizeRoles(Iterable<StaffRole> roles) {
    final roleSet = roles.toSet();
    return StaffRole.values.where(roleSet.contains).toList(growable: false);
  }

  bool _roleListsEqual(List<StaffRole> a, List<StaffRole> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String? _normalizeOptionalEmail(String? rawEmail) {
    if (rawEmail == null) return null;
    final trimmed = rawEmail.trim().toLowerCase();
    return trimmed.isEmpty ? null : trimmed;
  }

  String? _normalizeOptionalPassword(String? rawPassword) {
    if (rawPassword == null || rawPassword.isEmpty) return null;
    return rawPassword;
  }

  String? _normalizeOptionalPin(String? rawPin) {
    if (rawPin == null) return null;
    final trimmed = rawPin.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

class _StaffRowAccumulator {
  _StaffRowAccumulator({
    required this.id,
    required this.displayName,
    required this.email,
    required this.isActive,
    required this.hasPassword,
    required this.hasPin,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });

  final String id;
  final String displayName;
  final String? email;
  final bool isActive;
  final bool hasPassword;
  final bool hasPin;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;
  final Set<StaffRole> roles = <StaffRole>{};

  StaffMemberSummary toSummary() {
    return StaffMemberSummary(
      id: id,
      displayName: displayName,
      email: email,
      roles: StaffRole.values.where(roles.contains).toList(growable: false),
      isActive: isActive,
      hasPassword: hasPassword,
      hasPin: hasPin,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }
}
