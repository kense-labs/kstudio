#!/bin/bash
set -euo pipefail
out="$PWD/build/release"
test "$(lipo -archs "$out/arm64")" = arm64
test "$(lipo -archs "$out/x64")" = x86_64
lipo -create "$out/arm64" "$out/x64" -output "$out/universal"
test "$(lipo -archs "$out/universal")" = "x86_64 arm64"
xcrun vtool -show-build "$out/universal"
for cpu in arm64 x86_64; do
  arch -"$cpu" "$out/universal" --version | grep 'KStudio 0.3.33'
done
cp "$out/universal" build/kstudio.next
mv build/kstudio.next build/kstudio
/usr/bin/python3 packaging/macos.py
/usr/bin/python3 -B scripts/validate_launcher_icon_alignment.py --output "$out/icons.json" >/dev/null
ditto -c -k --keepParent build/KStudio.app "$out/KStudio-universal.zip"
shasum -a 256 "$out/KStudio-universal.zip"
