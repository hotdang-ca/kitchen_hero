import 'package:flutter/foundation.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

enum AuthStatus {
  initializing,
  unauthenticated,
  authenticated,
}

/// Manages individual Staff Member authentication state, local session
/// persistence across reloads, transparent refresh-token rotation, and clean
/// sign-out.
class AuthController extends ChangeNotifier {
  AuthController({
    required KitchenHeroTransport transport,
    required SessionStorage sessionStorage,
  })  : _transport = transport,
        _sessionStorage = sessionStorage;

  final KitchenHeroTransport _transport;
  final SessionStorage _sessionStorage;

  AuthStatus _status = AuthStatus.initializing;
  AuthSession? _session;
  String? _noticeMessage;

  AuthStatus get status => _status;

  AuthSession? get session => _session;

  StaffMemberProfile? get staffMember => _session?.staffMember;

  String? get noticeMessage => _noticeMessage;

  Future<void> restoreSession() async {
    _status = AuthStatus.initializing;
    notifyListeners();

    final stored = await _sessionStorage.readSession();
    if (stored == null) {
      _session = null;
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }

    await _validateOrRefresh(stored);
  }

  Future<void> signIn({
    required String email,
    required String password,
    String? deviceLabel,
  }) async {
    final session = await _transport.loginIndividual(
      IndividualLoginRequest(
        email: email.trim(),
        password: password,
        deviceLabel: deviceLabel,
      ),
    );
    await _sessionStorage.writeSession(session);
    _session = session;
    _noticeMessage = null;
    _status = AuthStatus.authenticated;
    notifyListeners();
  }

  Future<void> signOut() async {
    final current = _session;
    if (current != null) {
      try {
        await _transport.logout(
          LogoutRequest(refreshToken: current.refreshToken),
        );
      } on Exception {
        // Always clear local session state even if server logout fails.
      }
    }
    await _sessionStorage.clearSession();
    _session = null;
    _noticeMessage = null;
    _status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  Future<void> _validateOrRefresh(AuthSession stored) async {
    try {
      final identity = await _transport.fetchCurrentIdentity(
        accessToken: stored.accessToken,
      );
      final updated = AuthSession(
        accessToken: stored.accessToken,
        accessTokenExpiresAtUtc: stored.accessTokenExpiresAtUtc,
        refreshToken: stored.refreshToken,
        refreshTokenExpiresAtUtc: stored.refreshTokenExpiresAtUtc,
        staffMember: identity.staffMember,
      );
      await _sessionStorage.writeSession(updated);
      _session = updated;
      _noticeMessage = null;
      _status = AuthStatus.authenticated;
      notifyListeners();
    } on ApiException catch (error) {
      if (error.error.code == ApiErrorCodes.tokenExpired) {
        await _tryRefresh(stored.refreshToken);
        return;
      }
      if (_isTerminalAuthError(error.error.code)) {
        await _expireLocally(_messageForAuthError(error));
        return;
      }
      // Preserve stored credentials across transient server/network outages.
      _surfaceTransientFailure(
        'Unable to reach Kitchen Hero server to verify your session. '
        'Your session has been preserved; try again once connected.',
      );
    } on Exception {
      _surfaceTransientFailure(
        'Unable to reach Kitchen Hero server to verify your session. '
        'Your session has been preserved; try again once connected.',
      );
    }
  }

  Future<void> _tryRefresh(String refreshToken) async {
    try {
      final rotated = await _transport.refreshSession(
        RefreshSessionRequest(refreshToken: refreshToken),
      );
      await _sessionStorage.writeSession(rotated);
      _session = rotated;
      _noticeMessage = null;
      _status = AuthStatus.authenticated;
      notifyListeners();
    } on ApiException catch (error) {
      if (_isTerminalAuthError(error.error.code)) {
        await _expireLocally(_messageForAuthError(error));
        return;
      }
      _surfaceTransientFailure(
        'Unable to reach Kitchen Hero server to refresh your session. '
        'Your session has been preserved; try again once connected.',
      );
    } on Exception {
      _surfaceTransientFailure(
        'Unable to reach Kitchen Hero server to refresh your session. '
        'Your session has been preserved; try again once connected.',
      );
    }
  }

  Future<void> _expireLocally(String message) async {
    await _sessionStorage.clearSession();
    _session = null;
    _noticeMessage = message;
    _status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  void _surfaceTransientFailure(String message) {
    _session = null;
    _noticeMessage = message;
    _status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  bool _isTerminalAuthError(String code) {
    return code == ApiErrorCodes.tokenExpired ||
        code == ApiErrorCodes.tokenRevoked ||
        code == ApiErrorCodes.tokenReuseDetected ||
        code == ApiErrorCodes.staffDeactivated ||
        code == ApiErrorCodes.unauthenticated;
  }

  String _messageForAuthError(ApiException error) {
    return switch (error.error.code) {
      ApiErrorCodes.staffDeactivated =>
        'Your Staff Member account has been deactivated. '
            'Please contact a Manager or Admin.',
      ApiErrorCodes.tokenReuseDetected =>
        'Your session was revoked for security reasons. Please sign in again.',
      ApiErrorCodes.tokenExpired ||
      ApiErrorCodes.tokenRevoked ||
      ApiErrorCodes.unauthenticated =>
        'Your session has expired. Please sign in again.',
      _ => error.error.message,
    };
  }
}
