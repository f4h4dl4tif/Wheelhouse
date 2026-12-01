import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Fields the generic tag parser does not expose for MP4/M4A files.
class Mp4Supplement {
  const Mp4Supplement({this.albumArtist, this.composer, this.compilation = false, this.codec});
  final String? albumArtist;
  final String? composer;
  final bool compilation;

  /// `aac`, `alac`, `flac`, `opus`, `mp3`, `ac3`, `eac3` or the raw fourcc.
  final String? codec;
}

/// Minimal, bounds-checked ISO-BMFF reader: walks `moov` for `ilst` items
/// (`aART`, `©wrt`, `cpil`) and the first audio sample entry in `stsd`.
class Mp4AtomReader {
  static const _maxMoovBytes = 64 * 1024 * 1024;

  static Mp4Supplement? read(File file) {
    final raf = file.openSync();
    try {
      final length = raf.lengthSync();
      var offset = 0;
      while (offset + 8 <= length) {
        raf.setPositionSync(offset);
        final header = raf.readSync(16);
        if (header.length < 8) break;
        var size = _u32(header, 0);
        final type = String.fromCharCodes(header.sublist(4, 8));
        var headerSize = 8;
        if (size == 1) {
          if (header.length < 16) break;
          size = _u64(header, 8);
          headerSize = 16;
        } else if (size == 0) {
          size = length - offset;
        }
        if (size < headerSize) break;
        if (type == 'moov') {
          final bodySize = size - headerSize;
          if (bodySize > _maxMoovBytes) return null;
          raf.setPositionSync(offset + headerSize);
          return parseMoov(raf.readSync(bodySize));
        }
        offset += size;
      }
      return null;
    } finally {
      raf.closeSync();
    }
  }

  /// Parses the body of a `moov` box. Public for unit tests.
  static Mp4Supplement parseMoov(Uint8List moov) {
    String? albumArtist;
    String? composer;
    var compilation = false;
    String? codec;

    void walk(Uint8List data, int start, int end, List<String> path) {
      var offset = start;
      while (offset + 8 <= end) {
        var size = _u32(data, offset);
        final type = latin1.decode(data.sublist(offset + 4, offset + 8));
        var headerSize = 8;
        if (size == 1) {
          if (offset + 16 > end) return;
          size = _u64(data, offset + 8);
          headerSize = 16;
        } else if (size == 0) {
          size = end - offset;
        }
        if (size < headerSize || offset + size > end) return;
        final bodyStart = offset + headerSize;
        final bodyEnd = offset + size;
        final parent = path.isEmpty ? '' : path.last;

        switch (type) {
          case 'trak' || 'mdia' || 'minf' || 'stbl' || 'udta' || 'ilst':
            walk(data, bodyStart, bodyEnd, [...path, type]);
          case 'meta':
            // `meta` is a full box (4 bytes version/flags) in MP4 files, but
            // some QuickTime writers omit them; detect by peeking at 'hdlr'.
            final looksFull = bodyStart + 8 <= bodyEnd &&
                latin1.decode(data.sublist(bodyStart + 8, bodyStart + 12)) == 'hdlr';
            walk(data, looksFull ? bodyStart + 4 : bodyStart, bodyEnd, [...path, type]);
          case 'stsd' when codec == null:
            // full box + entry count, then the first sample entry.
            final entry = bodyStart + 8;
            if (entry + 8 <= bodyEnd) {
              codec = _codecName(latin1.decode(data.sublist(entry + 4, entry + 8)));
            }
          default:
            if (parent == 'ilst') {
              final value = _dataValue(data, bodyStart, bodyEnd);
              switch (type) {
                case 'aART':
                  albumArtist ??= value?.text;
                case '©wrt':
                  composer ??= value?.text;
                case 'cpil':
                  compilation = (value?.number ?? 0) != 0;
              }
            }
        }
        offset += size;
      }
    }

    walk(moov, 0, moov.length, const []);
    return Mp4Supplement(
      albumArtist: albumArtist,
      composer: composer,
      compilation: compilation,
      codec: codec,
    );
  }

  static ({String? text, int? number})? _dataValue(Uint8List d, int start, int end) {
    var offset = start;
    while (offset + 16 <= end) {
      final size = _u32(d, offset);
      if (size < 16 || offset + size > end) return null;
      if (latin1.decode(d.sublist(offset + 4, offset + 8)) == 'data') {
        final type = _u32(d, offset + 8) & 0xFFFFFF;
        final payload = d.sublist(offset + 16, offset + size);
        if (type == 1) {
          return (text: utf8.decode(payload, allowMalformed: true).trim(), number: null);
        }
        if (type == 21 || type == 0) {
          var n = 0;
          for (final b in payload) {
            n = (n << 8) | b;
          }
          return (text: null, number: n);
        }
        return null;
      }
      offset += size;
    }
    return null;
  }

  static String _codecName(String fourcc) => switch (fourcc) {
        'mp4a' => 'aac',
        'alac' => 'alac',
        'fLaC' => 'flac',
        'Opus' => 'opus',
        '.mp3' => 'mp3',
        'ac-3' => 'ac3',
        'ec-3' => 'eac3',
        _ => fourcc.trim().toLowerCase(),
      };

  static int _u32(List<int> b, int o) =>
      (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  static int _u64(List<int> b, int o) => (_u32(b, o) << 32) | _u32(b, o + 4);
}
