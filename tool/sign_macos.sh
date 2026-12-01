#!/bin/zsh
# Re-signs a macOS build with the Apple Development certificate instead of
# Flutter's ad-hoc signature, so macOS keeps Wheelhouse's privacy permissions
# (Automation: Music, Media & Apple Music) across updates. An ad-hoc app is a
# new app to macOS after every rebuild and asks again.
#
#   tool/sign_macos.sh [path/to/Wheelhouse.app]
set -euo pipefail
PROJECT=${0:A:h:h}
APP=${1:-$PROJECT/build/macos/Build/Products/Release/Wheelhouse.app}
IDENTITY=${WH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}
[[ -n "$IDENTITY" ]] || { echo "No Apple Development certificate found" >&2; exit 1; }

# Inside out: nested libraries and frameworks first, then the app.
find "$APP/Contents/Frameworks" -depth \( -name '*.dylib' -o -name '*.framework' \) -print0 2>/dev/null |
  while IFS= read -r -d '' item; do
    codesign --force --sign "$IDENTITY" --timestamp=none "$item"
  done
codesign --force --sign "$IDENTITY" --timestamp=none \
  --entitlements "$PROJECT/macos/Runner/Release.entitlements" "$APP"
codesign --verify --deep --strict "$APP"
echo "Signed with $IDENTITY"
