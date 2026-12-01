import 'dart:convert';

import '../../database/sql_executor.dart';
import '../models/app_settings.dart';

/// Key/value persistence over the `app_settings` table.
class SettingsRepository {
  SettingsRepository(this._db);

  final SqlExecutor _db;

  static const _settingsKey = 'settings.v1';
  static const _playbackKey = 'playback.resume.v1';

  Future<String?> getRaw(String key) async {
    final r = await _db.select('SELECT value FROM app_settings WHERE key = ?', [key]);
    return r.isEmpty ? null : r[0].str('value');
  }

  Future<void> putRaw(String key, String value) => _db.execute(
        'INSERT INTO app_settings (key, value) VALUES (?, ?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
        [key, value],
      );

  Future<AppSettings> load() async {
    final raw = await getRaw(_settingsKey);
    return raw == null ? const AppSettings() : AppSettings.decode(raw);
  }

  Future<void> save(AppSettings settings) => putRaw(_settingsKey, settings.encode());

  Future<Map<String, Object?>?> loadPlaybackSnapshot() async {
    final raw = await getRaw(_playbackKey);
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return null;
    }
  }

  Future<void> savePlaybackSnapshot(Map<String, Object?> snapshot) =>
      putRaw(_playbackKey, jsonEncode(snapshot));
}
