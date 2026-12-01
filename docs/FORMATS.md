# Audio format support

Every listed format is **indexed** on every platform, with tags read in pure
Dart. Playback depends on the audio engine (Settings › Playback › Audio
Engine):

* **Universal (default):** a bundled FFmpeg decoder stack via libmpv. The same
  decoders on every platform, so every format below plays everywhere.
* **System:** the OS decoders behind just_audio (ExoPlayer, AVFoundation,
  Media Foundation). Support varies, as shown below. Choose this engine for
  OS-level codec offload or battery behaviour.

If a file cannot be decoded, playback skips it and marks it "Unsupported on
this device" (Settings › Library › Unavailable Songs). Nothing fails silently.
The in-app matrix (Settings › Audio Formats) reflects the active engine.

| Format | Universal (all platforms) | System: macOS | System: Windows |
|---|---|---|---|
| MP3 | Yes | Yes | Yes |
| AAC / M4A | Yes | Yes | Yes |
| ALAC (.m4a) | Yes | Yes | Yes (Win 10+) |
| FLAC | Yes | Yes | Yes (Win 10+) |
| WAV (PCM) | Yes | Yes | Yes |
| AIFF | Yes | Yes | Codec dependent |
| OGG Vorbis | Yes | **No** | Needs Web Media Extensions |
| Opus | Yes | OS dependent | Needs Web Media Extensions |

## Verified in this repository

* Tag extraction for all eight formats against ffmpeg-generated fixtures
  (`test/library/metadata_extractor_test.dart`), including AAC vs ALAC
  detection.
* **Universal engine:**
  * OGG Vorbis plays on macOS.
* **System engine:** MP3, AAC, ALAC, FLAC, WAV and AIFF play on macOS.

## Signal checks of the Universal engine

These were measured from the engine's own PCM output via the debug-only
`WH_PCM_PROBE` define, using fixtures from `tool/generate_demo_library.sh`.

| Check | Result |
|---|---|
| Gapless: 12 s 440 Hz tone split sample-exactly into 3 FLAC files | No silent samples. Sine-recurrence residual ≤ 2.4 LSB everywhere, including both joins (a click would read hundreds). |
| EQ −12 dB at 1 kHz on a 60 Hz + 1 kHz test file | 1 kHz −12.00 dB, 60 Hz −0.03 dB |
| EQ Bass Booster | 60 Hz held at unity (−0.04 dB) by the pre-gain; bass relative to treble +7.59 dB. Matches the biquad model in `mpv_audio_filters.dart` (unit-tested). |
| Sound Check (ReplayGain), file tagged −6.00 dB | −6.02 dB |
| Crossfade (real-time, silent output) | Equal-power gains move in lockstep; hand-over after the planned fade length |

### Slim-FFmpeg note

The bundled FFmpeg is a slim build that includes the `equalizer` filter but
not `aresample` or `volume`. lavfi therefore cannot convert sample formats,
and libmpv silently disabled the EQ until the chain was fixed. It is now
`format=format=floatp` (mpv's own converter) followed by the equalizers, with
the anti-clipping pre-gain applied through the player volume (mpv's volume
is cubic). This was diagnosed with a small C harness against the bundled
`Mpv.framework`.
