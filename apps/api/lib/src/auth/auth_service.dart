import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/auth/jwt_token_service.dart';
import 'package:kitchen_hero_api/src/auth/opaque_token_generator.dart';
import 'package:kitchen_hero_api/src/auth/password_hasher.dart';
import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/stations/station_service.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

class AuthService {
  AuthService({
    required Pool<void> pool,
    required PasswordHasher passwordHasher,
    required JwtTokenService jwtTokenService,
    required OpaqueTokenGenerator tokenGenerator,
    required Duration refreshTokenTtl,
    required StationService stationService,
    Clock? clock,
  })  : _pool = pool,
        _passwordHasher = passwordHasher,
        _jwtTokenService = jwtTokenService,
        _tokenGenerator = tokenGenerator,
        _refreshTokenTtl = refreshTokenTtl,
        _stationService = stationService,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final PasswordHasher _passwordHasher;
  final JwtTokenService _jwtTokenService;
  final OpaqueTokenGenerator _tokenGenerator;
  final Duration _refreshTokenTtl;
  final StationService _stationService;
  final Clock _clock;

  Future<AuthSession> loginIndividual(IndividualLoginRequest request) async {
    final normalizedEmail = request.email.trim().toLowerCase();
    if (normalizedEmail.isEmpty || request.password.isEmpty) {
      throw AuthException.validation('Email and password are required.');
    }

    final nowUtc = _clock().toUtc();

    final rows = await _pool.execute(
      Sql.named('''
        SELECT id, display_name, email, password_hash, is_active
        FROM staff_members
        WHERE LOWER(email) = @email
        LIMIT 1
      '''),
      parameters: <String, Object?>{'email': normalizedEmail},
    );

    if (rows.isEmpty) {
      throw AuthException.invalidCredentials();
    }

    final row = rows.first;
    final staffId = row[0]! as String;
    final displayName = row[1]! as String;
    final storedEmail = row[2] as String?;
    final passwordHash = row[3] as String?;
    final isActive = row[4]! as bool;

    if (passwordHash == null ||
        !_passwordHasher.verify(request.password, passwordHash)) {
      throw AuthException.invalidCredentials();
    }

    if (!isActive) {
      throw AuthException.staffDeactivated();
    }

    final roles = await _loadRoles(_pool, staffId);
    final staffMember = StaffMemberProfile(
      id: staffId,
      displayName: displayName,
      email: storedEmail,
      roles: roles,
      isActive: isActive,
    );

    final issued = await _issueAndStoreSession(
      session: _pool,
      staffMember: staffMember,
      familyId: _tokenGenerator.generateUuidV4(),
      deviceLabel: request.deviceLabel?.trim(),
      nowUtc: nowUtc,
    );
    return issued.session;
  }

