#!/bin/sh
# Regenerates the DMG's Finder layout resources in assets/dmg/:
#
#   background.svg / .png / @2x.png  dotted backdrop, install hint, brand bar
#   background.tiff                  1x + 2x combined (Finder's backdrop)
#   DS_Store                         icon view, 600x400 window, icon positions
#
# This is a *developer* script, not part of the release build: CI just copies
# the checked-in resources (see scripts/notarize-macos.sh). It needs:
#   python3 -m pip install dmgbuild     (writes .DS_Store without Finder GUI)
#   macOS: sips, hdiutil                (both ship with the OS)
#
# IMPORTANT: the volume name in the settings below MUST stay "KStudio".
# Finder stores the background as an alias bound to the volume name; a DMG
# with a different volname shows a plain window with no backdrop.
set -eu

cd "$(dirname "$0")/.."
PYTHONPATH=${PYTHONPATH:-}
python3 -c 'import dmgbuild' 2>/dev/null || {
    echo "error: dmgbuild is missing; run: python3 -m pip install dmgbuild" >&2
    exit 1
}

mkdir -p assets/dmg
# The white K mark is inlined so the SVG has no external image to resolve.
python3 - <<'PY'
import base64, pathlib
b64 = base64.b64encode(pathlib.Path('assets/brand/logo-dark.png').read_bytes()).decode()
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="600" height="400" viewBox="0 0 600 400">
  <defs>
    <pattern id="dots" width="12" height="12" patternUnits="userSpaceOnUse">
      <circle cx="1.2" cy="1.2" r="0.75" fill="#D2D2DA"/>
    </pattern>
  </defs>
  <rect width="600" height="400" fill="#FCFCFD"/>
  <rect x="0" y="0" width="600" height="290" fill="url(#dots)"/>
  <rect x="64" y="44" width="472" height="176" rx="18" fill="#FFFFFF" fill-opacity="0.70" stroke="#E6E6EC" stroke-width="1"/>
  <path d="M272 138 H328" stroke="#B9B9C4" stroke-width="2" stroke-linecap="round"/>
  <path d="M321 131 l8 7 -8 7" fill="none" stroke="#B9B9C4" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
  <text x="300" y="246" text-anchor="middle" font-family="PingFang SC, Helvetica, sans-serif" font-size="15" font-weight="500" fill="#3A3A42">拖拽 KStudio 到 Applications 安装</text>
  <text x="300" y="267" text-anchor="middle" font-family="Helvetica, sans-serif" font-size="12" fill="#8B8B95">Drag to Applications to install</text>
  <rect x="0" y="290" width="600" height="1" fill="#E4E4EA"/>
  <rect x="0" y="291" width="600" height="109" fill="#111114"/>
  <image x="28" y="305" width="40" height="40" href="data:image/png;base64,{b64}"/>
  <text x="78" y="333" font-family="Helvetica, sans-serif" font-size="21" font-weight="600" fill="#FFFFFF">KStudio</text>
  <text x="572" y="316" text-anchor="end" font-family="PingFang SC, Helvetica, sans-serif" font-size="13" fill="#F2F2F4">机器与智能体控制台</text>
  <text x="572" y="337" text-anchor="end" font-family="Helvetica, sans-serif" font-size="9" letter-spacing="1.6" fill="#8A8A94">DESIGNED BY KENSE</text>
</svg>
'''
pathlib.Path('assets/dmg/background.svg').write_text(svg)
PY
sips -s format png -Z 600 assets/dmg/background.svg --out assets/dmg/background.png >/dev/null
sips -s format png -Z 1200 assets/dmg/background.svg --out assets/dmg/background@2x.png >/dev/null

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# A stub app: dmgbuild only needs the names to record icon positions.
mkdir -p "$work/src/KStudio.app/Contents/Resources"
cp assets/brand/kstudio.icns "$work/src/KStudio.app/Contents/Resources/"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleName</key><string>KStudio</string></dict></plist>\n' \
    > "$work/src/KStudio.app/Contents/Info.plist"
cat > "$work/settings.py" <<PY
import os
files = [os.path.join('$work/src', 'KStudio.app')]
symlinks = {'Applications': '/Applications'}
background = os.path.abspath('assets/dmg/background.png')
window_rect = ((100, 100), (600, 400))
icon_size = 96
text_size = 12
icon_locations = {
    'KStudio.app': (190, 140),
    'Applications': (410, 140),
}
format = 'UDZO'
filesystem = 'HFS+'
PY
python3 -m dmgbuild -s "$work/settings.py" "KStudio" "$work/layout.dmg" >/dev/null
hdiutil attach -quiet "$work/layout.dmg"
cp /Volumes/KStudio/.DS_Store assets/dmg/DS_Store
cp /Volumes/KStudio/.background.tiff assets/dmg/background.tiff
hdiutil detach /Volumes/KStudio -force >/dev/null
echo "Rebuilt assets/dmg/ (DS_Store + background.svg/.png/@2x.png/.tiff)"
