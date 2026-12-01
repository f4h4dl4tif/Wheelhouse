import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:path/path.dart' as p;

import '../../core/text.dart';
import 'mp4_atoms.dart';
import 'track_metadata.dart';

/// File extensions Wheelhouse indexes. Decoder support differs per platform;
/// see `docs/FORMATS.md` and [PlatformFormatSupport].
const Set<String> indexedExtensions = {
  'mp3', 'm4a', 'm4b', 'mp4', 'aac', 'alac', 'flac', 'wav', 'wave', 'aif', 'aiff',
  'aifc', 'ogg', 'oga', 'opus', 'webm',
};

bool isIndexedAudioFile(String path) {
  final ext = p.extension(path).toLowerCase();
  return ext.length > 1 && indexedExtensions.contains(ext.substring(1));
}

/// Reads tags and stream properties from a local file. Pure Dart, safe to run
/// in background isolates on every platform.
class MetadataExtractor {
  const MetadataExtractor();

  TrackMetadata extract(File file, {bool withArtwork = true}) {
    final ext = p.extension(file.path).toLowerCase().replaceFirst('.', '');
    final fallbackTitle = p.basenameWithoutExtension(file.path);
    try {
      final tag = readAllMetadata(file, getImage: withArtwork);
      final base = switch (tag) {
        Mp3Metadata m => _fromMp3(m, fallbackTitle),
        Mp4Metadata m => _fromMp4(m, fallbackTitle, file),
        VorbisMetadata m => _fromVorbis(m, fallbackTitle, ext, file),
        RiffMetadata m => _withEmbeddedId3(_fromRiff(m, fallbackTitle, ext), file, ext,
            fallbackTitle, withArtwork),
        ApeMetadata m => _fromApe(m, fallbackTitle),
      };
      return base.build(format: _formatName(ext));
    } catch (e) {
      return TrackMetadata(
        title: fallbackTitle,
        format: _formatName(ext),
        codec: _defaultCodec(ext),
        parseError: e.toString(),
      );
    }
  }

  // ----------------------------------------------------------------- MP3

  _Partial _fromMp3(Mp3Metadata m, String fallbackTitle) {
    final picture = _bestPicture(m.pictures);
    // ID3 convention: TPE1 = track artist, TPE2 = album artist.
    final artist = cleanTag(m.leadPerformer) ?? cleanTag(m.bandOrOrchestra) ??
        cleanTag(m.originalArtist);
    final (disc, discTotal) = _pair(m.partOfSet);
    return _Partial(
      title: cleanTag(m.songName) ?? fallbackTitle,
      artist: artist,
      albumArtist: cleanTag(m.bandOrOrchestra),
      album: cleanTag(m.album),
      genre: _genre(m.genres.isNotEmpty ? m.genres.first : m.contentType),
      composer: cleanTag(m.composer),
      trackNumber: m.trackNumber,
      trackTotal: m.trackTotal,
      discNumber: m.discNumber ?? disc,
      discTotal: m.totalDics ?? discTotal,
      year: _year(m.year) ?? _year(m.originalReleaseYear) ?? _yearFromText(m.recordingDates) ??
          _yearFromText(m.date),
      duration: m.duration,
      bitrate: m.bitrate,
      sampleRate: m.samplerate,
      codec: 'mp3',
      compilation: m.customMetadata['TCMP'] == '1' || m.customMetadata['COMPILATION'] == '1',
      picture: picture,
      rating: _popmStars(m.popularimeter?.rating),
    );
  }

  // ----------------------------------------------------------------- MP4

  _Partial _fromMp4(Mp4Metadata m, String fallbackTitle, File file) {
    Mp4Supplement? extra;
    try {
      extra = Mp4AtomReader.read(file);
    } catch (_) {
      extra = null;
    }
    return _Partial(
      title: cleanTag(m.title) ?? fallbackTitle,
      artist: cleanTag(m.artist),
      albumArtist: cleanTag(extra?.albumArtist),
      album: cleanTag(m.album),
      genre: _genre(m.genre),
      composer: cleanTag(extra?.composer),
      trackNumber: m.trackNumber,
      trackTotal: m.totalTracks,
      discNumber: m.discNumber,
      discTotal: m.totalDiscs,
      year: _year(m.year?.year),
      duration: m.duration,
      bitrate: m.bitrate,
      sampleRate: m.sampleRate,
      codec: extra?.codec ?? 'aac',
      compilation: extra?.compilation ?? false,
      picture: m.picture,
    );
  }

  // ----------------------------------------------------- FLAC/OGG/Opus/WebM

