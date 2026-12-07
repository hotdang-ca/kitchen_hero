import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:meta/meta.dart';

@immutable
class VerifiedAccessToken {
  const VerifiedAccessToken({
    required this.staffMemberId,
    required this.roles,
    required this.issuedAtUtc,
    required this.expiresAtUtc,
  });

  final String staffMemberId;
  final List<StaffRole> roles;
  final DateTime issuedAtUtc;
  final DateTime expiresAtUtc;
}

@immutable
class VerifiedActingStaffToken {
  const VerifiedActingStaffToken({
    required this.stationId,
    required this.staffMemberId,
    required this.issuedAtUtc,
    required this.expiresAtUtc,
  });

  final String stationId;
  final String staffMemberId;
  final DateTime issuedAtUtc;
  final DateTime expiresAtUtc;
}

@immutable
class IssuedAccessToken {
  const IssuedAccessToken({
    required this.token,
    required this.expiresAtUtc,
  });

  final String token;
  final DateTime expiresAtUtc;
}

/// HS256 JWT issuer and verifier for individual Staff Member access tokens and
/// Station-bound acting Staff Member attribution tokens, driven by an
/// injectable UTC [Clock].
class JwtTokenService {
  JwtTokenService({
    required String secret,
    required Duration accessTokenTtl,
    Duration actingStaffTokenTtl = const Duration(minutes: 15),
    Clock? clock,
    String issuer = 'kitchen_hero_api',
  })  : _secretBytes = utf8.encode(secret),
        _accessTokenTtl = accessTokenTtl,
        _actingStaffTokenTtl = actingStaffTokenTtl,
        _clock = clock ?? systemClock,
        _issuer = issuer;

  static const String _actingTokenType = 'acting_staff';

  final List<int> _secretBytes;
  final Duration _accessTokenTtl;
  final Duration _actingStaffTokenTtl;
  final Clock _clock;
  final String _issuer;

  IssuedAccessToken issueIndividualAccessToken({
    required String staffMemberId,
    required List<StaffRole> roles,
  }) {
    final nowUtc = _clock().toUtc();
    final expiresAtUtc = nowUtc.add(_accessTokenTtl);
    final payload = <String, Object?>{
      'iss': _issuer,
      'sub': staffMemberId,
      'sessionType': AuthSessionType.individual.wireValue,
      'roles': roles.map((role) => role.wireValue).toList(growable: false),
      'iat': nowUtc.millisecondsSinceEpoch ~/ 1000,
      'exp': expiresAtUtc.millisecondsSinceEpoch ~/ 1000,
    };
    return IssuedAccessToken(
      token: _sign(payload),
      expiresAtUtc: expiresAtUtc,
    );
  }

  IssuedAccessToken issueActingStaffToken({
    required String stationId,
    required String staffMemberId,
  }) {
    final nowUtc = _clock().toUtc();
    final expiresAtUtc = nowUtc.add(_actingStaffTokenTtl);
    final payload = <String, Object?>{
      'iss': _issuer,
      'sub': staffMemberId,
      'stationId': stationId,
      'tokenType': _actingTokenType,
      'iat': nowUtc.millisecondsSinceEpoch ~/ 1000,
      'exp': expiresAtUtc.millisecondsSinceEpoch ~/ 1000,
    };
    return IssuedAccessToken(
      token: _sign(payload),
      expiresAtUtc: expiresAtUtc,
    );
  }

