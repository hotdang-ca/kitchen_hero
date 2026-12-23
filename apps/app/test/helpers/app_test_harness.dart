import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/alerts/chime_player.dart';
import 'package:kitchen_hero_app/src/app/kitchen_hero_app.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/offline/offline_queue_store.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

export 'package:kitchen_hero_app/src/alerts/chime_player.dart'
    show ChimePlayer, ChimePlayerScope, NoopChimePlayer, RecordingChimePlayer;
export 'package:kitchen_hero_app/src/auth/session_storage.dart'
    show InMemorySessionStorage;
export 'package:kitchen_hero_app/src/offline/offline_queue_store.dart'
    show InMemoryOfflineQueueStore, OfflineQueueStore, OfflineQueueStoreScope;

/// In-memory [KitchenHeroRealtimeSocket] fake for Seam 2 Flutter flow tests.
class FakeRealtimeSocket implements KitchenHeroRealtimeSocket {
  FakeRealtimeSocket({
    required this.token,
    required this.onClosed,
    this.respondToPings = true,
  });

  final String token;
  final void Function(FakeRealtimeSocket socket) onClosed;
  bool respondToPings;

  final StreamController<RealtimeServerMessage> _controller =
      StreamController<RealtimeServerMessage>.broadcast(sync: true);
  final List<RealtimeClientMessage> sentMessages = <RealtimeClientMessage>[];
  final Set<EventTopic> subscribedTopics = <EventTopic>{};
  bool isClosed = false;

  @override
  Stream<RealtimeServerMessage> get messages => _controller.stream;

  @override
  void send(RealtimeClientMessage message) {
    if (isClosed) {
      throw StateError('Cannot send on closed FakeRealtimeSocket.');
    }
    sentMessages.add(message);
    switch (message) {
      case SubscribeTopicsMessage(:final topics):
        subscribedTopics.addAll(topics);
        _emit(SubscribedMessage(topics: topics));
      case UnsubscribeTopicsMessage(:final topics):
        subscribedTopics.removeAll(topics);
        _emit(UnsubscribedMessage(topics: topics));
      case PingMessage():
        if (respondToPings) {
          _emit(PongMessage(timestampUtc: DateTime.utc(2026, 12, 9, 18)));
        }
    }
  }

  /// Delivers a server message to the connected Flutter client.
  void emitServerMessage(RealtimeServerMessage message) {
    _emit(message);
  }

  /// Simulates an unexpected transient network drop from the server side.
  void simulateDrop() {
    if (isClosed) return;
    isClosed = true;
    onClosed(this);
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    isClosed = true;
    onClosed(this);
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
  }

  void _emit(RealtimeServerMessage message) {
    if (!isClosed && !_controller.isClosed) {
      _controller.add(message);
    }
  }
}

class _FakeStaffAccount {
  _FakeStaffAccount({
    required this.profile,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.password,
    this.pin,
  });

  StaffMemberProfile profile;
  String? password;
  String? pin;
  final DateTime createdAtUtc;
  DateTime updatedAtUtc;

  StaffMemberSummary toSummary() {
    return StaffMemberSummary(
      id: profile.id,
      displayName: profile.displayName,
      email: profile.email,
      roles: StaffRole.values
          .where(profile.roles.contains)
          .toList(growable: false),
      isActive: profile.isActive,
      hasPassword: password != null && password!.isNotEmpty,
      hasPin: pin != null && pin!.isNotEmpty,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }
}

class _FakeRefreshTokenRecord {
  _FakeRefreshTokenRecord({
    required this.familyId,
    required this.staffMemberId,
    required this.token,
  });

  final String familyId;
  final String staffMemberId;
  final String token;
  bool revoked = false;
  bool expired = false;
  String? replacedByToken;
}

class _FakeAccessTokenRecord {
  _FakeAccessTokenRecord({
    required this.staffMemberId,
    required this.token,
  });

  final String staffMemberId;
  final String token;
  bool expired = false;
}

class _FakeActingTokenRecord {
  _FakeActingTokenRecord({
    required this.token,
    required this.stationId,
    required this.staffMemberId,
  });

  final String token;
  final String stationId;
  final String staffMemberId;
}

class _FakeMediaRecord {
  _FakeMediaRecord({
    required this.summary,
    required this.bytes,
  });

  final MediaObjectSummary summary;
  final Uint8List bytes;
}

class _FakeStationRecord {
  _FakeStationRecord({
    required this.id,
    required this.name,
    required this.defaultView,
    required this.idleTimeoutSeconds,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });

  final String id;
  String name;
  StationDefaultView defaultView;
  int idleTimeoutSeconds;
  final DateTime createdAtUtc;
  DateTime updatedAtUtc;
  String? pairingCodeNormalized;
  DateTime? pairingCodeExpiresAtUtc;
  bool pairingCodeExpired = false;
  String? deviceToken;
  DateTime? pairedAtUtc;
  DateTime? revokedAtUtc;
  final Map<String, int> failedPinAttemptsByStaffId = <String, int>{};

  int get totalFailedPinAttempts =>
      failedPinAttemptsByStaffId.values.fold<int>(0, (sum, n) => sum + n);

  StationSummary toSummary() {
    final status = revokedAtUtc != null
        ? StationStatus.revoked
        : (deviceToken != null ? StationStatus.active : StationStatus.unpaired);
    return StationSummary(
      id: id,
      name: name,
      defaultView: defaultView,
      idleTimeoutSeconds: idleTimeoutSeconds,
      status: status,
      pairedAtUtc: pairedAtUtc,
      revokedAtUtc: revokedAtUtc,
      pairingCodeExpiresAtUtc:
          pairingCodeExpired ? null : pairingCodeExpiresAtUtc,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }
}

/// In-memory transport fake at the Seam 2 API/WebSocket boundary.
class InMemoryKitchenHeroTransport implements KitchenHeroTransport {
  InMemoryKitchenHeroTransport.healthy({
    required ReadinessStatus readiness,
    LivenessStatus? liveness,
  })  : _readiness = readiness,
        _liveness = liveness ??
            LivenessStatus(
              status: HealthStatuses.ok,
              service: readiness.service,
              timestampUtc: readiness.timestampUtc,
            ),
        _readinessError = null;

  InMemoryKitchenHeroTransport.unavailable(ApiException exception)
      : _readiness = null,
        _liveness = LivenessStatus(
          status: HealthStatuses.ok,
          service: 'kitchen_hero_api',
          timestampUtc: DateTime.utc(2026, 12, 6, 12),
        ),
        _readinessError = exception;

  InMemoryKitchenHeroTransport.unreachable({
    String message = 'Connection refused',
  })  : _readiness = null,
        _liveness = null,
        _readinessError = ApiException(
          statusCode: 0,
          error: ApiError(
            code: ApiErrorCodes.networkError,
            message: message,
          ),
        );

  LivenessStatus? _liveness;
  ReadinessStatus? _readiness;
  ApiException? _readinessError;
  bool disposed = false;
  int logoutCount = 0;
  bool failAuthWithNetworkError = false;
  bool failRealtimeConnect = false;
  final Map<String, Vehicle> _vehiclesById = <String, Vehicle>{};
  final Map<String, ConditionReport> _conditionReportsById =
      <String, ConditionReport>{};
  final Map<String, Trip> _tripsById = <String, Trip>{};
  int _vehicleSequence = 0;
  int _conditionReportSequence = 0;
  int _tripSequence = 0;
  int _tripStopSequence = 0;
  bool respondToRealtimePings = true;
  int realtimeConnectCount = 0;
  final List<String> recordedIdempotencyKeys = <String>[];

  void _recordIdempotencyKey(String? idempotencyKey) {
    final trimmed = idempotencyKey?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      recordedIdempotencyKeys.add(trimmed);
    }
  }

  final List<FakeRealtimeSocket> _activeRealtimeSockets =
      <FakeRealtimeSocket>[];

  List<FakeRealtimeSocket> get activeRealtimeSockets =>
      List<FakeRealtimeSocket>.unmodifiable(_activeRealtimeSockets);

  final Map<String, _FakeStaffAccount> _accountsById =
      <String, _FakeStaffAccount>{};
  final Map<String, _FakeAccessTokenRecord> _accessTokens =
      <String, _FakeAccessTokenRecord>{};
  final Map<String, _FakeRefreshTokenRecord> _refreshTokens =
      <String, _FakeRefreshTokenRecord>{};
  final Map<String, _FakeStationRecord> _stationsById =
      <String, _FakeStationRecord>{};
  final Map<String, _FakeActingTokenRecord> _actingTokens =
      <String, _FakeActingTokenRecord>{};
  final Map<String, _FakeMediaRecord> _mediaById = <String, _FakeMediaRecord>{};
  final Map<String, ChecklistTemplate> _templatesById =
      <String, ChecklistTemplate>{};
  final Map<String, MenuItem> _menuItemsById = <String, MenuItem>{};
  final Map<String, CateringOrderDetail> _cateringOrdersById =
      <String, CateringOrderDetail>{};
  int _cateringOrderSequence = 1000;
  int _cateringOrderLineSequence = 0;
  int _packItemSequence = 0;
  int defaultColdLeadMinutes = 60;
  int defaultHotLeadMinutes = 30;
  final Map<String, ChecklistRunDetail> _runsById =
      <String, ChecklistRunDetail>{};
  final Map<String, List<ChecklistItemEvent>> _runEventsByRunId =
      <String, List<ChecklistItemEvent>>{};
  String fakeTodayBistroDate = '2026-07-06';
  String fakeBistroTimezone = 'America/Winnipeg';
  DateTime fakeNowUtc = DateTime.utc(2026, 7, 6, 14);
  int _tokenSequence = 0;
  int _staffSequence = 0;
  int _stationSequence = 0;
  int _mediaSequence = 0;
  int _templateSequence = 0;
  int _templateItemSequence = 0;
  int _menuItemSequence = 0;
  int _packRuleSequence = 0;
  int _runSequence = 0;
  int _runItemSequence = 0;
  int _eventSequence = 0;
  int pinMaxFailedAttempts = 5;
  int maxMediaUploadBytes = defaultMediaMaxBytes;

  List<MediaObjectSummary> get storedMedia =>
      _mediaById.values.map((record) => record.summary).toList(growable: false);

  void registerStaffMember(
    StaffMemberProfile profile, {
    String? password,
    String? pin,
  }) {
    final nowUtc = DateTime.utc(2026, 12, 6, 15, ++_staffSequence);
    _accountsById[profile.id] = _FakeStaffAccount(
      profile: profile,
      password: password,
      pin: pin,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
  }

  void markStaffMemberDeactivated(String staffMemberId) {
    final account = _accountsById[staffMemberId];
    if (account == null) return;
    account.profile = StaffMemberProfile(
      id: account.profile.id,
      displayName: account.profile.displayName,
      email: account.profile.email,
      roles: account.profile.roles,
      isActive: false,
    );
  }

  void expireAllAccessTokens() {
    for (final token in _accessTokens.values) {
      token.expired = true;
    }
  }

  void expireAllRefreshTokens() {
    for (final token in _refreshTokens.values) {
      token.expired = true;
    }
  }

  void expireAllPairingCodes() {
    for (final station in _stationsById.values) {
      if (station.pairingCodeNormalized != null) {
        station.pairingCodeExpired = true;
      }
    }
  }

  void setHealthy(ReadinessStatus readiness) {
    _readiness = readiness;
    _liveness = LivenessStatus(
      status: HealthStatuses.ok,
      service: readiness.service,
      timestampUtc: readiness.timestampUtc,
    );
    _readinessError = null;
  }

  void setUnavailable(ApiException exception) {
    _readiness = null;
    _readinessError = exception;
  }

  void setUnreachable({String message = 'Connection refused'}) {
    _readiness = null;
    _liveness = null;
    _readinessError = ApiException(
      statusCode: 0,
      error: ApiError(code: ApiErrorCodes.networkError, message: message),
    );
  }

  @override
  Future<LivenessStatus> checkLiveness() async {
    final liveness = _liveness;
    if (liveness != null) {
      return liveness;
    }
    throw _readinessError ??
        const ApiException(
          statusCode: 0,
          error: ApiError(
            code: ApiErrorCodes.networkError,
            message: 'Server unreachable',
          ),
        );
  }

  @override
  Future<ReadinessStatus> checkReadiness() async {
    if (_readinessError != null) {
      throw _readinessError!;
    }
    return _readiness!;
  }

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

  _FakeStationRecord _requireStationDeviceToken(String deviceToken) {
    if (failAuthWithNetworkError) {
      throw const ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Temporary network outage.',
        ),
      );
    }

