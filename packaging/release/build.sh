#!/bin/bash
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=13.0 CMAKE_BUILD_PARALLEL_LEVEL=1
export CFLAGS="-ffile-prefix-map=$PWD=." OBJCFLAGS="-ffile-prefix-map=$PWD=."
out="$PWD/build/release"
mkdir -p "$out"
toolchain=klang-v0.9.3-macos-x64
if [ ! -f "$out/$toolchain.tar.gz" ]; then
  gh release download v0.9.3 -R kense-labs/klang -p "$toolchain.tar.gz" -D "$out"
fi
echo "00fead41106d7e7e1239ae71e0fff054a2dbbe0d5c6e51e532a5de50615aaf80  $out/$toolchain.tar.gz" | shasum -a 256 -c -
tar -C "$out" -xzf "$out/$toolchain.tar.gz"
export K_HOME="$out/k-home"
mkdir -p "$K_HOME"
k install --locked
k --version | grep 'v0.9.3'
k check --locked --offline main.k
k verify main.k --no-cache --solver builtin --stats > "$out/proof.log"
tail -2 "$out/proof.log"
k build --locked main.k -O2 -o "$out/arm64"
CMAKE_TOOLCHAIN_FILE="$PWD/packaging/release/intel.cmake" \
  "$out/$toolchain/k" build --cc "$PWD/packaging/release/clang" --locked main.k -O2 -o "$out/x64"
bash packaging/release/package.sh
