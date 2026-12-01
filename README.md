# Wheelhouse

An offline music player with a click-wheel interface for **macOS and
Windows**, built with Flutter. It offers seven
independently implemented interface generations inspired by the classic
click-wheel players of 2001–2009, plus an original **Modern Classic** design.

Your music stays where it is. Wheelhouse indexes files in place, never
copies them, needs no account, and makes no network requests. On a Mac it can
also play your Apple Music library through the Music app.

## Download

Get the latest build from [Releases](../../releases/latest):

* **macOS 12 or later:** `Wheelhouse-<version>-macOS.zip`. Unzip it and drag
  Wheelhouse into Applications, or install and update it with the
  [Workbench](https://github.com/f4h4dl4tif/WorkbenchSuite) launcher.
* **Windows 10 or later (64-bit):** `Wheelhouse-<version>-Windows.zip`.
  Unzip it anywhere and run `wheelhouse.exe`.

Neither build is notarized or code-signed for distribution: see
`How to Install.txt` in the release if your system blocks it.

> Independent project, not affiliated with or endorsed by Apple Inc. All
> artwork, icons, sounds and layouts are original; typefaces are SIL OFL.

## Status at a glance

Legend: ✅ implemented and verified · 🟡 implemented, partially verified ·
🧪 implemented, not run on that platform · 📋 planned

| Area | Status | Notes |
|---|---|---|
| 8 selectable profiles (Gen 1–7 + Modern Classic) | ✅ | Four renderer families, four wheel types, per-generation menus, palettes, fonts, finishes, transitions. All eight rendered on macOS and in widget tests. |
| Live theme preview before applying | ✅ | Settings › Theme: turning the wheel morphs the whole device; Select applies, Menu cancels. |
| Click wheel: circular scrolling, acceleration, detents, center/Menu/transport, holds | ✅ | Pure-Dart engine (unit-tested), raw-pointer widget, mouse wheel and trackpad, keyboard. |
| Clicker sound and haptics | 🟡 | Sound on all platforms. |
| Audio focus: calls, other apps, ducking, unplugging | ✅ | One engine-independent policy (`AudioFocus`), unit-tested; media keys and Now Playing on macOS. |
| SQLite library: schema v2, append-only migrations, indexes, FTS5 search | ✅ | Runs in a dedicated DB isolate. Benchmarked at 100k tracks. |
| Background incremental scanner | ✅ | Separate isolate: add/change/move/delete/offline detection, duplicates, exclusions, cancellation, rescan. |
| Metadata (title … sample rate, embedded art) | ✅ | MP3, AAC/M4A, ALAC, FLAC, WAV, AIFF, OGG, Opus fixtures tested. |
| Artwork cache with size limit and self-healing re-extraction | ✅ | |
| Playback: play/pause/next/prev/seek/scrub, shuffle, repeat one/all, volume, queue, Play Next | ✅ | Verified with real audio on macOS, and in controller tests. |
| Two audio engines, switchable at runtime | ✅ | **Universal** (bundled FFmpeg via libmpv, the default) and **System** (AVFoundation / Media Foundation). Settings › Playback › Audio Engine hot-swaps without losing your place. |
| Gapless transitions | ✅ | Universal engine, measured: a continuous tone split into 3 FLAC files plays with no gap or click (sample-level residual ≤ 2.4 LSB across both joins). |
| Crossfade (2–12 s, equal-power) | ✅ | Universal engine. Gain follows each track's own playback position; verified in real time (fade and hand-over timing logged). |
| Sound Check (ReplayGain, by song or album) | ✅ | Universal engine; measured −6.02 dB on a file tagged −6.00 dB. |
| Resume playback | ✅ | Queue, shuffle order and position restore paused. |
| Background playback, Now Playing, media keys | 🟡 | macOS via audio_service; Windows via SMTC. Not all paths exercised on the lock screen. Windows SMTC: 🧪. |
| Playlists: create/rename/delete/reorder/remove, smart playlists, favourites, ratings | ✅ | Repository tests plus wheel UI. |
| Import from the Mac Music app: playlists, star ratings, play counts, favourites | ✅ | Settings › Library › Import from Music App (macOS). Reads the library with Apple's iTunesLibrary framework and matches songs to your indexed files. Verified against this Mac's real Music library in the sandboxed app: a playlist (order and a repeated song kept), a star rating, play counts and dates. Favourites are read through Music's read-only scripting interface (one-time Automation prompt) and were verified the same way. Subscription (DRM) and cloud-only songs can't be matched because no readable file exists. |
| Built-in lists: Recently Added/Played, Most Played, Top Rated, Favorites | ✅ | |
| Cover Flow | ✅ | Gen 6/7 and Modern Classic; flips to the album's tracks. |
| Equalizer: 15 presets + custom 10-band | ✅ | macOS and Windows with the Universal engine (FFmpeg filters). Measured: −12 dB cut gives −12.00 dB; Bass Booster gives +7.6 dB bass relative to treble, with automatic anti-clipping pre-gain. |
| Search (wheel letter picker or keyboard) | ✅ | |
| Clock, Stopwatch, Library Info, Up Next | ✅ | |
| Desktop: drag-and-drop folders, full screen, floating mini player, keyboard shortcuts | 🟡 | Mini player verified on macOS (window shrinks to 230×380, device fills it). Drag-drop logic is in code, but no real Finder drag was performed. |
| macOS: Apple Music (subscription) songs played through the Music app | ✅ | Settings › Library › Apple Music Songs. Lists every song in the Music app (needs Sync Library on in Music) and plays it by remote-controlling Music, hidden. Verified on this Mac (Dec 2026): 38 subscription songs listed, playback, automatic move to the next song. Music's own volume applies; Wheelhouse EQ/crossfade/Sound Check don't. |
| macOS sandbox bookmarks, ~/Music auto-discovery, external drives (offline/revive) | ✅ | Offline/revive logic unit-tested; auto-discovery verified. |
| Windows build | 🟡 | Built by GitHub Actions on every release (`.github/workflows/windows.yml`); not yet exercised on a Windows PC. See docs/PLATFORMS.md. |
| OGG/Opus on macOS | ✅ | Universal engine decodes every indexed format everywhere. OGG verified on macOS. |

## Quick start

Requirements: Flutter 3.50+ (Dart 3.14), Xcode 27 for macOS, and Visual
Studio 2022 with C++ (plus Rust, for `smtc_windows`) for Windows.

```bash
flutter pub get
flutter test
flutter run -d macos        # or: -d windows
```

Try it without your own music by generating an original demo library:

```bash
tool/generate_demo_library.sh ~/Music/Wheelhouse\ Demo
```

### Controls

| Action | Wheel | Keyboard |
|---|---|---|
| Scroll | Drag around the ring | ↑ / ↓, mouse wheel, trackpad |
| Select | Centre button | Enter or → |
| Options (Play Next, Add to Playlist, Rate…) | Hold centre | Shift+Enter |
| Back / main menu | Menu / hold Menu | Esc or ← / Home |
| Play/Pause, Next, Previous | Bottom, right, left | Space, ⌘→, ⌘← (media keys too) |
| Fast-forward / rewind | Hold right / left | Hold ] / [ |
| Type to jump or enter text | — | Letters |
| Full screen / mini player | — | ⌘F / ⌘M (Esc leaves mini) |

On Now Playing the wheel sets the volume, and the centre button cycles
through scrubbing and (where the generation had it) rating.

## Documentation

* [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): layers, data flow, threading, database schema
* [docs/PLATFORMS.md](docs/PLATFORMS.md): permissions, configuration, verification status per platform
* [docs/FORMATS.md](docs/FORMATS.md): decoder support matrix
* [docs/BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md): build commands, signing, packaging
* [docs/PRIVACY_AND_LICENSES.md](docs/PRIVACY_AND_LICENSES.md): privacy guarantees and third-party licences