    if (!deviceToken.startsWith(stationDeviceTokenPrefix)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.stationSessionRequired,
          message:
              'A paired Station device session is required for this endpoint.',
        ),
      );
    }

    for (final station in _stationsById.values) {
      if (station.deviceToken == deviceToken) {
        if (station.revokedAtUtc != null) {
          throw const ApiException(
            statusCode: 401,
            error: ApiError(
              code: ApiErrorCodes.tokenRevoked,
              message: 'Station device token has been revoked.',
            ),
          );
        }
        return station;
      }
    }

    throw const ApiException(
      statusCode: 401,
      error: ApiError(
        code: ApiErrorCodes.unauthenticated,
        message: 'Invalid Station device token.',
      ),
    );
  }

  _FakeStaffAccount _requireAdminAccessToken(String accessToken) {
    return _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin},
    );
  }

  _FakeStaffAccount _requireIndividualRoleAccessToken(
    String accessToken,
    Set<StaffRole> allowedRoles,
  ) {
    if (accessToken.startsWith(stationDeviceTokenPrefix)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.individualSessionRequired,
          message: 'An individual authenticated session is required for this '
              'endpoint; Station tokens are not permitted.',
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
    if (!account.profile.hasAnyRole(allowedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'You do not have permission to perform this action.',
        ),
      );
    }
    return account;
  }

  AuthSession _issueSession(
    StaffMemberProfile profile, {
    required String familyId,
  }) {
    final nowUtc = DateTime.utc(2026, 12, 6, 16);
    final accessToken = 'fake-access-${++_tokenSequence}';
    final refreshToken = 'fake-refresh-${++_tokenSequence}';

    _accessTokens[accessToken] = _FakeAccessTokenRecord(
      staffMemberId: profile.id,
      token: accessToken,
    );
    _refreshTokens[refreshToken] = _FakeRefreshTokenRecord(
      familyId: familyId,
      staffMemberId: profile.id,
      token: refreshToken,
    );

    return AuthSession(
      accessToken: accessToken,
      accessTokenExpiresAtUtc: nowUtc.add(const Duration(minutes: 15)),
      refreshToken: refreshToken,
      refreshTokenExpiresAtUtc: nowUtc.add(const Duration(days: 30)),
      staffMember: profile,
    );
  }

  @override
  Future<KitchenHeroRealtimeSocket> connectRealtime({
    required String token,
  }) async {
    realtimeConnectCount += 1;
    if (failRealtimeConnect || failAuthWithNetworkError) {
      throw const ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Unable to reach Kitchen Hero real-time hub.',
        ),
      );
    }

    if (token.startsWith(stationDeviceTokenPrefix)) {
      _requireStationDeviceToken(token);
    } else {
      final record = _accessTokens[token];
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
    }

    final socket = FakeRealtimeSocket(
      token: token,
      onClosed: _activeRealtimeSockets.remove,
      respondToPings: respondToRealtimePings,
    );
    _activeRealtimeSockets.add(socket);
    return socket;
  }

  /// Drops all active fake WebSocket connections to simulate a transient
  /// network outage or server restart.
  void simulateRealtimeDisconnectAll() {
    final sockets = List<FakeRealtimeSocket>.of(_activeRealtimeSockets);
    for (final socket in sockets) {
      socket.simulateDrop();
    }
  }

  /// Broadcasts [event] to all active fake WebSocket sockets subscribed to
  /// `event.topic`.
  void broadcastRealtimeEvent(RealtimeEventEnvelope event) {
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      if (socket.subscribedTopics.contains(event.topic)) {
        socket.emitServerMessage(EventServerMessage(event: event));
      }
    }
  }

  @override
  Future<MediaObjectSummary> uploadMedia({
    required String token,
    required MediaUploadRequest request,
    String? actingStaffToken,
    MediaImageCompressor? compressImage,
    MediaUploadProgressCallback? onProgress,
  }) async {
    onProgress?.call(0);
    final ({String staffMemberId, String? stationId}) attribution;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'A PIN-verified acting Staff Member is required for this '
                'Station action.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final actingAccount = _accountsById[actingRecord.staffMemberId];
      if (actingAccount == null || !actingAccount.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      attribution = (
        staffMemberId: actingAccount.profile.id,
        stationId: station.id,
      );
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      attribution = (
        staffMemberId: identity.staffMember.id,
        stationId: null,
      );
    }

    final prepared = (request.contentType.isImage && compressImage != null)
        ? await compressImage(request)
        : request;

    if (prepared.bytes.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Media upload payload cannot be empty.',
        ),
      );
    }
    if (prepared.bytes.length > maxMediaUploadBytes) {
      throw ApiException(
        statusCode: 413,
        error: ApiError(
          code: ApiErrorCodes.payloadTooLarge,
          message: 'Media upload exceeds maximum allowed size of '
              '$maxMediaUploadBytes bytes.',
          details: <String, Object?>{
            mediaMaxBytesDetailKey: maxMediaUploadBytes,
            mediaReceivedBytesDetailKey: prepared.bytes.length,
          },
        ),
      );
    }

    final mediaId = 'media-${++_mediaSequence}';
    final summary = MediaObjectSummary(
      id: mediaId,
      storageKey: 'media/2026/12/09/$mediaId.'
          '${prepared.contentType.fileExtension}',
      contentType: prepared.contentType,
      byteSize: prepared.bytes.length,
      staffMemberId: attribution.staffMemberId,
      stationId: attribution.stationId,
      createdAtUtc: DateTime.utc(2026, 12, 9, 20, _mediaSequence),
      downloadUrl: mediaContentPath(mediaId),
    );
    _mediaById[mediaId] = _FakeMediaRecord(
      summary: summary,
      bytes: Uint8List.fromList(prepared.bytes),
    );
    onProgress?.call(1);
    return summary;
  }

  @override
  Future<MediaObjectSummary> fetchMediaMetadata({
    required String token,
    required String mediaId,
  }) async {
    await _requireAnyAuthenticatedToken(token);
    final record = _mediaById[mediaId];
    if (record == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Media object not found.',
        ),
      );
    }
    return record.summary;
  }

  @override
  Future<DownloadedMedia> downloadMedia({
    required String token,
    required String mediaId,
  }) async {
    await _requireAnyAuthenticatedToken(token);
    final record = _mediaById[mediaId];
    if (record == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Media object not found.',
        ),
      );
    }
    return DownloadedMedia(
      mediaId: mediaId,
      contentType: record.summary.contentType,
      bytes: Uint8List.fromList(record.bytes),
    );
  }

  @override
  Future<List<ChecklistTemplate>> listChecklistTemplates({
    required String token,
    bool includeInactive = false,
  }) async {
    final List<ChecklistTemplate> visible;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      visible = _templatesById.values
          .where(
            (t) =>
                t.isActive &&
                (t.defaultStationId == station.id ||
                    t.assignedRoles.contains(viewRole)),
          )
          .toList();
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      final staff = identity.staffMember;
      final isPrivileged = staff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      if (isPrivileged) {
        visible = _templatesById.values
            .where((t) => includeInactive || t.isActive)
            .toList();
      } else {
        visible = _templatesById.values
            .where((t) => t.isActive && staff.hasAnyRole(t.assignedRoles))
            .toList();
      }
    }

    visible.sort((a, b) {
      if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
      final titleCompare =
          a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return titleCompare != 0 ? titleCompare : a.id.compareTo(b.id);
    });
    return List<ChecklistTemplate>.unmodifiable(visible);
  }

  @override
  Future<ChecklistTemplate> fetchChecklistTemplate({
    required String token,
    required String templateId,
  }) async {
    final existing = _templatesById[templateId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      final allowed = existing.isActive &&
          (existing.defaultStationId == station.id ||
              existing.assignedRoles.contains(viewRole));
      if (!allowed) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.forbidden,
            message:
                'You do not have permission to access this Checklist Template.',
          ),
        );
      }
      return existing;
    }

    final identity = await fetchCurrentIdentity(accessToken: token);
    final staff = identity.staffMember;
    final isPrivileged = staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged &&
        (!existing.isActive || !staff.hasAnyRole(existing.assignedRoles))) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message:
              'You do not have permission to access this Checklist Template.',
        ),
      );
    }
    return existing;
  }

  @override
  Future<ChecklistTemplate> createChecklistTemplate({
    required String accessToken,
    required CreateChecklistTemplateRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final validationError = validateChecklistTemplateInput(
      title: request.title,
      assignedRoles: request.assignedRoles,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
    );
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: validationError,
        ),
      );
    }

    final station = _resolveOptionalStation(request.defaultStationId);
    final id = 'template-${++_templateSequence}';
    final nowUtc = DateTime.utc(2026, 12, 9, 14, _templateSequence);
    final template = _buildFakeTemplate(
      id: id,
      title: request.title,
      description: request.description,
      assignedRoles: request.assignedRoles,
      station: station,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
      version: 1,
      isActive: true,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _templatesById[id] = template;
    return template;
  }

  @override
  Future<ChecklistTemplate> updateChecklistTemplate({
    required String accessToken,
    required String templateId,
    required UpdateChecklistTemplateRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final existing = _templatesById[templateId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }
    final validationError = validateChecklistTemplateInput(
      title: request.title,
      assignedRoles: request.assignedRoles,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
    );
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: validationError,
        ),
      );
    }

    final station = _resolveOptionalStation(request.defaultStationId);
    final updated = _buildFakeTemplate(
      id: existing.id,
      title: request.title,
      description: request.description,
      assignedRoles: request.assignedRoles,
      station: station,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
      version: existing.version + 1,
      isActive: existing.isActive,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: existing.updatedAtUtc.add(const Duration(minutes: 1)),
    );
    _templatesById[existing.id] = updated;
    return updated;
  }

  @override
  Future<ChecklistTemplate> deactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  }) async {
    _requireAdminAccessToken(accessToken);
    return _setFakeTemplateActive(templateId, isActive: false);
  }

  @override
  Future<ChecklistTemplate> reactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  }) async {
    _requireAdminAccessToken(accessToken);
    return _setFakeTemplateActive(templateId, isActive: true);
  }

  ChecklistTemplate _setFakeTemplateActive(
    String templateId, {
    required bool isActive,
  }) {
    final existing = _templatesById[templateId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }
    final updated = ChecklistTemplate(
      id: existing.id,
      title: existing.title,
      description: existing.description,
      assignedRoles: existing.assignedRoles,
      defaultStationId: existing.defaultStationId,
      defaultStationName: existing.defaultStationName,
      scheduleType: existing.scheduleType,
      openTime: existing.openTime,
      dueTime: existing.dueTime,
      weeklyDays: existing.weeklyDays,
      version: existing.version,
      isActive: isActive,
      items: existing.items,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: existing.updatedAtUtc.add(const Duration(minutes: 1)),
    );
    _templatesById[existing.id] = updated;
    return updated;
  }

  _FakeStationRecord? _resolveOptionalStation(String? stationId) {
    final trimmed = stationId?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final station = _stationsById[trimmed];
    if (station == null) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Default Station was not found.',
        ),
      );
    }
    return station;
  }

  ChecklistTemplate _buildFakeTemplate({
    required String id,
    required String title,
    required String? description,
    required List<StaffRole> assignedRoles,
    required _FakeStationRecord? station,
    required ChecklistScheduleType scheduleType,
    required String? openTime,
    required String? dueTime,
    required List<int>? weeklyDays,
    required List<ChecklistTemplateItemInput> items,
    required int version,
    required bool isActive,
    required DateTime createdAtUtc,
    required DateTime updatedAtUtc,
  }) {
    final trimmedDesc = description?.trim();
    final roleSet = assignedRoles.toSet();
    final orderedRoles =
        StaffRole.values.where(roleSet.contains).toList(growable: false);
    final sortedDays = scheduleType == ChecklistScheduleType.weekly
        ? (weeklyDays!.toSet().toList()..sort())
        : null;

    final builtItems = <ChecklistTemplateItem>[
      for (var i = 0; i < items.length; i++)
        ChecklistTemplateItem(
          id: 'tpl-item-${++_templateItemSequence}',
          sortOrder: i,
          label: items[i].label.trim(),
          itemType: items[i].itemType,
          measurementUnit: items[i].itemType == ChecklistItemType.measurement
              ? items[i].measurementUnit!.trim()
              : null,
          minValue: items[i].itemType == ChecklistItemType.measurement
              ? items[i].minValue
              : null,
          maxValue: items[i].itemType == ChecklistItemType.measurement
              ? items[i].maxValue
              : null,
          photoRequirement: items[i].photoRequirement,
          isRequired: items[i].isRequired,
        ),
    ];

    return ChecklistTemplate(
      id: id,
      title: title.trim(),
      description:
          (trimmedDesc == null || trimmedDesc.isEmpty) ? null : trimmedDesc,
      assignedRoles: orderedRoles,
      defaultStationId: station?.id,
      defaultStationName: station?.name,
      scheduleType: scheduleType,
      openTime: scheduleType.requiresTimeWindow ? openTime?.trim() : null,
      dueTime: scheduleType.requiresTimeWindow ? dueTime?.trim() : null,
      weeklyDays: sortedDays,
      version: version,
      isActive: isActive,
      items: builtItems,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }

  /// Seeds a Checklist Run directly into the in-memory fake (e.g. scheduled
  /// runs or historical prior-day runs) and optionally broadcasts a real-time
  /// `checklist.run_created` event to connected `checklists` subscribers.
  ChecklistRunDetail seedChecklistRun({
    required ChecklistTemplate template,
    ChecklistRunType runType = ChecklistRunType.scheduled,
    String? scheduledDate,
    ChecklistRunStatus status = ChecklistRunStatus.open,
    DateTime? dueAtUtc,
    DateTime? completedAtUtc,
    int resolvedRequiredItemsCount = 0,
    bool broadcast = false,
  }) {
    final runId = 'run-${++_runSequence}';
    final date = scheduledDate ?? fakeTodayBistroDate;
    final openedAt = fakeNowUtc;
    var resolvedSoFar = 0;
    final items = <ChecklistRunItem>[
      for (final tplItem in template.items)
        () {
          final shouldResolve =
              tplItem.isRequired && resolvedSoFar < resolvedRequiredItemsCount;
          if (shouldResolve) {
            resolvedSoFar += 1;
          }
          final state = shouldResolve
              ? (tplItem.itemType == ChecklistItemType.measurement
                  ? ChecklistRunItemState.measured
                  : ChecklistRunItemState.checked)
              : ChecklistRunItemState.pending;
          return ChecklistRunItem(
            id: 'run-item-${++_runItemSequence}',
            runId: runId,
            templateItemId: tplItem.id,
            sortOrder: tplItem.sortOrder,
            label: tplItem.label,
            itemType: tplItem.itemType,
            measurementUnit: tplItem.measurementUnit,
            minValue: tplItem.minValue,
            maxValue: tplItem.maxValue,
            photoRequirement: tplItem.photoRequirement,
            isRequired: tplItem.isRequired,
            state: state,
            measurementValue:
                state == ChecklistRunItemState.measured ? 2.0 : null,
            isOutOfRange: false,
          );
        }(),
    ];

    final requiredCount = items.where((i) => i.isRequired).length;
    final resolvedRequiredCount =
        items.where((i) => i.isRequired && i.state.isResolved).length;

    final summary = ChecklistRunSummary(
      id: runId,
      templateId: template.id,
      templateVersion: template.version,
      title: template.title,
      description: template.description,
      defaultStationId: template.defaultStationId,
      defaultStationName: template.defaultStationName,
      assignedRoles: template.assignedRoles,
      runType: runType,
      scheduledDate: date,
      status: status,
      openedAtUtc: openedAt,
      dueAtUtc: dueAtUtc,
      completedAtUtc: completedAtUtc ??
          (status.isCompleted
              ? openedAt.add(const Duration(minutes: 15))
              : null),
      totalItemsCount: items.length,
      requiredItemsCount: requiredCount,
      resolvedRequiredItemsCount: resolvedRequiredCount,
      createdAtUtc: openedAt,
      updatedAtUtc: openedAt,
    );
    final detail = ChecklistRunDetail(run: summary, items: items);
    _runsById[runId] = detail;

    if (broadcast) {
      broadcastChecklistEvent(
        eventType: RealtimeEventTypes.checklistRunCreated,
        run: summary,
      );
    }
    return detail;
  }

  /// Transitions an existing seeded Checklist Run to `overdue` and broadcasts
  /// `checklist.run_overdue` to connected `checklists` WebSocket subscribers.
  ChecklistRunDetail markChecklistRunOverdue(
    String runId, {
    bool broadcast = true,
  }) {
    final existing = _runsById[runId]!;
    final updatedSummary = ChecklistRunSummary(
      id: existing.run.id,
      templateId: existing.run.templateId,
      templateVersion: existing.run.templateVersion,
      title: existing.run.title,
      description: existing.run.description,
      defaultStationId: existing.run.defaultStationId,
      defaultStationName: existing.run.defaultStationName,
      assignedRoles: existing.run.assignedRoles,
      runType: existing.run.runType,
      scheduledDate: existing.run.scheduledDate,
      status: ChecklistRunStatus.overdue,
      openedAtUtc: existing.run.openedAtUtc,
      dueAtUtc: existing.run.dueAtUtc,
      startedByStaffMemberId: existing.run.startedByStaffMemberId,
      startedByStaffMemberName: existing.run.startedByStaffMemberName,
      startedAtStationId: existing.run.startedAtStationId,
      totalItemsCount: existing.run.totalItemsCount,
      requiredItemsCount: existing.run.requiredItemsCount,
      resolvedRequiredItemsCount: existing.run.resolvedRequiredItemsCount,
      outOfRangeItemsCount: existing.run.outOfRangeItemsCount,
      createdAtUtc: existing.run.createdAtUtc,
      updatedAtUtc: fakeNowUtc,
    );
    final updated = ChecklistRunDetail(
      run: updatedSummary,
      items: existing.items,
    );
    _runsById[runId] = updated;
    if (broadcast) {
      broadcastChecklistEvent(
        eventType: RealtimeEventTypes.checklistRunOverdue,
        run: updatedSummary,
      );
    }
    return updated;
  }

  /// Broadcasts a typed `checklists` topic event to all connected sockets
  /// subscribed to [EventTopic.checklists].
  void broadcastChecklistEvent({
    required String eventType,
    required ChecklistRunSummary run,
  }) {
    final envelope = RealtimeEventEnvelope(
      id: 'evt-${++_eventSequence}',
      topic: EventTopic.checklists,
      eventType: eventType,
      timestampUtc: fakeNowUtc,
      payload: <String, Object?>{
        'runId': run.id,
        'templateId': run.templateId,
        'title': run.title,
        'runType': run.runType.wireValue,
        'scheduledDate': run.scheduledDate,
        'status': run.status.wireValue,
        'assignedRoles':
            run.assignedRoles.map((r) => r.wireValue).toList(growable: false),
        if (run.defaultStationId != null)
          'defaultStationId': run.defaultStationId,
        if (run.dueAtUtc != null)
          'dueAtUtc': run.dueAtUtc!.toUtc().toIso8601String(),
      },
    );
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      if (socket.subscribedTopics.contains(EventTopic.checklists)) {
        socket.emitServerMessage(EventServerMessage(event: envelope));
      }
    }
  }

  @override
  Future<ChecklistRunListResponse> listChecklistRuns({
    required String token,
    String? date,
  }) async {
    final trimmedDate = date?.trim();
    if (trimmedDate != null &&
        trimmedDate.isNotEmpty &&
        !isValidChecklistDate(trimmedDate)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Query parameter "date" must be a valid calendar date in '
              'YYYY-MM-DD format.',
        ),
      );
    }

    final targetDate = (trimmedDate == null || trimmedDate.isEmpty)
        ? fakeTodayBistroDate
        : trimmedDate;

    final List<ChecklistRunSummary> visible;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      visible = _runsById.values
          .map((d) => d.run)
          .where(
            (r) =>
                r.scheduledDate == targetDate &&
                (r.defaultStationId == station.id ||
                    r.assignedRoles.contains(viewRole)),
          )
          .toList();
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      final staff = identity.staffMember;
      final isPrivileged = staff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      visible = _runsById.values
          .map((d) => d.run)
          .where(
            (r) =>
                r.scheduledDate == targetDate &&
                (isPrivileged || staff.hasAnyRole(r.assignedRoles)),
          )
          .toList();
    }

    int statusOrder(ChecklistRunStatus status) {
      return switch (status) {
        ChecklistRunStatus.overdue => 0,
        ChecklistRunStatus.open => 1,
        ChecklistRunStatus.completed => 2,
        ChecklistRunStatus.completedLate => 3,
      };
    }

    visible.sort((a, b) {
      final sCmp = statusOrder(a.status).compareTo(statusOrder(b.status));
      if (sCmp != 0) return sCmp;
      if (a.dueAtUtc != null && b.dueAtUtc != null) {
        final dCmp = a.dueAtUtc!.compareTo(b.dueAtUtc!);
        if (dCmp != 0) return dCmp;
      } else if (a.dueAtUtc != null) {
        return -1;
      } else if (b.dueAtUtc != null) {
        return 1;
      }
      final oCmp = a.openedAtUtc.compareTo(b.openedAtUtc);
      if (oCmp != 0) return oCmp;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    return ChecklistRunListResponse(
      date: targetDate,
      todayDate: fakeTodayBistroDate,
      bistroTimezone: fakeBistroTimezone,
      runs: List<ChecklistRunSummary>.unmodifiable(visible),
    );
  }

  @override
  Future<ChecklistRunDetail> fetchChecklistRun({
    required String token,
    required String runId,
  }) async {
    final detail = _runsById[runId];
    if (detail == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      final allowed = detail.run.defaultStationId == station.id ||
          detail.run.assignedRoles.contains(viewRole);
      if (!allowed) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.forbidden,
            message: 'You do not have permission to access this Checklist Run.',
          ),
        );
      }
      return detail;
    }

    final identity = await fetchCurrentIdentity(accessToken: token);
    final staff = identity.staffMember;
    final isPrivileged = staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !staff.hasAnyRole(detail.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'You do not have permission to access this Checklist Run.',
        ),
      );
    }
    return detail;
  }

  @override
  Future<ChecklistRunDetail> startAdHocChecklistRun({
    required String token,
    required StartAdHocChecklistRunRequest request,
    String? actingStaffToken,
  }) async {
    late final StaffMemberProfile actingStaff;
    String? stationId;

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'An acting Staff Member PIN verification is required.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      actingStaff = account.profile;
      stationId = station.id;
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      actingStaff = identity.staffMember;
    }

    final template = _templatesById[request.templateId];
    if (template == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }

    final isPrivileged = actingStaff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !actingStaff.hasAnyRole(template.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message:
              'Your assigned Roles do not permit starting a Checklist Run from '
              'this Checklist Template.',
        ),
      );
    }
    if (!template.isActive) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.templateInactive,
          message: 'Cannot start a Checklist Run from an inactive Checklist '
              'Template.',
        ),
      );
    }

    final runId = 'run-${++_runSequence}';
    final items = template.items
        .map(
          (tplItem) => ChecklistRunItem(
            id: 'run-item-${++_runItemSequence}',
            runId: runId,
            templateItemId: tplItem.id,
            sortOrder: tplItem.sortOrder,
            label: tplItem.label,
            itemType: tplItem.itemType,
            measurementUnit: tplItem.measurementUnit,
            minValue: tplItem.minValue,
            maxValue: tplItem.maxValue,
            photoRequirement: tplItem.photoRequirement,
            isRequired: tplItem.isRequired,
            state: ChecklistRunItemState.pending,
            isOutOfRange: false,
          ),
        )
        .toList(growable: false);
    final summary = ChecklistRunSummary(
      id: runId,
      templateId: template.id,
      templateVersion: template.version,
      title: template.title,
      description: template.description,
      defaultStationId: template.defaultStationId,
      defaultStationName: template.defaultStationName,
      assignedRoles: template.assignedRoles,
      runType: ChecklistRunType.adHoc,
      scheduledDate: fakeTodayBistroDate,
      status: ChecklistRunStatus.open,
      openedAtUtc: fakeNowUtc,
      dueAtUtc: request.dueAtUtc?.toUtc(),
      startedByStaffMemberId: actingStaff.id,
      startedByStaffMemberName: actingStaff.displayName,
      startedAtStationId: stationId,
      totalItemsCount: items.length,
      requiredItemsCount: items.where((i) => i.isRequired).length,
      resolvedRequiredItemsCount: 0,
      createdAtUtc: fakeNowUtc,
      updatedAtUtc: fakeNowUtc,
    );
    final detail = ChecklistRunDetail(run: summary, items: items);
    _runsById[runId] = detail;
    broadcastChecklistEvent(
      eventType: RealtimeEventTypes.checklistRunCreated,
      run: summary,
    );
    return detail;
  }

  @override
  Future<ChecklistRunDetail> updateChecklistRunItem({
    required String token,
    required String runId,
    required String itemId,
    required UpdateChecklistRunItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    late final StaffMemberProfile actingStaff;
    String? stationId;
    String? stationName;

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'An acting Staff Member PIN verification is required.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      actingStaff = account.profile;
      stationId = station.id;
      stationName = station.name;
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      actingStaff = identity.staffMember;
    }

    final existing = _runsById[runId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    final isPrivileged = actingStaff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !actingStaff.hasAnyRole(existing.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Your assigned Roles do not permit updating items on this '
              'Checklist Run.',
        ),
      );
    }

    if (existing.run.status.isCompleted &&
        existing.run.scheduledDate.compareTo(fakeTodayBistroDate) < 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.checklistRunLocked,
          message:
              'Completed Checklist Runs from prior business days are locked '
              'read-only.',
        ),
      );
    }

    final itemIndex = existing.items.indexWhere((i) => i.id == itemId);
    if (itemIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }

    final currentItem = existing.items[itemIndex];
    final validationError = validateChecklistRunItemUpdate(
      itemType: currentItem.itemType,
      request: request,
    );
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: validationError,
        ),
      );
    }

    if (currentItem.photoRequirement == ChecklistPhotoRequirement.required &&
        (request.state == ChecklistRunItemState.checked ||
            request.state == ChecklistRunItemState.measured) &&
        currentItem.photos.isEmpty) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.photoRequired,
          message:
              'At least one photo is required before completing this item.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(seconds: ++_eventSequence));
    final trimmedNote = request.note?.trim();
    final normalizedNote =
        (trimmedNote == null || trimmedNote.isEmpty) ? null : trimmedNote;
    final trimmedReason = request.reason?.trim();
    final normalizedReason =
        (trimmedReason == null || trimmedReason.isEmpty) ? null : trimmedReason;
    final naReason = request.state == ChecklistRunItemState.notApplicable
        ? normalizedReason
        : null;
    final newMeasurementValue = request.state == ChecklistRunItemState.measured
        ? request.measurementValue
        : null;
    final isOutOfRange = newMeasurementValue != null &&
        isChecklistMeasurementOutOfRange(
          value: newMeasurementValue,
          minValue: currentItem.minValue,
          maxValue: currentItem.maxValue,
        );

    final updatedItem = ChecklistRunItem(
      id: currentItem.id,
      runId: currentItem.runId,
      templateItemId: currentItem.templateItemId,
      sortOrder: currentItem.sortOrder,
      label: currentItem.label,
      itemType: currentItem.itemType,
      measurementUnit: currentItem.measurementUnit,
      minValue: currentItem.minValue,
      maxValue: currentItem.maxValue,
      photoRequirement: currentItem.photoRequirement,
      isRequired: currentItem.isRequired,
      state: request.state,
      measurementValue: newMeasurementValue,
      isOutOfRange: isOutOfRange,
      note: normalizedNote,
      naReason: naReason,
      updatedByStaffMemberId: actingStaff.id,
      updatedByStaffMemberName: actingStaff.displayName,
      updatedAtStationId: stationId,
      updatedAtStationName: stationName,
      updatedAtUtc: nowUtc,
      photos: currentItem.photos,
    );

    final updatedItems = List<ChecklistRunItem>.of(existing.items);
    updatedItems[itemIndex] = updatedItem;

    final totalCount = updatedItems.length;
    final resolvedTotal = updatedItems.where((i) => i.state.isResolved).length;
    final requiredCount = updatedItems.where((i) => i.isRequired).length;
    final resolvedRequired =
        updatedItems.where((i) => i.isRequired && i.state.isResolved).length;
    final outOfRangeCount = updatedItems.where((i) => i.isOutOfRange).length;

    final allRequiredResolved = requiredCount > 0
        ? resolvedRequired == requiredCount
        : (totalCount > 0 && resolvedTotal == totalCount);
    final dueAt = existing.run.dueAtUtc;
    final isPastDue = dueAt != null && !nowUtc.isBefore(dueAt);

    final ChecklistRunStatus nextStatus;
    final DateTime? nextCompletedAt;
    if (allRequiredResolved) {
      if (existing.run.status.isCompleted) {
        nextStatus = existing.run.status;
        nextCompletedAt = existing.run.completedAtUtc ?? nowUtc;
      } else {
        final isLate =
            existing.run.status == ChecklistRunStatus.overdue || isPastDue;
        nextStatus = isLate
            ? ChecklistRunStatus.completedLate
            : ChecklistRunStatus.completed;
        nextCompletedAt = nowUtc;
      }
    } else {
      nextCompletedAt = null;
      if (existing.run.status.isCompleted) {
        nextStatus =
            isPastDue ? ChecklistRunStatus.overdue : ChecklistRunStatus.open;
      } else {
        nextStatus =
            (existing.run.status == ChecklistRunStatus.overdue || isPastDue)
                ? ChecklistRunStatus.overdue
                : ChecklistRunStatus.open;
      }
    }

    final updatedSummary = ChecklistRunSummary(
      id: existing.run.id,
      templateId: existing.run.templateId,
      templateVersion: existing.run.templateVersion,
      title: existing.run.title,
      description: existing.run.description,
      defaultStationId: existing.run.defaultStationId,
      defaultStationName: existing.run.defaultStationName,
      assignedRoles: existing.run.assignedRoles,
      runType: existing.run.runType,
      scheduledDate: existing.run.scheduledDate,
      status: nextStatus,
      openedAtUtc: existing.run.openedAtUtc,
      dueAtUtc: existing.run.dueAtUtc,
      completedAtUtc: nextCompletedAt,
      startedByStaffMemberId: existing.run.startedByStaffMemberId,
      startedByStaffMemberName: existing.run.startedByStaffMemberName,
      startedAtStationId: existing.run.startedAtStationId,
      totalItemsCount: totalCount,
      requiredItemsCount: requiredCount,
      resolvedRequiredItemsCount: resolvedRequired,
      outOfRangeItemsCount: outOfRangeCount,
      createdAtUtc: existing.run.createdAtUtc,
      updatedAtUtc: nowUtc,
    );

    final updatedDetail = ChecklistRunDetail(
      run: updatedSummary,
      items: List<ChecklistRunItem>.unmodifiable(updatedItems),
    );
    _runsById[runId] = updatedDetail;

    final auditEvent = ChecklistItemEvent(
      id: 'item-evt-${++_eventSequence}',
      runId: runId,
      runItemId: itemId,
      itemLabel: currentItem.label,
      eventType: ChecklistItemEventType.stateChanged,
      previousState: currentItem.state,
      newState: request.state,
      previousMeasurementValue: currentItem.measurementValue,
      newMeasurementValue: newMeasurementValue,
      measurementUnit: currentItem.measurementUnit,
      reason: normalizedReason,
      note: normalizedNote,
      staffMemberId: actingStaff.id,
      staffMemberName: actingStaff.displayName,
      stationId: stationId,
      stationName: stationName,
      occurredAtUtc: nowUtc,
    );
    _runEventsByRunId
        .putIfAbsent(runId, () => <ChecklistItemEvent>[])
        .add(auditEvent);

    broadcastRealtimeEvent(
      RealtimeEventEnvelope(
        id: 'ws-evt-${++_eventSequence}',
        topic: EventTopic.checklists,
        eventType: RealtimeEventTypes.checklistItemUpdated,
        timestampUtc: nowUtc,
        payload: <String, Object?>{
          'runId': runId,
          'itemId': itemId,
          'runTitle': updatedSummary.title,
          'runStatus': updatedSummary.status.wireValue,
          'resolvedRequiredItemsCount':
              updatedSummary.resolvedRequiredItemsCount,
          'requiredItemsCount': updatedSummary.requiredItemsCount,
          'outOfRangeItemsCount': updatedSummary.outOfRangeItemsCount,
          'previousState': currentItem.state.wireValue,
          'newState': request.state.wireValue,
          if (newMeasurementValue != null)
            'measurementValue': newMeasurementValue,
          'isOutOfRange': isOutOfRange,
          'staffMemberId': actingStaff.id,
          'staffMemberName': actingStaff.displayName,
          if (stationId != null) 'stationId': stationId,
          'occurredAtUtc': nowUtc.toIso8601String(),
        },
      ),
    );

    if (isOutOfRange) {
      broadcastRealtimeEvent(
        RealtimeEventEnvelope(
          id: 'ws-evt-${++_eventSequence}',
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertMeasurementOutOfRange,
          timestampUtc: nowUtc,
          payload: <String, Object?>{
            'runId': runId,
            'runTitle': updatedSummary.title,
            'itemId': itemId,
            'itemLabel': currentItem.label,
            'measurementValue': newMeasurementValue,
            if (currentItem.measurementUnit != null)
              'measurementUnit': currentItem.measurementUnit,
            if (currentItem.minValue != null) 'minValue': currentItem.minValue,
            if (currentItem.maxValue != null) 'maxValue': currentItem.maxValue,
            'staffMemberId': actingStaff.id,
            'staffMemberName': actingStaff.displayName,
            if (stationId != null) 'stationId': stationId,
            'occurredAtUtc': nowUtc.toIso8601String(),
          },
        ),
      );
    }

    return updatedDetail;
  }

  @override
  Future<List<ChecklistItemEvent>> fetchChecklistRunEvents({
    required String token,
    required String runId,
    String? itemId,
  }) async {
    await fetchChecklistRun(token: token, runId: runId);
    final events = _runEventsByRunId[runId] ?? const <ChecklistItemEvent>[];
    final trimmedItemId = itemId?.trim();
    if (trimmedItemId == null || trimmedItemId.isEmpty) {
      return List<ChecklistItemEvent>.unmodifiable(events);
    }
    return List<ChecklistItemEvent>.unmodifiable(
      events.where((e) => e.runItemId == trimmedItemId),
    );
  }

  @override
  Future<List<ChecklistRunItemPhoto>> listChecklistRunItemPhotos({
    required String token,
    required String runId,
    required String itemId,
  }) async {
    final detail = await fetchChecklistRun(token: token, runId: runId);
    final item = detail.items.where((i) => i.id == itemId).firstOrNull;
    if (item == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }
    return item.photos;
  }

  @override
  Future<ChecklistRunDetail> attachChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required AttachChecklistRunItemPhotoRequest request,
    String? actingStaffToken,
  }) async {
    final acting = await _resolveActingStaff(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final existing = _runsById[runId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    final isPrivileged = acting.staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !acting.staff.hasAnyRole(existing.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Your assigned Roles do not permit attaching photos on '
              'this Checklist Run.',
        ),
      );
    }

    if (existing.run.status.isCompleted &&
        existing.run.scheduledDate.compareTo(fakeTodayBistroDate) < 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.checklistRunLocked,
          message:
              'Completed Checklist Runs from prior business days are locked '
              'read-only.',
        ),
      );
    }

    final itemIndex = existing.items.indexWhere((i) => i.id == itemId);
    if (itemIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }

    final currentItem = existing.items[itemIndex];
    if (currentItem.photoRequirement == ChecklistPhotoRequirement.none) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'This Checklist Run item does not accept photo attachments.',
        ),
      );
    }

    final media = _mediaById[request.mediaObjectId];
    if (media == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Media object not found.',
        ),
      );
    }
    if (!media.summary.contentType.isImage) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message:
              'Only image media objects (JPEG, PNG, or WebP) can be attached '
              'as Checklist Run item photos.',
        ),
      );
    }

    if (currentItem.photos
        .any((photo) => photo.mediaObjectId == request.mediaObjectId)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'This photo is already attached to the Checklist Run item.',
        ),
      );
    }
    if (currentItem.photos.length >= maxChecklistRunItemPhotos) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.photoLimitExceeded,
          message:
              'Cannot attach more than $maxChecklistRunItemPhotos photos to a '
              'single Checklist Run item.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(seconds: ++_eventSequence));
    final photo = ChecklistRunItemPhoto(
      id: 'item-photo-${++_eventSequence}',
      runItemId: itemId,
      mediaObjectId: media.summary.id,
      contentType: media.summary.contentType,
      byteSize: media.summary.byteSize,
      downloadUrl: media.summary.downloadUrl,
      attachedByStaffMemberId: acting.staff.id,
      attachedByStaffMemberName: acting.staff.displayName,
      attachedAtStationId: acting.stationId,
      attachedAtStationName: acting.stationName,
      attachedAtUtc: nowUtc,
    );

    final updatedItem = ChecklistRunItem(
      id: currentItem.id,
      runId: currentItem.runId,
      templateItemId: currentItem.templateItemId,
      sortOrder: currentItem.sortOrder,
      label: currentItem.label,
      itemType: currentItem.itemType,
      measurementUnit: currentItem.measurementUnit,
      minValue: currentItem.minValue,
      maxValue: currentItem.maxValue,
      photoRequirement: currentItem.photoRequirement,
      isRequired: currentItem.isRequired,
      state: currentItem.state,
      measurementValue: currentItem.measurementValue,
      isOutOfRange: currentItem.isOutOfRange,
      note: currentItem.note,
      naReason: currentItem.naReason,
      updatedByStaffMemberId: currentItem.updatedByStaffMemberId,
      updatedByStaffMemberName: currentItem.updatedByStaffMemberName,
      updatedAtStationId: currentItem.updatedAtStationId,
      updatedAtStationName: currentItem.updatedAtStationName,
      updatedAtUtc: currentItem.updatedAtUtc,
      photos: List<ChecklistRunItemPhoto>.unmodifiable(
        <ChecklistRunItemPhoto>[...currentItem.photos, photo],
      ),
    );
    final updatedItems = List<ChecklistRunItem>.of(existing.items);
    updatedItems[itemIndex] = updatedItem;

    final updatedDetail = ChecklistRunDetail(
      run: existing.run,
      items: List<ChecklistRunItem>.unmodifiable(updatedItems),
    );
    _runsById[runId] = updatedDetail;

    _runEventsByRunId.putIfAbsent(runId, () => <ChecklistItemEvent>[]).add(
          ChecklistItemEvent(
            id: 'item-evt-${++_eventSequence}',
            runId: runId,
            runItemId: itemId,
            itemLabel: currentItem.label,
            eventType: ChecklistItemEventType.photoAdded,
            mediaObjectId: media.summary.id,
            staffMemberId: acting.staff.id,
            staffMemberName: acting.staff.displayName,
            stationId: acting.stationId,
            stationName: acting.stationName,
            occurredAtUtc: nowUtc,
          ),
        );

    broadcastRealtimeEvent(
      RealtimeEventEnvelope(
        id: 'ws-evt-${++_eventSequence}',
        topic: EventTopic.checklists,
        eventType: RealtimeEventTypes.checklistItemUpdated,
        timestampUtc: nowUtc,
        payload: <String, Object?>{
          'runId': runId,
          'itemId': itemId,
          'runTitle': existing.run.title,
          'runStatus': existing.run.status.wireValue,
          'eventType': ChecklistItemEventType.photoAdded.wireValue,
          'mediaObjectId': media.summary.id,
          'photoCount': updatedItem.photos.length,
          'staffMemberId': acting.staff.id,
          'staffMemberName': acting.staff.displayName,
          if (acting.stationId != null) 'stationId': acting.stationId,
          'occurredAtUtc': nowUtc.toIso8601String(),
        },
      ),
    );

    return updatedDetail;
  }

  @override
  Future<ChecklistRunDetail> removeChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required String photoId,
    String? actingStaffToken,
  }) async {
    final acting = await _resolveActingStaff(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final existing = _runsById[runId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    final isPrivileged = acting.staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !acting.staff.hasAnyRole(existing.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Your assigned Roles do not permit removing photos on '
              'this Checklist Run.',
        ),
      );
    }

    if (existing.run.status.isCompleted &&
        existing.run.scheduledDate.compareTo(fakeTodayBistroDate) < 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.checklistRunLocked,
          message:
              'Completed Checklist Runs from prior business days are locked '
              'read-only.',
        ),
      );
    }

    final itemIndex = existing.items.indexWhere((i) => i.id == itemId);
    if (itemIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }

    final currentItem = existing.items[itemIndex];
    final targetPhoto =
        currentItem.photos.where((p) => p.id == photoId).firstOrNull;
    if (targetPhoto == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item photo not found.',
        ),
      );
    }

    if (currentItem.photoRequirement == ChecklistPhotoRequirement.required &&
        (currentItem.state == ChecklistRunItemState.checked ||
            currentItem.state == ChecklistRunItemState.measured) &&
        currentItem.photos.length <= 1) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.photoRequired,
          message: 'Cannot remove the final remaining photo while this '
              'required-photo item is checked or measured.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(seconds: ++_eventSequence));
    final remainingPhotos = currentItem.photos
        .where((p) => p.id != photoId)
        .toList(growable: false);
    final updatedItem = ChecklistRunItem(
      id: currentItem.id,
      runId: currentItem.runId,
      templateItemId: currentItem.templateItemId,
      sortOrder: currentItem.sortOrder,
      label: currentItem.label,
      itemType: currentItem.itemType,
      measurementUnit: currentItem.measurementUnit,
      minValue: currentItem.minValue,
      maxValue: currentItem.maxValue,
      photoRequirement: currentItem.photoRequirement,
      isRequired: currentItem.isRequired,
      state: currentItem.state,
      measurementValue: currentItem.measurementValue,
      isOutOfRange: currentItem.isOutOfRange,
      note: currentItem.note,
      naReason: currentItem.naReason,
      updatedByStaffMemberId: currentItem.updatedByStaffMemberId,
      updatedByStaffMemberName: currentItem.updatedByStaffMemberName,
      updatedAtStationId: currentItem.updatedAtStationId,
      updatedAtStationName: currentItem.updatedAtStationName,
      updatedAtUtc: currentItem.updatedAtUtc,
      photos: remainingPhotos,
    );
    final updatedItems = List<ChecklistRunItem>.of(existing.items);
    updatedItems[itemIndex] = updatedItem;

    final updatedDetail = ChecklistRunDetail(
      run: existing.run,
      items: List<ChecklistRunItem>.unmodifiable(updatedItems),
    );
    _runsById[runId] = updatedDetail;

    _runEventsByRunId.putIfAbsent(runId, () => <ChecklistItemEvent>[]).add(
          ChecklistItemEvent(
            id: 'item-evt-${++_eventSequence}',
            runId: runId,
            runItemId: itemId,
            itemLabel: currentItem.label,
            eventType: ChecklistItemEventType.photoRemoved,
            mediaObjectId: targetPhoto.mediaObjectId,
            staffMemberId: acting.staff.id,
            staffMemberName: acting.staff.displayName,
            stationId: acting.stationId,
            stationName: acting.stationName,
            occurredAtUtc: nowUtc,
          ),
        );

    broadcastRealtimeEvent(
      RealtimeEventEnvelope(
        id: 'ws-evt-${++_eventSequence}',
        topic: EventTopic.checklists,
        eventType: RealtimeEventTypes.checklistItemUpdated,
        timestampUtc: nowUtc,
        payload: <String, Object?>{
          'runId': runId,
          'itemId': itemId,
          'runTitle': existing.run.title,
          'runStatus': existing.run.status.wireValue,
          'eventType': ChecklistItemEventType.photoRemoved.wireValue,
          'mediaObjectId': targetPhoto.mediaObjectId,
          'photoCount': remainingPhotos.length,
          'staffMemberId': acting.staff.id,
          'staffMemberName': acting.staff.displayName,
          if (acting.stationId != null) 'stationId': acting.stationId,
          'occurredAtUtc': nowUtc.toIso8601String(),
        },
      ),
    );

    return updatedDetail;
  }

  Future<
      ({
        StaffMemberProfile staff,
        String? stationId,
        String? stationName,
      })> _resolveActingStaff({
    required String token,
    String? actingStaffToken,
  }) async {
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'An acting Staff Member PIN verification is required.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      return (
        staff: account.profile,
        stationId: station.id,
        stationName: station.name,
      );
    }
    final identity = await fetchCurrentIdentity(accessToken: token);
    return (
      staff: identity.staffMember,
      stationId: null,
      stationName: null,
    );
  }

  Future<void> _requireAnyAuthenticatedToken(String token) async {
    if (token.startsWith(stationDeviceTokenPrefix)) {
      _requireStationDeviceToken(token);
    } else {
      await fetchCurrentIdentity(accessToken: token);
    }
  }

  @override
  Future<List<MenuItem>> listMenuItems({
    required String accessToken,
    bool includeInactive = false,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final items = _menuItemsById.values
        .where((item) => includeInactive || item.isActive)
        .toList()
      ..sort((a, b) {
        if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
        final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return nameCmp != 0 ? nameCmp : a.id.compareTo(b.id);
      });
    return items;
  }

  @override
  Future<MenuItem> fetchMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final item = _menuItemsById[menuItemId];
    if (item == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Menu Item not found.',
        ),
      );
    }
    return item;
  }

  @override
  Future<MenuItem> createMenuItem({
    required String accessToken,
    required CreateMenuItemRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    _validateMenuItemOrThrow(
      name: request.name,
      packRules: request.packRules,
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
    );

    final id = 'menu-item-${++_menuItemSequence}';
    final nowUtc = fakeNowUtc.add(Duration(minutes: _menuItemSequence));
    final rules = <PackRule>[
      for (var i = 0; i < request.packRules.length; i++)
        _buildFakePackRule(request.packRules[i], sortOrder: i),
    ];
    final created = MenuItem(
      id: id,
      name: request.name.trim(),
      skuOrInvoiceCode: _trimOrNull(request.skuOrInvoiceCode),
      category: _trimOrNull(request.category),
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
      isActive: true,
      packRules: rules,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _menuItemsById[id] = created;
    return created;
  }

  @override
  Future<MenuItem> updateMenuItem({
    required String accessToken,
    required String menuItemId,
    required UpdateMenuItemRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final existing = _menuItemsById[menuItemId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Menu Item not found.',
        ),
      );
    }
    _validateMenuItemOrThrow(
      name: request.name,
      packRules: request.packRules,
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
    );

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final rules = <PackRule>[
      for (var i = 0; i < request.packRules.length; i++)
        _buildFakePackRule(request.packRules[i], sortOrder: i),
    ];
    final updated = MenuItem(
      id: existing.id,
      name: request.name.trim(),
      skuOrInvoiceCode: _trimOrNull(request.skuOrInvoiceCode),
      category: _trimOrNull(request.category),
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
      isActive: existing.isActive,
      packRules: rules,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _menuItemsById[menuItemId] = updated;
    return updated;
  }

  @override
  Future<MenuItem> deactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    return _setFakeMenuItemActive(
      accessToken: accessToken,
      menuItemId: menuItemId,
      isActive: false,
    );
  }

  @override
  Future<MenuItem> reactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    return _setFakeMenuItemActive(
      accessToken: accessToken,
      menuItemId: menuItemId,
      isActive: true,
    );
  }

  Future<MenuItem> _setFakeMenuItemActive({
    required String accessToken,
    required String menuItemId,
    required bool isActive,
  }) async {
    _requireAdminAccessToken(accessToken);
    final existing = _menuItemsById[menuItemId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Menu Item not found.',
        ),
      );
    }
    final updated = MenuItem(
      id: existing.id,
      name: existing.name,
      skuOrInvoiceCode: existing.skuOrInvoiceCode,
      category: existing.category,
      defaultColdLeadMinutes: existing.defaultColdLeadMinutes,
      defaultHotLeadMinutes: existing.defaultHotLeadMinutes,
      isActive: isActive,
      packRules: existing.packRules,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: fakeNowUtc.add(Duration(minutes: ++_tokenSequence)),
    );
    _menuItemsById[menuItemId] = updated;
    return updated;
  }

  PackRule _buildFakePackRule(PackRuleInput input, {required int sortOrder}) {
    return PackRule(
      id: 'pack-rule-${++_packRuleSequence}',
      sortOrder: sortOrder,
      componentName: input.componentName.trim(),
      zone: input.zone,
      prepHorizon: input.prepHorizon,
      quantityMode: input.quantityMode,
      quantity: input.quantity,
      ratioDivisor: input.ratioDivisor,
      weightPerUnit: input.weightPerUnit,
      unitLabel: input.unitLabel.trim(),
      labelTemplate: _trimOrNull(input.labelTemplate),
      packNotes: _trimOrNull(input.packNotes),
    );
  }

  void _validateMenuItemOrThrow({
    required String name,
    required List<PackRuleInput> packRules,
    int? defaultColdLeadMinutes,
    int? defaultHotLeadMinutes,
  }) {
    final validation = validateMenuItemInputDetailed(
      name: name,
      packRules: packRules,
      defaultColdLeadMinutes: defaultColdLeadMinutes,
      defaultHotLeadMinutes: defaultHotLeadMinutes,
    );
    if (validation != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validation.isPackRuleError
              ? ApiErrorCodes.invalidPackRule
              : ApiErrorCodes.validationError,
          message: validation.message,
        ),
      );
    }
  }

  String? _trimOrNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<CateringOrderListResponse> listCateringOrders({
    required String token,
    CateringOrderDateWindow? window,
    String? date,
    CateringOrderStatus? status,
  }) async {
    final canViewAll = _authorizeCateringOrderRead(token);
    final todayStr = _formatUtcDate(fakeNowUtc);
    final trimmedDate = _trimOrNull(date);

    final filtered = <CateringOrderSummary>[];
    for (final detail in _cateringOrdersById.values) {
      final order = detail.order;
      if (!canViewAll && !order.status.isOperationalActive) {
        continue;
      }
      if (status != null && order.status != status) {
        continue;
      }
      final orderDateStr = _formatUtcDate(order.handoffAtUtc);
      if (trimmedDate != null) {
        if (orderDateStr != trimmedDate) continue;
      } else if (window != null) {
        switch (window) {
          case CateringOrderDateWindow.today:
            if (orderDateStr != todayStr) continue;
          case CateringOrderDateWindow.tomorrowPlus:
            if (orderDateStr.compareTo(todayStr) <= 0) continue;
          case CateringOrderDateWindow.allUpcoming:
            if (orderDateStr.compareTo(todayStr) < 0) continue;
          case CateringOrderDateWindow.all:
            break;
        }
      }
      filtered.add(order);
    }

    filtered.sort((a, b) => a.handoffAtUtc.compareTo(b.handoffAtUtc));

    return CateringOrderListResponse(
      bistroTimezone: 'America/Winnipeg',
      bistroLocalDate: todayStr,
      defaultColdLeadMinutes: defaultColdLeadMinutes,
      defaultHotLeadMinutes: defaultHotLeadMinutes,
      orders: filtered,
    );
  }

  @override
  Future<CateringOrderDetail> fetchCateringOrder({
    required String token,
    required String orderId,
  }) async {
    final canViewAll = _authorizeCateringOrderRead(token);
    final detail = _cateringOrdersById[orderId];
    if (detail == null ||
        (!canViewAll && !detail.order.status.isOperationalActive)) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    return detail;
  }

  @override
  Future<CateringOrderDetail> createCateringOrder({
    required String accessToken,
    required CreateCateringOrderRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );

    final validationError = validateCreateCateringOrderRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    final pdfId = _trimOrNull(request.invoicePdfMediaId);
    if (pdfId != null) {
      final media = _mediaById[pdfId];
      if (media == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Invoice PDF media object not found.',
          ),
        );
      }
      if (media.summary.contentType != MediaContentType.pdf) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.invalidMediaType,
            message:
                'Attached invoice media must have content type application/pdf.',
          ),
        );
      }
    }

    final resolvedItems = <MenuItem>[];
    for (final line in request.lines) {
      final item = _menuItemsById[line.menuItemId];
      if (item == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Menu Item not found.',
          ),
        );
      }
      if (!item.isActive) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.menuItemInactive,
            message: 'Menu Item "${item.name}" is inactive.',
          ),
        );
      }
      resolvedItems.add(item);
    }

    final defaultTargets = computeDefaultReadyTargets(
      handoffAtUtc: request.handoffAtUtc,
      bistroDefaultColdLeadMinutes: defaultColdLeadMinutes,
      bistroDefaultHotLeadMinutes: defaultHotLeadMinutes,
      lineLeadTimes: resolvedItems.map(
        (item) => (
          defaultColdLeadMinutes: item.defaultColdLeadMinutes,
          defaultHotLeadMinutes: item.defaultHotLeadMinutes,
        ),
      ),
    );

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final orderSeq = ++_cateringOrderSequence;
    final orderId = 'catering-order-$orderSeq';
    final orderNumber = 'CO-$orderSeq';

    final lines = <CateringOrderLine>[];
    final calcLines = <PackCalculationLine>[];
    for (var i = 0; i < request.lines.length; i++) {
      final input = request.lines[i];
      final item = resolvedItems[i];
      lines.add(
        CateringOrderLine(
          id: 'order-line-${++_cateringOrderLineSequence}',
          sortOrder: i,
          menuItemId: item.id,
          menuItemName: item.name,
          quantity: input.quantity,
          dietaryTags: input.dietaryTags,
          specialInstructions: _trimOrNull(input.specialInstructions),
        ),
      );
      calcLines.add(
        PackCalculationLine(
          orderLineQuantity: input.quantity,
          packRules: item.packRules.map((r) => r.toInput()).toList(),
          dietaryTags: input.dietaryTags,
          lineSpecialInstructions: _trimOrNull(input.specialInstructions),
        ),
      );
    }

    final packItems = request.status == CateringOrderStatus.scheduled
        ? const PackRuleCalculator()
            .calculate(calcLines)
            .asMap()
            .entries
            .map(
              (entry) => PackItem(
                id: 'pack-item-${++_packItemSequence}',
                sortOrder: entry.key,
                sourceKey: entry.value.sourceKey,
                componentName: entry.value.componentName,
                zone: entry.value.zone,
                prepHorizon: entry.value.prepHorizon,
                quantity: entry.value.quantity,
                unitLabel: entry.value.unitLabel,
                labelTemplate: entry.value.labelTemplate,
                packNotes: entry.value.packNotes,
                dietaryTags: entry.value.dietaryTags,
                lineSpecialInstructions: entry.value.lineSpecialInstructions,
                status: PackItemStatus.pending,
                isAdHoc: false,
                createdAtUtc: nowUtc,
                updatedAtUtc: nowUtc,
              ),
            )
            .toList(growable: false)
        : const <PackItem>[];

    final detail = CateringOrderDetail(
      order: CateringOrderSummary(
        id: orderId,
        orderNumber: orderNumber,
        status: request.status,
        clientName: request.clientName.trim(),
        clientContactName: _trimOrNull(request.clientContactName),
        clientPhone: _trimOrNull(request.clientPhone),
        fulfillmentType: request.fulfillmentType,
        deliveryAddress: _trimOrNull(request.deliveryAddress),
        handoffAtUtc: request.handoffAtUtc.toUtc(),
        handoffLocalDate: _formatUtcDate(request.handoffAtUtc),
        coldReadyTargetAtUtc: request.coldReadyTargetAtUtc?.toUtc() ??
            defaultTargets.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: request.hotReadyTargetAtUtc?.toUtc() ??
            defaultTargets.hotReadyTargetAtUtc,
        externalInvoiceRef: _trimOrNull(request.externalInvoiceRef),
        invoicePdfMediaId: pdfId,
        invoicePdfDownloadUrl: pdfId == null ? null : mediaContentPath(pdfId),
        dietaryTags: request.dietaryTags,
        specialInstructions: _trimOrNull(request.specialInstructions),
        lineCount: lines.length,
        packItemCount: packItems.length,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: lines,
      packItems: packItems,
    );

    _cateringOrdersById[orderId] = detail;
    return detail;
  }

  @override
  Future<CateringOrderDetail> publishCateringOrder({
    required String accessToken,
    required String orderId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.draft) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Only draft Catering Orders can be published.',
        ),
      );
    }

    final calcLines = existing.lines.map((line) {
      final item = _menuItemsById[line.menuItemId]!;
      return PackCalculationLine(
        orderLineQuantity: line.quantity,
        packRules: item.packRules.map((r) => r.toInput()).toList(),
        dietaryTags: line.dietaryTags,
        lineSpecialInstructions: line.specialInstructions,
      );
    }).toList(growable: false);

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final packItems = const PackRuleCalculator()
        .calculate(calcLines)
        .asMap()
        .entries
        .map(
          (entry) => PackItem(
            id: 'pack-item-${++_packItemSequence}',
            sortOrder: entry.key,
            sourceKey: entry.value.sourceKey,
            componentName: entry.value.componentName,
            zone: entry.value.zone,
            prepHorizon: entry.value.prepHorizon,
            quantity: entry.value.quantity,
            unitLabel: entry.value.unitLabel,
            labelTemplate: entry.value.labelTemplate,
            packNotes: entry.value.packNotes,
            dietaryTags: entry.value.dietaryTags,
            lineSpecialInstructions: entry.value.lineSpecialInstructions,
            status: PackItemStatus.pending,
            isAdHoc: false,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
        )
        .toList(growable: false);

    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: CateringOrderStatus.scheduled,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: packItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: packItems,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  @override
  Future<CateringOrderDetail> cancelCateringOrder({
    required String accessToken,
    required String orderId,
    required CancelCateringOrderRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final trimmedReason = request.reason.trim();
    if (trimmedReason.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Cancellation reason is required.',
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status == CateringOrderStatus.cancelled) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderAlreadyCancelled,
          message: 'Catering Order is already cancelled.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: CateringOrderStatus.cancelled,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: existing.packItems.length,
        cancelledAtUtc: nowUtc,
        cancellationReason: trimmedReason,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: existing.packItems,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  /// Test-only helper for Seam 2 widget flows to transition a seeded order
  /// into `in_prep` or `packed` (and optionally mark items `packed`) prior to
  /// testing mid-flight edits and `packed` reopen confirmation.
  void setCateringOrderStatusForTest({
    required String orderId,
    required CateringOrderStatus status,
    bool markAllPackItemsPacked = false,
  }) {
    final existing = _cateringOrdersById[orderId]!;
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final updatedItems = markAllPackItemsPacked
        ? existing.packItems
            .map(
              (item) => PackItem(
                id: item.id,
                sortOrder: item.sortOrder,
                sourceKey: item.sourceKey,
                componentName: item.componentName,
                zone: item.zone,
                prepHorizon: item.prepHorizon,
                quantity: item.quantity,
                unitLabel: item.unitLabel,
                labelTemplate: item.labelTemplate,
                packNotes: item.packNotes,
                dietaryTags: item.dietaryTags,
                lineSpecialInstructions: item.lineSpecialInstructions,
                status: PackItemStatus.packed,
                isAdHoc: item.isAdHoc,
                createdAtUtc: item.createdAtUtc,
                updatedAtUtc: nowUtc,
              ),
            )
            .toList(growable: false)
        : existing.packItems;

    _cateringOrdersById[orderId] = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: status,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: updatedItems.length,
        cancelledAtUtc: existing.order.cancelledAtUtc,
        cancellationReason: existing.order.cancellationReason,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: updatedItems,
    );
  }

  @override
  Future<CateringOrderDetail> updateCateringOrder({
    required String accessToken,
    required String orderId,
    required UpdateCateringOrderRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateUpdateCateringOrderRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (!existing.order.status.isEditable) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Catering Order cannot be edited.',
        ),
      );
    }
    final reopenedFromPacked =
        existing.order.status == CateringOrderStatus.packed;
    if (reopenedFromPacked && !request.confirmReopenPacked) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderReopenConfirmationRequired,
          message: 'Confirm reopening packed order before applying edits.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final lines = <CateringOrderLine>[];
    final calcLines = <PackCalculationLine>[];
    final lineLeads =
        <({int? defaultColdLeadMinutes, int? defaultHotLeadMinutes})>[];

    for (var i = 0; i < request.lines.length; i++) {
      final lineInput = request.lines[i];
      final menuItem = _menuItemsById[lineInput.menuItemId];
      if (menuItem == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Menu Item not found.',
          ),
        );
      }
      lines.add(
        CateringOrderLine(
          id: 'order-line-${++_cateringOrderSequence}',
          sortOrder: i,
          menuItemId: menuItem.id,
          menuItemName: menuItem.name,
          quantity: lineInput.quantity,
          dietaryTags: lineInput.dietaryTags,
          specialInstructions: lineInput.specialInstructions,
        ),
      );
      lineLeads.add(
        (
          defaultColdLeadMinutes: menuItem.defaultColdLeadMinutes,
          defaultHotLeadMinutes: menuItem.defaultHotLeadMinutes,
        ),
      );
      calcLines.add(
        PackCalculationLine(
          orderLineQuantity: lineInput.quantity,
          packRules: menuItem.packRules
              .map((rule) => rule.toInput())
              .toList(growable: false),
          dietaryTags: lineInput.dietaryTags,
          lineSpecialInstructions: lineInput.specialInstructions,
        ),
      );
    }

    final defaultTargets = computeDefaultReadyTargets(
      handoffAtUtc: request.handoffAtUtc,
      bistroDefaultColdLeadMinutes: defaultColdLeadMinutes,
      bistroDefaultHotLeadMinutes: defaultHotLeadMinutes,
      lineLeadTimes: lineLeads,
    );

    var nextPackItems = existing.packItems;
    if (existing.order.status != CateringOrderStatus.draft) {
      const calculator = PackRuleCalculator();
      const differ = PackListDiffer();
      final calculated = calculator.calculate(calcLines);
      final diff = differ.diff(
        existingItems: existing.packItems,
        calculatedItems: calculated,
        orderStatus: existing.order.status,
      );

      final merged = <PackItem>[];
      for (final preserved in diff.preservedItems) {
        final item = preserved.existing;
        merged.add(
          PackItem(
            id: item.id,
            sortOrder: preserved.sortOrder,
            sourceKey: item.sourceKey,
            componentName: item.componentName,
            zone: item.zone,
            prepHorizon: item.prepHorizon,
            quantity: item.quantity,
            unitLabel: item.unitLabel,
            labelTemplate: item.labelTemplate,
            packNotes: item.packNotes,
            dietaryTags: item.dietaryTags,
            lineSpecialInstructions: item.lineSpecialInstructions,
            status: item.status,
            isAdHoc: item.isAdHoc,
            previousQuantity: item.previousQuantity,
            deltaQuantity: item.deltaQuantity,
            previousSummary: item.previousSummary,
            isMidFlightAddition: item.isMidFlightAddition,
            removedAcknowledged: item.removedAcknowledged,
            removedAcknowledgedAtUtc: item.removedAcknowledgedAtUtc,
            removedAcknowledgedByStaffId: item.removedAcknowledgedByStaffId,
            removedAcknowledgedByStationId: item.removedAcknowledgedByStationId,
            updatedByStaffId: item.updatedByStaffId,
            updatedByStationId: item.updatedByStationId,
            createdAtUtc: item.createdAtUtc,
            updatedAtUtc: item.updatedAtUtc,
          ),
        );
      }
      for (final upd in diff.updatedItems) {
        final orig = existing.packItems.firstWhere(
          (e) => e.id == upd.existingId,
        );
        merged.add(
          PackItem(
            id: upd.existingId,
            sortOrder: upd.sortOrder,
            sourceKey: upd.sourceKey,
            componentName: upd.componentName,
            zone: upd.zone,
            prepHorizon: upd.prepHorizon,
            quantity: upd.quantity,
            unitLabel: upd.unitLabel,
            labelTemplate: upd.labelTemplate,
            packNotes: upd.packNotes,
            dietaryTags: upd.dietaryTags,
            lineSpecialInstructions: upd.lineSpecialInstructions,
            status: upd.status,
            isAdHoc: false,
            previousQuantity: upd.previousQuantity,
            deltaQuantity: upd.deltaQuantity,
            previousSummary: upd.previousSummary,
            isMidFlightAddition: upd.isMidFlightAddition,
            removedAcknowledged: upd.removedAcknowledged,
            createdAtUtc: orig.createdAtUtc,
            updatedAtUtc: nowUtc,
          ),
        );
      }
      for (final added in diff.addedItems) {
        final calc = added.calculated;
        merged.add(
          PackItem(
            id: 'pack-item-${++_cateringOrderSequence}',
            sortOrder: added.sortOrder,
            sourceKey: calc.sourceKey,
            componentName: calc.componentName,
            zone: calc.zone,
            prepHorizon: calc.prepHorizon,
            quantity: calc.quantity,
            unitLabel: calc.unitLabel,
            labelTemplate: calc.labelTemplate,
            packNotes: calc.packNotes,
            dietaryTags: calc.dietaryTags,
            lineSpecialInstructions: calc.lineSpecialInstructions,
            status: PackItemStatus.pending,
            isAdHoc: false,
            isMidFlightAddition: added.isMidFlightAddition,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
        );
      }
      merged.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      nextPackItems = List<PackItem>.unmodifiable(merged);
    }

    final nextStatus =
        reopenedFromPacked ? CateringOrderStatus.inPrep : existing.order.status;
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: nextStatus,
        clientName: request.clientName.trim(),
        clientContactName: request.clientContactName,
        clientPhone: request.clientPhone,
        fulfillmentType: request.fulfillmentType,
        deliveryAddress: request.fulfillmentType == FulfillmentType.delivery
            ? request.deliveryAddress?.trim()
            : request.deliveryAddress,
        handoffAtUtc: request.handoffAtUtc.toUtc(),
        handoffLocalDate: _formatUtcDate(request.handoffAtUtc),
        coldReadyTargetAtUtc: request.coldReadyTargetAtUtc?.toUtc() ??
            defaultTargets.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: request.hotReadyTargetAtUtc?.toUtc() ??
            defaultTargets.hotReadyTargetAtUtc,
        coldReadyAtUtc: existing.order.coldReadyAtUtc,
        coldReadyByStaffId: existing.order.coldReadyByStaffId,
        coldReadyByStationId: existing.order.coldReadyByStationId,
        coldEtaAtUtc: existing.order.coldEtaAtUtc,
        coldDelayReason: existing.order.coldDelayReason,
        hotReadyAtUtc: existing.order.hotReadyAtUtc,
        hotReadyByStaffId: existing.order.hotReadyByStaffId,
        hotReadyByStationId: existing.order.hotReadyByStationId,
        hotEtaAtUtc: existing.order.hotEtaAtUtc,
        hotDelayReason: existing.order.hotDelayReason,
        openVarianceCount: existing.order.openVarianceCount,
        externalInvoiceRef: request.externalInvoiceRef,
        invoicePdfMediaId: request.invoicePdfMediaId,
        invoicePdfDownloadUrl: request.invoicePdfMediaId == null
            ? null
            : mediaContentPath(request.invoicePdfMediaId!),
        dietaryTags: request.dietaryTags,
        specialInstructions: request.specialInstructions,
        lineCount: lines.length,
        packItemCount: nextPackItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: List<CateringOrderLine>.unmodifiable(lines),
      packItems: nextPackItems,
      variances: existing.variances,
    );
    _cateringOrdersById[orderId] = updated;
    if (existing.order.status != CateringOrderStatus.draft) {
      final payload = <String, Object?>{
        'orderId': updated.order.id,
        'orderNumber': updated.order.orderNumber,
        'clientName': updated.order.clientName,
        'status': updated.order.status.wireValue,
      };
      broadcastTopicEvent(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.orderMidFlightEdited,
        payload: payload,
      );
      broadcastTopicEvent(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.orderMidFlightEdited,
        payload: payload,
      );
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertOrderMidFlightEdited,
        payload: payload,
      );
    }
    return updated;
  }

  @override
  Future<CateringOrderDetail> addAdHocPackItem({
    required String token,
    required String orderId,
    required CreateAdHocPackItemRequest request,
    String? actingStaffToken,
  }) async {
    _authorizeCateringOrderRead(token);
    final validationError = validateCreateAdHocPackItemRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final newItem = PackItem(
      id: 'pack-item-${++_cateringOrderSequence}',
      sortOrder: existing.packItems.length,
      componentName: request.componentName.trim(),
      zone: request.zone,
      prepHorizon: request.prepHorizon,
      quantity: request.quantity,
      unitLabel: request.unitLabel.trim(),
      labelTemplate: request.labelTemplate,
      packNotes: request.packNotes,
      dietaryTags: request.dietaryTags,
      status: PackItemStatus.pending,
      isAdHoc: true,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    final nextItems = <PackItem>[...existing.packItems, newItem];
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: existing.order.status,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: nextItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: List<PackItem>.unmodifiable(nextItems),
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  @override
  Future<CateringOrderDetail> removeAdHocPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
  }) async {
    _authorizeCateringOrderRead(token);
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final nextItems = existing.packItems
        .where((item) => item.id != packItemId)
        .toList(growable: false);
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: existing.order.status,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: nextItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: nextItems,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  @override
  Future<CateringOrderDetail> acknowledgeRemovedPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    _authorizeCateringOrderRead(token);
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final nextItems = existing.packItems.map((item) {
      if (item.id != packItemId) return item;
      return PackItem(
        id: item.id,
        sortOrder: item.sortOrder,
        sourceKey: item.sourceKey,
        componentName: item.componentName,
        zone: item.zone,
        prepHorizon: item.prepHorizon,
        quantity: item.quantity,
        unitLabel: item.unitLabel,
        labelTemplate: item.labelTemplate,
        packNotes: item.packNotes,
        dietaryTags: item.dietaryTags,
        lineSpecialInstructions: item.lineSpecialInstructions,
        status: item.status,
        isAdHoc: item.isAdHoc,
        previousQuantity: item.previousQuantity,
        deltaQuantity: item.deltaQuantity,
        previousSummary: item.previousSummary,
        isMidFlightAddition: item.isMidFlightAddition,
        removedAcknowledged: true,
        removedAcknowledgedAtUtc: nowUtc,
        createdAtUtc: item.createdAtUtc,
        updatedAtUtc: nowUtc,
      );
    }).toList(growable: false);
    final updated = CateringOrderDetail(
      order: existing.order,
      lines: existing.lines,
      packItems: nextItems,
      variances: existing.variances,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  /// Broadcasts a typed event on [topic] to all connected fake realtime
  /// sockets subscribed to [topic].
  void broadcastTopicEvent({
    required EventTopic topic,
    required String eventType,
    required Map<String, Object?> payload,
  }) {
    final envelope = RealtimeEventEnvelope(
      id: 'evt-${++_eventSequence}',
      topic: topic,
      eventType: eventType,
      timestampUtc: fakeNowUtc,
      payload: payload,
    );
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      if (socket.subscribedTopics.contains(topic)) {
        socket.emitServerMessage(EventServerMessage(event: envelope));
      }
    }
  }

  @override
  Future<CateringOrderDetail> updateKitchenReadiness({
    required String token,
    required String orderId,
    required UpdateKitchenReadinessRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final validationError = validateUpdateKitchenReadinessRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    String actingStaffId;
    String? stationId;
    StaffMemberProfile actingProfile;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      if (actingStaffToken == null || actingStaffToken.trim().isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'Station mutations require verified Staff Member PIN '
                'attribution.',
          ),
        );
      }
      final actingRecord = _actingTokens[actingStaffToken];
      if (actingRecord == null || actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token is invalid for this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId]!;
      actingStaffId = account.profile.id;
      stationId = station.id;
      actingProfile = account.profile;
    } else {
      final record = _accessTokens[token];
      final account =
          record == null ? null : _accountsById[record.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid or expired access token.',
          ),
        );
      }
      actingStaffId = account.profile.id;
      actingProfile = account.profile;
    }

    if (!actingProfile.hasAnyRole(
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.cook},
    )) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only Cook, Manager, or Admin Staff Members may update '
              'Kitchen readiness.',
        ),
      );
    }

    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }

    if (existing.order.status != CateringOrderStatus.scheduled &&
        existing.order.status != CateringOrderStatus.inPrep) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Kitchen readiness can only be updated on scheduled or '
              'in_prep Catering Orders.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final shouldTransitionToInPrep =
        existing.order.status == CateringOrderStatus.scheduled &&
            (request.action == KitchenReadinessAction.markReady ||
                request.action == KitchenReadinessAction.delayEta);
    final nextStatus = shouldTransitionToInPrep
        ? CateringOrderStatus.inPrep
        : existing.order.status;
    final trimmedReason = request.delayReason?.trim();
    final normalizedReason =
        trimmedReason == null || trimmedReason.isEmpty ? null : trimmedReason;

    var coldReadyAt = existing.order.coldReadyAtUtc;
    var coldReadyByStaffId = existing.order.coldReadyByStaffId;
    var coldReadyByStationId = existing.order.coldReadyByStationId;
    var coldEtaAt = existing.order.coldEtaAtUtc;
    var coldDelayReason = existing.order.coldDelayReason;
    var hotReadyAt = existing.order.hotReadyAtUtc;
    var hotReadyByStaffId = existing.order.hotReadyByStaffId;
    var hotReadyByStationId = existing.order.hotReadyByStationId;
    var hotEtaAt = existing.order.hotEtaAtUtc;
    var hotDelayReason = existing.order.hotDelayReason;

    if (request.zone == KitchenReadinessZone.cold) {
      switch (request.action) {
        case KitchenReadinessAction.markReady:
          coldReadyAt = nowUtc;
          coldReadyByStaffId = actingStaffId;
          coldReadyByStationId = stationId;
          coldEtaAt = null;
          coldDelayReason = null;
        case KitchenReadinessAction.undoReady:
          coldReadyAt = null;
          coldReadyByStaffId = null;
          coldReadyByStationId = null;
        case KitchenReadinessAction.delayEta:
          coldReadyAt = null;
          coldReadyByStaffId = null;
          coldReadyByStationId = null;
          coldEtaAt = request.etaAtUtc!.toUtc();
          coldDelayReason = normalizedReason;
      }
    } else {
      switch (request.action) {
        case KitchenReadinessAction.markReady:
          hotReadyAt = nowUtc;
          hotReadyByStaffId = actingStaffId;
          hotReadyByStationId = stationId;
          hotEtaAt = null;
          hotDelayReason = null;
        case KitchenReadinessAction.undoReady:
          hotReadyAt = null;
          hotReadyByStaffId = null;
          hotReadyByStationId = null;
        case KitchenReadinessAction.delayEta:
          hotReadyAt = null;
          hotReadyByStaffId = null;
          hotReadyByStationId = null;
          hotEtaAt = request.etaAtUtc!.toUtc();
          hotDelayReason = normalizedReason;
      }
    }

    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: nextStatus,
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        coldReadyAtUtc: coldReadyAt,
        coldReadyByStaffId: coldReadyByStaffId,
        coldReadyByStationId: coldReadyByStationId,
        coldEtaAtUtc: coldEtaAt,
        coldDelayReason: coldDelayReason,
        hotReadyAtUtc: hotReadyAt,
        hotReadyByStaffId: hotReadyByStaffId,
        hotReadyByStationId: hotReadyByStationId,
        hotEtaAtUtc: hotEtaAt,
        hotDelayReason: hotDelayReason,
        lineCount: existing.lines.length,
        packItemCount: existing.packItems.length,
        updatedAtUtc: nowUtc,
      ),
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'orderId': updated.order.id,
      'orderNumber': updated.order.orderNumber,
      'clientName': updated.order.clientName,
      'status': updated.order.status.wireValue,
      'zone': request.zone.wireValue,
      'action': request.action.wireValue,
      'actorStaffMemberId': actingStaffId,
      if (stationId != null) 'stationId': stationId,
      if (request.etaAtUtc != null)
        'etaAtUtc': request.etaAtUtc!.toUtc().toIso8601String(),
      if (normalizedReason != null) 'delayReason': normalizedReason,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
      payload: payload,
    );
    if (request.action == KitchenReadinessAction.delayEta) {
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertKitchenDelayEta,
        payload: payload,
      );
    }

    return updated;
  }

  ({StaffMemberProfile profile, String? stationId}) _authorizePackagingActor({
    required String token,
    String? actingStaffToken,
  }) {
    StaffMemberProfile profile;
    String? stationId;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      if (actingStaffToken == null || actingStaffToken.trim().isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'Station mutations require verified Staff Member PIN '
                'attribution.',
          ),
        );
      }
      final actingRecord = _actingTokens[actingStaffToken];
      if (actingRecord == null || actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token is invalid for this Station.',
          ),
        );
      }
      profile = _accountsById[actingRecord.staffMemberId]!.profile;
      stationId = station.id;
    } else {
      final record = _accessTokens[token];
      final account =
          record == null ? null : _accountsById[record.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid or expired access token.',
          ),
        );
      }
      profile = account.profile;
    }

    if (!profile.hasAnyRole(
      const <StaffRole>{
        StaffRole.admin,
        StaffRole.manager,
        StaffRole.packager,
      },
    )) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only Packager, Manager, or Admin Staff Members may '
              'perform Packaging actions.',
        ),
      );
    }
    return (profile: profile, stationId: stationId);
  }

  @override
  Future<CateringOrderDetail> resolvePackItem({
    required String token,
    required String orderId,
    required String packItemId,
    required ResolvePackItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _authorizePackagingActor(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final validationError = validateResolvePackItemRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.scheduled &&
        existing.order.status != CateringOrderStatus.inPrep) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Pack Items can only be resolved on scheduled or in_prep '
              'Catering Orders.',
        ),
      );
    }

    final targetIndex =
        existing.packItems.indexWhere((item) => item.id == packItemId);
    if (targetIndex < 0) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Pack Item not found.',
        ),
      );
    }
    final targetItem = existing.packItems[targetIndex];
    if (targetItem.status == PackItemStatus.removed) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Removed Pack Items must be acknowledged rather than '
              'packed.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final nextItems = List<PackItem>.of(existing.packItems);
    nextItems[targetIndex] = PackItem(
      id: targetItem.id,
      sortOrder: targetItem.sortOrder,
      sourceKey: targetItem.sourceKey,
      componentName: targetItem.componentName,
      zone: targetItem.zone,
      prepHorizon: targetItem.prepHorizon,
      quantity: targetItem.quantity,
      unitLabel: targetItem.unitLabel,
      labelTemplate: targetItem.labelTemplate,
      packNotes: targetItem.packNotes,
      dietaryTags: targetItem.dietaryTags,
      lineSpecialInstructions: targetItem.lineSpecialInstructions,
      status: request.status,
      isAdHoc: targetItem.isAdHoc,
      updatedByStaffId: actor.profile.id,
      updatedByStationId: actor.stationId,
      createdAtUtc: targetItem.createdAtUtc,
      updatedAtUtc: nowUtc,
    );

    final nextVariances = List<CateringVariance>.of(existing.variances);
    CateringVariance? createdVariance;
    if (request.status == PackItemStatus.packed) {
      for (var i = 0; i < nextVariances.length; i++) {
        final v = nextVariances[i];
        if (v.packItemId == packItemId &&
            (v.status == VarianceStatus.open ||
                v.status == VarianceStatus.acknowledged)) {
          nextVariances[i] = CateringVariance(
            id: v.id,
            cateringOrderId: v.cateringOrderId,
            packItemId: v.packItemId,
            packItemComponentName: v.packItemComponentName,
            varianceType: v.varianceType,
            reason: v.reason,
            substitutionNote: v.substitutionNote,
            staffMemberId: v.staffMemberId,
            staffMemberName: v.staffMemberName,
            stationId: v.stationId,
            status: VarianceStatus.resolved,
            resolvedByStaffId: actor.profile.id,
            resolvedByStaffName: actor.profile.displayName,
            resolvedAtUtc: nowUtc,
            resolutionNote:
                'Auto-closed when Pack Item was re-resolved to packed.',
            createdAtUtc: v.createdAtUtc,
            updatedAtUtc: nowUtc,
          );
        }
      }
    } else {
      for (var i = 0; i < nextVariances.length; i++) {
        final v = nextVariances[i];
        if (v.packItemId == packItemId &&
            (v.status == VarianceStatus.open ||
                v.status == VarianceStatus.acknowledged)) {
          nextVariances[i] = CateringVariance(
            id: v.id,
            cateringOrderId: v.cateringOrderId,
            packItemId: v.packItemId,
            packItemComponentName: v.packItemComponentName,
            varianceType: v.varianceType,
            reason: v.reason,
            substitutionNote: v.substitutionNote,
            staffMemberId: v.staffMemberId,
            staffMemberName: v.staffMemberName,
            stationId: v.stationId,
            status: VarianceStatus.resolved,
            resolvedByStaffId: actor.profile.id,
            resolvedByStaffName: actor.profile.displayName,
            resolvedAtUtc: nowUtc,
            resolutionNote: 'Superseded by updated Pack Item resolution.',
            createdAtUtc: v.createdAtUtc,
            updatedAtUtc: nowUtc,
          );
        }
      }
      createdVariance = CateringVariance(
        id: 'variance-${++_tokenSequence}',
        cateringOrderId: orderId,
        packItemId: packItemId,
        packItemComponentName: targetItem.componentName,
        varianceType: VarianceType.fromPackItemStatus(request.status)!,
        reason: request.reason!.trim(),
        substitutionNote: _trimOrNull(request.substitutionNote),
        staffMemberId: actor.profile.id,
        staffMemberName: actor.profile.displayName,
        stationId: actor.stationId,
        status: VarianceStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      nextVariances.add(createdVariance);
    }

    final nextStatus = existing.order.status == CateringOrderStatus.scheduled
        ? CateringOrderStatus.inPrep
        : existing.order.status;
    final openVarianceCount =
        nextVariances.where((v) => v.status == VarianceStatus.open).length;

    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: nextStatus,
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        openVarianceCount: openVarianceCount,
        lineCount: existing.lines.length,
        packItemCount: nextItems.length,
        updatedAtUtc: nowUtc,
      ),
      packItems: nextItems,
      variances: nextVariances,
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'orderId': orderId,
      'packItemId': packItemId,
      'status': request.status.wireValue,
    };
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.packItemUpdated,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.packItemUpdated,
      payload: payload,
    );
    if (createdVariance != null) {
      final vPayload = <String, Object?>{
        'orderId': orderId,
        'varianceId': createdVariance.id,
        'packItemId': packItemId,
        'varianceType': createdVariance.varianceType.wireValue,
        'reason': createdVariance.reason,
      };
      broadcastTopicEvent(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.varianceCreated,
        payload: vPayload,
      );
      broadcastTopicEvent(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.varianceCreated,
        payload: vPayload,
      );
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertVarianceCreated,
        payload: vPayload,
      );
    }

    return updated;
  }

  @override
  Future<List<CateringVariance>> listOrderVariances({
    required String accessToken,
    required String orderId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    return List<CateringVariance>.unmodifiable(existing.variances);
  }

  @override
  Future<CateringVariance> updateOrderVariance({
    required String accessToken,
    required String orderId,
    required String varianceId,
    required UpdateVarianceRequest request,
  }) async {
    final account = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateUpdateVarianceRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final idx = existing.variances.indexWhere((v) => v.id == varianceId);
    if (idx < 0) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Variance not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final v = existing.variances[idx];
    final updatedVariance = CateringVariance(
      id: v.id,
      cateringOrderId: v.cateringOrderId,
      packItemId: v.packItemId,
      handoffId: v.handoffId,
      packItemComponentName: v.packItemComponentName,
      varianceType: v.varianceType,
      reason: v.reason,
      substitutionNote: v.substitutionNote,
      staffMemberId: v.staffMemberId,
      staffMemberName: v.staffMemberName,
      stationId: v.stationId,
      status: request.status,
      resolvedByStaffId: account.profile.id,
      resolvedByStaffName: account.profile.displayName,
      resolvedAtUtc: request.status == VarianceStatus.resolved ? nowUtc : null,
      resolutionNote: _trimOrNull(request.resolutionNote),
      createdAtUtc: v.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    final nextVariances = List<CateringVariance>.of(existing.variances);
    nextVariances[idx] = updatedVariance;
    final openVarianceCount = nextVariances
        .where((item) => item.status == VarianceStatus.open)
        .length;
    _cateringOrdersById[orderId] = existing.copyWith(
      order: existing.order.copyWith(
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        openVarianceCount: openVarianceCount,
        updatedAtUtc: nowUtc,
      ),
      variances: nextVariances,
    );

    final payload = <String, Object?>{
      'orderId': orderId,
      'varianceId': varianceId,
      'status': request.status.wireValue,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.varianceResolved,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.varianceResolved,
      payload: payload,
    );
    return updatedVariance;
  }

  @override
  Future<CateringOrderDetail> markOrderPacked({
    required String token,
    required String orderId,
    required MarkOrderPackedRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _authorizePackagingActor(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final validationError = validateMarkOrderPackedRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.scheduled &&
        existing.order.status != CateringOrderStatus.inPrep) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Only scheduled or in_prep Catering Orders can be marked '
              'packed.',
        ),
      );
    }

    final unresolvedCount = existing.packItems
        .where(
          (item) =>
              item.status == PackItemStatus.pending ||
              item.status == PackItemStatus.needsUpdate,
        )
        .length;
    if (unresolvedCount > 0) {
      throw ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.packItemsUnresolved,
          message: 'Cannot mark Catering Order as packed while '
              '$unresolvedCount Pack Item(s) remain pending or need update.',
        ),
      );
    }
    final unackedCount = existing.packItems
        .where(
          (item) =>
              item.status == PackItemStatus.removed &&
              !item.removedAcknowledged,
        )
        .length;
    if (unackedCount > 0) {
      throw ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.removedItemsUnacknowledged,
          message: 'Cannot mark Catering Order as packed while $unackedCount '
              'removed Pack Item(s) remain unacknowledged.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: CateringOrderStatus.packed,
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        packedAtUtc: nowUtc,
        packedByStaffId: actor.profile.id,
        packedStationId: actor.stationId,
        packedContainerCount: request.containerCount,
        packedHotContainers: request.hotContainers,
        packedColdContainers: request.coldContainers,
        packedDryContainers: request.dryContainers,
        updatedAtUtc: nowUtc,
      ),
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'orderId': orderId,
      'orderNumber': updated.order.orderNumber,
      'packedContainerCount': request.containerCount,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.orderPacked,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.orderPacked,
      payload: payload,
    );
    return updated;
  }

  @override
  Future<CateringOrderDetail> recordClientPickup({
    required String token,
    required String orderId,
    required RecordClientPickupRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _authorizePackagingActor(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.fulfillmentType != FulfillmentType.pickup) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Client Picked Up Handoff is only allowed for pickup '
              'Catering Orders.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.packed) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Only packed Catering Orders can be marked Picked Up.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final containerCount = existing.order.packedContainerCount ?? 1;
    final trimmedRecipient = request.recipientName?.trim();
    final trimmedNote = request.note?.trim();
    final handoff = Handoff(
      id: 'handoff-${++_tokenSequence}',
      cateringOrderId: orderId,
      handoffType: HandoffType.clientPickup,
      expectedContainerCount: containerCount,
      actualContainerCount: containerCount,
      recipientName: (trimmedRecipient == null || trimmedRecipient.isEmpty)
          ? null
          : trimmedRecipient,
      note: (trimmedNote == null || trimmedNote.isEmpty) ? null : trimmedNote,
      staffMemberId: actor.profile.id,
      staffMemberName: actor.profile.displayName,
      stationId: actor.stationId,
      occurredAtUtc: nowUtc,
    );

    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: CateringOrderStatus.pickedUp,
        updatedAtUtc: nowUtc,
      ),
      handoffs: <Handoff>[...existing.handoffs, handoff],
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'handoffId': handoff.id,
      'orderId': orderId,
      'orderNumber': updated.order.orderNumber,
      'status': CateringOrderStatus.pickedUp.wireValue,
      'handoffType': HandoffType.clientPickup.wireValue,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.handoffRecorded,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.handoffRecorded,
      payload: payload,
    );
    return updated;
  }

  /// Seeds a Handoff (and optional linked Handoff Variance) on an existing
  /// Catering Order in the in-memory fake for Seam 2 Manager Orders tests.
  CateringOrderDetail seedOrderHandoff({
    required String orderId,
    required Handoff handoff,
    CateringVariance? handoffVariance,
    CateringOrderStatus? nextStatus,
  }) {
    final existing = _cateringOrdersById[orderId]!;
    final nextVariances = handoffVariance == null
        ? existing.variances
        : <CateringVariance>[...existing.variances, handoffVariance];
    final openVarianceCount =
        nextVariances.where((v) => v.status == VarianceStatus.open).length;
    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: nextStatus ?? existing.order.status,
        openVarianceCount: openVarianceCount,
      ),
      handoffs: <Handoff>[...existing.handoffs, handoff],
      variances: nextVariances,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  bool _authorizeCateringOrderRead(String token) {
    final record = _accessTokens[token];
    if (record != null) {
      final account = _accountsById[record.staffMemberId];
      if (account != null && account.profile.isActive) {
        if (account.profile.hasAnyRole(
          const <StaffRole>{StaffRole.admin, StaffRole.manager},
        )) {
          return true;
        }
        if (account.profile.hasAnyRole(
          const <StaffRole>{StaffRole.cook, StaffRole.packager},
        )) {
          return false;
        }
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.forbidden,
            message: 'You do not have permission to access Catering Orders.',
          ),
        );
      }
    }
    _requireStationDeviceToken(token);
    return false;
  }

  String _formatUtcDate(DateTime dt) {
    final u = dt.toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Seeds a bistro **Vehicle** directly into the in-memory store for Seam 2
  /// tests.
  Vehicle seedVehicle({
    required String name,
    required String licensePlate,
    int currentOdometer = 0,
    VehicleStatus status = VehicleStatus.parked,
    bool isActive = true,
  }) {
    final id = 'veh-${++_vehicleSequence}';
    final nowUtc = fakeNowUtc;
    final vehicle = Vehicle(
      id: id,
      name: name,
      licensePlate: licensePlate,
      currentOdometer: currentOdometer,
      status: status,
      isActive: isActive,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[id] = vehicle;
    return vehicle;
  }

  int _countOpenUnsafeReportsForVehicle(String vehicleId) {
    return _conditionReportsById.values
        .where(
          (r) =>
              r.assetType == ConditionReportAssetType.vehicle &&
              r.assetId == vehicleId &&
              r.severity == ConditionReportSeverity.unsafeDoNotUse &&
              r.status != ConditionReportStatus.resolved,
        )
        .length;
  }

  Vehicle _withComputedUnsafeCount(Vehicle vehicle) {
    return vehicle.copyWith(
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
    );
  }

  @override
  Future<List<Vehicle>> listVehicles({
    required String accessToken,
    bool includeInactive = false,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final vehicles = _vehiclesById.values
        .where((v) => includeInactive || v.isActive)
        .map(_withComputedUnsafeCount)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return vehicles;
  }

  @override
  Future<Vehicle> fetchVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final vehicle = _vehiclesById[vehicleId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    return _withComputedUnsafeCount(vehicle);
  }

  @override
  Future<Vehicle> createVehicle({
    required String accessToken,
    required CreateVehicleRequest request,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final name = request.name.trim();
    final plate = request.licensePlate.trim();
    if (name.isEmpty || plate.isEmpty || request.currentOdometer < 0) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Vehicle name, license plate, and odometer >= 0 are '
              'required.',
        ),
      );
    }
    final id = 'veh-${++_vehicleSequence}';
    final nowUtc = fakeNowUtc;
    final vehicle = Vehicle(
      id: id,
      name: name,
      licensePlate: plate,
      currentOdometer: request.currentOdometer,
      status: VehicleStatus.parked,
      isActive: true,
      createdByStaffId: actor.profile.id,
      updatedByStaffId: actor.profile.id,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[id] = vehicle;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': id,
        'status': vehicle.status.wireValue,
        'isActive': vehicle.isActive,
      },
    );
    return vehicle;
  }

  @override
  Future<Vehicle> updateVehicle({
    required String accessToken,
    required String vehicleId,
    required UpdateVehicleRequest request,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final existing = _vehiclesById[vehicleId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    final name = request.name.trim();
    final plate = request.licensePlate.trim();
    if (name.isEmpty ||
        plate.isEmpty ||
        (request.currentOdometer != null && request.currentOdometer! < 0)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Vehicle name, license plate, and non-negative odometer are '
              'required.',
        ),
      );
    }
    if (request.status == VehicleStatus.inTransit) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Vehicle status "in_transit" is managed automatically by '
              'Trips.',
        ),
      );
    }
    final nextStatus = request.status ?? existing.status;
    if (request.status != null &&
        existing.status == VehicleStatus.inTransit &&
        nextStatus != VehicleStatus.inTransit) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleInTransit,
          message: 'Cannot change status of an in-transit Vehicle.',
        ),
      );
    }
    if (request.status == VehicleStatus.parked &&
        _countOpenUnsafeReportsForVehicle(vehicleId) > 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleUnsafeReportsOpen,
          message: 'Cannot return Vehicle to Parked while unsafe_do_not_use '
              'Condition Reports remain open.',
        ),
      );
    }
    final updated = existing.copyWith(
      name: name,
      licensePlate: plate,
      currentOdometer: request.currentOdometer ?? existing.currentOdometer,
      status: nextStatus,
      updatedByStaffId: actor.profile.id,
      updatedAtUtc: fakeNowUtc,
    );
    _vehiclesById[vehicleId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': vehicleId,
        'status': updated.status.wireValue,
        'isActive': updated.isActive,
      },
    );
    return _withComputedUnsafeCount(updated);
  }

  @override
  Future<Vehicle> deactivateVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final existing = _vehiclesById[vehicleId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    if (existing.status == VehicleStatus.inTransit) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleInTransit,
          message: 'Cannot deactivate a Vehicle while it is in transit.',
        ),
      );
    }
    final updated = existing.copyWith(
      isActive: false,
      updatedByStaffId: actor.profile.id,
      updatedAtUtc: fakeNowUtc,
    );
    _vehiclesById[vehicleId] = updated;
    return _withComputedUnsafeCount(updated);
  }

  @override
  Future<Vehicle> reactivateVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final existing = _vehiclesById[vehicleId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    final updated = existing.copyWith(
      isActive: true,
      updatedByStaffId: actor.profile.id,
      updatedAtUtc: fakeNowUtc,
    );
    _vehiclesById[vehicleId] = updated;
    return _withComputedUnsafeCount(updated);
  }

  @override
  Future<List<ConditionReport>> listConditionReports({
    required String accessToken,
    ConditionReportAssetType? assetType,
    String? assetId,
    ConditionReportStatus? status,
    ConditionReportSeverity? severity,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final reports = _conditionReportsById.values.where((r) {
      if (assetType != null && r.assetType != assetType) return false;
      if (assetId != null && r.assetId != assetId) return false;
      if (status != null && r.status != status) return false;
      if (severity != null && r.severity != severity) return false;
      return true;
    }).toList()
      ..sort((a, b) => b.createdAtUtc.compareTo(a.createdAtUtc));
    return reports;
  }

  @override
  Future<ConditionReport> fetchConditionReport({
    required String accessToken,
    required String reportId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final report = _conditionReportsById[reportId];
    if (report == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Condition Report not found.',
        ),
      );
    }
    return report;
  }

  @override
  Future<ConditionReport> createConditionReport({
    required String accessToken,
    required CreateConditionReportRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final vehicle = _vehiclesById[request.assetId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    final description = request.description.trim();
    if (description.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Condition Report description is required.',
        ),
      );
    }
    String? photoDownloadUrl;
    if (request.photoMediaId != null) {
      final media = _mediaById[request.photoMediaId];
      if (media == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Photo media object not found.',
          ),
        );
      }
      if (!media.summary.contentType.isImage) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.invalidMediaType,
            message: 'Only image media objects can be attached.',
          ),
        );
      }
      photoDownloadUrl = media.summary.downloadUrl;
    }

    final id = 'cr-${++_conditionReportSequence}';
    final nowUtc = fakeNowUtc.add(Duration(seconds: _conditionReportSequence));
    final report = ConditionReport(
      id: id,
      assetType: request.assetType,
      assetId: request.assetId,
      assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
      checkPhase: ConditionReportCheckPhase.standalone,
      reportedByStaffId: actor.profile.id,
      reportedByStaffName: actor.profile.displayName,
      severity: request.severity,
      description: description,
      photoMediaId: request.photoMediaId,
      photoDownloadUrl: photoDownloadUrl,
      status: ConditionReportStatus.open,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _conditionReportsById[id] = report;

    if (request.severity == ConditionReportSeverity.unsafeDoNotUse) {
      _vehiclesById[vehicle.id] = vehicle.copyWith(
        status: VehicleStatus.outOfService,
        updatedByStaffId: actor.profile.id,
        updatedAtUtc: nowUtc,
      );
      broadcastTopicEvent(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.vehicleUpdated,
        payload: <String, Object?>{
          'vehicleId': vehicle.id,
          'status': VehicleStatus.outOfService.wireValue,
        },
      );
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertVehicleOutOfService,
        payload: <String, Object?>{
          'vehicleId': vehicle.id,
          'conditionReportId': id,
        },
      );
    }

    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.conditionReportCreated,
      payload: <String, Object?>{
        'conditionReportId': id,
        'assetId': vehicle.id,
        'severity': report.severity.wireValue,
      },
    );
    broadcastTopicEvent(
      topic: EventTopic.alerts,
      eventType: RealtimeEventTypes.alertConditionReportCreated,
      payload: <String, Object?>{
        'conditionReportId': id,
        'assetId': vehicle.id,
        'severity': report.severity.wireValue,
      },
    );
    return report;
  }

  @override
  Future<ConditionReport> updateConditionReport({
    required String accessToken,
    required String reportId,
    required UpdateConditionReportRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateUpdateConditionReportRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _conditionReportsById[reportId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Condition Report not found.',
        ),
      );
    }
    if (existing.status == ConditionReportStatus.resolved) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'This Condition Report is already resolved.',
        ),
      );
    }
    if (request.returnVehicleToParked &&
        (request.status != ConditionReportStatus.resolved ||
            existing.severity != ConditionReportSeverity.unsafeDoNotUse)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'returnVehicleToParked is only allowed when resolving an '
              'unsafe_do_not_use Condition Report.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    final updated = ConditionReport(
      id: existing.id,
      assetType: existing.assetType,
      assetId: existing.assetId,
      assetLabel: existing.assetLabel,
      tripId: existing.tripId,
      checkPhase: existing.checkPhase,
      reportedByStaffId: existing.reportedByStaffId,
      reportedByStaffName: existing.reportedByStaffName,
      severity: existing.severity,
      description: existing.description,
      photoMediaId: existing.photoMediaId,
      photoDownloadUrl: existing.photoDownloadUrl,
      status: request.status,
      acknowledgedByStaffId: existing.acknowledgedByStaffId ?? actor.profile.id,
      acknowledgedByStaffName:
          existing.acknowledgedByStaffName ?? actor.profile.displayName,
      acknowledgedAtUtc: existing.acknowledgedAtUtc ?? nowUtc,
      resolvedByStaffId: request.status == ConditionReportStatus.resolved
          ? actor.profile.id
          : existing.resolvedByStaffId,
      resolvedByStaffName: request.status == ConditionReportStatus.resolved
          ? actor.profile.displayName
          : existing.resolvedByStaffName,
      resolvedAtUtc: request.status == ConditionReportStatus.resolved
          ? nowUtc
          : existing.resolvedAtUtc,
      resolutionNote: request.status == ConditionReportStatus.resolved
          ? request.resolutionNote!.trim()
          : existing.resolutionNote,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _conditionReportsById[reportId] = updated;

    if (request.status == ConditionReportStatus.resolved &&
        request.returnVehicleToParked &&
        existing.assetType == ConditionReportAssetType.vehicle) {
      final vehicle = _vehiclesById[existing.assetId];
      if (vehicle != null) {
        if (_countOpenUnsafeReportsForVehicle(vehicle.id) > 0) {
          _conditionReportsById[reportId] = existing;
          throw const ApiException(
            statusCode: 409,
            error: ApiError(
              code: ApiErrorCodes.vehicleUnsafeReportsOpen,
              message: 'Other unsafe_do_not_use Condition Reports remain open.',
            ),
          );
        }
        if (vehicle.status == VehicleStatus.outOfService) {
          _vehiclesById[vehicle.id] = vehicle.copyWith(
            status: VehicleStatus.parked,
            updatedByStaffId: actor.profile.id,
            updatedAtUtc: nowUtc,
          );
          broadcastTopicEvent(
            topic: EventTopic.trips,
            eventType: RealtimeEventTypes.vehicleUpdated,
            payload: <String, Object?>{
              'vehicleId': vehicle.id,
              'status': VehicleStatus.parked.wireValue,
            },
          );
        }
      }
    }

    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.conditionReportUpdated,
      payload: <String, Object?>{
        'conditionReportId': reportId,
        'status': updated.status.wireValue,
      },
    );
    return updated;
  }

  Trip _hydrateTrip(Trip trip) {
    final vehicle = _vehiclesById[trip.vehicleId];
    final hydratedStops = trip.stops.map((stop) {
      final hydratedOrders = stop.orders.map((order) {
        final latest = _cateringOrdersById[order.cateringOrderId]?.order;
        if (latest == null) return order;
        return TripStopOrderSummary(
          cateringOrderId: order.cateringOrderId,
          clientName: latest.clientName,
          orderStatus: latest.status,
          deliveryOrPickupAtUtc: latest.handoffAtUtc,
          deliveryAddress: latest.deliveryAddress,
          packedContainerCount: latest.packedContainerCount,
          hotContainerCount: latest.packedHotContainers,
          coldContainerCount: latest.packedColdContainers,
          dryContainerCount: latest.packedDryContainers,
          dietaryFlags: latest.dietaryTags,
        );
      }).toList(growable: false);
      return TripStop(
        id: stop.id,
        tripId: stop.tripId,
        sequence: stop.sequence,
        destinationLabel: stop.destinationLabel,
        address: stop.address,
        stage: stop.stage,
        arrivalOdometer: stop.arrivalOdometer,
        arrivedAtUtc: stop.arrivedAtUtc,
        completedAtUtc: stop.completedAtUtc,
        gpsLat: stop.gpsLat,
        gpsLng: stop.gpsLng,
        deliveryNote: stop.deliveryNote,
        deliveryPhotoMediaId: stop.deliveryPhotoMediaId,
        deliveryPhotoDownloadUrl: stop.deliveryPhotoDownloadUrl,
        orders: hydratedOrders,
        createdAtUtc: stop.createdAtUtc,
        updatedAtUtc: stop.updatedAtUtc,
      );
    }).toList(growable: false);
    return Trip(
      id: trip.id,
      vehicleId: trip.vehicleId,
      vehicleName: vehicle?.name ?? trip.vehicleName,
      vehicleLicensePlate: vehicle?.licensePlate ?? trip.vehicleLicensePlate,
      vehicleStatus: vehicle?.status ?? trip.vehicleStatus,
      vehicleCurrentOdometer:
          vehicle?.currentOdometer ?? trip.vehicleCurrentOdometer,
      driverStaffId: trip.driverStaffId,
      driverName: trip.driverName,
      purpose: trip.purpose,
      purposeNote: trip.purposeNote,
      stage: trip.stage,
      startOdometer: trip.startOdometer,
      endOdometer: trip.endOdometer,
      lastRecordedOdometer: trip.lastRecordedOdometer,
      startConditionPassed: trip.startConditionPassed,
      endConditionPassed: trip.endConditionPassed,
      startedAtUtc: trip.startedAtUtc,
      returnedAtUtc: trip.returnedAtUtc,
      parkedAtUtc: trip.parkedAtUtc,
      forceClosedAtUtc: trip.forceClosedAtUtc,
      forceClosedByStaffId: trip.forceClosedByStaffId,
      forceClosedByStaffName: trip.forceClosedByStaffName,
      forceCloseNote: trip.forceCloseNote,
      createdByStaffId: trip.createdByStaffId,
      stops: hydratedStops,
      createdAtUtc: trip.createdAtUtc,
      updatedAtUtc: trip.updatedAtUtc,
    );
  }

  List<TripStop> _buildStopsForTrip({
    required String tripId,
    required List<TripStopInput> stopInputs,
    required DateTime nowUtc,
    String? ignoreTripId,
  }) {
    final assignedOrderIds = <String>{};
    for (final existing in _tripsById.values) {
      if (existing.id == ignoreTripId ||
          existing.stage == TripStage.cancelled) {
        continue;
      }
      for (final stop in existing.stops) {
        if (stop.stage == TripStopStage.skipped) continue;
        for (final order in stop.orders) {
          assignedOrderIds.add(order.cateringOrderId);
        }
      }
    }

    final stops = <TripStop>[];
    for (var i = 0; i < stopInputs.length; i++) {
      final input = stopInputs[i];
      final summaries = <TripStopOrderSummary>[];
      for (final orderId in input.cateringOrderIds) {
        final detail = _cateringOrdersById[orderId];
        if (detail == null) {
          throw ApiException(
            statusCode: 404,
            error: ApiError(
              code: ApiErrorCodes.notFound,
              message: 'Catering Order "$orderId" not found.',
            ),
          );
        }
        if (detail.order.fulfillmentType != FulfillmentType.delivery) {
          throw const ApiException(
            statusCode: 400,
            error: ApiError(
              code: ApiErrorCodes.validationError,
              message: 'Only delivery Catering Orders can be assigned to a '
                  'Trip.',
            ),
          );
        }
        if (assignedOrderIds.contains(orderId)) {
          throw ApiException(
            statusCode: 409,
            error: ApiError(
              code: ApiErrorCodes.orderAlreadyAssignedToTrip,
              message: 'Catering Order "$orderId" is already assigned to '
                  'another active Trip.',
            ),
          );
        }
        summaries.add(
          TripStopOrderSummary(
            cateringOrderId: detail.order.id,
            clientName: detail.order.clientName,
            orderStatus: detail.order.status,
            deliveryOrPickupAtUtc: detail.order.handoffAtUtc,
            deliveryAddress: detail.order.deliveryAddress,
            packedContainerCount: detail.order.packedContainerCount,
            hotContainerCount: detail.order.packedHotContainers,
            coldContainerCount: detail.order.packedColdContainers,
            dryContainerCount: detail.order.packedDryContainers,
            dietaryFlags: detail.order.dietaryTags,
          ),
        );
      }

      stops.add(
        TripStop(
          id: 'trip-stop-${++_tripStopSequence}',
          tripId: tripId,
          sequence: i + 1,
          destinationLabel: input.destinationLabel.trim(),
          address: input.address.trim(),
          stage: TripStopStage.pending,
          orders: List<TripStopOrderSummary>.unmodifiable(summaries),
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        ),
      );
    }
    return List<TripStop>.unmodifiable(stops);
  }

  @override
  Future<List<Trip>> listTrips({
    required String accessToken,
    TripStage? stage,
    String? driverStaffId,
    String? vehicleId,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final isManager = actor.profile.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    final effectiveDriverId = isManager ? driverStaffId : actor.profile.id;

    final trips = _tripsById.values.map(_hydrateTrip).where((trip) {
      if (stage != null && trip.stage != stage) return false;
      if (effectiveDriverId != null &&
          trip.driverStaffId != effectiveDriverId) {
        return false;
      }
      if (vehicleId != null && trip.vehicleId != vehicleId) return false;
      return true;
    }).toList()
      ..sort((a, b) => b.createdAtUtc.compareTo(a.createdAtUtc));
    return List<Trip>.unmodifiable(trips);
  }

  @override
  Future<Trip> fetchTrip({
    required String accessToken,
    required String tripId,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final trip = _tripsById[tripId];
    if (trip == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    final isManager = actor.profile.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isManager && trip.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'You do not have permission to access this Trip.',
        ),
      );
    }
    return _hydrateTrip(trip);
  }

  @override
  Future<Trip> createAssignedTrip({
    required String accessToken,
    required CreateAssignedTripRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }
    final vehicle = _vehiclesById[request.vehicleId];
    if (vehicle == null || !vehicle.isActive) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available for Trip assignment.',
        ),
      );
    }
    final driver = _accountsById[request.driverStaffId];
    if (driver == null ||
        !driver.profile.isActive ||
        !driver.profile.hasRole(StaffRole.driver)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Assigned Staff Member must be an active Driver.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    final tripId = 'trip-${++_tripSequence}';
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
    );
    final trip = Trip(
      id: tripId,
      vehicleId: vehicle.id,
      vehicleName: vehicle.name,
      vehicleLicensePlate: vehicle.licensePlate,
      vehicleStatus: vehicle.status,
      vehicleCurrentOdometer: vehicle.currentOdometer,
      driverStaffId: driver.profile.id,
      driverName: driver.profile.displayName,
      purpose: TripPurpose.cateringDelivery,
      stage: TripStage.assigned,
      stops: stops,
      createdByStaffId: actor.profile.id,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = trip;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripCreated,
      payload: <String, Object?>{'tripId': tripId},
    );
    return trip;
  }

  @override
  Future<Trip> updateAssignedTrip({
    required String accessToken,
    required String tripId,
    required UpdateAssignedTripRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.stage != TripStage.assigned) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.tripNotEditable,
          message: 'Only assigned Trips can be edited before departure.',
        ),
      );
    }
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }
    final vehicle = _vehiclesById[request.vehicleId];
    if (vehicle == null || !vehicle.isActive) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available for Trip assignment.',
        ),
      );
    }
    final driver = _accountsById[request.driverStaffId];
    if (driver == null ||
        !driver.profile.isActive ||
        !driver.profile.hasRole(StaffRole.driver)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Assigned Staff Member must be an active Driver.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
      ignoreTripId: tripId,
    );
    final updated = Trip(
      id: existing.id,
      vehicleId: vehicle.id,
      vehicleName: vehicle.name,
      vehicleLicensePlate: vehicle.licensePlate,
      vehicleStatus: vehicle.status,
      vehicleCurrentOdometer: vehicle.currentOdometer,
      driverStaffId: driver.profile.id,
      driverName: driver.profile.displayName,
      purpose: existing.purpose,
      stage: existing.stage,
      stops: stops,
      createdByStaffId: existing.createdByStaffId,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripUpdated,
      payload: <String, Object?>{'tripId': tripId},
    );
    return updated;
  }

  @override
  Future<Trip> cancelAssignedTrip({
    required String accessToken,
    required String tripId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (!isValidTripStageTransition(existing.stage, TripStage.cancelled)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Only assigned Trips can be cancelled before departure.',
        ),
      );
    }
    final nowUtc = fakeNowUtc;
    final cancelled = Trip(
      id: existing.id,
      vehicleId: existing.vehicleId,
      vehicleName: existing.vehicleName,
      vehicleLicensePlate: existing.vehicleLicensePlate,
      vehicleStatus: existing.vehicleStatus,
      vehicleCurrentOdometer: existing.vehicleCurrentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      stage: TripStage.cancelled,
      stops: existing.stops,
      createdByStaffId: existing.createdByStaffId,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = cancelled;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripCancelled,
      payload: <String, Object?>{'tripId': tripId},
    );
    return cancelled;
  }

  @override
  Future<List<TripStopOrderSummary>> listReadyDeliveryOrders({
    required String accessToken,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final assignedOrderIds = <String>{
      for (final trip in _tripsById.values)
        if (trip.stage != TripStage.cancelled)
          for (final stop in trip.stops)
            if (stop.stage != TripStopStage.skipped)
              for (final order in stop.orders) order.cateringOrderId,
    };
    final ready = _cateringOrdersById.values
        .where(
          (detail) =>
              detail.order.fulfillmentType == FulfillmentType.delivery &&
              detail.order.status == CateringOrderStatus.packed &&
              !assignedOrderIds.contains(detail.order.id),
        )
        .map(
          (detail) => TripStopOrderSummary(
            cateringOrderId: detail.order.id,
            clientName: detail.order.clientName,
            orderStatus: detail.order.status,
            deliveryOrPickupAtUtc: detail.order.handoffAtUtc,
            deliveryAddress: detail.order.deliveryAddress,
            packedContainerCount: detail.order.packedContainerCount,
            hotContainerCount: detail.order.packedHotContainers,
            coldContainerCount: detail.order.packedColdContainers,
            dryContainerCount: detail.order.packedDryContainers,
            dietaryFlags: detail.order.dietaryTags,
          ),
        )
        .toList()
      ..sort(
        (a, b) => a.deliveryOrPickupAtUtc.compareTo(b.deliveryOrPickupAtUtc),
      );
    return List<TripStopOrderSummary>.unmodifiable(ready);
  }

  @override
  Future<Trip> adjustAssignedTripStops({
    required String accessToken,
    required String tripId,
    required AdjustAssignedTripStopsRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can adjust orders on this Trip.',
        ),
      );
    }
    if (existing.stage != TripStage.assigned ||
        existing.purpose != TripPurpose.cateringDelivery) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.tripNotEditable,
          message: 'Only assigned delivery Trips can be adjusted before '
              'departure.',
        ),
      );
    }
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }

    final priorIds = existing.stops
        .expand((s) => s.orders)
        .map((o) => o.cateringOrderId)
        .toSet();
    for (final stop in request.stops) {
      for (final orderId in stop.cateringOrderIds) {
        if (!priorIds.contains(orderId)) {
          final detail = _cateringOrdersById[orderId];
          if (detail != null &&
              detail.order.status != CateringOrderStatus.packed) {
            throw const ApiException(
              statusCode: 409,
              error: ApiError(
                code: ApiErrorCodes.orderNotPacked,
                message: 'Drivers may only add packed Catering Orders.',
              ),
            );
          }
        }
      }
    }

    final nowUtc = fakeNowUtc;
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
      ignoreTripId: tripId,
    );
    final updated = Trip(
      id: existing.id,
      vehicleId: existing.vehicleId,
      vehicleName: existing.vehicleName,
      vehicleLicensePlate: existing.vehicleLicensePlate,
      vehicleStatus: existing.vehicleStatus,
      vehicleCurrentOdometer: existing.vehicleCurrentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      stage: existing.stage,
      stops: stops,
      createdByStaffId: existing.createdByStaffId,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripUpdated,
      payload: <String, Object?>{'tripId': tripId},
    );
    return _hydrateTrip(updated);
  }

  @override
  Future<Trip> startDeliveryTrip({
    required String accessToken,
    required StartDeliveryTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: checkError.code, message: checkError.message),
      );
    }
    final vehicle = _validateVehicleForDeliveryDeparture(
      vehicleId: request.vehicleId,
      driverStaffId: actor.profile.id,
      startOdometer: request.startOdometer,
    );
    final nowUtc = fakeNowUtc;
    final tripId = 'trip-${++_tripSequence}';
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
    );
    final orderIds =
        stops.expand((s) => s.orders).map((o) => o.cateringOrderId).toList();
    final loadsByOrderId = _validateOrderLoadsForFake(
      orderIds: orderIds,
      orderLoads: request.orderLoads,
    );

    if (!request.conditionCheck.passed &&
        request.conditionCheck.severity ==
            ConditionReportSeverity.unsafeDoNotUse) {
      _lockVehicleOutOfServiceFake(
        vehicle: vehicle,
        actor: actor.profile,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        nowUtc: nowUtc,
      );
    }

    return _commitDeliveryDepartureFake(
      tripId: tripId,
      existingTrip: null,
      vehicle: vehicle,
      actor: actor.profile,
      stops: stops,
      loadsByOrderId: loadsByOrderId,
      startOdometer: request.startOdometer,
      conditionCheck: request.conditionCheck,
      nowUtc: nowUtc,
    );
  }

  @override
  Future<Trip> startAssignedTrip({
    required String accessToken,
    required String tripId,
    required StartAssignedTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: checkError.code, message: checkError.message),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can start this Trip.',
        ),
      );
    }
    if (existing.stage != TripStage.assigned) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Only assigned Trips can be started.',
        ),
      );
    }

    final vehicle = _validateVehicleForDeliveryDeparture(
      vehicleId: existing.vehicleId,
      driverStaffId: actor.profile.id,
      startOdometer: request.startOdometer,
    );
    final orderIds = existing.stops
        .expand((s) => s.orders)
        .map((o) => o.cateringOrderId)
        .toList();
    final loadsByOrderId = _validateOrderLoadsForFake(
      orderIds: orderIds,
      orderLoads: request.orderLoads,
    );

    final nowUtc = fakeNowUtc;
    if (!request.conditionCheck.passed &&
        request.conditionCheck.severity ==
            ConditionReportSeverity.unsafeDoNotUse) {
      _lockVehicleOutOfServiceFake(
        vehicle: vehicle,
        actor: actor.profile,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        nowUtc: nowUtc,
      );
    }

    return _commitDeliveryDepartureFake(
      tripId: tripId,
      existingTrip: existing,
      vehicle: vehicle,
      actor: actor.profile,
      stops: existing.stops,
      loadsByOrderId: loadsByOrderId,
      startOdometer: request.startOdometer,
      conditionCheck: request.conditionCheck,
      nowUtc: nowUtc,
    );
  }

  @override
  Future<Trip> updateTripStop({
    required String accessToken,
    required String tripId,
    required String stopId,
    required UpdateTripStopRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final validationError = validateUpdateTripStopRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can update Trip Stops.',
        ),
      );
    }
    if (existing.stage != TripStage.enRoute) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Trip Stops can only be updated while en_route.',
        ),
      );
    }

    final stopIndex = existing.stops.indexWhere((s) => s.id == stopId);
    if (stopIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip Stop not found.',
        ),
      );
    }
    final currentStop = existing.stops[stopIndex];
    if (!isValidTripStopStageTransition(currentStop.stage, request.stage)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Invalid Trip Stop stage transition.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    var vehicle = _vehiclesById[existing.vehicleId]!;
    var lastOdo = existing.lastRecordedOdometer ?? vehicle.currentOdometer;

    if (request.stage == TripStopStage.arrived) {
      final odoError = validateMonotonicOdometer(
        nextOdometer: request.arrivalOdometer!,
        minimumOdometer: lastOdo,
        fieldLabel: 'Arrival odometer',
      );
      if (odoError != null) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(code: odoError.code, message: odoError.message),
        );
      }
      lastOdo = request.arrivalOdometer!;
      vehicle = vehicle.copyWith(
        currentOdometer: lastOdo,
        updatedAtUtc: nowUtc,
      );
      _vehiclesById[vehicle.id] = vehicle;
    }

    final nextStop = TripStop(
      id: currentStop.id,
      tripId: currentStop.tripId,
      sequence: currentStop.sequence,
      destinationLabel: currentStop.destinationLabel,
      address: currentStop.address,
      stage: request.stage,
      arrivalOdometer: request.stage == TripStopStage.arrived
          ? request.arrivalOdometer
          : currentStop.arrivalOdometer,
      arrivedAtUtc: request.stage == TripStopStage.arrived
          ? nowUtc
          : currentStop.arrivedAtUtc,
      completedAtUtc: request.stage == TripStopStage.completed
          ? nowUtc
          : currentStop.completedAtUtc,
      gpsLat: request.gpsLat ?? currentStop.gpsLat,
      gpsLng: request.gpsLng ?? currentStop.gpsLng,
      deliveryNote: request.stage == TripStopStage.completed
          ? (request.deliveryNote?.trim().isEmpty ?? true
              ? null
              : request.deliveryNote!.trim())
          : currentStop.deliveryNote,
      deliveryPhotoMediaId: request.stage == TripStopStage.completed
          ? request.deliveryPhotoMediaId
          : currentStop.deliveryPhotoMediaId,
      deliveryPhotoDownloadUrl: request.stage == TripStopStage.completed &&
              request.deliveryPhotoMediaId != null
          ? mediaContentPath(request.deliveryPhotoMediaId!)
          : currentStop.deliveryPhotoDownloadUrl,
      orders: currentStop.orders,
      createdAtUtc: currentStop.createdAtUtc,
      updatedAtUtc: nowUtc,
    );

    if (request.stage == TripStopStage.completed) {
      for (final stopOrder in currentStop.orders) {
        final detail = _cateringOrdersById[stopOrder.cateringOrderId];
        if (detail != null) {
          _cateringOrdersById[detail.order.id] = CateringOrderDetail(
            order: detail.order.copyWith(
              status: CateringOrderStatus.delivered,
              updatedAtUtc: nowUtc,
            ),
            lines: detail.lines,
            packItems: detail.packItems,
            variances: detail.variances,
            handoffs: detail.handoffs,
          );
          broadcastTopicEvent(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.orderUpdated,
            payload: <String, Object?>{
              'orderId': detail.order.id,
              'status': CateringOrderStatus.delivered.wireValue,
            },
          );
        }
      }
    }

    final nextStops = List<TripStop>.of(existing.stops);
    nextStops[stopIndex] = nextStop;
    final allTerminal = nextStops.every((s) => s.stage.isTerminal);
    final nextTripStage = allTerminal ? TripStage.returning : existing.stage;

    final updated = Trip(
      id: existing.id,
      vehicleId: vehicle.id,
      vehicleName: vehicle.name,
      vehicleLicensePlate: vehicle.licensePlate,
      vehicleStatus: vehicle.status,
      vehicleCurrentOdometer: vehicle.currentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      purposeNote: existing.purposeNote,
      stage: nextTripStage,
      startOdometer: existing.startOdometer,
      endOdometer: existing.endOdometer,
      lastRecordedOdometer: lastOdo,
      startConditionPassed: existing.startConditionPassed,
      endConditionPassed: existing.endConditionPassed,
      startedAtUtc: existing.startedAtUtc,
      returnedAtUtc: allTerminal ? nowUtc : existing.returnedAtUtc,
      parkedAtUtc: existing.parkedAtUtc,
      createdByStaffId: existing.createdByStaffId,
      stops: List<TripStop>.unmodifiable(nextStops),
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripStopUpdated,
      payload: <String, Object?>{'tripId': tripId, 'stopId': stopId},
    );
    return _hydrateTrip(updated);
  }

  Vehicle _validateVehicleForDeliveryDeparture({
    required String vehicleId,
    required String driverStaffId,
    required int startOdometer,
  }) {
    final vehicle = _vehiclesById[vehicleId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    if (!vehicle.isActive || vehicle.status == VehicleStatus.outOfService) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available to start a Trip.',
        ),
      );
    }
    if (vehicle.status == VehicleStatus.inTransit ||
        _tripsById.values.any(
          (t) => t.vehicleId == vehicle.id && t.stage.isActive,
        )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleHasActiveTrip,
          message: 'This Vehicle already has an active Trip.',
        ),
      );
    }
    if (_tripsById.values.any(
      (t) => t.driverStaffId == driverStaffId && t.stage.isActive,
    )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.driverHasActiveTrip,
          message: 'You already have an active Trip in progress.',
        ),
      );
    }
    final odoError = validateMonotonicOdometer(
      nextOdometer: startOdometer,
      minimumOdometer: vehicle.currentOdometer,
      fieldLabel: 'Start odometer',
    );
    if (odoError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: odoError.code, message: odoError.message),
      );
    }
    return vehicle;
  }

  Map<String, DriverOrderLoadInput> _validateOrderLoadsForFake({
    required List<String> orderIds,
    required List<DriverOrderLoadInput> orderLoads,
  }) {
    final byId = <String, DriverOrderLoadInput>{
      for (final l in orderLoads) l.cateringOrderId: l,
    };
    for (final orderId in orderIds) {
      final detail = _cateringOrdersById[orderId];
      if (detail == null) {
        throw ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Catering Order "$orderId" not found.',
          ),
        );
      }
      if (detail.order.status != CateringOrderStatus.packed) {
        throw const ApiException(
          statusCode: 409,
          error: ApiError(
            code: ApiErrorCodes.orderNotPacked,
            message: 'All attached Catering Orders must be packed before '
                'departure.',
          ),
        );
      }
      final load = byId[orderId];
      if (load == null) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.validationError,
            message: 'Loaded Handoff confirmation is required for every order.',
          ),
        );
      }
      final expected = (detail.order.packedContainerCount ?? 1) >= 1
          ? (detail.order.packedContainerCount ?? 1)
          : 1;
      final loadError = validateDriverOrderLoad(
        load: load,
        expectedContainerCount: expected,
      );
      if (loadError != null) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(code: loadError.code, message: loadError.message),
        );
      }
    }
    return byId;
  }

  Never _lockVehicleOutOfServiceFake({
    required Vehicle vehicle,
    required StaffMemberProfile actor,
    required String description,
    required String? photoMediaId,
    required DateTime nowUtc,
  }) {
    final reportId = 'cr-${++_conditionReportSequence}';
    _conditionReportsById[reportId] = ConditionReport(
      id: reportId,
      assetType: ConditionReportAssetType.vehicle,
      assetId: vehicle.id,
      assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
      checkPhase: ConditionReportCheckPhase.preTrip,
      reportedByStaffId: actor.id,
      reportedByStaffName: actor.displayName,
      severity: ConditionReportSeverity.unsafeDoNotUse,
      description: description,
      photoMediaId: photoMediaId,
      status: ConditionReportStatus.open,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = vehicle.copyWith(
      status: VehicleStatus.outOfService,
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
      updatedAtUtc: nowUtc,
    );
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': vehicle.id,
        'status': VehicleStatus.outOfService.wireValue,
      },
    );
    throw ApiException(
      statusCode: 409,
      error: ApiError(
        code: ApiErrorCodes.vehicleUnsafeLockout,
        message: 'Trip departure blocked: Vehicle "${vehicle.name}" has been '
            'locked Out of Service.',
      ),
    );
  }

  Trip _commitDeliveryDepartureFake({
    required String tripId,
    required Trip? existingTrip,
    required Vehicle vehicle,
    required StaffMemberProfile actor,
    required List<TripStop> stops,
    required Map<String, DriverOrderLoadInput> loadsByOrderId,
    required int startOdometer,
    required TripConditionCheckInput conditionCheck,
    required DateTime nowUtc,
  }) {
    if (!conditionCheck.passed) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        tripId: tripId,
        checkPhase: ConditionReportCheckPhase.preTrip,
        reportedByStaffId: actor.id,
        reportedByStaffName: actor.displayName,
        severity: conditionCheck.severity!,
        description: conditionCheck.description!.trim(),
        photoMediaId: conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
    }

    final updatedVehicle = vehicle.copyWith(
      status: VehicleStatus.inTransit,
      currentOdometer: startOdometer,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    for (final entry in loadsByOrderId.entries) {
      final orderId = entry.key;
      final load = entry.value;
      final detail = _cateringOrdersById[orderId]!;
      final expected = (detail.order.packedContainerCount ?? 1) >= 1
          ? (detail.order.packedContainerCount ?? 1)
          : 1;
      final handoffId = 'handoff-${++_tokenSequence}';
      final handoff = Handoff(
        id: handoffId,
        cateringOrderId: orderId,
        tripId: tripId,
        handoffType: HandoffType.driverLoad,
        expectedContainerCount: expected,
        actualContainerCount: load.actualContainerCount,
        note: load.note,
        staffMemberId: actor.id,
        staffMemberName: actor.displayName,
        occurredAtUtc: nowUtc,
      );
      final nextVariances = List<CateringVariance>.of(detail.variances);
      if (load.actualContainerCount != expected) {
        final vType = effectiveDriverLoadVarianceType(
          load: load,
          expectedContainerCount: expected,
        )!;
        nextVariances.add(
          CateringVariance(
            id: 'variance-${++_tokenSequence}',
            cateringOrderId: orderId,
            handoffId: handoffId,
            varianceType: vType,
            reason: load.varianceReason!.trim(),
            staffMemberId: actor.id,
            staffMemberName: actor.displayName,
            status: VarianceStatus.open,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
        );
      }
      _cateringOrdersById[orderId] = CateringOrderDetail(
        order: detail.order.copyWith(
          status: CateringOrderStatus.loaded,
          updatedAtUtc: nowUtc,
        ),
        lines: detail.lines,
        packItems: detail.packItems,
        variances: List<CateringVariance>.unmodifiable(nextVariances),
        handoffs: List<Handoff>.unmodifiable(<Handoff>[
          ...detail.handoffs,
          handoff,
        ]),
      );
    }

    final trip = Trip(
      id: tripId,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: actor.id,
      driverName: actor.displayName,
      purpose: TripPurpose.cateringDelivery,
      stage: TripStage.enRoute,
      startOdometer: startOdometer,
      lastRecordedOdometer: startOdometer,
      startConditionPassed: conditionCheck.passed,
      startedAtUtc: nowUtc,
      createdByStaffId: existingTrip?.createdByStaffId ?? actor.id,
      stops: stops,
      createdAtUtc: existingTrip?.createdAtUtc ?? nowUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = trip;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripStarted,
      payload: <String, Object?>{'tripId': tripId},
    );
    return _hydrateTrip(trip);
  }

  @override
  Future<Trip> startNonDeliveryTrip({
    required String accessToken,
    required StartNonDeliveryTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final validationError = validateStartNonDeliveryTripRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final vehicle = _vehiclesById[request.vehicleId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    if (!vehicle.isActive || vehicle.status == VehicleStatus.outOfService) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available to start a Trip.',
        ),
      );
    }
    if (vehicle.status == VehicleStatus.inTransit ||
        _tripsById.values.any(
          (t) => t.vehicleId == vehicle.id && t.stage.isActive,
        )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleHasActiveTrip,
          message: 'This Vehicle already has an active Trip.',
        ),
      );
    }
    if (_tripsById.values.any(
      (t) => t.driverStaffId == actor.profile.id && t.stage.isActive,
    )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.driverHasActiveTrip,
          message: 'You already have an active Trip in progress.',
        ),
      );
    }
    final odoError = validateMonotonicOdometer(
      nextOdometer: request.startOdometer,
      minimumOdometer: vehicle.currentOdometer,
      fieldLabel: 'Start odometer',
    );
    if (odoError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: odoError.code, message: odoError.message),
      );
    }

    final nowUtc = fakeNowUtc;
    if (!request.conditionCheck.passed &&
        request.conditionCheck.severity ==
            ConditionReportSeverity.unsafeDoNotUse) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        checkPhase: ConditionReportCheckPhase.preTrip,
        reportedByStaffId: actor.profile.id,
        reportedByStaffName: actor.profile.displayName,
        severity: ConditionReportSeverity.unsafeDoNotUse,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      _vehiclesById[vehicle.id] = vehicle.copyWith(
        status: VehicleStatus.outOfService,
        openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
        updatedAtUtc: nowUtc,
      );
      broadcastTopicEvent(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.vehicleUpdated,
        payload: <String, Object?>{
          'vehicleId': vehicle.id,
          'status': VehicleStatus.outOfService.wireValue,
        },
      );
      throw ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleUnsafeLockout,
          message: 'Trip departure blocked: Vehicle "${vehicle.name}" has been '
              'locked Out of Service.',
        ),
      );
    }

    final tripId = 'trip-${++_tripSequence}';
    if (!request.conditionCheck.passed) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        tripId: tripId,
        checkPhase: ConditionReportCheckPhase.preTrip,
        reportedByStaffId: actor.profile.id,
        reportedByStaffName: actor.profile.displayName,
        severity: request.conditionCheck.severity!,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
    }

    final updatedVehicle = vehicle.copyWith(
      status: VehicleStatus.inTransit,
      currentOdometer: request.startOdometer,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    final trip = Trip(
      id: tripId,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: actor.profile.id,
      driverName: actor.profile.displayName,
      purpose: request.purpose,
      purposeNote: request.purposeNote.trim(),
      stage: TripStage.onNonDeliveryTrip,
      startOdometer: request.startOdometer,
      lastRecordedOdometer: request.startOdometer,
      startConditionPassed: request.conditionCheck.passed,
      startedAtUtc: nowUtc,
      createdByStaffId: actor.profile.id,
      stops: const <TripStop>[],
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = trip;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripStarted,
      payload: <String, Object?>{'tripId': tripId},
    );
    return trip;
  }

  @override
  Future<Trip> parkTrip({
    required String accessToken,
    required String tripId,
    required ParkTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: checkError.code, message: checkError.message),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can park this Trip.',
        ),
      );
    }
    if (!isValidTripStageTransition(existing.stage, TripStage.parked)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Trip cannot be parked from its current stage.',
        ),
      );
    }
    final vehicle = _vehiclesById[existing.vehicleId]!;
    final minOdo = existing.lastRecordedOdometer ?? vehicle.currentOdometer;
    final odoError = validateMonotonicOdometer(
      nextOdometer: request.endOdometer,
      minimumOdometer: minOdo,
      fieldLabel: 'End odometer',
    );
    if (odoError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: odoError.code, message: odoError.message),
      );
    }

    final nowUtc = fakeNowUtc;
    var lockOutOfService = false;
    if (!request.conditionCheck.passed) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        tripId: tripId,
        checkPhase: ConditionReportCheckPhase.postTrip,
        reportedByStaffId: actor.profile.id,
        reportedByStaffName: actor.profile.displayName,
        severity: request.conditionCheck.severity!,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      if (request.conditionCheck.severity ==
          ConditionReportSeverity.unsafeDoNotUse) {
        lockOutOfService = true;
      }
    }

    final nextVehicleStatus =
        (lockOutOfService || _countOpenUnsafeReportsForVehicle(vehicle.id) > 0)
            ? VehicleStatus.outOfService
            : VehicleStatus.parked;
    final updatedVehicle = vehicle.copyWith(
      status: nextVehicleStatus,
      currentOdometer: request.endOdometer,
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    final parked = Trip(
      id: existing.id,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      purposeNote: existing.purposeNote,
      stage: TripStage.parked,
      startOdometer: existing.startOdometer,
      endOdometer: request.endOdometer,
      lastRecordedOdometer: request.endOdometer,
      startConditionPassed: existing.startConditionPassed,
      endConditionPassed: request.conditionCheck.passed,
      startedAtUtc: existing.startedAtUtc,
      returnedAtUtc: existing.returnedAtUtc,
      parkedAtUtc: nowUtc,
      createdByStaffId: existing.createdByStaffId,
      stops: existing.stops,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = parked;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripParked,
      payload: <String, Object?>{'tripId': tripId},
    );
    return parked;
  }

  @override
  Future<Trip> forceCloseTrip({
    required String accessToken,
    required String tripId,
    required ForceCloseTripRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateForceCloseTripRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (!isValidTripStageTransition(existing.stage, TripStage.forceClosed)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Only active Trips can be force-closed.',
        ),
      );
    }

    final vehicle = _vehiclesById[existing.vehicleId]!;
    final minOdo = existing.lastRecordedOdometer ?? vehicle.currentOdometer;
    if (request.endOdometer != null) {
      final odoError = validateMonotonicOdometer(
        nextOdometer: request.endOdometer!,
        minimumOdometer: minOdo,
        fieldLabel: 'Closing odometer',
      );
      if (odoError != null) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(code: odoError.code, message: odoError.message),
        );
      }
    }

    final dispositionsByStopId = <String, ForceCloseStopDisposition>{
      for (final d in request.stopDispositions) d.stopId.trim(): d.disposition,
    };
    final stopsById = <String, TripStop>{
      for (final s in existing.stops) s.id: s,
    };
    for (final submittedStopId in dispositionsByStopId.keys) {
      final stop = stopsById[submittedStopId];
      if (stop == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Trip Stop not found.',
          ),
        );
      }
      if (stop.stage.isTerminal) {
        throw const ApiException(
          statusCode: 409,
          error: ApiError(
            code: ApiErrorCodes.invalidTripStageTransition,
            message: 'Completed or skipped Trip Stops cannot receive a '
                'Force-Close disposition.',
          ),
        );
      }
    }

    final incompleteStops =
        existing.stops.where((s) => !s.stage.isTerminal).toList();
    for (final stop in incompleteStops) {
      if (!dispositionsByStopId.containsKey(stop.id)) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.stopDispositionRequired,
            message: 'An explicit disposition is required for every '
                'non-completed Trip Stop.',
          ),
        );
      }
    }

    final nowUtc = fakeNowUtc;
    final transitionedOrders =
        <({String orderId, CateringOrderStatus status})>[];
    final updatedStops = existing.stops.map((stop) {
      if (stop.stage.isTerminal) {
        return stop;
      }
      final disposition = dispositionsByStopId[stop.id]!;
      final nextStopStage =
          disposition == ForceCloseStopDisposition.markDelivered
              ? TripStopStage.completed
              : TripStopStage.skipped;
      final nextOrderStatus =
          disposition == ForceCloseStopDisposition.markDelivered
              ? CateringOrderStatus.delivered
              : CateringOrderStatus.packed;

      for (final stopOrder in stop.orders) {
        final detail = _cateringOrdersById[stopOrder.cateringOrderId];
        if (detail != null &&
            detail.order.status == CateringOrderStatus.loaded) {
          _cateringOrdersById[stopOrder.cateringOrderId] = CateringOrderDetail(
            order: detail.order.copyWith(
              status: nextOrderStatus,
              updatedAtUtc: nowUtc,
            ),
            lines: detail.lines,
            packItems: detail.packItems,
            variances: detail.variances,
            handoffs: detail.handoffs,
          );
          transitionedOrders.add(
            (orderId: stopOrder.cateringOrderId, status: nextOrderStatus),
          );
        }
      }

      return TripStop(
        id: stop.id,
        tripId: stop.tripId,
        sequence: stop.sequence,
        destinationLabel: stop.destinationLabel,
        address: stop.address,
        stage: nextStopStage,
        arrivalOdometer: stop.arrivalOdometer,
        arrivedAtUtc: stop.arrivedAtUtc,
        completedAtUtc: nextStopStage == TripStopStage.completed
            ? nowUtc
            : stop.completedAtUtc,
        gpsLat: stop.gpsLat,
        gpsLng: stop.gpsLng,
        deliveryNote: stop.deliveryNote,
        deliveryPhotoMediaId: stop.deliveryPhotoMediaId,
        deliveryPhotoDownloadUrl: stop.deliveryPhotoDownloadUrl,
        orders: stop.orders,
        createdAtUtc: stop.createdAtUtc,
        updatedAtUtc: nowUtc,
      );
    }).toList(growable: false);

    final nextVehicleStatus = (vehicle.status == VehicleStatus.outOfService ||
            _countOpenUnsafeReportsForVehicle(vehicle.id) > 0)
        ? VehicleStatus.outOfService
        : VehicleStatus.parked;
    final nextOdometer = request.endOdometer ?? vehicle.currentOdometer;
    final updatedVehicle = vehicle.copyWith(
      status: nextVehicleStatus,
      currentOdometer: nextOdometer,
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    final closed = Trip(
      id: existing.id,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      purposeNote: existing.purposeNote,
      stage: TripStage.forceClosed,
      startOdometer: existing.startOdometer,
      endOdometer: request.endOdometer ?? existing.endOdometer,
      lastRecordedOdometer:
          request.endOdometer ?? existing.lastRecordedOdometer,
      startConditionPassed: existing.startConditionPassed,
      endConditionPassed: existing.endConditionPassed,
      startedAtUtc: existing.startedAtUtc,
      returnedAtUtc: existing.returnedAtUtc,
      parkedAtUtc: existing.parkedAtUtc,
      forceClosedAtUtc: nowUtc,
      forceClosedByStaffId: actor.profile.id,
      forceClosedByStaffName: actor.profile.displayName,
      forceCloseNote: request.forceCloseNote.trim(),
      createdByStaffId: existing.createdByStaffId,
      stops: List<TripStop>.unmodifiable(updatedStops),
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = closed;

    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripForceClosed,
      payload: <String, Object?>{'tripId': tripId},
    );
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': updatedVehicle.id,
        'status': updatedVehicle.status.wireValue,
        'currentOdometer': updatedVehicle.currentOdometer,
      },
    );
    for (final order in transitionedOrders) {
      broadcastTopicEvent(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.orderUpdated,
        payload: <String, Object?>{
          'orderId': order.orderId,
          'status': order.status.wireValue,
        },
      );
      broadcastTopicEvent(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.orderUpdated,
        payload: <String, Object?>{
          'orderId': order.orderId,
          'status': order.status.wireValue,
        },
      );
    }

    return _hydrateTrip(closed);
  }

  @override
  void dispose() {
    disposed = true;
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      unawaited(socket.close());
    }
  }
}

