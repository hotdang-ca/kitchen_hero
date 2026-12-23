part of '../app_test_harness.dart';

mixin _InMemoryAuthStaffStationsMixin on _InMemoryTransportBase {
  @override
  Future<AuthSession> loginIndividual(IndividualLoginRequest request) async {
    final normalizedEmail = request.email.trim().toLowerCase();
    _FakeStaffAccount? match;
    for (final account in _accountsById.values) {
      if (account.profile.email?.toLowerCase() == normalizedEmail) {
        match = account;
        break;
      }
    }

    if (match == null ||
        match.password == null ||
        match.password != request.password) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.invalidCredentials,
          message: 'Invalid email or password.',
        ),
      );
    }

    if (!match.profile.isActive) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.staffDeactivated,
          message: 'This Staff Member account has been deactivated.',
        ),
      );
    }

    final familyId = 'family-${++_tokenSequence}';
    return _issueSession(match.profile, familyId: familyId);
  }

  @override
  Future<AuthSession> refreshSession(RefreshSessionRequest request) async {
    if (failAuthWithNetworkError) {
      throw const ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Temporary network outage.',
        ),
      );
    }
    final record = _refreshTokens[request.refreshToken];
    if (record == null) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.unauthenticated,
          message: 'Invalid refresh token.',
        ),
      );
    }

    if (record.replacedByToken != null) {
      for (final item in _refreshTokens.values) {
        if (item.familyId == record.familyId) {
          item.revoked = true;
        }
      }
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.tokenReuseDetected,
          message:
              'Refresh token reuse detected. Session family has been revoked.',
        ),
      );
    }

    if (record.revoked) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.tokenRevoked,
          message: 'Refresh token has been revoked.',
        ),
      );
    }

    if (record.expired) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.tokenExpired,
          message: 'Refresh token has expired.',
        ),
      );
    }

    final account = _accountsById[record.staffMemberId];
    if (account == null || !account.profile.isActive) {
      record.revoked = true;
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.staffDeactivated,
          message: 'This Staff Member account has been deactivated.',
        ),
      );
    }

    final rotated = _issueSession(account.profile, familyId: record.familyId);
    record
      ..revoked = true
      ..replacedByToken = rotated.refreshToken;
    return rotated;
  }

  @override
  Future<void> logout(LogoutRequest request) async {
    logoutCount += 1;
    final record = _refreshTokens[request.refreshToken];
    if (record != null) {
      record.revoked = true;
    }
  }

  @override
  Future<AuthenticatedIdentity> fetchCurrentIdentity({
    required String accessToken,
  }) async {
    if (failAuthWithNetworkError) {
      throw const ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Temporary network outage.',
        ),
      );
    }
    final record = _accessTokens[accessToken];
    if (record == null) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.unauthenticated,
          message: 'Invalid access token.',
        ),
      );
    }
    if (record.expired) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.tokenExpired,
          message: 'Access token has expired.',
        ),
      );
    }
    final account = _accountsById[record.staffMemberId];
    if (account == null || !account.profile.isActive) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.staffDeactivated,
          message: 'This Staff Member account has been deactivated.',
        ),
      );
    }
    return AuthenticatedIdentity(
      sessionType: AuthSessionType.individual,
      staffMember: account.profile,
    );
  }

  @override
  Future<List<StaffMemberSummary>> listStaffMembers({
    required String accessToken,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final list = _accountsById.values
        .map((account) => account.toSummary())
        .toList()
      ..sort((a, b) {
        if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
        final nameCmp =
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
        return nameCmp != 0 ? nameCmp : a.id.compareTo(b.id);
      });
    return list;
  }

  @override
  Future<StaffMemberSummary> createStaffMember({
    required String accessToken,
    required CreateStaffMemberRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final displayName = request.displayName.trim();
    if (displayName.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Display name is required.',
        ),
      );
    }
    final canonicalRoles = StaffRole.values
        .where(request.roles.toSet().contains)
        .toList(growable: false);
    if (canonicalRoles.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'At least one Role is required.',
        ),
      );
    }
    final normalizedEmail = request.email?.trim().toLowerCase();
    final email = (normalizedEmail == null || normalizedEmail.isEmpty)
        ? null
        : normalizedEmail;
    if (email != null && !isValidStaffEmail(email)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Email address is not valid.',
        ),
      );
    }
    final password = (request.password == null || request.password!.isEmpty)
        ? null
        : request.password;
    if (password != null && password.length < minStaffPasswordLength) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message:
              'Password must be at least $minStaffPasswordLength characters.',
        ),
      );
    }
    final pin = (request.pin == null || request.pin!.trim().isEmpty)
        ? null
        : request.pin!.trim();
    if (pin != null && !isValidStaffPin(pin)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'PIN must be exactly 4 digits.',
        ),
      );
    }
    if (rolesRequireEmailPassword(canonicalRoles)) {
      if (email == null || password == null) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.validationError,
            message: 'Admin, Manager, and Driver Staff Members require both an '
                'email address and a password.',
          ),
        );
      }
    } else if (pin == null && (email == null || password == null)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Cook and Packager Staff Members require either a 4-digit '
              'PIN or an email and password.',
        ),
      );
    }
    if (email != null) {
      for (final existing in _accountsById.values) {
        if (existing.profile.email?.toLowerCase() == email) {
          throw const ApiException(
            statusCode: 409,
            error: ApiError(
              code: ApiErrorCodes.emailAlreadyInUse,
              message: 'A Staff Member with this email address already exists.',
            ),
          );
        }
      }
    }

    final id = 'staff-${++_staffSequence}';
    final nowUtc = DateTime.utc(2026, 12, 9, 14, _staffSequence);
    final account = _FakeStaffAccount(
      profile: StaffMemberProfile(
        id: id,
        displayName: displayName,
        email: email,
        roles: canonicalRoles,
        isActive: true,
      ),
      password: password,
      pin: pin,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _accountsById[id] = account;
    return account.toSummary();
  }

  @override
  Future<StaffMemberSummary> updateStaffMember({
    required String accessToken,
    required String staffMemberId,
    required UpdateStaffMemberRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final account = _accountsById[staffMemberId];
    if (account == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Staff Member not found.',
        ),
      );
    }
    final displayName = request.displayName.trim();
    if (displayName.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Display name is required.',
        ),
      );
    }
    final canonicalRoles = StaffRole.values
        .where(request.roles.toSet().contains)
        .toList(growable: false);
    if (canonicalRoles.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'At least one Role is required.',
        ),
      );
    }
    final normalizedEmail = request.email?.trim().toLowerCase();
    final email = (normalizedEmail == null || normalizedEmail.isEmpty)
        ? null
        : normalizedEmail;
    if (email != null && !isValidStaffEmail(email)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Email address is not valid.',
        ),
      );
    }
    final hasPassword =
        account.password != null && account.password!.isNotEmpty;
    final hasPin = account.pin != null && account.pin!.isNotEmpty;
    if (rolesRequireEmailPassword(canonicalRoles)) {
      if (email == null) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.validationError,
            message: 'Admin, Manager, and Driver Staff Members require an '
                'email address.',
          ),
        );
      }
      if (!hasPassword) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.validationError,
            message: 'Set a password for this Staff Member before assigning '
                'Admin, Manager, or Driver Roles.',
          ),
        );
      }
    } else if (!hasPin && (email == null || !hasPassword)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Staff Member must have either a configured PIN or an '
              'email address and password.',
        ),
      );
    }
    if (email != null) {
      for (final existing in _accountsById.values) {
        if (existing.profile.id != staffMemberId &&
            existing.profile.email?.toLowerCase() == email) {
          throw const ApiException(
            statusCode: 409,
            error: ApiError(
              code: ApiErrorCodes.emailAlreadyInUse,
              message: 'A Staff Member with this email address already exists.',
            ),
          );
        }
      }
    }
    final removingAdminFromActive = account.profile.isActive &&
        account.profile.hasRole(StaffRole.admin) &&
        !canonicalRoles.contains(StaffRole.admin);
    if (removingAdminFromActive && _countActiveAdmins() <= 1) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.lastAdminRequired,
          message: 'At least one active Admin Staff Member is required.',
        ),
      );
    }

    final oldRoles = account.profile.roles.toSet();
    final newRoles = canonicalRoles.toSet();
    final rolesChanged =
        oldRoles.length != newRoles.length || !oldRoles.containsAll(newRoles);

    account
      ..profile = StaffMemberProfile(
        id: account.profile.id,
        displayName: displayName,
        email: email,
        roles: canonicalRoles,
        isActive: account.profile.isActive,
      )
      ..updatedAtUtc = DateTime.utc(2026, 12, 9, 15, ++_tokenSequence);

    if (rolesChanged) {
      _revokeStaffSessions(
        staffMemberId,
        code: ApiErrorCodes.tokenRevoked,
        reason: 'Staff Member Roles were updated.',
      );
    }

    return account.toSummary();
  }

  @override
  Future<StaffMemberSummary> resetStaffPin({
    required String accessToken,
    required String staffMemberId,
    required ResetStaffPinRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final account = _accountsById[staffMemberId];
    if (account == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Staff Member not found.',
        ),
      );
    }
    final pin = request.pin.trim();
    if (!isValidStaffPin(pin)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'PIN must be exactly 4 digits.',
        ),
      );
    }
    account
      ..pin = pin
      ..updatedAtUtc = DateTime.utc(2026, 12, 9, 15, ++_tokenSequence);
    return account.toSummary();
  }

  @override
  Future<StaffMemberSummary> resetStaffPassword({
    required String accessToken,
    required String staffMemberId,
    required ResetStaffPasswordRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final account = _accountsById[staffMemberId];
    if (account == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Staff Member not found.',
        ),
      );
    }
    if (request.password.length < minStaffPasswordLength) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message:
              'Password must be at least $minStaffPasswordLength characters.',
        ),
      );
    }
    account
      ..password = request.password
      ..updatedAtUtc = DateTime.utc(2026, 12, 9, 15, ++_tokenSequence);
    _revokeStaffSessions(
      staffMemberId,
      code: ApiErrorCodes.tokenRevoked,
      reason: 'Staff Member password was reset.',
    );
    return account.toSummary();
  }

  @override
  Future<StaffMemberSummary> deactivateStaffMember({
    required String accessToken,
    required String staffMemberId,
  }) async {
    final actingAdmin = _requireAdminAccessToken(accessToken);
    if (actingAdmin.profile.id == staffMemberId) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.cannotDeactivateSelf,
          message: 'You cannot deactivate your own Staff Member account.',
        ),
      );
    }
    final account = _accountsById[staffMemberId];
    if (account == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Staff Member not found.',
        ),
      );
    }
    if (account.profile.isActive &&
        account.profile.hasRole(StaffRole.admin) &&
        _countActiveAdmins() <= 1) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.lastAdminRequired,
          message: 'At least one active Admin Staff Member is required.',
        ),
      );
    }
    account
      ..profile = StaffMemberProfile(
        id: account.profile.id,
        displayName: account.profile.displayName,
        email: account.profile.email,
        roles: account.profile.roles,
        isActive: false,
      )
      ..updatedAtUtc = DateTime.utc(2026, 12, 9, 15, ++_tokenSequence);
    _revokeStaffSessions(
      staffMemberId,
      code: ApiErrorCodes.staffDeactivated,
      reason: 'This Staff Member account has been deactivated.',
    );
    return account.toSummary();
  }

  @override
  Future<StaffMemberSummary> reactivateStaffMember({
    required String accessToken,
    required String staffMemberId,
  }) async {
    _requireAdminAccessToken(accessToken);
    final account = _accountsById[staffMemberId];
    if (account == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Staff Member not found.',
        ),
      );
    }
    account
      ..profile = StaffMemberProfile(
        id: account.profile.id,
        displayName: account.profile.displayName,
        email: account.profile.email,
        roles: account.profile.roles,
        isActive: true,
      )
      ..updatedAtUtc = DateTime.utc(2026, 12, 9, 15, ++_tokenSequence);
    return account.toSummary();
  }

  int _countActiveAdmins() {
    return _accountsById.values
        .where(
          (account) =>
              account.profile.isActive &&
              account.profile.hasRole(StaffRole.admin),
        )
        .length;
  }

  void _revokeStaffSessions(
    String staffMemberId, {
    required String code,
    required String reason,
  }) {
    for (final token in _refreshTokens.values) {
      if (token.staffMemberId == staffMemberId) {
        token.revoked = true;
      }
    }
    final staffAccessTokens = _accessTokens.values
        .where((record) => record.staffMemberId == staffMemberId)
        .map((record) => record.token)
        .toSet();
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      if (staffAccessTokens.contains(socket.token)) {
        socket
          ..emitServerMessage(
            RealtimeErrorMessage(
              error: ApiError(code: code, message: reason),
            ),
          )
          ..simulateDrop();
      }
    }
  }

  @override
  Future<List<StationSummary>> listStations({
    required String accessToken,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    return _stationsById.values
        .map((record) => record.toSummary())
        .toList(growable: false);
  }

  @override
  Future<StationSummary> createStation({
    required String accessToken,
    required CreateStationRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final trimmedName = request.name.trim();
    if (trimmedName.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Station name is required.',
        ),
      );
    }
    if (request.idleTimeoutSeconds < minStationIdleTimeoutSeconds ||
        request.idleTimeoutSeconds > maxStationIdleTimeoutSeconds) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Idle timeout must be between $minStationIdleTimeoutSeconds '
              'and $maxStationIdleTimeoutSeconds seconds.',
        ),
      );
    }

    final nowUtc = DateTime.utc(2026, 12, 6, 16, ++_stationSequence);
    final id = 'station-$_stationSequence';
    final record = _FakeStationRecord(
      id: id,
      name: trimmedName,
      defaultView: request.defaultView,
      idleTimeoutSeconds: request.idleTimeoutSeconds,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _stationsById[id] = record;
    return record.toSummary();
  }

  @override
  Future<StationSummary> updateStation({
    required String accessToken,
    required String stationId,
    required UpdateStationRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final station = _stationsById[stationId];
    if (station == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Station not found.',
        ),
      );
    }
    final trimmedName = request.name.trim();
    if (trimmedName.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Station name is required.',
        ),
      );
    }
    if (request.idleTimeoutSeconds < minStationIdleTimeoutSeconds ||
        request.idleTimeoutSeconds > maxStationIdleTimeoutSeconds) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Idle timeout must be between $minStationIdleTimeoutSeconds '
              'and $maxStationIdleTimeoutSeconds seconds.',
        ),
      );
    }
    station
      ..name = trimmedName
      ..defaultView = request.defaultView
      ..idleTimeoutSeconds = request.idleTimeoutSeconds
      ..updatedAtUtc = DateTime.utc(2026, 12, 9, 16, ++_tokenSequence);
    return station.toSummary();
  }

  @override
  Future<StationPairingCode> generateStationPairingCode({
    required String accessToken,
    required String stationId,
  }) async {
    _requireAdminAccessToken(accessToken);
    final station = _stationsById[stationId];
    if (station == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Station not found.',
        ),
      );
    }

    final codeNumber = (++_tokenSequence).toString().padLeft(4, '0');
    final rawCode = 'PAIR-$codeNumber';
    final expiresAtUtc = DateTime.utc(2026, 12, 6, 16, 15);
    station
      ..pairingCodeNormalized = normalizePairingCode(rawCode)
      ..pairingCodeExpiresAtUtc = expiresAtUtc
      ..pairingCodeExpired = false
      ..updatedAtUtc = DateTime.utc(2026, 12, 6, 16, 1);

    return StationPairingCode(
      stationId: station.id,
      pairingCode: rawCode,
      expiresAtUtc: expiresAtUtc,
    );
  }

  @override
  Future<StationSummary> revokeStation({
    required String accessToken,
    required String stationId,
  }) async {
    _requireAdminAccessToken(accessToken);
    final station = _stationsById[stationId];
    if (station == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Station not found.',
        ),
      );
    }
    final nowUtc = DateTime.utc(2026, 12, 6, 16, 20);
    if (station.deviceToken != null) {
      station.revokedAtUtc = nowUtc;
      final revokedToken = station.deviceToken;
      for (final socket in List<FakeRealtimeSocket>.of(
        _activeRealtimeSockets,
      )) {
        if (socket.token == revokedToken) {
          socket
            ..emitServerMessage(
              const RealtimeErrorMessage(
                error: ApiError(
                  code: ApiErrorCodes.tokenRevoked,
                  message: 'Station device token has been revoked.',
                ),
              ),
            )
            ..simulateDrop();
        }
      }
    }
    station
      ..pairingCodeNormalized = null
      ..pairingCodeExpiresAtUtc = null
      ..pairingCodeExpired = false
      ..updatedAtUtc = nowUtc;
    return station.toSummary();
  }

  @override
  Future<StationSession> pairStation(PairStationRequest request) async {
    final normalized = normalizePairingCode(request.pairingCode);
    if (normalized.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Pairing code is required.',
        ),
      );
    }

    _FakeStationRecord? match;
    for (final station in _stationsById.values) {
      if (station.pairingCodeNormalized == normalized) {
        match = station;
        break;
      }
    }

    if (match == null) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.invalidPairingCode,
          message: 'Invalid or already used pairing code.',
        ),
      );
    }

    if (match.pairingCodeExpired) {
      match
        ..pairingCodeNormalized = null
        ..pairingCodeExpiresAtUtc = null
        ..pairingCodeExpired = false;
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.pairingCodeExpired,
          message: 'This pairing code has expired. Ask an Admin to generate a '
              'new code.',
        ),
      );
    }

    final nowUtc = DateTime.utc(2026, 12, 6, 16, 5);
    final deviceToken =
        '${stationDeviceTokenPrefix}fake-station-token-${++_tokenSequence}';
    match
      ..deviceToken = deviceToken
      ..pairedAtUtc = nowUtc
      ..revokedAtUtc = null
      ..pairingCodeNormalized = null
      ..pairingCodeExpiresAtUtc = null
      ..pairingCodeExpired = false
      ..updatedAtUtc = nowUtc;

    return StationSession(
      deviceToken: deviceToken,
      station: match.toSummary(),
    );
  }

  @override
  Future<StationSummary> fetchCurrentStation({
    required String deviceToken,
  }) async {
    final station = _requireStationDeviceToken(deviceToken);
    return station.toSummary();
  }

  @override
  Future<List<StationStaffMember>> fetchStationRoster({
    required String deviceToken,
  }) async {
    _requireStationDeviceToken(deviceToken);
    final eligible = _accountsById.values
        .where((account) => account.profile.isActive && account.pin != null)
        .map(
          (account) => StationStaffMember(
            id: account.profile.id,
            displayName: account.profile.displayName,
            roles: StaffRole.values
                .where(account.profile.roles.contains)
                .toList(growable: false),
          ),
        )
        .toList()
      ..sort((a, b) {
        final nameCompare =
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
        return nameCompare != 0 ? nameCompare : a.id.compareTo(b.id);
      });
    return eligible;
  }

  @override
  Future<StationActingSession> verifyStationPin({
    required String deviceToken,
    required VerifyStationPinRequest request,
  }) async {
    final station = _requireStationDeviceToken(deviceToken);
    if (!isValidStaffPin(request.pin)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'PIN must be exactly 4 digits.',
        ),
      );
    }

    if (station.totalFailedPinAttempts >= pinMaxFailedAttempts) {
      throw const ApiException(
        statusCode: 429,
        error: ApiError(
          code: ApiErrorCodes.pinRateLimited,
          message:
              'Too many failed PIN attempts at this Station. Please wait 300s '
              'and try again.',
          details: <String, Object?>{retryAfterSecondsDetailKey: 300},
        ),
      );
    }

    Never failInvalidPin() {
      station.failedPinAttemptsByStaffId[request.staffMemberId] =
          (station.failedPinAttemptsByStaffId[request.staffMemberId] ?? 0) + 1;
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.invalidPin,
          message: 'Incorrect PIN. Please try again.',
        ),
      );
    }

    final account = _accountsById[request.staffMemberId];
    if (account == null) {
      failInvalidPin();
    }

    if (!account.profile.isActive) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.staffDeactivated,
          message: 'This Staff Member account has been deactivated.',
        ),
      );
    }

    if (account.pin == null || account.pin != request.pin) {
      failInvalidPin();
    }

    station.failedPinAttemptsByStaffId.remove(request.staffMemberId);
    final nowUtc = DateTime.utc(2026, 12, 6, 17);
    final actingToken = 'fake-acting-${station.id}-${++_tokenSequence}';
    _actingTokens[actingToken] = _FakeActingTokenRecord(
      token: actingToken,
      stationId: station.id,
      staffMemberId: account.profile.id,
    );
    return StationActingSession(
      actingToken: actingToken,
      expiresAtUtc: nowUtc.add(const Duration(minutes: 15)),
      stationId: station.id,
      staffMember: StationStaffMember(
        id: account.profile.id,
        displayName: account.profile.displayName,
        roles: StaffRole.values
            .where(account.profile.roles.contains)
            .toList(growable: false),
      ),
    );
  }
}
