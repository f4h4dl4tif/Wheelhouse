import 'dart:math' as math;

/// Centre frequencies of the universal engine's 10-band graphic equaliser.
const List<double> universalEqBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// Builds the libmpv `af` value for a graphic equaliser: one peaking
/// `equalizer` per band (one octave wide) inside an FFmpeg lavfi graph.
///
/// The bundled FFmpeg is a slim build: it has `equalizer` but neither the
/// `volume` nor the `aresample` filter. So:
/// * mpv's own `format` filter converts to planar float first (lavfi cannot
///   convert formats itself in this build and would silently drop the EQ);
/// * the anti-clipping pre-gain is returned separately and applied through
///   the player volume. It equals the true peak of the combined response
///   (overlapping octave bands add up), not just the largest band setting.
({String af, double preGainDb}) equalizerFilter(List<double> gainsDb, {List<double> bands = universalEqBands}) {
  final active = <String>[];
  for (var i = 0; i < bands.length && i < gainsDb.length; i++) {
    final g = gainsDb[i].clamp(-12.0, 12.0);
    if (g.abs() < 0.05) continue;
    active.add('equalizer=f=${_n(bands[i])}:width_type=o:width=1:g=${_n(g)}');
  }
  if (active.isEmpty) return (af: '', preGainDb: 0);
  final peak = equalizerPeakDb(gainsDb, bands: bands);
  return (af: 'format=format=floatp,lavfi=[${active.join(',')}]', preGainDb: peak > 0.05 ? -peak : 0);
}

/// Magnitude response (dB) at [hz] of the cascaded peaking filters, using
/// the same RBJ biquad design as FFmpeg's `equalizer` (width in octaves).
double equalizerResponseDb(List<double> gainsDb, double hz,
    {List<double> bands = universalEqBands, double sampleRate = 48000, double octaves = 1}) {
  var totalDb = 0.0;
  final w = 2 * math.pi * hz / sampleRate;
  for (var i = 0; i < bands.length && i < gainsDb.length; i++) {
    final g = gainsDb[i].clamp(-12.0, 12.0);
    if (g.abs() < 0.05) continue;
    final a = math.pow(10, g / 40).toDouble();
    final w0 = 2 * math.pi * bands[i] / sampleRate;
    final alpha = math.sin(w0) * _sinh(math.ln2 / 2 * octaves * w0 / math.sin(w0));
    final b0 = 1 + alpha * a, b1 = -2 * math.cos(w0), b2 = 1 - alpha * a;
    final a0 = 1 + alpha / a, a1 = -2 * math.cos(w0), a2 = 1 - alpha / a;
    totalDb += 20 * math.log(_mag(b0, b1, b2, w) / _mag(a0, a1, a2, w)) / math.ln10;
  }
  return totalDb;
}

/// Largest boost of the combined EQ curve between 20 Hz and 20 kHz.
double equalizerPeakDb(List<double> gainsDb, {List<double> bands = universalEqBands}) {
  var peak = 0.0;
  for (var k = 0; k <= 240; k++) {
    final hz = 20 * math.pow(1000, k / 240).toDouble(); // 20 Hz .. 20 kHz, log-spaced
    peak = math.max(peak, equalizerResponseDb(gainsDb, hz, bands: bands));
  }
  return peak;
}

double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;

double _mag(double c0, double c1, double c2, double w) {
  final re = c0 + c1 * math.cos(w) + c2 * math.cos(2 * w);
  final im = -(c1 * math.sin(w) + c2 * math.sin(2 * w));
  return math.sqrt(re * re + im * im);
}

/// mpv's software volume is cubic: `gain = (volume / 100)³`. Converts a
/// linear amplitude factor (0..1) to the mpv volume property.
double mpvVolumeFor(double amplitude) => 100 * math.pow(amplitude.clamp(0.0, 1.0), 1 / 3).toDouble();

double dbToAmplitude(double db) => math.pow(10, db / 20).toDouble();

String _n(double v) {
  final s = v.toStringAsFixed(2);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

/// Equal-power crossfade gains for progress [t] in 0..1: the outgoing track
/// follows cos, the incoming sin, so perceived loudness stays constant.
({double outgoing, double incoming}) crossfadeGains(double t) {
  final x = t.clamp(0.0, 1.0) * math.pi / 2;
  return (outgoing: math.cos(x), incoming: math.sin(x));
}

/// When a crossfade into the next track should begin, or null when the
/// track is too short to overlap (fades never exceed a third of a track).
Duration? crossfadeStart(Duration trackLength, Duration crossfade) {
  if (crossfade <= Duration.zero || trackLength <= Duration.zero) return null;
  final effective = crossfade > trackLength ~/ 3 ? trackLength ~/ 3 : crossfade;
  if (effective < const Duration(milliseconds: 500)) return null;
  return trackLength - effective;
}