/// Seam 2 canonical Flutter widget/flow harness pumping the real app shell
/// wired to [InMemoryKitchenHeroTransport], [InMemorySessionStorage],
/// [RecordingChimePlayer], and [InMemoryOfflineQueueStore].
class AppTestHarness {
  AppTestHarness({
    required this.transport,
    SessionStorage? sessionStorage,
    this.mediaPicker,
    this.imageCompressor,
    ChimePlayer? chimePlayer,
    OfflineQueueStore? offlineQueueStore,
  })  : sessionStorage = sessionStorage ?? InMemorySessionStorage(),
        chimePlayer = chimePlayer ?? RecordingChimePlayer(),
        offlineQueueStore = offlineQueueStore ?? InMemoryOfflineQueueStore();

  final InMemoryKitchenHeroTransport transport;
  final SessionStorage sessionStorage;
  final MediaFilePicker? mediaPicker;
  final MediaImageCompressor? imageCompressor;
  final ChimePlayer chimePlayer;
  final OfflineQueueStore offlineQueueStore;

  Future<void> pumpApp(
    WidgetTester tester, {
    Size viewportSize = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = viewportSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      KitchenHeroApp(
        key: UniqueKey(),
        transport: transport,
        sessionStorage: sessionStorage,
        mediaPicker: mediaPicker,
        imageCompressor: imageCompressor,
        chimePlayer: chimePlayer,
        offlineQueueStore: offlineQueueStore,
      ),
    );
  }
}

/// Verifies that every interactive button and choice chip inside [scope]
/// meets the shared counter tablet glove-ergonomics minimum height (`>= 56px`).
void expectGloveFriendlyTargets(
  WidgetTester tester,
  Finder scope, {
  double minHeight = 56,
}) {
  final targets = <Finder>[
    find.descendant(of: scope, matching: find.byType(FilledButton)),
    find.descendant(of: scope, matching: find.byType(OutlinedButton)),
    find.descendant(of: scope, matching: find.byType(TextButton)),
    find.descendant(of: scope, matching: find.byType(ChoiceChip)),
  ];
  for (final group in targets) {
    final elements = group.evaluate().toList(growable: false);
    for (var i = 0; i < elements.length; i++) {
      final size = tester.getSize(group.at(i));
      expect(
        size.height,
        greaterThanOrEqualTo(minHeight),
        reason: 'Interactive control ${elements[i].widget} must be at least '
            '${minHeight}px tall for glove-friendly tablet ergonomics.',
      );
    }
  }
}
