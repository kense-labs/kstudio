#!/bin/sh
# Build the companion Electrobun browser into browser/build/ for bundling.
# Requires Hutch on PATH (or HUTCH_HOME/bin).
set -eu
cd "$(dirname "$0")/.."

if [ -n "${HUTCH_HOME:-}" ] && [ -x "$HUTCH_HOME/bin/hutch" ]; then
    PATH="$HUTCH_HOME/bin:$PATH"
    export PATH
fi

if ! command -v hutch >/dev/null 2>&1; then
    echo "error: hutch not found; install Hutch or set HUTCH_HOME" >&2
    exit 1
fi

# Soft: stage KUI WASM chrome when Rust/wasm toolchain is available.
if [ -x ./scripts/build-browser-kui.sh ]; then
    ./scripts/build-browser-kui.sh >/dev/null 2>&1 || \
        echo "warning: KUI chrome WASM build skipped (rustc/wasm-bindgen missing?)" >&2
fi

env=${KSTUDIO_BROWSER_ENV:-dev}
cd browser
hutch run install >/dev/null
hutch electrobun build --env="$env"
echo "Built browser companion (env=$env) under browser/build/"
