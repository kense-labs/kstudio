#!/bin/bash
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=13.0 CMAKE_BUILD_PARALLEL_LEVEL=1
out="$PWD/build/release"
mkdir -p "$out"
toolchain=klang-v0.9.3-macos-x64
if [ ! -f "$out/$toolchain.tar.gz" ]; then
  gh release download v0.9.3 -R kense-labs/klang -p "$toolchain.tar.gz" -D "$out"
fi
echo "00fead41106d7e7e1239ae71e0fff054a2dbbe0d5c6e51e532a5de50615aaf80  $out/$toolchain.tar.gz" | shasum -a 256 -c -
tar -C "$out" -xzf "$out/$toolchain.tar.gz"
k --version | grep 'v0.9.3'
k check --locked --offline main.k
k verify main.k --no-cache --solver builtin --stats > "$out/proof.log"
tail -2 "$out/proof.log"
k build --locked main.k -O2 -o "$out/arm64"
"$out/$toolchain/k" build --locked main.k -O2 -o "$out/x64"
lipo -create "$out/arm64" "$out/x64" -output "$out/universal"
lipo -verify_arch arm64 x86_64 "$out/universal"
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
