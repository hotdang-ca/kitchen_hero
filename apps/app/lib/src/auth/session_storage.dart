import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Persistent local storage boundary for the signed-in Staff Member session
/// and paired shared Station device token.
abstract interface class SessionStorage {
  Future<AuthSession?> readSession();

  Future<void> writeSession(AuthSession session);

  Future<void> clearSession();

  Future<StationSession?> readStationSession();

  Future<void> writeStationSession(StationSession session);

  Future<void> clearStationSession();
}

/// In-memory [SessionStorage] implementation for Seam 2 Flutter flow tests.
class InMemorySessionStorage implements SessionStorage {
  InMemorySessionStorage({
    AuthSession? initialSession,
    StationSession? initialStationSession,
  })  : _session = initialSession,
        _stationSession = initialStationSession;

  AuthSession? _session;
  StationSession? _stationSession;

  @override
  Future<AuthSession?> readSession() async => _session;

  @override
  Future<void> writeSession(AuthSession session) async {
    _session = session;
  }

  @override
  Future<void> clearSession() async {
    _session = null;
  }

  @override
  Future<StationSession?> readStationSession() async => _stationSession;

  @override
  Future<void> writeStationSession(StationSession session) async {
    _stationSession = session;
  }

  @override
  Future<void> clearStationSession() async {
    _stationSession = null;
  }
}

/// Secure local [SessionStorage] backed by [FlutterSecureStorage] for
/// persisting individual sessions and Station device tokens across reloads on
/// Web, Tablet, and Mobile.
class SecureSessionStorage implements SessionStorage {
  SecureSessionStorage({
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? const FlutterSecureStorage();

  static const String _sessionKey = 'kitchen_hero.individual_auth_session';
  static const String _stationSessionKey =
      'kitchen_hero.station_device_session';

  final FlutterSecureStorage _storage;

  @override
  Future<AuthSession?> readSession() {
    return _readJson<AuthSession>(_sessionKey, AuthSession.fromJson);
  }

  @override
  Future<void> writeSession(AuthSession session) {
    return _writeJson(_sessionKey, session.toJson());
  }

  @override
  Future<void> clearSession() => _storage.delete(key: _sessionKey);

  @override
  Future<StationSession?> readStationSession() {
    return _readJson<StationSession>(
      _stationSessionKey,
      StationSession.fromJson,
    );
  }

  @override
  Future<void> writeStationSession(StationSession session) {
    return _writeJson(_stationSessionKey, session.toJson());
  }

  @override
  Future<void> clearStationSession() =>
      _storage.delete(key: _stationSessionKey);

  Future<T?> _readJson<T>(
    String key,
    T Function(Map<String, Object?> json) fromJson,
  ) async {
    final raw = await _storage.read(key: key);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await _storage.delete(key: key);
        return null;
      }
      return fromJson(Map<String, Object?>.from(decoded));
    } on Exception {
      await _storage.delete(key: key);
      return null;
    }
  }

  Future<void> _writeJson(String key, Map<String, Object?> json) {
    return _storage.write(key: key, value: jsonEncode(json));
  }
}
