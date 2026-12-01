#!/usr/bin/env bash
# Generates an original demo library (sine-tone "songs" with procedurally
# generated cover art) for trying Wheelhouse without personal music.
# Usage: tool/generate_demo_library.sh <output-dir>
set -euo pipefail
OUT="${1:?output dir}"
mkdir -p "$OUT"
ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# artist|album|genre|year|codec|cover-colour|composer
ALBUMS=(
  "Northern Lights Ensemble|Aurora Variations|Classical|1998|flac|0x1d4e89|Ines Halvorsen"
  "The Quiet Engines|Signal & Noise|Electronic|2004|mp3|0xc2410c|Mara Quill"
  "Ochre Avenue|Dust Roads|Rock|1979|aac|0xb45309|Ochre Avenue"
  "Lumen Park|Night Swim|Pop|2012|alac|0x7c3aed|Theo Marsh"
  "Saltwater Choir|Harbour Songs|Folk|1991|mp3|0x0f766e|Saltwater Choir"
  "Juniper Static|Low Orbit|Jazz|2019|aiff|0x334155|Rafael Ortega"
  "Copper Lanterns|Paper Boats|Indie|2008|wav|0xbe123c|June Abara"
  "Various Artists|Summer Compilation|Pop|2015|aac|0xeab308|"
)
TITLES=(Overture "Morning Light" Harbor Satellite "Glass Rooms" "Long Way Home" Embers Afterglow Tidal Paperweight)
freqs=(220 247 262 294 330 349 392 440 494 523)
a=0
for spec in "${ALBUMS[@]}"; do
  IFS='|' read -r artist album genre year codec colour composer <<<"$spec"
  dir="$OUT/$artist/$album"; mkdir -p "$dir"
  cover="$TMP/cover$a.jpg"
  ff -f lavfi -i "color=c=${colour}:s=600x600" -vf "drawbox=x=60+${a}*20:y=60:w=480-${a}*40:h=480-${a}*40:color=white@0.18:t=fill,drawbox=x=150:y=150:w=300:h=300:color=black@0.15:t=12" -frames:v 1 "$cover"
  for t in 0 1 2 3 4 5; do
    title="${TITLES[$(( (a + t) % 10 ))]}"
    trk_artist="$artist"
    [ "$artist" = "Various Artists" ] && trk_artist="${ALBUMS[$t]%%|*}"
    dur=$(( 14 + (a * 5 + t * 7) % 25 ))
    f=${freqs[$(( (a + t*3) % 10 ))]}
    src="$TMP/t.wav"
    ff -f lavfi -i "sine=frequency=$f:duration=$dur:sample_rate=44100" -f lavfi -i "sine=frequency=$((f*3/2)):duration=$dur:sample_rate=44100" \
       -filter_complex "[0][1]amix=inputs=2,afade=t=in:d=1,afade=t=out:st=$((dur-2)):d=2,volume=0.6" -ac 2 "$src"
    num=$(printf "%02d" $((t+1)))
    meta=(-metadata title="$title" -metadata artist="$trk_artist" -metadata album="$album" -metadata album_artist="$artist"
          -metadata genre="$genre" -metadata date="$year" -metadata track="$((t+1))/6" -metadata disc="1/1")
    [ -n "$composer" ] && meta+=(-metadata composer="$composer")
    [ "$artist" = "Various Artists" ] && meta+=(-metadata compilation=1)
    case $codec in
      mp3)  ff -i "$src" -i "$cover" -map 0:a -map 1:v -c:a libmp3lame -b:a 192k -c:v mjpeg -id3v2_version 3 -disposition:v attached_pic "${meta[@]}" "$dir/$num $title.mp3";;
      aac)  ff -i "$src" -i "$cover" -map 0:a -map 1:v -c:a aac -b:a 192k -c:v mjpeg -disposition:v attached_pic "${meta[@]}" "$dir/$num $title.m4a";;
      alac) ff -i "$src" -i "$cover" -map 0:a -map 1:v -c:a alac -c:v mjpeg -disposition:v attached_pic "${meta[@]}" "$dir/$num $title.m4a";;
      flac) ff -i "$src" -i "$cover" -map 0:a -map 1:v -c:a flac -c:v mjpeg -disposition:v attached_pic "${meta[@]}" "$dir/$num $title.flac";;
      aiff) ff -i "$src" -c:a pcm_s16be -write_id3v2 1 "${meta[@]}" "$dir/$num $title.aiff";;
      wav)  ff -i "$src" -c:a pcm_s16le "${meta[@]}" "$dir/$num $title.wav";;
    esac
  done
  a=$((a+1))
done
# A couple of formats some platforms cannot decode, to exercise that path.
ff -f lavfi -i "sine=frequency=330:duration=12" -c:a vorbis -strict experimental -ac 2 -metadata title="Vorbis Sketch" -metadata artist="Juniper Static" -metadata album="Sketches" "$OUT/Juniper Static/vorbis-sketch.ogg"
ff -f lavfi -i "sine=frequency=392:duration=12" -c:a libopus -b:a 96k -metadata title="Opus Sketch" -metadata artist="Juniper Static" -metadata album="Sketches" "$OUT/Juniper Static/opus-sketch.opus"
# Measurement albums: a continuous tone split sample-exactly into three files
# (any gap or click at the joins is audible/measurable), and a two-tone file
# for checking the equaliser.
G="$OUT/Wheelhouse Test/Gapless Test"; mkdir -p "$G"
ff -f lavfi -i "sine=frequency=440:duration=12:sample_rate=44100" -ac 1 "$TMP/long.wav"
for i in 0 1 2; do
  ff -i "$TMP/long.wav" -af "atrim=start_sample=$((i*176400)):end_sample=$(((i+1)*176400)),asetpts=N/SR/TB" -c:a flac \
     -metadata title="Gapless Part $((i+1))" -metadata artist="Wheelhouse Test" -metadata album="Gapless Test" \
     -metadata track="$((i+1))/3" "$G/0$((i+1)) Part $((i+1)).flac"
done
E="$OUT/Wheelhouse Test/Equalizer Test"; mkdir -p "$E"
ff -f lavfi -i "sine=frequency=60:duration=8:sample_rate=44100" -f lavfi -i "sine=frequency=1000:duration=8:sample_rate=44100" \
   -filter_complex "[0][1]amix=inputs=2:normalize=0,volume=0.4" -ac 1 -c:a flac \
   -metadata title="Two Tones" -metadata artist="Wheelhouse Test" -metadata album="Equalizer Test" "$E/01 Two Tones.flac"
# ReplayGain check: a tone tagged with a -6 dB track gain.
ff -f lavfi -i "sine=frequency=1000:duration=8:sample_rate=44100" -ac 1 -c:a flac \
   -metadata title="ReplayGain Tone" -metadata artist="Wheelhouse Test" -metadata album="Equalizer Test" \
   -metadata track="2" -metadata REPLAYGAIN_TRACK_GAIN="-6.00 dB" -metadata REPLAYGAIN_TRACK_PEAK="0.125" \
   "$E/02 ReplayGain Tone.flac"
find "$OUT" -type f | wc -l
