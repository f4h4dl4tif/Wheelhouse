import 'dart:typed_data';

/// Normalised metadata for one audio file, independent of tag format.
class TrackMetadata {
  TrackMetadata({
    required this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.composer,
    this.trackNumber,
    this.trackTotal,
    this.discNumber,
    this.discTotal,
    this.year,
    this.duration = Duration.zero,
    this.bitrateKbps,
    this.sampleRate,
    this.codec,
    this.format,
    this.compilation = false,
    this.artwork,
    this.artworkMime,
    this.embeddedRating,
    this.parseError,
  });

  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? genre;
  final String? composer;
  final int? trackNumber;
  final int? trackTotal;
  final int? discNumber;
  final int? discTotal;
  final int? year;
  final Duration duration;
  final int? bitrateKbps;
  final int? sampleRate;
  final String? codec;
  final String? format;
  final bool compilation;
  final Uint8List? artwork;
  final String? artworkMime;

  /// 1–5 stars from an ID3 POPM frame, when present.
  final int? embeddedRating;

  /// Set when tags could not be read; the track is still indexed from its
  /// file name so it remains playable.
  final String? parseError;
}
