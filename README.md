<div align="center">
  <img src="port/assets/icon.png" alt="KStudio icon" width="96" height="96" />
  <h1>KStudio</h1>
  <p><strong>A native desktop IDE built in Rust &amp; GPUI for K language and modern multi-language development.</strong></p>
  <p>
    <a href="https://github.com/kense-labs/kstudio/releases/latest"><img src="https://img.shields.io/github/v/release/kense-labs/kstudio?label=release&color=4f46e5" alt="Latest Release" /></a>
    <a href="LICENSE.txt"><img src="https://img.shields.io/badge/license-MIT-2da44e" alt="MIT License" /></a>
    <img src="https://img.shields.io/badge/macOS-Apple%20Silicon%20%2B%20Intel%20(Notarized)-111827" alt="macOS Apple Silicon + Intel" />
    <img src="https://img.shields.io/badge/built%20with-Rust%20%2B%20GPUI-ea580c" alt="Built with Rust + GPUI" />
  </p>
  <p>
    <strong>English</strong> ·
    <a href="README.zh-CN.md">简体中文</a> ·
    <a href="#download--install">Download</a> ·
    <a href="#screenshots">Screenshots</a> ·
    <a href="#build">Build</a> ·
    <a href="#privacy">Privacy</a> ·
    <a href="CONTRIBUTING.md">Contributing</a>
  </p>
</div>

---

KStudio combines GPU-accelerated native rendering (**Rust + GPUI**) with the familiar VS Code workbench, IntelliJ IDEA keybindings, Open VSX extensions, and first-class built-in support for the **K language (`.k`)** and **Kense Configuration Language (`.kcl`)** — with zero telemetry and signed, Apple-notarized distribution.

![KStudio on macOS editing a K language project with syntax highlighting, Material icons, Fira Code, and minimap](port/assets/editor-en.png)

*Real macOS capture: English UI, K language server (`k lsp`) with zero errors, Material file icons, Fira Code, and minimap.*

## Highlights

- **Native GPUI Performance** — Written in Rust with Retained-Mode GPUI rendering and a `libghostty-vt` GPU terminal; fast cold start and low memory overhead compared to Electron.
- **First-Class K (`.k`) & KCL (`.kcl`) Support** — Built-in TextMate grammars, snippets, `k.kcl` diagnostics/completions/hover/formatting/outline (works even in Restricted Mode), and automatic `k lsp` integration with `k.kcl` project entry discovery.
- **Familiar Workbench & IDEA Shortcuts** — Ship-ready IntelliJ IDEA keymap (`kense-labs.idea-keymap`), Git source control, integrated PTY terminal, side-by-side & inline diff, multi-cursor editing, code folding, and DAP debugging.
- **VS Code Extension Compatibility** — Runs unmodified VS Code extensions via an embedded Bun extension host and installs extensions from Open VSX.
- **13 Offline Display Languages** — Follows system locale out of the box with English plus 13 bundled offline language packs (`zh-cn`, `zh-tw`, `ja`, `ko`, `de`, `fr`, `es`, `it`, `pt-br`, `ru`, `tr`, `cs`, `pl`).
- **Native Custom Installer & Auto-Updates** — Developer ID–signed and Apple-notarized macOS DMG installer with automatic GitHub Releases update detection, SHA-256 & code-signature verification, and atomic in-place replacement with rollback.
- **Privacy First** — Zero telemetry, no Microsoft services, no mandatory cloud accounts, and MIT-licensed open source.

## Download & Install

### macOS (Apple Silicon and Intel)

