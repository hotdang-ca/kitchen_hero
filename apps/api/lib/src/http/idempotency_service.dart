import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

/// Default retention window for server-side idempotency records (ADR-0004).
const Duration defaultIdempotencyTtl = Duration(hours: 24);

/// Maximum accepted length for a client-supplied `Idempotency-Key` header.
const int maxIdempotencyKeyLength = 128;

/// Typed HTTP exception for `Idempotency-Key` validation and conflict errors.
class IdempotencyException implements ApiHttpException {
  const IdempotencyException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory IdempotencyException.invalidKey() => const IdempotencyException(
        statusCode: HttpStatus.badRequest,
        code: ApiErrorCodes.validationError,
        message: 'Idempotency-Key header must be 1 to 128 non-whitespace '
            'characters.',
      );

  factory IdempotencyException.payloadMismatch() => const IdempotencyException(
        statusCode: HttpStatus.conflict,
        code: ApiErrorCodes.idempotencyKeyConflict,
        message: 'Idempotency-Key was already used with a different request '
            'payload.',
      );

  @override
  final int statusCode;

  @override
  final String code;

  @override
  final String message;

  @override
  final Map<String, Object?>? details;

  @override
  String toString() => 'IdempotencyException($statusCode, $code, $message)';
}

/// PostgreSQL-backed enforcement for optional `Idempotency-Key` headers on
/// queueable high-frequency operational mutations (ADR-0004).
class IdempotencyService {
  IdempotencyService({
    required Pool<void> pool,
    Clock? clock,
    this.ttl = defaultIdempotencyTtl,
  })  : _pool = pool,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final Clock _clock;
  final Duration ttl;
  final Map<String, Future<void>> _inFlightLocks = <String, Future<void>>{};

  /// Computes a deterministic SHA-256 hex digest of a canonical JSON payload.
  static String hashPayload(Map<String, Object?>? payload) {
    final canonical = jsonEncode(_canonicalize(payload ?? const {}));
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  /// Derives the principal scope string for an [ActingStaffAttribution].
  static String scopeForAttribution(ActingStaffAttribution attribution) {
    if (attribution.sessionType == AuthSessionType.station) {
      return 'station:${attribution.stationId}:'
          '${attribution.actingStaffMember.id}';
    }
    return 'individual:${attribution.actingStaffMember.id}';
  }

  /// Derives the principal scope string for an [IndividualPrincipal].
  static String scopeForIndividual(IndividualPrincipal principal) {
    return 'individual:${principal.staffMember.id}';
  }

  /// Executes [action] with optional `Idempotency-Key` replay protection.
  ///
  /// - If [rawIdempotencyKey] is null or blank, [action] runs directly.
  /// - If an unexpired record exists with a matching payload hash, returns
  ///   the stored status code and JSON body without invoking [action].
  /// - If an unexpired record exists with a different payload hash, throws
  ///   [IdempotencyException.payloadMismatch] (`409 Conflict`).
  /// - Only `2xx` responses are persisted for [ttl] (24 hours); `4xx`/`5xx`
  ///   responses and thrown exceptions are never cached.
  Future<Response> execute({
    required String? rawIdempotencyKey,
    required String principalScope,
    required HttpMethod method,
    required String path,
    required Map<String, Object?>? payload,
    required Future<Response> Function() action,
  }) async {
    final key = rawIdempotencyKey?.trim();
    if (key == null || key.isEmpty) {
      return action();
    }
    if (key.length > maxIdempotencyKeyLength) {
      throw IdempotencyException.invalidKey();
    }

    final normalizedMethod = method.value.toUpperCase();
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final requestHash = hashPayload(payload);
    final lockKey = '$principalScope|$normalizedMethod|$normalizedPath|$key';

    return _withPerKeyLock(lockKey, () async {
      final nowUtc = _clock().toUtc();

      // Opportunistically clean up expired idempotency records so expired keys
      // allow fresh execution and table size stays bounded.
      await _pool.execute(
        Sql.named(
          'DELETE FROM idempotency_keys WHERE expires_at <= @now',
        ),
        parameters: <String, Object?>{'now': nowUtc},
      );

      final existing = await _pool.execute(
        Sql.named('''
          SELECT request_hash, status_code, response_body
          FROM idempotency_keys
          WHERE idempotency_key = @key
            AND principal_scope = @scope
            AND method = @method
            AND path = @path
            AND expires_at > @now
        '''),
        parameters: <String, Object?>{
          'key': key,
          'scope': principalScope,
          'method': normalizedMethod,
          'path': normalizedPath,
          'now': nowUtc,
        },
      );

      if (existing.isNotEmpty) {
        final row = existing.first;
        final storedHash = row[0]! as String;
        final storedStatus = row[1]! as int;
        final storedBody = row[2]! as String;

        if (storedHash != requestHash) {
          throw IdempotencyException.payloadMismatch();
        }

        return Response(
          statusCode: storedStatus,
          body: storedBody,
          headers: const <String, Object>{
            HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
          },
        );
      }

      final response = await action();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return response;
      }

      final responseBody = await response.body();
      final expiresAtUtc = nowUtc.add(ttl);

      await _pool.execute(
        Sql.named('''
          INSERT INTO idempotency_keys (
            idempotency_key,
            principal_scope,
            method,
            path,
            request_hash,
            status_code,
            response_body,
            created_at,
            expires_at
          )
          VALUES (
            @key,
            @scope,
            @method,
            @path,
            @requestHash,
            @statusCode,
            @responseBody,
            @createdAt,
            @expiresAt
          )
          ON CONFLICT (idempotency_key, principal_scope, method, path)
          DO NOTHING
        '''),
        parameters: <String, Object?>{
          'key': key,
          'scope': principalScope,
          'method': normalizedMethod,
          'path': normalizedPath,
          'requestHash': requestHash,
          'statusCode': response.statusCode,
          'responseBody': responseBody,
          'createdAt': nowUtc,
          'expiresAt': expiresAtUtc,
        },
      );

      return Response(
        statusCode: response.statusCode,
        body: responseBody,
        headers: response.headers,
      );
    });
  }

  Future<T> _withPerKeyLock<T>(
    String lockKey,
    Future<T> Function() body,
  ) async {
    while (_inFlightLocks.containsKey(lockKey)) {
      await _inFlightLocks[lockKey];
    }
    final completer = Completer<void>();
    _inFlightLocks[lockKey] = completer.future;
    try {
      return await body();
    } finally {
      unawaited(_inFlightLocks.remove(lockKey));
      completer.complete();
    }
  }
}

/// Route helper wrapping a queueable operational mutation handler in
/// [IdempotencyService.execute].
Future<Response> withIdempotency(
  RequestContext context, {
  required String principalScope,
  required Map<String, Object?>? payload,
  required Future<Response> Function() action,
}) {
  final dependencies = context.read<ApiDependencies>();
  return dependencies.idempotencyService.execute(
    rawIdempotencyKey: context.request.headers[idempotencyKeyHeader],
    principalScope: principalScope,
    method: context.request.method,
    path: context.request.uri.path,
    payload: payload,
    action: action,
  );
}

Object? _canonicalize(Object? value) {
  if (value is Map) {
    final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
    return <String, Object?>{
      for (final key in sortedKeys) key: _canonicalize(value[key]),
    };
  }
  if (value is List) {
    return value.map(_canonicalize).toList(growable: false);
  }
  return value;
}