  _Partial _fromVorbis(VorbisMetadata m, String fallbackTitle, String ext, File file) {
    final codec = switch (ext) {
      'flac' => 'flac',
      'opus' => 'opus',
      'webm' => 'opus',
      _ => _oggIsOpus(file) ? 'opus' : 'vorbis',
    };
    final compilation = (m.unknowns['COMPILATION'] ?? m.unknowns['compilation']) == '1';
    return _Partial(
      title: cleanTag(m.title.firstOrNull) ?? fallbackTitle,
      artist: cleanTag(m.artist.firstOrNull) ?? cleanTag(m.performer.firstOrNull),
      albumArtist: cleanTag(m.albumArtist.firstOrNull),
      album: cleanTag(m.album.firstOrNull),
      genre: _genre(m.genres.firstOrNull),
      composer: cleanTag(m.composer.firstOrNull),
      trackNumber: m.trackNumber.firstOrNull,
      trackTotal: m.trackTotal,
      discNumber: m.discNumber,
      discTotal: m.discTotal,
      year: _year(m.date.firstOrNull?.year),
      duration: m.duration,
      bitrate: m.bitrate,
      sampleRate: m.sampleRate,
      codec: codec,
      compilation: compilation,
      picture: _bestPicture(m.pictures),
    );
  }

  // ------------------------------------------------------------ WAV/AIFF

  _Partial _fromRiff(RiffMetadata m, String fallbackTitle, String ext) => _Partial(
        title: cleanTag(m.title) ?? fallbackTitle,
        artist: cleanTag(m.artist),
        album: cleanTag(m.album),
        genre: _genre(m.genre),
        trackNumber: m.trackNumber,
        year: _year(m.year?.year),
        duration: m.duration,
        bitrate: m.bitrate,
        sampleRate: m.samplerate,
        codec: 'pcm',
        picture: _bestPicture(m.pictures),
      );

  /// AIFF and WAV may carry a full ID3v2 tag in an `ID3 ` chunk. The generic
  /// parser maps it lossily (album artist as artist, no composer), so locate
  /// the chunk and apply the same mapping as MP3, keeping stream properties
  /// from the container.
  _Partial _withEmbeddedId3(
    _Partial riff,
    File file,
    String ext,
    String fallbackTitle,
    bool withArtwork,
  ) {
    final raf = file.openSync();
    try {
      final offset = findIffId3Chunk(raf, bigEndian: ext.startsWith('aif'));
      if (offset == null) return riff;
      raf.setPositionSync(offset);
      final id3 = _fromMp3(ID3v2Parser(fetchImage: withArtwork).parse(raf), fallbackTitle);
      return _Partial(
        title: id3.title,
        artist: id3.artist ?? riff.artist,
        albumArtist: id3.albumArtist,
        album: id3.album ?? riff.album,
        genre: id3.genre ?? riff.genre,
        composer: id3.composer,
        trackNumber: id3.trackNumber ?? riff.trackNumber,
        trackTotal: id3.trackTotal,
        discNumber: id3.discNumber,
        discTotal: id3.discTotal,
        year: id3.year ?? riff.year,
        duration: riff.duration,
        bitrate: riff.bitrate,
        sampleRate: riff.sampleRate,
        codec: 'pcm',
        compilation: id3.compilation,
        picture: id3.picture ?? riff.picture,
        rating: id3.rating,
      );
    } catch (_) {
      return riff;
    } finally {
      raf.closeSync();
    }
  }

  /// Returns the byte offset of an embedded ID3v2 tag inside a RIFF (WAV,
  /// little-endian sizes) or IFF (AIFF, big-endian sizes) file, if any.
  static int? findIffId3Chunk(RandomAccessFile raf, {required bool bigEndian}) {
    final length = raf.lengthSync();
    var offset = 12; // skip RIFF/FORM header
    while (offset + 8 <= length) {
      raf.setPositionSync(offset);
      final h = raf.readSync(8);
      if (h.length < 8) return null;
      final id = String.fromCharCodes(h.sublist(0, 4));
      final size = bigEndian
          ? (h[4] << 24) | (h[5] << 16) | (h[6] << 8) | h[7]
          : h[4] | (h[5] << 8) | (h[6] << 16) | (h[7] << 24);
      if (id == 'ID3 ' || id == 'id3 ') {
        raf.setPositionSync(offset + 8);
        final magic = raf.readSync(3);
        return String.fromCharCodes(magic) == 'ID3' ? offset + 8 : null;
      }
      if (size < 0) return null;
      offset += 8 + size + (size.isOdd ? 1 : 0);
    }
    return null;
  }

  _Partial _fromApe(ApeMetadata m, String fallbackTitle) => _Partial(
        title: cleanTag(m.title) ?? fallbackTitle,
        artist: cleanTag(m.artist),
        albumArtist: cleanTag(m.albumArtist),
        album: cleanTag(m.album),
        genre: _genre(m.genres.firstOrNull),
        composer: cleanTag(m.composer),
        trackNumber: m.trackNumber,
        trackTotal: m.trackTotal,
        discNumber: m.discNumber,
        discTotal: m.discTotal,
        year: _year(m.date?.year),
        duration: m.duration,
        bitrate: m.bitrate,
        sampleRate: m.sampleRate,
        picture: _bestPicture(m.pictures),
      );

  // ------------------------------------------------------------- helpers