  VerifiedAccessToken verify(String token) {
    final payload = _verifyAndDecodePayload(
      token,
      tokenLabel: 'access token',
    );

    final sub = payload['sub'];
    final iat = payload['iat'];
    final exp = payload['exp'];
    final rawSessionType = payload['sessionType'];
    final rawRoles = payload['roles'];

    if (sub is! String ||
        sub.isEmpty ||
        iat is! int ||
        exp is! int ||
        rawSessionType != AuthSessionType.individual.wireValue ||
        rawRoles is! List) {
      throw AuthException.unauthenticated('Incomplete access token claims.');
    }

    final roles = <StaffRole>[];
    for (final item in rawRoles) {
      if (item is! String) {
        throw AuthException.unauthenticated('Invalid roles claim.');
      }
      final parsedRole = StaffRole.tryFromWireValue(item);
      if (parsedRole == null) {
        throw AuthException.unauthenticated('Unknown role claim: $item');
      }
      roles.add(parsedRole);
    }

    final nowSeconds = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
    if (nowSeconds >= exp) {
      throw AuthException.tokenExpired('Access token has expired.');
    }

    return VerifiedAccessToken(
      staffMemberId: sub,
      roles: List<StaffRole>.unmodifiable(roles),
      issuedAtUtc: DateTime.fromMillisecondsSinceEpoch(iat * 1000, isUtc: true),
      expiresAtUtc:
          DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true),
    );
  }

  VerifiedActingStaffToken verifyActingStaffToken(String token) {
    final payload = _verifyAndDecodePayload(
      token,
      tokenLabel: 'acting Staff Member token',
    );

    final sub = payload['sub'];
    final stationId = payload['stationId'];
    final tokenType = payload['tokenType'];
    final iat = payload['iat'];
    final exp = payload['exp'];

    if (sub is! String ||
        sub.isEmpty ||
        stationId is! String ||
        stationId.isEmpty ||
        tokenType != _actingTokenType ||
        iat is! int ||
        exp is! int) {
      throw AuthException.unauthenticated(
        'Incomplete acting Staff Member token claims.',
      );
    }

    final nowSeconds = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
    if (nowSeconds >= exp) {
      throw AuthException.tokenExpired(
        'Acting Staff Member token has expired.',
      );
    }

    return VerifiedActingStaffToken(
      stationId: stationId,
      staffMemberId: sub,
      issuedAtUtc: DateTime.fromMillisecondsSinceEpoch(iat * 1000, isUtc: true),
      expiresAtUtc:
          DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true),
    );
  }

  Map<String, Object?> _verifyAndDecodePayload(
    String token, {
    required String tokenLabel,
  }) {
    final parts = token.split('.');
    if (parts.length != 3) {
      throw AuthException.unauthenticated('Malformed $tokenLabel.');
    }

    final headerSegment = parts[0];
    final payloadSegment = parts[1];
    final signatureSegment = parts[2];

    final signingInput = '$headerSegment.$payloadSegment';
    final expectedSignature = _computeSignature(signingInput);
    final providedSignature = _tryDecodeBase64Url(signatureSegment);
    if (providedSignature == null ||
        !_constantTimeEquals(expectedSignature, providedSignature)) {
      throw AuthException.unauthenticated('Invalid $tokenLabel signature.');
    }

    final header = _tryDecodeJsonMap(headerSegment);
    if (header == null || header['alg'] != 'HS256') {
      throw AuthException.unauthenticated('Unsupported $tokenLabel header.');
    }

    final payload = _tryDecodeJsonMap(payloadSegment);
    if (payload == null) {
      throw AuthException.unauthenticated('Malformed $tokenLabel payload.');
    }

    if (payload['iss'] != _issuer) {
      throw AuthException.unauthenticated('Invalid $tokenLabel issuer.');
    }

    return payload;
  }

  String _sign(Map<String, Object?> payload) {
    final headerJson = jsonEncode(
      const <String, String>{'alg': 'HS256', 'typ': 'JWT'},
    );
    final payloadJson = jsonEncode(payload);
    final headerSegment = _encodeBase64Url(utf8.encode(headerJson));
    final payloadSegment = _encodeBase64Url(utf8.encode(payloadJson));
    final signingInput = '$headerSegment.$payloadSegment';
    final signatureSegment = _encodeBase64Url(_computeSignature(signingInput));
    return '$signingInput.$signatureSegment';
  }

  List<int> _computeSignature(String signingInput) {
    final hmac = Hmac(sha256, _secretBytes);
    return hmac.convert(utf8.encode(signingInput)).bytes;
  }

  String _encodeBase64Url(List<int> bytes) {
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  List<int>? _tryDecodeBase64Url(String input) {
    try {
      return base64Url.decode(base64Url.normalize(input));
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?>? _tryDecodeJsonMap(String segment) {
    final bytes = _tryDecodeBase64Url(segment);
    if (bytes == null) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map) {
        return Map<String, Object?>.from(decoded);
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