  Future<AuthSession> refreshSession(RefreshSessionRequest request) async {
    final presentedToken = request.refreshToken.trim();
    if (presentedToken.isEmpty) {
      throw AuthException.validation('Refresh token is required.');
    }

    final nowUtc = _clock().toUtc();
    final presentedHash = _tokenGenerator.hashToken(presentedToken);

    // Return a result object instead of throwing inside runTx so that token
    // family revocations are durably committed to PostgreSQL before surfacing
    // the AuthException.
    final outcome = await _pool.runTx<_RefreshOutcome>((session) async {
      final tokenRows = await session.execute(
        Sql.named('''
          SELECT
            id,
            family_id,
            staff_member_id,
            device_label,
            expires_at,
            revoked_at,
            replaced_by_token_id
          FROM refresh_tokens
          WHERE token_hash = @tokenHash
          LIMIT 1
          FOR UPDATE
        '''),
        parameters: <String, Object?>{'tokenHash': presentedHash},
      );

      if (tokenRows.isEmpty) {
        return _RefreshOutcome.failure(
          AuthException.unauthenticated('Invalid refresh token.'),
        );
      }

      final tokenRow = tokenRows.first;
      final tokenId = tokenRow[0]! as String;
      final familyId = tokenRow[1]! as String;
      final staffMemberId = tokenRow[2]! as String;
      final existingDeviceLabel = tokenRow[3] as String?;
      final expiresAtUtc = (tokenRow[4]! as DateTime).toUtc();
      final revokedAt = tokenRow[5] as DateTime?;
      final replacedByTokenId = tokenRow[6] as String?;

      if (replacedByTokenId != null) {
        await _revokeTokenFamily(session, familyId: familyId, nowUtc: nowUtc);
        return _RefreshOutcome.failure(AuthException.tokenReuseDetected());
      }

      if (revokedAt != null) {
        return _RefreshOutcome.failure(AuthException.tokenRevoked());
      }

      if (!expiresAtUtc.isAfter(nowUtc)) {
        return _RefreshOutcome.failure(
          AuthException.tokenExpired('Refresh token has expired.'),
        );
      }

      final staffMember = await _loadStaffMember(session, staffMemberId);
      if (staffMember == null || !staffMember.isActive) {
        await _revokeTokenFamily(session, familyId: familyId, nowUtc: nowUtc);
        return _RefreshOutcome.failure(AuthException.staffDeactivated());
      }

      final issued = await _issueAndStoreSession(
        session: session,
        staffMember: staffMember,
        familyId: familyId,
        deviceLabel: request.deviceLabel?.trim() ?? existingDeviceLabel,
        nowUtc: nowUtc,
      );

      await session.execute(
        Sql.named('''
          UPDATE refresh_tokens
          SET revoked_at = @nowUtc,
              replaced_by_token_id = @replacedByTokenId
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'nowUtc': nowUtc,
          'replacedByTokenId': issued.tokenId,
          'id': tokenId,
        },
      );

      return _RefreshOutcome.success(issued.session);
    });

    if (outcome.error != null) {
      throw outcome.error!;
    }
    return outcome.session!;
  }

  Future<void> logout(LogoutRequest request) async {
    final presentedToken = request.refreshToken.trim();
    if (presentedToken.isEmpty) {
      throw AuthException.validation('Refresh token is required.');
    }

    final nowUtc = _clock().toUtc();
    final presentedHash = _tokenGenerator.hashToken(presentedToken);
    await _pool.execute(
      Sql.named('''
        UPDATE refresh_tokens
        SET revoked_at = @nowUtc
        WHERE token_hash = @tokenHash
          AND revoked_at IS NULL
      '''),
      parameters: <String, Object?>{
        'nowUtc': nowUtc,
        'tokenHash': presentedHash,
      },
    );
  }

  Future<RequestPrincipal> authenticateBearerToken(String token) async {
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = await _stationService.authenticateDeviceToken(token);
      return StationPrincipal(
        stationId: station.id,
        station: station,
      );
    }

    final verified = _jwtTokenService.verify(token);
    final staffMember = await _loadStaffMember(_pool, verified.staffMemberId);
    if (staffMember == null || !staffMember.isActive) {
      throw AuthException.staffDeactivated();
    }
    return IndividualPrincipal(staffMember: staffMember);
  }

  /// Verifies a Station-bound acting attribution JWT against [stationId] and
  /// confirms the referenced Staff Member is still active.
  Future<StaffMemberProfile> verifyStationActingToken({
    required String stationId,
    required String actingToken,
  }) async {
    final verified = _jwtTokenService.verifyActingStaffToken(actingToken);
    if (verified.stationId != stationId) {
      throw AuthException.actingStaffStationMismatch();
    }

    final staffMember = await _loadStaffMember(_pool, verified.staffMemberId);
    if (staffMember == null || !staffMember.isActive) {
      throw AuthException.staffDeactivated();
    }
    return staffMember;
  }

  Future<({String tokenId, AuthSession session})> _issueAndStoreSession({
    required Session session,
    required StaffMemberProfile staffMember,
    required String familyId,
    required String? deviceLabel,
    required DateTime nowUtc,
  }) async {
    final tokenId = _tokenGenerator.generateUuidV4();
    final refreshToken = _tokenGenerator.generateToken();
    final refreshTokenHash = _tokenGenerator.hashToken(refreshToken);
    final refreshExpiresAtUtc = nowUtc.add(_refreshTokenTtl);

    await session.execute(
      Sql.named('''
        INSERT INTO refresh_tokens (
          id,
          family_id,
          staff_member_id,
          token_hash,
          device_label,
          expires_at,
          created_at
        )
        VALUES (
          @id,
          @familyId,
          @staffMemberId,
          @tokenHash,
          @deviceLabel,
          @expiresAt,
          @createdAt
        )
      '''),
      parameters: <String, Object?>{
        'id': tokenId,
        'familyId': familyId,
        'staffMemberId': staffMember.id,
        'tokenHash': refreshTokenHash,
        'deviceLabel': deviceLabel,
        'expiresAt': refreshExpiresAtUtc,
        'createdAt': nowUtc,
      },
    );

    final issuedAccess = _jwtTokenService.issueIndividualAccessToken(
      staffMemberId: staffMember.id,
      roles: staffMember.roles,
    );

    return (
      tokenId: tokenId,
      session: AuthSession(
        accessToken: issuedAccess.token,
        accessTokenExpiresAtUtc: issuedAccess.expiresAtUtc,
        refreshToken: refreshToken,
        refreshTokenExpiresAtUtc: refreshExpiresAtUtc,
        staffMember: staffMember,
      ),
    );
  }

  Future<void> _revokeTokenFamily(
    Session session, {
    required String familyId,
    required DateTime nowUtc,
  }) async {
    await session.execute(
      Sql.named('''
        UPDATE refresh_tokens
        SET revoked_at = @nowUtc
        WHERE family_id = @familyId
          AND revoked_at IS NULL
      '''),
      parameters: <String, Object?>{
        'nowUtc': nowUtc,
        'familyId': familyId,
      },
    );
  }

  Future<StaffMemberProfile?> _loadStaffMember(
    Session session,
    String staffMemberId,
  ) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT id, display_name, email, is_active
        FROM staff_members
        WHERE id = @id
        LIMIT 1
      '''),
      parameters: <String, Object?>{'id': staffMemberId},
    );
    if (rows.isEmpty) {
      return null;
    }

    final row = rows.first;
    final roles = await _loadRoles(session, staffMemberId);
    return StaffMemberProfile(
      id: row[0]! as String,
      displayName: row[1]! as String,
      email: row[2] as String?,
      roles: roles,
      isActive: row[3]! as bool,
    );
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

    // Return roles in canonical StaffRole enum order for deterministic output.
    return StaffRole.values.where(assigned.contains).toList(growable: false);
  }
}

class _RefreshOutcome {
  const _RefreshOutcome.success(this.session) : error = null;

  const _RefreshOutcome.failure(this.error) : session = null;

  final AuthSession? session;
  final AuthException? error;
}
