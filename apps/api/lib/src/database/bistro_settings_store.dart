import 'package:kitchen_hero_api/src/clock.dart';
import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart';

class InvalidTimezoneException implements Exception {
  const InvalidTimezoneException(this.timezone);

  final String timezone;

  @override
  String toString() => 'Invalid IANA timezone: $timezone';
}

class BistroSettingsNotInitializedException implements Exception {
  const BistroSettingsNotInitializedException();

  @override
  String toString() => 'bistro_settings has not been initialized.';
}

@immutable
class BistroSettings {
  const BistroSettings({
    required this.bistroName,
    required this.bistroTimezone,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });

  final String bistroName;
  final String bistroTimezone;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;
}

class BistroSettingsStore {
  BistroSettingsStore({
    required Pool<void> pool,
    Clock? clock,
  })  : _pool = pool,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final Clock _clock;

  Future<BistroSettings> ensureConfigured({
    required String bistroName,
    required String bistroTimezone,
  }) async {
    final trimmedName = bistroName.trim();
    final trimmedTimezone = bistroTimezone.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(bistroName, 'bistroName', 'Must not be empty');
    }

    final validTz = await _pool.execute(
      Sql.named(
        'SELECT 1 FROM pg_timezone_names WHERE name = @timezone LIMIT 1',
      ),
      parameters: <String, Object?>{'timezone': trimmedTimezone},
    );
    if (validTz.isEmpty) {
      throw InvalidTimezoneException(trimmedTimezone);
    }

    final nowUtc = _clock();
    final rows = await _pool.execute(
      Sql.named('''
        INSERT INTO bistro_settings (
          id,
          bistro_name,
          bistro_timezone,
          created_at,
          updated_at
        )
        VALUES (1, @bistroName, @bistroTimezone, @nowUtc, @nowUtc)
        ON CONFLICT (id) DO UPDATE SET
          bistro_name = EXCLUDED.bistro_name,
          bistro_timezone = EXCLUDED.bistro_timezone,
          updated_at = EXCLUDED.updated_at
        RETURNING bistro_name, bistro_timezone, created_at, updated_at
      '''),
      parameters: <String, Object?>{
        'bistroName': trimmedName,
        'bistroTimezone': trimmedTimezone,
        'nowUtc': nowUtc,
      },
    );

    return _rowToSettings(rows.first);
  }

  Future<BistroSettings> getSettings() async {
    final rows = await _pool.execute(
      'SELECT bistro_name, bistro_timezone, created_at, updated_at '
      'FROM bistro_settings WHERE id = 1',
    );
    if (rows.isEmpty) {
      throw const BistroSettingsNotInitializedException();
    }
    return _rowToSettings(rows.first);
  }

  BistroSettings _rowToSettings(ResultRow row) {
    return BistroSettings(
      bistroName: row[0]! as String,
      bistroTimezone: row[1]! as String,
      createdAtUtc: (row[2]! as DateTime).toUtc(),
      updatedAtUtc: (row[3]! as DateTime).toUtc(),
    );
  }
}
