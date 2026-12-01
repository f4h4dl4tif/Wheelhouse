# Architecture

```
┌────────────────────────── UI (lib/ui) ───────────────────────────┐
│ DeviceShell: layout, input routing, drag-drop, window modes       │
│ ClickWheel / TouchButtonRow: gestures → WheelInput                 │
│ DisplayView → DisplayRenderer (Mono | Color | Classic | Modern)    │
└──────────────▲───────────────────────────────┬───────────────────┘
               │ renders                        │ WheelInput
┌──────────────┴──── Navigation (lib/navigation) ▼──────────────────┐
│ WheelNavigator (screen stack) · ListScreen · NowPlayingScreen ·    │
│ CoverFlowScreen · TextEntryScreen · ... · ListSource (paged)       │
└──────────────▲───────────────────────────────────────────────────┘
               │ built by
┌──────────────┴──── App logic (lib/app) ───────────────────────────┐
│ MenuBuilder / PlaylistMenus / SettingsMenus (menu tree per profile)│
│ AppServices (DI) · SettingsController · bootstrap                  │
└───────▲──────────────────▲───────────────────▲───────────────────┘
        │                  │                   │
┌───────┴──────┐ ┌─────────┴────────┐ ┌────────┴───────────────────┐
│ Playback     │ │ Library          │ │ Platform                   │
│ Controller   │ │ ScanService ──►  │ │ PlatformServices           │
│ PlayQueue    │ │  scan isolate    │ │ NativeBridge (channels)    │
│ AudioEngine ◄┤ │ ArtworkRepository│ │ DesktopWindow              │
│ MediaSession │ │ Metadata         │ └────────────────────────────┘
└──────▲───────┘ └────────▲─────────┘
       │                  │
┌──────┴──────────────────┴──── Data (lib/data, lib/database) ──────┐
│ Repositories → SqlExecutor → DB isolate (SQLite, WAL)             │
└───────────────────────────────────────────────────────────────────┘
```

## Principles

* **Themes are presentation only.** A `ThemeProfile` holds renderer family,
  native resolution, palette, typography, wheel kind, body geometry and
  finishes, menu hierarchy and Now Playing style. Switching theme rebuilds
  the navigator's menu tree. `PlaybackController`, the queue, the database
  and the scanner are untouched (covered by
  `test/ui/app_flow_test.dart`).
* **One input vocabulary.** Every input source (ring, buttons, Gen 3 button
  row, keyboard, mouse wheel, screen taps) becomes a `WheelInput`. Screens
  consume what they understand, and the navigator routes the rest
  (Menu → back, transport → playback).
* **Nothing heavy on the UI isolate.** SQL runs in a dedicated database
  isolate (`IsolateSqlExecutor`). Scanning runs in its own isolate with its
  own WAL connection, so the UI keeps reading while the scanner writes. Tag
  parsing is pure Dart.
* **Testable seams.** `SqlExecutor`, `AudioEngine`, `PlatformMediaSource` and
  `PlatformServices` are interfaces. Tests use an in-memory SQLite and a
  scripted `FakeEngine`.

## Playback

`PlaybackController` owns a `PlayQueue`: a linear order and an optional
shuffled order over unique entries, so Play Next works in both orders and
shuffle can be toggled losslessly. The engine only ever holds a short
**window** (current + 2 upcoming). This keeps 100k-track queues cheap and lets
the platform engine preload the next item for gapless transitions. When the
engine advances on its own, the controller slides the window. Explicit skips
use the preloaded item when possible.

* A play is counted after half the track (capped at 4 minutes) or on
  completion. Skips under 10 s increment `skip_count`.
* A file missing at load, or rejected by the decoder, is marked unavailable
  with a reason and skipped, and the user sees a notice.
* Resume state (queue with shuffle order, position, modes) is persisted on
  pause, every 10 s while playing, and on lifecycle changes.
* `MediaSessionBridge` publishes to audio_service on Android, iOS and macOS,
  and to SMTC on Windows. Remote commands route back to the controller.

### Engines

`AudioEngine` has two implementations:

* `MediaKitEngine` (Universal, default): libmpv/FFmpeg, identical on every
  platform. Two transition modes:
  * **gapless:** the window is mirrored into mpv's playlist with
    `gapless-audio` and playlist prefetch;
  * **crossfade:** two players alternate. Each player's gain is a function
    of its *own* playback position (cos for the outgoing track, sin for the
    incoming one), so fades stay locked to the audio even when the system
    stalls.

  The 10-band EQ is an FFmpeg `equalizer` chain with a pre-gain equal to the
  true peak of the combined response, computed from the same biquad model.
  ReplayGain uses mpv's `replaygain` property.
