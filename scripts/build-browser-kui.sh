#!/bin/sh
# Build the KUI (kense-kui) WASM chrome package for the companion browser.
set -eu
cd "$(dirname "$0")/../browser/kui-chrome"

rustup target add wasm32-unknown-unknown >/dev/null
cargo build --target wasm32-unknown-unknown --release --no-default-features

OUT=www/pkg
mkdir -p "$OUT"
if ! command -v wasm-bindgen >/dev/null 2>&1; then
    echo "error: wasm-bindgen not on PATH (cargo install wasm-bindgen-cli)" >&2
    exit 1
fi

wasm-bindgen \
    --target web --no-typescript \
    --out-dir "$OUT" \
    "${CARGO_TARGET_DIR:-target}/wasm32-unknown-unknown/release/kstudio_browser_kui.wasm"

# Stage next to Electrobun mainview for optional probe / Phase C host.
STAGE="../src/mainview/kui-pkg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$OUT"/. "$STAGE"/

echo "KUI browser chrome WASM ready: browser/kui-chrome/$OUT"
echo "Staged for companion: browser/src/mainview/kui-pkg/"
