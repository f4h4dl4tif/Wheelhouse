import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/library/metadata/metadata_extractor.dart';

const fixtures = 'test/fixtures/audio';

void main() {
  const extractor = MetadataExtractor();
  File f(String name) => File('$fixtures/$name');

  group('tagged fixtures', () {
    final cases = <String, ({String codec, String format, bool art, bool albumArtist, bool composer})>{
      'tagged.mp3': (codec: 'mp3', format: 'mp3', art: true, albumArtist: true, composer: true),
      'tagged_aac.m4a': (codec: 'aac', format: 'm4a', art: true, albumArtist: true, composer: true),
      'tagged_alac.m4a': (codec: 'alac', format: 'm4a', art: true, albumArtist: true, composer: true),
      'tagged.flac': (codec: 'flac', format: 'flac', art: true, albumArtist: true, composer: true),
      'tagged.ogg': (codec: 'vorbis', format: 'ogg', art: false, albumArtist: true, composer: true),
      'tagged.opus': (codec: 'opus', format: 'opus', art: false, albumArtist: true, composer: true),
      'tagged.aiff': (codec: 'pcm', format: 'aiff', art: false, albumArtist: true, composer: true),
      'tagged.wav': (codec: 'pcm', format: 'wav', art: false, albumArtist: false, composer: false),
    };

    cases.forEach((file, expected) {
      test(file, () {
        final m = extractor.extract(f(file));
        expect(m.parseError, isNull, reason: m.parseError);
        expect(m.title, 'Fixture Song');
        expect(m.artist, 'Track Artist');
        expect(m.album, 'Fixture Album');
        expect(m.codec, expected.codec);
        expect(m.format, expected.format);
        if (expected.albumArtist) expect(m.albumArtist, 'Album Artist');
        if (expected.composer) expect(m.composer, 'Some Composer');
        expect(m.duration.inMilliseconds, closeTo(1500, 120));
        expect(m.sampleRate, anyOf(isNull, 44100, 48000));
        if (expected.art) {
          expect(m.artwork, isNotNull);
          expect(m.artwork!.length, greaterThan(100));
        }
        if (file != 'tagged.wav') {
          expect(m.trackNumber, 3);
          expect(m.year, 1999);
          expect(m.genre, 'Electronic');
        }
      });
    });
  });

  test('untagged file falls back to the file name', () {
    final m = extractor.extract(f('untagged.mp3'));
    expect(m.title, 'untagged');
    expect(m.artist, isNull);
    expect(m.codec, 'mp3');
    expect(m.duration.inMilliseconds, greaterThan(1000));
  });

  test('corrupt file is indexed with a parse error instead of throwing', () {
    final m = extractor.extract(f('corrupt.flac'));
    expect(m.title, 'corrupt');
    expect(m.parseError, isNotNull);
    expect(m.format, 'flac');
  });

  test('extension filter', () {
    expect(isIndexedAudioFile('/a/b/Song.MP3'), isTrue);
    expect(isIndexedAudioFile('/a/b/Song.opus'), isTrue);
    expect(isIndexedAudioFile('/a/b/cover.jpg'), isFalse);
    expect(isIndexedAudioFile('/a/b/noext'), isFalse);
  });
}
