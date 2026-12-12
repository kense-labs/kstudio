# 首次运行时准备依赖，后续增量构建。可用 just dev . 打开当前目录。
[positional-arguments]
dev *args:
    #!/usr/bin/env bash
    set -euo pipefail
    export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/native/target}"
    [[ $CARGO_TARGET_DIR = /* ]] || export CARGO_TARGET_DIR="$PWD/$CARGO_TARGET_DIR"
    tools="$PWD/native/target/dev-tools"
    export PATH="$tools/bin:$tools/node_modules/.bin:$tools/zig-$(uname -m):$PATH"

    # Keep missing toolchains local to this checkout.
    if [[ $(node -v 2>/dev/null || true) != v24.* || $(bun -v 2>/dev/null || true) != 1.4.5 ]]; then
        npm install --prefix "$tools" --no-save --no-audit --no-fund node@24 bun@1.4.5
    fi
    if [[ $(zig version 2>/dev/null || true) != 0.17.* ]]; then
        # Same archives and checksums as .github/actions/setup/action.yml.
        case "$(uname -sm)" in
            "Darwin arm64") platform=aarch64-macos; sha=75f1bc7a1e9852f17ec9a0c1895f767c4ec56d46bc8a834920eece1d0359dd8d ;;
            "Linux x86_64") platform=x86_64-linux; sha=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a ;;
            "Linux aarch64") platform=aarch64-linux; sha=a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795 ;;
            *) echo "Install Zig 0.17.1 and retry." >&2; exit 1 ;;
        esac
        mkdir -p "$tools/zig-$(uname -m)"
        curl -fL --retry 3 "https://ziglang.org/download/0.17.1/zig-$platform-0.17.1.tar.xz" -o "$tools/zig.tar.xz"
        echo "$sha  $tools/zig.tar.xz" | shasum -a 256 -c -
        tar -xJf "$tools/zig.tar.xz" -C "$tools/zig-$(uname -m)" --strip-components=1
        rm "$tools/zig.tar.xz"
    fi
    if ! command -v cargo-gc >/dev/null; then
        # Use native/rust-toolchain.toml for both cargo-gc and the app.
        (cd native && cargo install cargo-gc --version '=0.2.0' --locked --root "$tools")
    fi

    if [[ -z ${VSCODE_SRC:-} && ! -e upstream ]]; then
        git clone --branch 1.150.0 --depth 1 https://github.com/microsoft/vscode upstream
    fi
    source port/tools/vscode-src.sh
    bundle=out-exthost/bootstrap-exthost.js
    if [[ ! -d "$VSCODE_SRC/node_modules" || ! -f "$VSCODE_SRC/out/main.js" ]]; then
        (cd "$VSCODE_SRC" && npx -y pnpm@12.16.0 install && npx -y pnpm@12.16.0 run compile)
        rebuild=true
    else
        rebuild=false
    fi
    for input in port/tools/build-exthost port/product.json port/patches port/patches/src-*.patch; do
        if [[ $rebuild == true || ! -f "$bundle" || ! out-exthost/node_modules -ef "$VSCODE_SRC/node_modules" || "$input" -nt "$bundle" ]]; then
            bun port/tools/build-exthost
            break
        fi
    done
    (cd native && cargo gc build --release -p app)
    exec "$CARGO_TARGET_DIR/release/kstudio" "$@"

# 构建固定版本的会话 CLI 和代理，不需要额外检出仓库。
_studio-tools:
    port/tools/build-studio-cli

# 启动带 Studio 工具的开发版，不安装全局命令。
[positional-arguments]
dev-studio *args: _studio-tools
    #!/usr/bin/env bash
    set -euo pipefail
    export PATH="$PWD/native/target/studio-tools/bin:$PATH"
    export VSCODE_CLI=1
    exec just dev "$@"

# 隔离验证 Studio、KStudio 本机代理和 K 编译器。
studio-check: _studio-tools
    just dev --version
    PATH="$PWD/native/target/dev-tools/node_modules/.bin:$PATH" node --test port/tools/studio-client.test.js
    APP="${CARGO_TARGET_DIR:-$PWD/native/target}/release/kstudio" port/tools/studio-integration-check