Download the latest signed and Apple-notarized offline installer from **[GitHub Releases](https://github.com/kense-labs/kstudio/releases/latest)**:

1. Download `KStudio-Installer-<version>-darwin-arm64.dmg` for Apple Silicon or `KStudio-Installer-<version>-darwin-x64.dmg` for Intel.
2. Open the DMG and launch **KStudio Installer** (Developer ID signed & notarized — no Gatekeeper override required).
3. Accept the license and click **Install / Launch** to install atomically into `/Applications/KStudio.app` (or `~/Applications/KStudio.app` for non-admin accounts).

Once installed, KStudio automatically checks GitHub Releases for newer versions, verifies the SHA-256 digest and Developer ID Team signature, and upgrades in place on restart.

### Development Quick Start (From Source)

On Apple Silicon macOS, install Xcode Command Line Tools, Git, [just](https://just.systems/), [rustup](https://rustup.rs/), and Node.js (with `npm`/`npx`), then run:

```sh
git clone https://github.com/kense-labs/kstudio.git
cd kstudio
just dev .
```

The first run fetches the pinned VS Code reference tree, builds the Bun extension host, and compiles the native editor. Subsequent runs reuse local caches. Pass a file or directory such as `just dev src/main.k`, or run `just dev` for an empty window.

## Screenshots

### Built-in KCL (`.kcl`) Highlighting & IntelliSense

![KStudio editing k.kcl with built-in KCL syntax highlighting and language mode](port/assets/kcl-editor.png)

*Real macOS capture: Built-in `kstudio.kcl` extension rendering `k.kcl` (`package`, `toolchain`, `dependencies`, `build`, `test`) with real-time diagnostics, context-aware completions, hover docs, outline, and formatting.*

### Native GPUI Custom Installer (Light & Dark)

<table>
  <tr>
    <td align="center" width="50%">
      <img src="port/assets/installer-light.png" alt="KStudio Native Installer (Light mode)" />
      <br />
      <em>Light appearance — one-click offline/online install</em>
    </td>
    <td align="center" width="50%">
      <img src="port/assets/installer-dark.png" alt="KStudio Native Installer (Dark mode progress)" />
      <br />
      <em>Dark appearance — live download &amp; SHA-256 verification progress</em>
    </td>
  </tr>
</table>

## Your First Project

- **Write K (`.k`)** — Open any `.k` file for offline syntax highlighting, snippets (`main` inserts an entry point), and Markdown code fences. Install the [K compiler](https://github.com/kense-labs/klang) (`k` on `PATH` or via `klang.compilerPath`) and trust the workspace to activate `k lsp` (hover, go-to-definition, semantic completions, diagnostics, inlay hints, and formatting) plus **K: Check Program**, **K: Run with JIT**, and **K: Build Executable**. See [port/extensions/klang/readme.md](port/extensions/klang/readme.md).
- **Edit KCL (`.kcl`)** — `k.kcl`, `kpm.kcl`, `kboot.dev.kcl`, and any `*.kcl` file get built-in syntax highlighting, schema-aware completions, hover docs, outline, formatting, and duplicate-key/syntax diagnostics in both trusted and restricted workspaces.
- **Other Languages** — Bundled grammars and bracket rules for Kotlin, Zig, Elixir, EEx, Rust, TypeScript, Python, Go, C/C++, Markdown, JSON, YAML, TOML, and more.
- **Display Language** — Run **Configure Display Language** in the Command Palette and restart all windows to switch among English and 13 offline language packs.

### Keyboard Shortcuts

| Action | macOS | Windows & Linux |
| --- | --- | --- |
| Quick Open (Search Everywhere) | Shift twice | Shift twice |
| Find an action | `⇧⌘A` | `Ctrl+Shift+A` |
| Open a file | `⇧⌘O` | `Ctrl+Shift+N` |
| Rename a symbol | `Shift+F6` | `Shift+F6` |

User keybindings always take precedence. To revert to base VS Code shortcuts, disable `kense-labs.idea-keymap` in Extensions and reload (or launch once with `just dev --disable-extension kense-labs.idea-keymap`).

### Settings & Storage

New profiles default to [Material Icon Theme](https://github.com/material-extensions/vscode-material-icon-theme), [Fira Code](https://github.com/tonsky/FiraCode), and the Kense accent palette. Settings support searching by label or key (e.g. `editor.fontSize`).

- User settings & extensions: `~/.kstudio`
- Shared data: `~/.kstudio-shared`
- Workspace settings precedence: `.kstudio` > `.rscode` > `.vsrustium` > `.vscode`

## Build

Requires Rust 1.100.0 with [cargo-gc](https://cargo-gc.leostera.dev) 0.2.0, [Bun](https://bun.sh) 1.4.5, Node.js 24, and [Zig](https://ziglang.org) 0.17 (for `libghostty-vt`):

```sh
git clone --branch 1.150.0 --depth 1 https://github.com/microsoft/vscode upstream
(cd upstream && npx -y pnpm@12.16.0 install && npx -y pnpm@12.16.0 run compile)
cargo install cargo-gc --version 0.2.0 --locked
bun port/tools/build-exthost
(cd native && cargo gc build --release -p app -p installer)
native/target/release/kstudio
```

Read [ARCHITECTURE.md](ARCHITECTURE.md), [docs/packaging.md](docs/packaging.md), [CONTRIBUTING.md](CONTRIBUTING.md), and [SECURITY.md](SECURITY.md) for engineering details, release signing, and vulnerability reporting.

### Verification

| Command | What it checks |
| --- | --- |
| `just studio-language-check` | 13 offline language packs, 80 bundled language IDs (including `klang` and `kcl`), and file associations |
| `just studio-update-recovery-check` | Headless macOS updater rollback, atomic swap, and signature/hash rejection |
| `just studio-installer-check` | Strict-background native GPUI installer E2E (offline, online, SHA-256 rejection, and retry recovery) |
| `just studio-perf-check` | Serial latency measurements for Quick Open, large-file typing, scrolling, and terminal input |
| `just studio-desktop-check` | Localized workbench pages and persisted window zoom across all 13 bundled language packs |
| `just studio-desktop-check --search zh-cn` | Read-only warning, write recovery, and whole-word replace after emoji |
| `just studio-desktop-check --terminal zh-cn` | Terminal profile pickers and Escape cancel without launching a shell |
| `just studio-desktop-check --terminal-run zh-cn` | Live PTY shell execution, disk output verification, Terminal Accessible Buffer readout, and clean kill |
| `just studio-desktop-check --indent zh-cn` | Enter, undo, redo, and exact saved whitespace in C++, HTML, Lua, and Ruby |
| `just studio-desktop-check --editing zh-cn` | IDEA shortcuts, undo/redo on disk, and split-group editing after output panel |
| `just studio-desktop-check --closing zh-cn` | Close veto and conflict preservation when external edits keep file size and mtime |
| `just studio-desktop-check --save-as zh-cn` | Save a copy via native file dialog and verify both files |
| `just studio-desktop-check --walkthroughs zh-cn` | Walkthrough step switching, localized buttons, and completion labels |
| `just studio-desktop-check --notifications zh-cn` | Notification center lifecycle, settings errors, and confirmation dialogs |
| `just studio-desktop-check --recommendations zh-cn` | Workspace extension recommendations using public Open VSX metadata |
| `just studio-desktop-check --startup zh-cn` | Window restoration with and without a folder argument |
| `just studio-desktop-check --find zh-cn` | Localized in-editor Find & Replace, match counter, Replace All, and saved bytes |
| `just studio-desktop-check --klang zh-cn` | Built-in K language mode indicator, Enter auto-indent, undo/redo, and saved bytes |
| `just studio-desktop-check --scm zh-cn` | Localized Source Control tree, `vscode.git` activation, and modified file row |
| `just studio-desktop-check --diff zh-cn` | Side-by-side and inline diff toggle, change navigation, and isolated save |
| `just studio-desktop-check --editor-ops zh-cn` | Multi-cursor editing, atomic undo/redo, code folding/unfolding, and saved bytes |
| `just studio-desktop-check --debug zh-cn` | Localized Debug view, breakpoint toggle, Breakpoints tree, and clear all breakpoints |
| `just studio-formal-check` | 26 Z3 SMT proofs covering editor, startup, save, localization, diff, and installer invariants |
| `just studio-candidate` | Local macOS package, CycloneDX inventory, checksums, and smoke tests |

Desktop tests run in strict background mode (`KSTUDIO_BACKGROUND_DESKTOP_CHECK=1`) via `agent-desktop` without stealing focus or moving the cursor, storing evidence under `native/target/studio-evidence/desktop/`. See [docs/packaging.md](docs/packaging.md#local-candidate-verification).

## Privacy

- **Zero Telemetry** — KStudio collects no analytics, crash dumps, or usage metrics and strips Microsoft telemetry and cloud services at build time.
- **Network Requests** — Network access occurs only when you explicitly install extensions from Open VSX, check for updates against `github.com/kense-labs/kstudio/releases` (configurable via `update.mode`), or run tools/extensions in a trusted workspace.
- **Local First** — All settings, caches, and workspace state stay on your machine under `~/.kstudio` and `~/.kstudio-shared`.

## Coverage

The following generated figures track the inherited workbench port. They measure implementation progress separately from K/KCL language features, the native installer, and end-to-end tests.

<!-- coverage:start -->
**546 of 626 items done (87%).** 439 of the 441 parts of VS Code 1.150.0 the port covers match upstream 1:1. The other 2 work, with open gaps listed below. 78 work items are still open: 66 for the VS Code 1.150.0 uplift, 12 for Windows. 157 more parts are left out on purpose. A part is one upstream folder: a feature, a service or a built-in extension; a work item is one row of a milestone's work (Linux, Windows, the uplift). Both are counted from the port's ledger, [port/ledger.md](port/ledger.md) and [port/ledger/](port/ledger).

```mermaid
%%{init: {"theme": "base", "themeVariables": {"pie1": "#2da44e", "pie2": "#d4a72c", "pie3": "#cf222e", "pie4": "#8c959f", "pieStrokeColor": "#ffffff", "pieOuterStrokeColor": "#ffffff", "pieSectionTextColor": "#ffffff", "pieLegendTextColor": "#8c959f", "pieTitleTextColor": "#8c959f"}}}%%
pie showData
    "Matches VS Code 1:1" : 439
    "Works, with open gaps" : 2
    "Work items still open" : 78
    "Left out on purpose" : 157
```

<details><summary>By area</summary>

| What | Matches 1:1 | With gaps | Left out | Done |
|---|---:|---:|---:|---|
| Platform services: files, configuration, keybindings, windows, updates | 69 | 0 | 43 | `████████████████████` 100% |
| Workbench features: debug, Git, terminal, search, settings, extensions view | 72 | 1 | 34 | `███████████████████░` 98% |
| Workbench services: editors, views, layout, themes, storage | 66 | 0 | 31 | `████████████████████` 100% |
| Built-in extensions: languages, themes, Git, Markdown, npm | 89 | 1 | 6 | `███████████████████░` 98% |
| Extension API: the calls extensions make into the editor | 59 | 0 | 31 | `████████████████████` 100% |
| Editor features: find, folding, suggest, hover, multi-cursor | 57 | 0 | 3 | `████████████████████` 100% |
| Window parts: title bar, activity bar, side bar, panel, status bar | 12 | 0 | 2 | `████████████████████` 100% |
| Extension host: runs unmodified VS Code extensions | 7 | 0 | 0 | `████████████████████` 100% |
| Base library | 0 | 0 | 5 | all left out |
| Whole-app checks: look, memory, no telemetry, Open VSX gallery | 5 | 0 | 0 | `████████████████████` 100% |
| Text editor core: model, view, cursor | 2 | 0 | 2 | `████████████████████` 100% |
| Port-only features: settings import from VS Code | 1 | 0 | 0 | `████████████████████` 100% |
| **All** | **439** | **2** | **157** | `███████████████████░` 99% |

"Matches 1:1" means upstream's tests or a named check against VS Code pass. Parts that work with open gaps, by gap count:

`extension/pdf-preview` 1, `workbench/contrib/namedLayouts` 1.

| Milestone work | Done | Open | Progress |
|---|---:|---:|---|
| M29 uplift | 0 | 66 | `░░░░░░░░░░░░░░░░░░░░` 0% |
| M24 Windows | 24 | 12 | `█████████████░░░░░░░` 66% |
| M23 Linux | 29 | 0 | `████████████████████` 100% |
| M21 uplift | 54 | 0 | `████████████████████` 100% |

</details>
<!-- coverage:end -->

## Translation

<details>
<summary>Language pack versions and measured UI coverage</summary>

<!-- translation:start -->
**1549 of 3270 UI strings of the port go through the display language (47%).** The port takes its translations from the language packs of the 13 languages VS Code 1.150.0 ships, the latest on Open VSX. The rest of the UI shows English in every language. A UI string is a string the port shows that equals one of upstream's `localize` messages.

| Language | Pack | Translated |
|---|---|---|
| 中文(繁體) (zh-tw) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| 中文(简体) (zh-cn) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| 日本語 (ja) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| 한국어 (ko) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| Deutsch (de) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| français (fr) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| español (es) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| русский (ru) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| italiano (it) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| português (Brasil) (pt-br) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| Türkçe (tr) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| čeština (cs) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
| polski (pl) | 1.148.0 | `█████████░░░░░░░░░░░` 46% |
<!-- translation:end -->

</details>

## License

KStudio is licensed under the **[MIT License](LICENSE.txt)**.

Third-party notices and upstream attributions (including VS Code, RSCode, and bundled extensions) are preserved in [NOTICE.txt](NOTICE.txt). KStudio is an independent project by Kense Labs and is not affiliated with Microsoft. Visual Studio Code is a trademark of Microsoft Corporation.
