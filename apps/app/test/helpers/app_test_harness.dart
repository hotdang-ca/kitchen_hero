import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/app/kitchen_hero_app.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

export 'package:kitchen_hero_app/src/auth/session_storage.dart'
    show InMemorySessionStorage;

class _FakeStaffAccount {
  _FakeStaffAccount({
    required this.profile,
    required this.password,
  });

  StaffMemberProfile profile;
  final String password;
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

  final Map<String, _FakeStaffAccount> _accountsById =
      <String, _FakeStaffAccount>{};
  final Map<String, _FakeAccessTokenRecord> _accessTokens =
      <String, _FakeAccessTokenRecord>{};
  final Map<String, _FakeRefreshTokenRecord> _refreshTokens =
      <String, _FakeRefreshTokenRecord>{};
  int _tokenSequence = 0;

  void registerStaffMember(
    StaffMemberProfile profile, {
    required String password,
  }) {
    _accountsById[profile.id] = _FakeStaffAccount(
      profile: profile,
      password: password,
    );
  }

  void deactivateStaffMember(String staffMemberId) {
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

    if (match == null || match.password != request.password) {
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
  void dispose() {
    disposed = true;
  }
}

/// Seam 2 canonical Flutter widget/flow harness pumping the real app shell
/// wired to [InMemoryKitchenHeroTransport] and [InMemorySessionStorage].
class AppTestHarness {
  AppTestHarness({
    required this.transport,
    SessionStorage? sessionStorage,
  }) : sessionStorage = sessionStorage ?? InMemorySessionStorage();

  final InMemoryKitchenHeroTransport transport;
  final SessionStorage sessionStorage;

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
      ),
    );
  }
}
