#!/bin/zsh
# Writes the macOS and Windows app icons from the 1024 px master render.
#
#   tool/icon/export_icons.sh [master.png]
#
# Re-render the master first with:
#   /Applications/Blender.app/Contents/MacOS/Blender -b -P tool/icon/make_icon.py -- $PWD/tool/icon/wheelhouse_icon_1024.png
set -euo pipefail
PROJECT=${0:A:h:h:h}
MASTER=${1:-$PROJECT/tool/icon/wheelhouse_icon_1024.png}
MAC=$PROJECT/macos/Runner/Assets.xcassets/AppIcon.appiconset
ICO=$PROJECT/windows/runner/resources/app_icon.ico

for s in 16 32 64 128 256 512 1024; do
  sips -z $s $s "$MASTER" --out "$MAC/app_icon_$s.png" >/dev/null
done
echo "macOS: $MAC"

# A Windows .ico holding PNG images at the sizes Explorer and the taskbar use.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
SIZES=(16 24 32 48 64 128 256)
for s in $SIZES; do sips -z $s $s "$MASTER" --out "$TMP/$s.png" >/dev/null; done
python3 - "$TMP" "$ICO" $SIZES <<'EOF'
import struct, sys
folder, out, sizes = sys.argv[1], sys.argv[2], [int(s) for s in sys.argv[3:]]
images = [open(f"{folder}/{s}.png", "rb").read() for s in sizes]
offset = 6 + 16 * len(sizes)
entries = b""
for size, data in zip(sizes, images):
    # Width and height are stored as one byte each; 0 means 256.
    entries += struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), offset)
    offset += len(data)
with open(out, "wb") as f:
    f.write(struct.pack("<HHH", 0, 1, len(sizes)) + entries + b"".join(images))
EOF
echo "Windows: $ICO"
