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
    this.defaultColdLeadMinutes = fallbackDefaultColdLeadMinutes,
    this.defaultHotLeadMinutes = fallbackDefaultHotLeadMinutes,
  });

  static const int fallbackDefaultColdLeadMinutes = 60;
  static const int fallbackDefaultHotLeadMinutes = 30;

  final String bistroName;
  final String bistroTimezone;
  final int defaultColdLeadMinutes;
  final int defaultHotLeadMinutes;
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
    int? defaultColdLeadMinutes,
    int? defaultHotLeadMinutes,
  }) async {
    final trimmedName = bistroName.trim();
    final trimmedTimezone = bistroTimezone.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(bistroName, 'bistroName', 'Must not be empty');
    }
    if (defaultColdLeadMinutes != null && defaultColdLeadMinutes <= 0) {
      throw ArgumentError.value(
        defaultColdLeadMinutes,
        'defaultColdLeadMinutes',
        'Must be greater than zero',
      );
    }
    if (defaultHotLeadMinutes != null && defaultHotLeadMinutes <= 0) {
      throw ArgumentError.value(
        defaultHotLeadMinutes,
        'defaultHotLeadMinutes',
        'Must be greater than zero',
      );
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
          default_cold_lead_minutes,
          default_hot_lead_minutes,
          created_at,
          updated_at
        )
        VALUES (
          1,
          @bistroName,
          @bistroTimezone,
          COALESCE(@defaultColdLeadMinutes, @fallbackColdLeadMinutes),
          COALESCE(@defaultHotLeadMinutes, @fallbackHotLeadMinutes),
          @nowUtc,
          @nowUtc
        )
        ON CONFLICT (id) DO UPDATE SET
          bistro_name = EXCLUDED.bistro_name,
          bistro_timezone = EXCLUDED.bistro_timezone,
          default_cold_lead_minutes = COALESCE(
            @defaultColdLeadMinutes,
            bistro_settings.default_cold_lead_minutes
          ),
          default_hot_lead_minutes = COALESCE(
            @defaultHotLeadMinutes,
            bistro_settings.default_hot_lead_minutes
          ),
          updated_at = EXCLUDED.updated_at
        RETURNING
          bistro_name,
          bistro_timezone,
          default_cold_lead_minutes,
          default_hot_lead_minutes,
          created_at,
          updated_at
      '''),
      parameters: <String, Object?>{
        'bistroName': trimmedName,
        'bistroTimezone': trimmedTimezone,
        'defaultColdLeadMinutes':
            TypedValue(Type.integer, defaultColdLeadMinutes),
        'defaultHotLeadMinutes':
            TypedValue(Type.integer, defaultHotLeadMinutes),
        'fallbackColdLeadMinutes':
            BistroSettings.fallbackDefaultColdLeadMinutes,
        'fallbackHotLeadMinutes': BistroSettings.fallbackDefaultHotLeadMinutes,
        'nowUtc': nowUtc,
      },
    );

    return _rowToSettings(rows.first);
  }

  Future<BistroSettings> getSettings() async {
    final rows = await _pool.execute(
      'SELECT bistro_name, bistro_timezone, default_cold_lead_minutes, '
      'default_hot_lead_minutes, created_at, updated_at '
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
      defaultColdLeadMinutes: row[2]! as int,
      defaultHotLeadMinutes: row[3]! as int,
      createdAtUtc: (row[4]! as DateTime).toUtc(),
      updatedAtUtc: (row[5]! as DateTime).toUtc(),
    );
  }
}
