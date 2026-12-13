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
    if [[ $(uname -s) == Darwin ]]; then
        port/tools/dev-app-macos "$CARGO_TARGET_DIR/release"
        exec "$CARGO_TARGET_DIR/release/KStudio.app/Contents/MacOS/KStudio" "$@"
    fi
    exec "$CARGO_TARGET_DIR/release/kstudio" "$@"

# 隔离验证启动行为和内置语言。
studio-check:
    just dev --version
    just studio-language-check
    port/tools/studio-integration-check

# 隔离验证系统语言、用户偏好、命令行覆盖和内置编程语言。
studio-language-check:
    port/tools/studio-language-check

# just dev 准备工具链后，检查原生活动栏、键盘映射、菜单和树视图刷新。
studio-ui-check:
    #!/usr/bin/env bash
    set -euo pipefail
    tools="$PWD/native/target/dev-tools"
    export PATH="$tools/bin:$tools/node_modules/.bin:$tools/zig-$(uname -m):$PATH"
    source port/tools/vscode-src.sh
    port/tools/cargo-test bundled_fira_code_faces
    port/tools/cargo-test editor::auto_indent::tests workbench::paste_edits::tests
    port/tools/cargo-test workbench::editor_view::font_info::tests
    port/tools/cargo-test workbench::context_menu::tests
    port/tools/cargo-test workbench::hover::tests
    port/tools/cargo-test workbench::view_containers::tests
    port/tools/cargo-test workbench::tree_view::tests
    port/tools/cargo-test custom_tree::tests
    port/tools/cargo-test 'theme::tests::'
    port/tools/cargo-test 'workbench::themes::tests::'
    port/tools/cargo-test file_icons::tests
    port/tools/cargo-test icon_theme_follows_workbench_icon_theme
    port/tools/cargo-test 'workbench::title_bar_actions::tests::'
    port/tools/cargo-test nls::tests
    port/tools/cargo-test workbench::notifications_view::tests
    port/tools/cargo-test workbench::terminal_view::tests workbench::terminal_history::tests workbench::terminal_contrib::tests
    port/tools/cargo-test settings_editor::tests
    port/tools/cargo-test workbench::settings_editor_view::tests
    port/tools/cargo-test workbench::menubar::tests
    port/tools/cargo-test workbench::localization::tests
    port/tools/cargo-test bundled_programming_languages
    port/tools/cargo-test a_checkout_run_scans
    port/tools/cargo-test -p exthost language_packs::tests

# 用临时应用包验证 macOS 更新、拒绝安装和回滚，不打开图形窗口。
studio-update-recovery-check:
    #!/usr/bin/env bash
    set -euo pipefail
    just dev --version
    tools="$PWD/native/target/dev-tools"
    export PATH="$tools/bin:$tools/node_modules/.bin:$tools/zig-$(uname -m):$PATH"
    source port/tools/vscode-src.sh
    python3 port/tools/studio-update-recovery.py

# 使用无窗口测试环境，串行测量发布版的文件搜索、编辑和滚动延迟。
studio-perf-check:
    #!/usr/bin/env bash
    set -euo pipefail
    tools="$PWD/native/target/dev-tools"
    export PATH="$tools/bin:$tools/node_modules/.bin:$tools/zig-$(uname -m):$PATH"
    source port/tools/vscode-src.sh
    cd native
    log=$(mktemp)
    trap 'rm -f "$log"' EXIT
    cargo gc test --release -p app -- --ignored scroll_frame_time typing_latency_on_a_large_file quick_open_keystroke_time --nocapture --test-threads=1 2>&1 | tee "$log"
    grep -Eq '^test result: ok[.] ([89]|[1-9][0-9]+) passed;' "$log" || { echo 'Expected at least eight performance tests' >&2; exit 1; }

# 生成 macOS 本机候选包，验证解压后的应用、清单与启动行为。
studio-candidate:
    port/tools/studio-candidate

# 构建并启动 KStudio 原生自定义安装器（支持 --payload / --feed / --locale / --appearance 等参数）。
[positional-arguments]
studio-installer *args:
    #!/usr/bin/env bash
    set -euo pipefail
    tools="$PWD/native/target/dev-tools"
    export PATH="$tools/bin:$tools/node_modules/.bin:$tools/zig-$(uname -m):$PATH"
    (cd native && cargo gc build --release -p installer)
    exec "$PWD/native/target/release/kstudio-installer" "$@"

# 严格后台验证自定义安装器的深浅色界面、协议校验、本地在线 Feed 下载校验与原子安装。
studio-installer-check:
    #!/usr/bin/env bash
    set -euo pipefail
    tools="$PWD/native/target/dev-tools"
    export PATH="$tools/bin:$tools/node_modules/.bin:$tools/zig-$(uname -m):$PATH"
    (cd native && cargo gc test --locked -p installer && cargo gc build --locked --release -p installer)
    python3 -m unittest port/tools/test_installer_check.py
    KSTUDIO_BACKGROUND_DESKTOP_CHECK=1 python3 port/tools/studio-installer-check.py

# 在 macOS 上用独立配置和后台输入逐个验证语言包并截图。
[positional-arguments]
studio-desktop-check *locales:
    #!/usr/bin/env bash
    set -euo pipefail
    just dev --version
    tools="$PWD/native/target/dev-tools"
    export PATH="$tools/bin:$tools/node_modules/.bin:$tools/zig-$(uname -m):$PATH"
    source port/tools/vscode-src.sh
    python3 port/tools/studio-desktop-check.py "$@"

# 用当前 Python 环境的 z3-solver 检查缩放、快捷键、标签导航、保存目标、文件对话框和通知。
studio-formal-check:
    #!/usr/bin/env bash
    set -euo pipefail
    results=$(z3 specs/smt/window-zoom.smt2)
    printf 'Window zoom\n%s\n' "$results"
    [[ "$results" == $'unsat\nunsat\nunsat\nunsat\nunsat\nunsat\nsat' ]]
    python3 specs/smt/idea-keymap.py
    python3 specs/smt/menubar-accelerator.py
    python3 specs/smt/editor-tabs.py
    python3 specs/smt/paste-indent.py
    python3 specs/smt/enter-indent.py
    python3 specs/smt/update-install.py
    python3 specs/smt/installer.py
    python3 specs/smt/terminal-pickers.py
    python3 specs/smt/terminal-session.py
    python3 specs/smt/editor-focus.py
    python3 specs/smt/editor-ops.py
    python3 specs/smt/diff-editor.py
    python3 specs/smt/debug-session.py
    python3 specs/smt/save-target.py
    python3 specs/smt/file-version.py
    python3 specs/smt/save-groups.py
    python3 specs/smt/save-batch.py
    python3 specs/smt/search-replace.py
    python3 specs/smt/find-widget.py
    python3 specs/smt/settings-write.py
    python3 specs/smt/file-dialog.py
    python3 specs/smt/startup.py
    python3 specs/smt/recommendations.py
    python3 specs/smt/walkthroughs.py
    python3 specs/smt/notifications.py
