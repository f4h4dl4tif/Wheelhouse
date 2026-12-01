#!/usr/bin/env bash
# Regenerates the tiny tagged audio fixtures used by test/library/*.
# Requires ffmpeg. Every fixture is ~1.5 s of a sine tone (original content).
set -euo pipefail
OUT="${1:-test/fixtures/audio}"
mkdir -p "$OUT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }

ff -f lavfi -i "color=c=0x3366cc:s=64x64,drawbox=x=16:y=16:w=32:h=32:color=white@1:t=fill" -frames:v 1 "$TMP/cover.jpg"
ff -f lavfi -i "sine=frequency=440:duration=1.5:sample_rate=44100" -ac 2 "$TMP/tone.wav"

META=(-metadata title="Fixture Song" -metadata artist="Track Artist" -metadata album="Fixture Album"
      -metadata album_artist="Album Artist" -metadata genre="Electronic" -metadata composer="Some Composer"
      -metadata track="3/12" -metadata disc="1/2" -metadata date="1999")

ff -i "$TMP/tone.wav" -i "$TMP/cover.jpg" -map 0:a -map 1:v -c:a libmp3lame -b:a 128k -c:v mjpeg \
   -id3v2_version 3 -disposition:v attached_pic "${META[@]}" "$OUT/tagged.mp3"
ff -i "$TMP/tone.wav" -i "$TMP/cover.jpg" -map 0:a -map 1:v -c:a aac -b:a 128k -c:v mjpeg \
   -disposition:v attached_pic "${META[@]}" "$OUT/tagged_aac.m4a"
ff -i "$TMP/tone.wav" -i "$TMP/cover.jpg" -map 0:a -map 1:v -c:a alac -c:v mjpeg \
   -disposition:v attached_pic "${META[@]}" "$OUT/tagged_alac.m4a"
ff -i "$TMP/tone.wav" -i "$TMP/cover.jpg" -map 0:a -map 1:v -c:a flac -c:v mjpeg \
   -disposition:v attached_pic "${META[@]}" "$OUT/tagged.flac"
ff -i "$TMP/tone.wav" -c:a pcm_s16le "${META[@]}" "$OUT/tagged.wav"
ff -i "$TMP/tone.wav" -c:a pcm_s16be -write_id3v2 1 "${META[@]}" "$OUT/tagged.aiff"
ff -i "$TMP/tone.wav" -c:a vorbis -strict experimental -ac 2 -q:a 3 "${META[@]}" "$OUT/tagged.ogg"
ff -i "$TMP/tone.wav" -c:a libopus -b:a 64k "${META[@]}" "$OUT/tagged.opus"
ff -i "$TMP/tone.wav" -c:a libmp3lame -b:a 96k -map_metadata -1 "$OUT/untagged.mp3"
printf 'not really audio' > "$OUT/corrupt.flac"
ls -la "$OUT"
