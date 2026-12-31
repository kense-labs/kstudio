#!/bin/bash
set -euo pipefail
out="$PWD/build/release"
verified="$out/verified"
mkdir -p "$verified"
gh release download v0.3.35 -R kense-labs/kstudio --clobber -D "$verified"
(cd "$verified" && shasum -a 256 -c SHA256SUMS)
cmp "$verified/KStudio-universal.zip" "$out/KStudio-universal.zip"
dmg="$verified/KStudio-0.3.35-universal.dmg"
codesign --verify --strict --verbose=2 "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature -vv "$dmg"
hdiutil verify "$dmg"
mountpoint=$(mktemp -d)
hdiutil attach "$dmg" -nobrowse -readonly -mountpoint "$mountpoint"
trap 'hdiutil detach "$mountpoint"; rmdir "$mountpoint"' EXIT
test "$(readlink "$mountpoint/Applications")" = /Applications
app="$mountpoint/KStudio.app"
codesign --verify --strict --deep "$app"
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"
test "$(lipo -archs "$app/Contents/MacOS/KStudio")" = "x86_64 arm64"
test "$("$app/Contents/MacOS/KStudio" --version)" = 'KStudio 0.3.35'
/usr/bin/python3 -B scripts/check_macos_upgrade.py "$app"
