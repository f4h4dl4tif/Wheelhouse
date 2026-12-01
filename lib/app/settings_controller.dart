import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/logging.dart';
import '../data/models/app_settings.dart';
import '../data/repositories/settings_repository.dart';

/// Holds the live [AppSettings] and persists changes (debounced).
class SettingsController extends ValueNotifier<AppSettings> {
  SettingsController(this._repo, super.initial);

  final SettingsRepository _repo;
  Timer? _saveTimer;

  void update(AppSettings Function(AppSettings s) change) {
    final next = change(value);
    if (identical(next, value)) return;
    value = next;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), flush);
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    try {
      await _repo.save(value);
    } catch (e) {
      AppLog.get('settings').warning('Could not save settings', e);
    }
  }

  Future<void> reset() async {
    // Theme is kept so a reset does not feel like a crash.
    value = AppSettings(themeId: value.themeId, themeVariant: value.themeVariant);
    await flush();
  }
}
