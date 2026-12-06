import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Persistent local storage boundary for the signed-in Staff Member session.
abstract interface class SessionStorage {
  Future<AuthSession?> readSession();

  Future<void> writeSession(AuthSession session);

  Future<void> clearSession();
}

/// In-memory [SessionStorage] implementation for Seam 2 Flutter flow tests.
class InMemorySessionStorage implements SessionStorage {
  InMemorySessionStorage({AuthSession? initialSession})
      : _session = initialSession;

  AuthSession? _session;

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
}

/// Secure local [SessionStorage] backed by [FlutterSecureStorage] for
/// persisting individual sessions across reloads on Web, Tablet, and Mobile.
class SecureSessionStorage implements SessionStorage {
  SecureSessionStorage({
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? const FlutterSecureStorage();

  static const String _sessionKey = 'kitchen_hero.individual_auth_session';

  final FlutterSecureStorage _storage;

  @override
  Future<AuthSession?> readSession() async {
    final raw = await _storage.read(key: _sessionKey);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await clearSession();
        return null;
      }
      return AuthSession.fromJson(Map<String, Object?>.from(decoded));
    } on Exception {
      await clearSession();
      return null;
    }
  }

  @override
  Future<void> writeSession(AuthSession session) async {
    await _storage.write(
      key: _sessionKey,
      value: jsonEncode(session.toJson()),
    );
  }

  @override
  Future<void> clearSession() async {
    await _storage.delete(key: _sessionKey);
  }
}
