import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/auth/jwt_token_service.dart';
import 'package:kitchen_hero_api/src/auth/opaque_token_generator.dart';
import 'package:kitchen_hero_api/src/auth/password_hasher.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/stations/station_exceptions.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Manages Station provisioning, short-lived single-use pairing codes,
/// persistent revocable Station device tokens, and device authentication.
class StationService {
  StationService({
    required Pool<void> pool,
    required OpaqueTokenGenerator tokenGenerator,
    required PasswordHasher passwordHasher,
    required JwtTokenService jwtTokenService,
    required Duration pairingCodeTtl,
    int pinMaxFailedAttempts = 5,
    Duration pinRateLimitWindow = const Duration(minutes: 5),
    Future<void> Function(String stationId)? onStationRevoked,
    Clock? clock,
  })  : _pool = pool,
        _tokenGenerator = tokenGenerator,
        _passwordHasher = passwordHasher,
        _jwtTokenService = jwtTokenService,
        _pairingCodeTtl = pairingCodeTtl,
        _pinMaxFailedAttempts = pinMaxFailedAttempts,
        _pinRateLimitWindow = pinRateLimitWindow,
        _onStationRevoked = onStationRevoked,
        _clock = clock ?? systemClock;

  static const String _stationSummaryColumns = '''
        id,
        name,
        default_view,
        idle_timeout_seconds,
        device_token_hash,
        paired_at,
        revoked_at,
        pairing_code_expires_at,
        created_at,
        updated_at
  ''';

  final Pool<void> _pool;
  final OpaqueTokenGenerator _tokenGenerator;
  final PasswordHasher _passwordHasher;
  final JwtTokenService _jwtTokenService;
  final Duration _pairingCodeTtl;
  final int _pinMaxFailedAttempts;
  final Duration _pinRateLimitWindow;
  final Future<void> Function(String stationId)? _onStationRevoked;
  final Clock _clock;

  Future<List<StationSummary>> listStations() async {
    final nowUtc = _clock().toUtc();
    final rows = await _pool.execute('''
      SELECT $_stationSummaryColumns
      FROM stations
      ORDER BY created_at ASC, name ASC
    ''');

    return rows
        .map((row) => _mapStationSummary(row, nowUtc: nowUtc))
        .toList(growable: false);
  }

  Future<StationSummary> createStation(CreateStationRequest request) async {
    final trimmedName = request.name.trim();
    if (trimmedName.isEmpty) {
      throw StationException.validation('Station name is required.');
    }
    if (request.idleTimeoutSeconds < minStationIdleTimeoutSeconds ||
        request.idleTimeoutSeconds > maxStationIdleTimeoutSeconds) {
      throw StationException.validation(
        'Idle timeout must be between $minStationIdleTimeoutSeconds and '
        '$maxStationIdleTimeoutSeconds seconds.',
      );
    }

    final nowUtc = _clock().toUtc();
    final rows = await _pool.execute(
      Sql.named('''
        INSERT INTO stations (
          name,
          default_view,
          idle_timeout_seconds,
          created_at,
          updated_at
        )
        VALUES (
          @name,
          @defaultView,
          @idleTimeoutSeconds,
          @createdAt,
          @updatedAt
        )
        RETURNING $_stationSummaryColumns
      '''),
      parameters: <String, Object?>{
        'name': trimmedName,
        'defaultView': request.defaultView.wireValue,
        'idleTimeoutSeconds': request.idleTimeoutSeconds,
        'createdAt': nowUtc,
        'updatedAt': nowUtc,
      },
    );

    return _mapStationSummary(rows.first, nowUtc: nowUtc);
  }

  /// Updates an existing Station's display name, default view, and idle
  /// auto-clear timeout while preserving its pairing/revocation state.
  Future<StationSummary> updateStation(
    String stationId,
    UpdateStationRequest request,
  ) async {
    final normalizedId = _requireStationUuid(stationId);
    final trimmedName = request.name.trim();
    if (trimmedName.isEmpty) {
      throw StationException.validation('Station name is required.');
    }
    if (request.idleTimeoutSeconds < minStationIdleTimeoutSeconds ||
        request.idleTimeoutSeconds > maxStationIdleTimeoutSeconds) {
      throw StationException.validation(
        'Idle timeout must be between $minStationIdleTimeoutSeconds and '
        '$maxStationIdleTimeoutSeconds seconds.',
      );
    }

    final nowUtc = _clock().toUtc();
    final rows = await _pool.execute(
      Sql.named('''
        UPDATE stations
        SET name = @name,
            default_view = @defaultView,
            idle_timeout_seconds = @idleTimeoutSeconds,
            updated_at = @updatedAt
        WHERE id = @id
        RETURNING $_stationSummaryColumns
      '''),
      parameters: <String, Object?>{
        'name': trimmedName,
        'defaultView': request.defaultView.wireValue,
        'idleTimeoutSeconds': request.idleTimeoutSeconds,
        'updatedAt': nowUtc,
        'id': normalizedId,
      },
    );

    if (rows.isEmpty) {
      throw StationException.notFound();
    }

    return _mapStationSummary(rows.first, nowUtc: nowUtc);
  }