  static Picture? _bestPicture(List<Picture> pictures) {
    if (pictures.isEmpty) return null;
    for (final pic in pictures) {
      if (pic.pictureType == PictureType.coverFront && pic.bytes.isNotEmpty) return pic;
    }
    return pictures.firstWhere((pic) => pic.bytes.isNotEmpty, orElse: () => pictures.first);
  }

  /// Resolves ID3v1 numeric genres like "(17)" or "17" to their names when
  /// the parser left them raw.
  static String? _genre(String? raw) {
    final g = cleanTag(raw);
    if (g == null) return null;
    final match = RegExp(r'^\((\d+)\)(.*)$').firstMatch(g);
    if (match != null) {
      final rest = cleanTag(match.group(2));
      if (rest != null) return rest;
    }
    return g;
  }

  static int? _year(int? y) => (y == null || y <= 0 || y > 3000) ? null : y;

  static int? _yearFromText(String? s) {
    if (s == null) return null;
    final m = RegExp(r'(1[89]\d\d|2\d\d\d)').firstMatch(s);
    return m == null ? null : int.parse(m.group(1)!);
  }

  static (int?, int?) _pair(String? s) {
    if (s == null) return (null, null);
    final parts = s.split('/');
    return (int.tryParse(parts.first.trim()), parts.length > 1 ? int.tryParse(parts[1].trim()) : null);
  }

  /// Maps the POPM byte (0–255) to stars using the widely used Windows Media
  /// Player thresholds.
  static int? _popmStars(int? popm) {
    if (popm == null || popm <= 0) return null;
    if (popm < 32) return 1;
    if (popm < 96) return 2;
    if (popm < 160) return 3;
    if (popm < 224) return 4;
    return 5;
  }

  static bool _oggIsOpus(File file) {
    try {
      final raf = file.openSync();
      try {
        final head = raf.readSync(64);
        return String.fromCharCodes(head).contains('OpusHead');
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  static String _formatName(String ext) => switch (ext) {
        'aif' || 'aifc' || 'aiff' => 'aiff',
        'wave' => 'wav',
        'oga' => 'ogg',
        'm4b' || 'mp4' || 'alac' => 'm4a',
        _ => ext,
      };

  static String? _defaultCodec(String ext) => switch (ext) {
        'mp3' => 'mp3',
        'flac' => 'flac',
        'wav' || 'wave' || 'aif' || 'aiff' || 'aifc' => 'pcm',
        'opus' => 'opus',
        'ogg' || 'oga' => 'vorbis',
        'aac' => 'aac',
        _ => null,
      };
}

class _Partial {
  _Partial({
    required this.title,
    this.artist,
    this.albumArtist,
    this.album,
    this.genre,
    this.composer,
    this.trackNumber,
    this.trackTotal,
    this.discNumber,
    this.discTotal,
    this.year,
    this.duration,
    this.bitrate,
    this.sampleRate,
    this.codec,
    this.compilation = false,
    this.picture,
    this.rating,
  });

  final String title;
  final String? artist;
  final String? albumArtist;
  final String? album;
  final String? genre;
  final String? composer;
  final int? trackNumber;
  final int? trackTotal;
  final int? discNumber;
  final int? discTotal;
  final int? year;
  final Duration? duration;
  final int? bitrate;
  final int? sampleRate;
  final String? codec;
  final bool compilation;
  final Picture? picture;
  final int? rating;

  TrackMetadata build({required String format}) {
    final pic = picture;
    final Uint8List? art = (pic == null || pic.bytes.isEmpty) ? null : pic.bytes;
    // The parser reports bitrate in bit/s for some containers and kbit/s for
    // others; normalise to kbit/s.
    final kbps = bitrate == null || bitrate! <= 0
        ? null
        : (bitrate! > 20000 ? (bitrate! / 1000).round() : bitrate);
    return TrackMetadata(
      title: title,
      artist: artist,
      albumArtist: albumArtist,
      album: album,
      genre: genre,
      composer: composer,
      trackNumber: (trackNumber ?? 0) > 0 ? trackNumber : null,
      trackTotal: (trackTotal ?? 0) > 0 ? trackTotal : null,
      discNumber: (discNumber ?? 0) > 0 ? discNumber : null,
      discTotal: (discTotal ?? 0) > 0 ? discTotal : null,
      year: year,
      duration: duration ?? Duration.zero,
      bitrateKbps: kbps,
      sampleRate: (sampleRate ?? 0) > 0 ? sampleRate : null,
      codec: codec,
      format: format,
      compilation: compilation,
      artwork: art,
      artworkMime: art == null ? null : (pic!.mimetype.isEmpty ? _sniffMime(art) : pic.mimetype),
      embeddedRating: rating,
    );
  }

  static String _sniffMime(Uint8List b) {
    if (b.length > 3 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E) return 'image/png';
    if (b.length > 3 && b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46) return 'image/webp';
    return 'image/jpeg';
  }
}
