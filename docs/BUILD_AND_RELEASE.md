# Build and release

## Commands

```bash
flutter pub get
flutter analyze                  # zero issues expected
flutter test                     # 123 tests: DB, scanner, metadata, Music import, engine routing, Music app engine, queue, controller, DSP, focus, wheel, UI flows

flutter build macos --release    # build/macos/Build/Products/Release/Wheelhouse.app
flutter build windows --release  # on Windows: build/windows/x64/runner/Release/
```

Test fixtures and demo library (need ffmpeg):

```bash
tool/generate_fixtures.sh
tool/generate_demo_library.sh <dir>
python3 tool/generate_click.py assets/sounds/click.wav
```

Visual checks without screen capture (debug builds only):

```bash
flutter build macos --debug \
  --dart-define=WH_SNAPSHOT_DIR=<dir inside the app container> \
  --dart-define=WH_SNAPSHOT_EXIT=1 \
  --dart-define=WH_SNAPSHOT_SCRIPT=select,snap,menu
```

Script steps: `select`, `hold`, `menu`, `root`, `play`, `next`, `prev`,
`scroll:N`, `type:X`, `wait:ms`, `snap`, `mini`, `unmini`, and `goto:<label>`
(select the row with that label, e.g.
`goto:Settings,goto:Library,goto:Import from Music App`).

Audio signal checks (debug builds only). These render the Universal
engine's output to WAV for analysis (see docs/FORMATS.md):

* `--dart-define=WH_PCM_PROBE=<file.wav>` writes the engine output to a file
  (not paced in real time);
* `WH_PCM_PROBE=null` gives real-time paced, silent output, for timing checks
  such as crossfade;
* `--dart-define='WH_SETTINGS_JSON={...}'` merges settings overrides;
* `--dart-define=WH_MPV_VERBOSE=true` forwards verbose libmpv logs.

## Signing and distribution

* **macOS:** set a Developer ID team in `macos/Runner.xcodeproj`, then:
  1. archive and sign with the hardened runtime;
  2. `xcrun notarytool submit`;
  3. `xcrun stapler staple`.

  Unsigned builds (like the packaged zip) need the steps in
  `How to Install.txt`. For local installs, `tool/sign_macos.sh` re-signs
  the release build with your Apple Development certificate after
  `flutter build macos --release`. Flutter's ad-hoc signature changes with
  every build, so macOS would otherwise ask again for Automation (Music)
  and Media & Apple Music after each update.
* **Windows:** `.github/workflows/windows.yml` builds the Windows app on
  `windows-latest` whenever a release is published (or on demand from the
  Actions tab with a tag) and attaches `Wheelhouse-<version>-Windows.zip`
  to that release. For distribution, sign `wheelhouse.exe` with `signtool`, then package with
  MSIX (`msix` package) or an installer such as Inno Setup.

## Versioning

`pubspec.yaml` `version:` drives every platform's version and build number.
Database migrations are append-only (see `lib/database/schema.dart`).