  Future<StationPairingCode> generatePairingCode(String stationId) async {
    final normalizedId = _requireStationUuid(stationId);

    final nowUtc = _clock().toUtc();
    final rawCode = _tokenGenerator.generatePairingCode();
    final normalizedCode = normalizePairingCode(rawCode);
    final codeHash = _tokenGenerator.hashToken(normalizedCode);
    final expiresAtUtc = nowUtc.add(_pairingCodeTtl);

    final rows = await _pool.execute(
      Sql.named('''
        UPDATE stations
        SET pairing_code_hash = @pairingCodeHash,
            pairing_code_expires_at = @pairingCodeExpiresAt,
            updated_at = @updatedAt
        WHERE id = @id
        RETURNING id
      '''),
      parameters: <String, Object?>{
        'pairingCodeHash': codeHash,
        'pairingCodeExpiresAt': expiresAtUtc,
        'updatedAt': nowUtc,
        'id': normalizedId,
      },
    );

    if (rows.isEmpty) {
      throw StationException.notFound();
    }

    return StationPairingCode(
      stationId: rows.first[0]! as String,
      pairingCode: rawCode,
      expiresAtUtc: expiresAtUtc,
    );
  }

  Future<StationSession> pairStation(PairStationRequest request) async {
    final normalizedCode = normalizePairingCode(request.pairingCode);
    if (normalizedCode.isEmpty) {
      throw StationException.validation('Pairing code is required.');
    }

    final nowUtc = _clock().toUtc();
    final codeHash = _tokenGenerator.hashToken(normalizedCode);

    // Return a result object instead of throwing inside runTx so clearing an
    // expired pairing code commits cleanly before surfacing the error.
    final outcome = await _pool.runTx<_PairOutcome>((session) async {
      final rows = await session.execute(
        Sql.named('''
          SELECT id, pairing_code_expires_at
          FROM stations
          WHERE pairing_code_hash = @pairingCodeHash
          LIMIT 1
          FOR UPDATE
        '''),
        parameters: <String, Object?>{'pairingCodeHash': codeHash},
      );

      if (rows.isEmpty) {
        return _PairOutcome.failure(StationException.invalidPairingCode());
      }

      final stationId = rows.first[0]! as String;
      final expiresAtUtc = (rows.first[1] as DateTime?)?.toUtc();
      if (expiresAtUtc == null || !expiresAtUtc.isAfter(nowUtc)) {
        await session.execute(
          Sql.named('''
            UPDATE stations
            SET pairing_code_hash = NULL,
                pairing_code_expires_at = NULL,
                updated_at = @updatedAt
            WHERE id = @id
          '''),
          parameters: <String, Object?>{
            'updatedAt': nowUtc,
            'id': stationId,
          },
        );
        return _PairOutcome.failure(StationException.pairingCodeExpired());
      }

      final deviceToken = _tokenGenerator.generateStationDeviceToken();
      final deviceTokenHash = _tokenGenerator.hashToken(deviceToken);

      final updatedRows = await session.execute(
        Sql.named('''
          UPDATE stations
          SET device_token_hash = @deviceTokenHash,
              paired_at = @pairedAt,
              revoked_at = NULL,
              pairing_code_hash = NULL,
              pairing_code_expires_at = NULL,
              updated_at = @updatedAt
          WHERE id = @id
          RETURNING $_stationSummaryColumns
        '''),
        parameters: <String, Object?>{
          'deviceTokenHash': deviceTokenHash,
          'pairedAt': nowUtc,
          'updatedAt': nowUtc,
          'id': stationId,
        },
      );

      final station = _mapStationSummary(updatedRows.first, nowUtc: nowUtc);
      return _PairOutcome.success(
        StationSession(deviceToken: deviceToken, station: station),
      );
    });

    if (outcome.error != null) {
      throw outcome.error!;
    }
    return outcome.session!;
  }

