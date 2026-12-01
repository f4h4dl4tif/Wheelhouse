# Privacy and licences

## Privacy

* No network access is needed or made: no analytics, crash reporting,
  artwork lookups or update checks. Release builds request no internet
  entitlement on macOS. Flutter
  analytics were disabled in the build environment.
* Music files are read in place and never copied, uploaded or modified.
* The library database, listening history, ratings, playlists and artwork
  cache stay in the app's private storage. Clear them at Settings › Storage
  or by removing the app.
* Logs live only in a 600-entry in-memory ring buffer, viewable at Settings ›
  Diagnostics.

## Permissions requested

| Platform | Permission | Why |
|---|---|---|
| macOS | User-selected files (read-only), app-scoped bookmarks, Music folder (read-only) | Read the folders you choose and ~/Music |
| macOS | Media & Apple Music (NSAppleMusicUsageDescription), only when you choose Import from Music App | Read Music app playlists, ratings and play counts |
| macOS | Automation: Music, read-only scripting group (NSAppleEventsUsageDescription), only when you choose Import from Music App | Read which songs are Favourites |
| macOS | Automation: Music, playback scripting group, only when you play an Apple Music song | Start, pause and seek songs in the Music app |

## Third-party software

| Package | Licence | Use |
|---|---|---|
| media_kit, media_kit_libs_audio (Dart/plugin code) | MIT | Universal audio engine |
| **libmpv, FFmpeg** (native libraries bundled by media_kit_libs_*) | **LGPL-2.1-or-later**, per the upstream audio builds | Decoding, filters. See the obligations below. |
| just_audio, audio_service, audio_session | MIT | System engine, OS media session, audio focus |
| just_audio_windows | MIT | Windows playback backend |
| smtc_windows | MIT | Windows media overlay |
| audio_metadata_reader | MIT | Tag parsing |
| sqlite3 (bundles SQLite, public domain) | MIT | Database |
| window_manager | MIT | Desktop window modes |
| desktop_drop | Apache-2.0 | Drag-and-drop |
| file_selector, path_provider, path, crypto, logging, collection | BSD-3-Clause | Platform utilities |
| Pixelify Sans, Source Sans 3, Inter | SIL OFL 1.1 | Display typefaces. Licence texts in `assets/fonts/OFL-*.txt` must ship with redistributions. |

### LGPL obligations for libmpv and FFmpeg

The Universal engine ships libmpv and FFmpeg as separate dynamic libraries:
`.framework` bundles on macOS, `.dll` on Windows. LGPL
allows this when you:

1. include the LGPL-2.1 licence text and copyright notices with every
   distribution (the packaged release includes `THIRD_PARTY_NOTICES.txt`);
2. state where the corresponding source is: the media-kit native build
   repositories (`media-kit/libmpv-darwin-build` and
   `libmpv-win32-audio-build`) at the versions pinned by
   `media_kit_libs_*_audio`;
3. keep them dynamically linked, so users can swap in their own build.

Confirm the exact licence of each pinned build in those repositories before
publishing. If the obligations are unacceptable for a distribution channel,
the System engine (no LGPL code) can be made the only engine by removing the
`media_kit*` dependencies.

The click sound (`tool/generate_click.py`), icons, device art, demo audio and
cover art are original and procedurally generated.
