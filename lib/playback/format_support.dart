import 'dart:io';

enum Support { yes, no, partial }

class FormatSupport {
  const FormatSupport(this.format, this.support, this.note);
  final String format;
  final Support support;
  final String note;
}

/// Decoder support by platform for the engine Wheelhouse uses there.
/// Files in unsupported formats are still indexed and shown; attempting to
/// play one marks it "Unsupported on this device" instead of failing silently.
/// Kept in sync with docs/FORMATS.md.
List<FormatSupport> formatSupportForPlatform({bool bundledDecoders = false}) {
  if (bundledDecoders) {
    return [
      for (final f in const ['MP3', 'AAC / M4A', 'FLAC', 'WAV', 'ALAC', 'AIFF', 'OGG Vorbis', 'Opus'])
        FormatSupport(f, Support.yes, 'Bundled FFmpeg'),
    ];
  }
  if (Platform.isAndroid) {
    return const [
      FormatSupport('MP3', Support.yes, 'ExoPlayer'),
      FormatSupport('AAC / M4A', Support.yes, 'ExoPlayer'),
      FormatSupport('FLAC', Support.yes, 'Android 8.1+'),
      FormatSupport('WAV', Support.yes, 'PCM'),
      FormatSupport('ALAC', Support.partial, 'Device decoder dependent'),
      FormatSupport('AIFF', Support.partial, 'Device dependent'),
      FormatSupport('OGG Vorbis', Support.yes, 'ExoPlayer'),
      FormatSupport('Opus', Support.yes, 'Android 5+'),
    ];
  }
  if (Platform.isIOS || Platform.isMacOS) {
    return const [
      FormatSupport('MP3', Support.yes, 'AVFoundation'),
      FormatSupport('AAC / M4A', Support.yes, 'AVFoundation'),
      FormatSupport('FLAC', Support.yes, 'AVFoundation'),
      FormatSupport('WAV', Support.yes, 'PCM'),
      FormatSupport('ALAC', Support.yes, 'AVFoundation'),
      FormatSupport('AIFF', Support.yes, 'AVFoundation'),
      FormatSupport('OGG Vorbis', Support.no, 'No system decoder'),
      FormatSupport('Opus', Support.partial, 'OS version dependent'),
    ];
  }
  if (Platform.isWindows) {
    return const [
      FormatSupport('MP3', Support.yes, 'Media Foundation'),
      FormatSupport('AAC / M4A', Support.yes, 'Media Foundation'),
      FormatSupport('FLAC', Support.yes, 'Windows 10+'),
      FormatSupport('WAV', Support.yes, 'PCM'),
      FormatSupport('ALAC', Support.yes, 'Windows 10+'),
      FormatSupport('AIFF', Support.partial, 'Codec dependent'),
      FormatSupport('OGG Vorbis', Support.partial, 'Needs Web Media Extensions'),
      FormatSupport('Opus', Support.partial, 'Needs Web Media Extensions'),
    ];
  }
  return const [FormatSupport('All', Support.partial, 'Platform not verified')];
}