  Future<StationSummary> revokeStation(String stationId) async {
    final normalizedId = _requireStationUuid(stationId);

    final nowUtc = _clock().toUtc();
    final rows = await _pool.execute(
      Sql.named('''
        UPDATE stations
        SET revoked_at = CASE
              WHEN device_token_hash IS NOT NULL THEN @revokedAt
              ELSE revoked_at
            END,
            pairing_code_hash = NULL,
            pairing_code_expires_at = NULL,
            updated_at = @updatedAt
        WHERE id = @id
        RETURNING $_stationSummaryColumns
      '''),
      parameters: <String, Object?>{
        'revokedAt': nowUtc,
        'updatedAt': nowUtc,
        'id': normalizedId,
      },
    );

    if (rows.isEmpty) {
      throw StationException.notFound();
    }

    final summary = _mapStationSummary(rows.first, nowUtc: nowUtc);
    final onStationRevoked = _onStationRevoked;
    if (onStationRevoked != null) {
      await onStationRevoked(summary.id);
    }
    return summary;
  }

  Future<StationSummary> authenticateDeviceToken(String deviceToken) async {
    final nowUtc = _clock().toUtc();
    final tokenHash = _tokenGenerator.hashToken(deviceToken);
    final rows = await _pool.execute(
      Sql.named('''
        SELECT $_stationSummaryColumns
        FROM stations
        WHERE device_token_hash = @deviceTokenHash
        LIMIT 1
      '''),
      parameters: <String, Object?>{'deviceTokenHash': tokenHash},
    );

    if (rows.isEmpty) {
      throw AuthException.unauthenticated('Invalid Station device token.');
    }

    final row = rows.first;
    final revokedAt = row[6] as DateTime?;
    if (revokedAt != null) {
      throw AuthException.tokenRevoked(
        'Station device token has been revoked.',
      );
    }

    return _mapStationSummary(row, nowUtc: nowUtc);
  }

  /// Returns active PIN-eligible Staff Members with only safe display fields
  /// (id, displayName, roles), ordered deterministically by display name.
  Future<List<StationStaffMember>> listEligibleRoster() async {
    final rows = await _pool.execute('''
      SELECT s.id, s.display_name, r.role_name
      FROM staff_members s
      LEFT JOIN staff_member_roles r ON r.staff_member_id = s.id
      WHERE s.is_active = TRUE
        AND s.pin_hash IS NOT NULL
      ORDER BY LOWER(s.display_name) ASC, s.id ASC
    ''');

    final membersById =
        <String, ({String displayName, Set<StaffRole> roles})>{};
    for (final row in rows) {
      final id = row[0]! as String;
      final displayName = row[1]! as String;
      final rawRole = row[2] as String?;
      final entry = membersById.putIfAbsent(
        id,
        () => (displayName: displayName, roles: <StaffRole>{}),
      );
      if (rawRole != null) {
        final parsed = StaffRole.tryFromWireValue(rawRole);
        if (parsed != null) {
          entry.roles.add(parsed);
        }
      }
    }

    return membersById.entries
        .map(
          (entry) => StationStaffMember(
            id: entry.key,
            displayName: entry.value.displayName,
            roles: StaffRole.values
                .where(entry.value.roles.contains)
                .toList(growable: false),
          ),
        )
        .toList(growable: false);
  }

