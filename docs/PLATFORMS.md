# Platforms

## Verification performed (Nov 2026, Flutter 3.50.1)

| Platform | Build | Run | What was exercised |
|---|---|---|---|
| macOS 27 (arm64) | ✅ debug and release | ✅ | Music app import against the real library (sandboxed): a test playlist with a repeated song arrived in order, a 4-star rating, play counts and dates, and a Favourite (read via Apple Events, with Music launched hidden and quit again) were stored. All 8 themes rendered, real playback on both engines, Cover Flow, ~/Music auto-discovery in the sandbox, incremental rescans, mini player. Gapless, EQ, ReplayGain and crossfade measured (docs/FORMATS.md). OGG plays. |
| Windows | ✅ release, by GitHub Actions | ❌ | Built on `windows-latest` for each release; not yet run on a Windows PC. |


## macOS

* **Sandbox entitlements:**
  * `files.user-selected.read-only`;
  * `files.bookmarks.app-scope`;
  * `assets.music.read-only`, which gives ~/Music without a prompt.

  Network entitlements are present only in DebugProfile, for the Flutter
  tool.
* **Folders:** picked with `NSOpenPanel` and stored as security-scoped,
  read-only bookmarks. Stale bookmarks are refreshed. Finder drops become
  bookmarks too.
* **External SSDs:** when a root is unreachable, its tracks become
  "Drive disconnected" and are hidden, not deleted. They return
  automatically on the next scan once the drive is back.
* **Music app import** (Settings › Library › Import from Music App): reads
  the Music app library read-only through Apple's iTunesLibrary framework
  (`NativeBridge.swift`, `lib/library/music_app/`). It needs the
  `assets.music.read-only` entitlement (already present) and, where macOS
  asks, the Media & Apple Music permission (`NSAppleMusicUsageDescription`).
  * Songs are matched to indexed files by path (case- and
    Unicode-normalisation-insensitive), then by title + artist + length when
    that is unambiguous. Nothing is added to the library, and nothing is
    written back to Music.
  * Ratings set in Music replace Wheelhouse's; songs unrated in Music keep
    theirs. Play count and last played take the larger value, so importing
    twice never doubles them. Music Favourites are added to Wheelhouse
    Favourites (nothing is removed).
  * **Favourites** aren't exposed by iTunesLibrary on current Music, so
    they're read through Music's scripting interface (`MusicFavorites` in
    `NativeBridge.swift`). It uses the read-only
    `com.apple.Music.library.read` scripting access group
    (`com.apple.security.scripting-targets`) plus
    `com.apple.security.automation.apple-events` for hardened-runtime
    builds. macOS asks once for Automation consent
    (`NSAppleEventsUsageDescription`). If Music isn't running, it's launched
    hidden and quit again afterwards. The query goes to the application's
    `track` elements: `library playlist` isn't in the read-only group, and
    Music answers -10004 (privilege violation) for it. With no favourites,
    Music answers -1728 (no such object) instead of an empty list; that is
    treated as zero favourites. If consent is
    refused, the rest of the import still runs, and the result screen says
    how to allow it.
  * Playlists keep their order and duplicates. Smart playlists arrive as a
    fixed list of their current songs. Folders are flattened; clashing names
    get the folder name, as in "Chill (Summer)". Re-importing renames and
    refills the playlists imported before (matched by Music's persistent id,
    `playlists.external_id`) instead of duplicating them.
  * The result screen counts subscription or cloud-only songs, which have no
    file to match, and songs in folders Wheelhouse hasn't indexed, naming the
    folder to add.
* **Apple Music songs** (Settings › Library › Apple Music Songs, default
  Off): lists every song in the Music app library, including Apple Music
  subscription and cloud-only songs (`MusicAppCatalog` in
  `NativeBridge.swift`), as `musicapp://library/<persistent id>`. Songs whose
  file is already under an indexed folder are skipped, so nothing appears
  twice. Music on the Mac only has your Apple Music library when **Sync
  Library** is on (Music › Settings… › General).
  * Playback remote-controls Music (`MusicAppPlayer.swift`,
    `lib/playback/music_app_engine.dart`) through the
    `com.apple.Music.playback` scripting access group: each song is started
    with `play … with once`, Music is launched hidden, and its state is
    polled every 0.5 s. The queue stays in Wheelhouse; when Music stops near
    the end of a song, Wheelhouse starts the next one. `RoutingEngine` hands
    over between the Universal engine (files) and Music in mixed queues.
  * A streamed song refuses a player position (-10006) until it has loaded,
    so a start position is applied afterwards with retries. `st` can't be
    used as an AppleScript variable inside a Music `tell` block (it no
    longer compiles); the poll script uses `pState`.
  * Pause and stop: Music ignores a pause that arrives while a streamed
    song is still loading and starts playing once it has loaded, so after a
    pause or stop `MusicAppPlayer` checks for ~8 s and repeats it (a newer
    command cancels the check). The engine always sends pause/stop, even
    for a song it hasn't started, because Music may still be playing from
    an earlier session; handing over to one of your own files therefore
    silences Music. Quitting Wheelhouse pauses Music if it is still playing
    the song Wheelhouse last started.
  * Limits: Music renders the audio, so Wheelhouse's EQ, crossfade, Sound
    Check and volume don't apply; Music's own volume does. Cloud-only songs
    stream through Music and need the internet.
  * Verified on this Mac (Dec 2026): 38 subscription songs listed with
    artwork, a song played from Wheelhouse after Automation consent, and the
    next song started automatically when it ended.
* **Desktop extras:** media keys and Now Playing via audio_service; full
  screen (⌘F); floating always-on-top mini player (⌘M); folder watching
  (FSEvents).

## Windows (built by CI, not yet run)

* **Engine:** Universal (media_kit, with libmpv downloaded by
  `media_kit_libs_windows_audio` at build time) or System (`just_audio_windows`,
  WinRT MediaPlayer). SMTC media overlay
  through `smtc_windows`, which builds a Rust component via cargokit, so a
  Rust toolchain may be needed on first build.
* **Folders:** `file_selector`. Auto-discovery of `%USERPROFILE%\Music`,
  multiple drives, drag-and-drop (`desktop_drop`), window modes
  (`window_manager`), and `ReadDirectoryChangesW` watching via `dart:io`.
* **To verify on a Windows machine:**
  ```
  flutter build windows
  ```
  Then test playback of each format on both engines, SMTC buttons, drag-drop
  and the mini player.


## Audio engine notes

* The Universal engine (libmpv) does not manage OS audio focus. Wheelhouse's
  `AudioFocus` handles focus for both engines: it activates the session
  before playback, pauses and resumes for interruptions, ducks to 30%, and
  pauses when headphones are unplugged.
* macOS builds pull media_kit's libraries through CocoaPods: they do not
  support Swift Package Manager yet, and Flutter warns about this.
