import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/auth/opaque_token_generator.dart';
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
    required Duration pairingCodeTtl,
    Clock? clock,
  })  : _pool = pool,
        _tokenGenerator = tokenGenerator,
        _pairingCodeTtl = pairingCodeTtl,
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
  final Duration _pairingCodeTtl;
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

    return _mapStationSummary(rows.first, nowUtc: nowUtc);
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