  /// Verifies a Staff Member's 4-digit PIN at [stationId], enforcing
  /// per-Station rate limiting and active-staff checks, and issues a
  /// short-lived acting attribution token bound to both IDs.
  Future<StationActingSession> verifyPin({
    required String stationId,
    required VerifyStationPinRequest request,
  }) async {
    final normalizedStaffId = request.staffMemberId.trim();
    if (!_uuidPattern.hasMatch(normalizedStaffId)) {
      throw StationException.validation(
        'Field "staffMemberId" must be a valid Staff Member ID.',
      );
    }
    if (!isValidStaffPin(request.pin)) {
      throw StationException.validation('PIN must be exactly 4 digits.');
    }

    final nowUtc = _clock().toUtc();
    final windowStartUtc = nowUtc.subtract(_pinRateLimitWindow);

    final attemptRows = await _pool.execute(
      Sql.named('''
        SELECT attempted_at
        FROM station_pin_attempts
        WHERE station_id = @stationId
          AND attempted_at > @windowStart
        ORDER BY attempted_at ASC
      '''),
      parameters: <String, Object?>{
        'stationId': stationId,
        'windowStart': windowStartUtc,
      },
    );

    if (attemptRows.length >= _pinMaxFailedAttempts) {
      final oldestAttemptUtc = (attemptRows.first[0]! as DateTime).toUtc();
      final unlockAtUtc = oldestAttemptUtc.add(_pinRateLimitWindow);
      final remainingMs = unlockAtUtc.difference(nowUtc).inMilliseconds;
      final retryAfterSeconds =
          remainingMs <= 0 ? 1 : ((remainingMs + 999) ~/ 1000);
      throw StationException.pinRateLimited(
        retryAfterSeconds: retryAfterSeconds,
      );
    }

    final staffRows = await _pool.execute(
      Sql.named('''
        SELECT id, display_name, pin_hash, is_active
        FROM staff_members
        WHERE id = @id
        LIMIT 1
      '''),
      parameters: <String, Object?>{'id': normalizedStaffId},
    );

    if (staffRows.isEmpty) {
      await _failInvalidPin(
        stationId: stationId,
        staffMemberId: normalizedStaffId,
        nowUtc: nowUtc,
      );
    }

    final staffRow = staffRows.first;
    final staffId = staffRow[0]! as String;
    final displayName = staffRow[1]! as String;
    final pinHash = staffRow[2] as String?;
    final isActive = staffRow[3]! as bool;

    if (!isActive) {
      throw AuthException.staffDeactivated();
    }

    if (pinHash == null || !_passwordHasher.verify(request.pin, pinHash)) {
      await _failInvalidPin(
        stationId: stationId,
        staffMemberId: staffId,
        nowUtc: nowUtc,
      );
    }

    // Clear only this Staff Member's own failed attempts at this Station so
    // mistypes clear after succeeding while failed guesses against colleagues
    // remain counted in the per-Station sliding rate-limit window.
    await _pool.execute(
      Sql.named('''
        DELETE FROM station_pin_attempts
        WHERE station_id = @stationId
          AND staff_member_id = @staffMemberId
      '''),
      parameters: <String, Object?>{
        'stationId': stationId,
        'staffMemberId': staffId,
      },
    );

    final roleRows = await _pool.execute(
      Sql.named('''
        SELECT role_name
        FROM staff_member_roles
        WHERE staff_member_id = @staffMemberId
      '''),
      parameters: <String, Object?>{'staffMemberId': staffId},
    );
    final assignedRoles = roleRows
        .map((row) => StaffRole.tryFromWireValue(row[0]! as String))
        .whereType<StaffRole>()
        .toSet();
    final orderedRoles =
        StaffRole.values.where(assignedRoles.contains).toList(growable: false);

    final issued = _jwtTokenService.issueActingStaffToken(
      stationId: stationId,
      staffMemberId: staffId,
    );

    return StationActingSession(
      actingToken: issued.token,
      expiresAtUtc: issued.expiresAtUtc,
      stationId: stationId,
      staffMember: StationStaffMember(
        id: staffId,
        displayName: displayName,
        roles: orderedRoles,
      ),
    );
  }

  Future<Never> _failInvalidPin({
    required String stationId,
    required String staffMemberId,
    required DateTime nowUtc,
  }) async {
    await _pool.execute(
      Sql.named('''
        INSERT INTO station_pin_attempts (
          station_id,
          staff_member_id,
          attempted_at
        )
        VALUES (@stationId, @staffMemberId, @attemptedAt)
      '''),
      parameters: <String, Object?>{
        'stationId': stationId,
        'staffMemberId': staffMemberId,
        'attemptedAt': nowUtc,
      },
    );
    throw StationException.invalidPin();
  }

  String _requireStationUuid(String stationId) {
    final normalizedId = stationId.trim();
    if (!_uuidPattern.hasMatch(normalizedId)) {
      throw StationException.notFound();
    }
    return normalizedId;
  }

  StationSummary _mapStationSummary(
    ResultRow row, {
    required DateTime nowUtc,
  }) {
    final deviceTokenHash = row[4] as String?;
    final pairedAtUtc = (row[5] as DateTime?)?.toUtc();
    final revokedAtUtc = (row[6] as DateTime?)?.toUtc();
    final rawPairingExpiresAtUtc = (row[7] as DateTime?)?.toUtc();
    final pairingCodeExpiresAtUtc =
        rawPairingExpiresAtUtc != null && rawPairingExpiresAtUtc.isAfter(nowUtc)
            ? rawPairingExpiresAtUtc
            : null;

    final status = revokedAtUtc != null
        ? StationStatus.revoked
        : (deviceTokenHash != null
            ? StationStatus.active
            : StationStatus.unpaired);

    return StationSummary(
      id: row[0]! as String,
      name: row[1]! as String,
      defaultView: StationDefaultView.fromWireValue(row[2]! as String),
      idleTimeoutSeconds: row[3]! as int,
      status: status,
      pairedAtUtc: pairedAtUtc,
      revokedAtUtc: revokedAtUtc,
      pairingCodeExpiresAtUtc: pairingCodeExpiresAtUtc,
      createdAtUtc: (row[8]! as DateTime).toUtc(),
      updatedAtUtc: (row[9]! as DateTime).toUtc(),
    );
  }
}

class _PairOutcome {
  const _PairOutcome.success(this.session) : error = null;

  const _PairOutcome.failure(this.error) : session = null;

  final StationSession? session;
  final StationException? error;
}
