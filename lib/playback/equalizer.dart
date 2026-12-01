import 'dart:math' as math;

import '../core/logging.dart';
import '../data/models/app_settings.dart';
import 'audio_engine.dart';
import 'mpv_audio_filters.dart';

/// Named equaliser curves defined as (frequency Hz, gain dB) control points
/// and interpolated (log-frequency) onto whatever bands the device offers.
const Map<String, List<(double, double)>> equalizerPresets = {
  'flat': [(60, 0), (14000, 0)],
  'acoustic': [(60, 4), (230, 3), (910, 1), (3600, 2.5), (14000, 3)],
  'bass_booster': [(60, 6), (230, 4), (910, 0), (3600, 0), (14000, 0)],
  'bass_reducer': [(60, -6), (230, -4), (910, 0), (3600, 0), (14000, 0)],
  'classical': [(60, 4), (230, 2.5), (910, -1), (3600, 2.5), (14000, 4)],
  'dance': [(60, 5), (230, 2), (910, 0), (3600, 3), (14000, 2)],
  'electronic': [(60, 4.5), (230, 1.5), (910, -1), (3600, 2), (14000, 4.5)],
  'hip_hop': [(60, 5), (230, 3), (910, -0.5), (3600, 1.5), (14000, 2.5)],
  'jazz': [(60, 3.5), (230, 2), (910, -1.5), (3600, 2), (14000, 3.5)],
  'pop': [(60, -1), (230, 2), (910, 4), (3600, 2), (14000, -1)],
  'rock': [(60, 4.5), (230, 2), (910, -1.5), (3600, 2.5), (14000, 4)],
  'treble_booster': [(60, 0), (230, 0), (910, 0), (3600, 3.5), (14000, 6)],
  'vocal_booster': [(60, -2), (230, -1), (910, 3.5), (3600, 3), (14000, 0)],
  'late_night': [(60, 3), (230, 1.5), (910, 0), (3600, -1), (14000, -2)],
  'spoken_word': [(60, -3), (230, 0), (910, 3), (3600, 3.5), (14000, -1)],
};

String presetLabel(String key) => key
    .split('_')
    .map((w) => w == 'hip' ? 'Hip' : (w == 'hop' ? 'Hop' : '${w[0].toUpperCase()}${w.substring(1)}'))
    .join(key == 'hip_hop' ? '-' : ' ');

/// Gain at [hz] for a preset, interpolated on a log-frequency axis.
double presetGainAt(String preset, double hz) {
  final pts = equalizerPresets[preset] ?? equalizerPresets['flat']!;
  if (hz <= pts.first.$1) return pts.first.$2;
  if (hz >= pts.last.$1) return pts.last.$2;
  for (var i = 0; i < pts.length - 1; i++) {
    final (f0, g0) = pts[i];
    final (f1, g1) = pts[i + 1];
    if (hz >= f0 && hz <= f1) {
      final t = (math.log(hz) - math.log(f0)) / (math.log(f1) - math.log(f0));
      return g0 + (g1 - g0) * t;
    }
  }
  return 0;
}

/// Custom gains are defined on [universalEqBands]; this maps them onto any
/// frequency (e.g. a device equaliser's own band centres).
double customGainAt(List<double> gains, double hz) {
  if (gains.length != universalEqBands.length) return 0;
  final pts = [for (var i = 0; i < gains.length; i++) (universalEqBands[i], gains[i])];
  if (hz <= pts.first.$1) return pts.first.$2;
  if (hz >= pts.last.$1) return pts.last.$2;
  for (var i = 0; i < pts.length - 1; i++) {
    final (f0, g0) = pts[i];
    final (f1, g1) = pts[i + 1];
    if (hz >= f0 && hz <= f1) {
      return g0 + (g1 - g0) * (math.log(hz) - math.log(f0)) / (math.log(f1) - math.log(f0));
    }
  }
  return 0;
}

/// Applies the equaliser settings to the engine, when it has one.
class EqualizerService {
  EqualizerService(this._engine);
  final AudioEngine Function() _engine;
  AudioEngine get engine => _engine();
  final _log = AppLog.get('eq');

  bool get available => engine.equalizer != null;

  Future<void> apply(AppSettings s) async {
    final eq = engine.equalizer;
    if (eq == null) return;
    try {
      await eq.setEnabled(s.equalizerEnabled);
      if (!s.equalizerEnabled) return;
      final bands = await eq.bands();
      for (var i = 0; i < bands.length; i++) {
        final gain = s.equalizerPreset == 'custom'
            ? customGainAt(s.equalizerGains, bands[i].centerHz)
            : presetGainAt(s.equalizerPreset, bands[i].centerHz);
        await eq.setGain(i, gain);
      }
    } catch (e) {
      _log.warning('Equalizer apply failed', e);
    }
  }
}