* `JustAudioEngine` (System): ExoPlayer, AVFoundation or Media Foundation;
  Android system EQ.

* `RoutingEngine` (iOS): wraps the selected engine and routes runs of
  songs by URI scheme to AVPlayer (`ipod-library://`) or to Apple's system
  player (`SystemMusicEngine`, `applemusic://`). The controller is unaware
  of it.

`PlaybackController.replaceEngine` hot-swaps engines and keeps the queue and
position. `AudioFocus` implements the interruption and ducking policy once,
for both engines.

## Library scanning

`ScanEngine` (in `scan_worker.dart`'s isolate):

1. Loads `uri → (size, mtime, hash, availability)` for existing tracks.
2. Walks each reachable root iteratively, skipping hidden and system
   folders and exclusion subtrees. Unchanged files cost one `stat`.
3. Parses new or changed files, stores artwork content-addressed (SHA-1),
   and computes a 12 KiB content fingerprint. Writes happen in 200-file
   transactions, with yields so cancellation is honoured.
4. Platform media items (Android MediaStore, iOS media library) are merged.
   The engine prefers parsing the real file when the platform exposes one.
5. Finalisation:
   * revive files that reappeared;
   * mark tracks under unreachable roots `volume_offline`, without deleting;
   * re-link moved files by fingerprint, keeping ratings, playlists and
     history;
   * mark the rest `missing`;
   * then refresh derived state: duplicates, visibility, per-entity counts,
     album art and orphans.

Android folder filters (`ScanRequest.includeFilters`) and exclusions apply
to platform items by path. Items filtered out are marked `excluded`, not
`missing`.

Desktop roots are watched (FSEvents / ReadDirectoryChangesW) with a 4 s
debounce. Mobile rescans on launch and on resume after two minutes away.

## Database (schema v2, `lib/database/schema.dart`)

| Table | Purpose |
|---|---|
| `folders` | Roots and exclusion rules; security-scoped bookmark; availability |
| `artists`, `albums`, `genres`, `composers` | Normalised names (identity key + sort key) with denormalised visible counts |
| `tracks` | File reference (uri/path/source), tags, stream info, fingerprint, availability and reason, duplicate link, `hidden` flag |
| `tracks_fts` | FTS5 (unicode61, diacritics removed, prefix indexes) |
| `ratings`, `favorites`, `playback_history` | User data keyed by track id |
| `playlists`, `playlist_tracks` | Manual (positional entries) and smart (JSON rules). `external_id` (v2) links playlists imported from the Music app. |
| `scan_history`, `artwork_cache`, `app_settings` | Operations, LRU cache bookkeeping, settings and resume state |

* Browse queries hit composite indexes on `(hidden, <sort column>)`. Paging is
  `LIMIT/OFFSET` over those indexes, and counts come from denormalised columns
  maintained in one `UPDATE … FROM` pass. Measured on 100k tracks / 8k albums /
  3k artists: about 150 ms for the full derived refresh, and about 15 ms for a
  batch of deep-page browse queries (`test/data/repositories_test.dart`).
* Migrations are append-only, and each one runs atomically with its
  `user_version` bump.
* Smart rules compile to parameterised SQL from whitelisted fields and
  operators (an injection test is included).

## Music app import (macOS)

`NativeBridge.swift` reads the library with `ITLibrary` on a background
queue and returns plain values: songs (persistent id, path, title, artist,
length, plays, last played, rating, DRM and cloud flags), playlists (kind,
parent folder, item ids) and the Loved list. `MusicAppImporter` matches the
songs to `tracks` and writes ratings, play counts, favourites and playlists
in one transaction. Merge rules are in `music_app_import.dart` and
docs/PLATFORMS.md.

## Rendering

Each display renders at its native logical resolution (160×128, 320×240 or
400×300) and is scaled to the device's screen window, so text stays vector-crisp
and proportions never stretch. Mono screens add an LCD pixel grid and a
reflective backlight-off state. Screen changes slide with each profile's own
timing and easing. `DebugSnapshot` (debug builds with a dart-define only)
renders frames to PNG for visual checks.
