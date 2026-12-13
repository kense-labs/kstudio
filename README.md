# KStudio

**English** · [简体中文](README.zh-CN.md) · [Build guide](#build) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

KStudio is a native desktop code editor built by Kense. Open a K project, navigate with IntelliJ IDEA shortcuts, and use the familiar VS Code workbench for search, Git, debugging and terminal sessions.

![KStudio on macOS editing main.k with the project tree, K syntax highlighting and minimap](port/assets/editor-en.png)

*Captured on macOS with the English interface, Material file icons and Fira Code.*

## Quick start

For a development build on Apple silicon, install Xcode Command Line Tools, Git, [just](https://just.systems/), [rustup](https://rustup.rs/) and Node.js with npm and npx. Then run the following commands.

```sh
git clone https://github.com/kense-labs/kstudio.git
cd kstudio
just dev .
```

The first run downloads the pinned VS Code sources, prepares build tools and compiles the editor. Allow time for this step and keep your network connection active. Subsequent builds reuse the local cache. Run `just dev` for an empty launch or pass a file or folder such as `just dev src/main.k`.

## Your first project

- **Write K.** Open a `.k` file and type `main` to insert an entry point from the completion list. Syntax highlighting, snippets and Markdown code fences work offline.
- **Run K.** Install the [K compiler](https://github.com/kense-labs/klang) and put `k` on your PATH or set `klang.compilerPath`. In a trusted workspace, find **K: Check Program**, **K: Run with JIT** or **K: Build Executable**. See the [K extension guide](port/extensions/klang/readme.md) for language services.
- **Use other languages.** Kotlin, Zig, Elixir and EEx include syntax highlighting and bracket rules. Install toolchains, language servers and debuggers as your project requires.
- **Choose a language.** KStudio follows your system language and ships English plus 13 offline language packs. Run **Configure Display Language** and restart all windows to override it. Untranslated strings and some extension messages can appear in English.

### Keyboard shortcuts

| Action | macOS | Windows and Linux |
| --- | --- | --- |
| Quick Open | Shift twice | Shift twice |
| Find an action | ⇧⌘A | Ctrl+Shift+A |
| Open a file | ⇧⌘O | Ctrl+Shift+N |
| Rename a symbol | Shift+F6 | Shift+F6 |

Your keybindings take priority. To use the base shortcuts, disable `kense-labs.idea-keymap` in Extensions and reload. For one launch, run `just dev --disable-extension kense-labs.idea-keymap`. Symbol operations require a language provider.

### Settings and storage

New profiles use [Material Icon Theme](https://github.com/material-extensions/vscode-material-icon-theme), [Fira Code](https://github.com/tonsky/FiraCode) and the Kense purple-blue accent. Search Settings by name or by key, such as `editor.fontSize`. The terminal inherits the editor font unless you set its font separately.

User settings and extensions live in `~/.kstudio`. Shared data lives in `~/.kstudio-shared`. Workspace settings in `.kstudio` take precedence over `.rscode`, `.vsrustium` and `.vscode`.

## Development

KStudio builds on [RSCode](https://github.com/rokartur/rscode), a Rust and GPUI implementation of the VS Code workbench. Bun hosts VS Code extensions. Extension compatibility varies. The project excludes Microsoft services, telemetry, AI features and remote tunnels. Windows support is still in progress.

Read the [architecture](ARCHITECTURE.md), [build and packaging notes](docs/packaging.md) and [contribution guide](CONTRIBUTING.md). Report reproducible bugs in [Issues](https://github.com/kense-labs/kstudio/issues) and follow the [security policy](SECURITY.md) for vulnerabilities.

## Build

Rust 1.100.0 with [cargo-gc](https://cargo-gc.leostera.dev) 0.2.0, [Bun](https://bun.sh) 1.4.5, Node.js 24 and [Zig](https://ziglang.org) 0.17 (it builds the terminal's libghostty-vt):

```sh
git clone --branch 1.150.0 --depth 1 https://github.com/microsoft/vscode upstream
(cd upstream && npx -y pnpm@12.16.0 install && npx -y pnpm@12.16.0 run compile)
cargo install cargo-gc --version 0.2.0 --locked
bun port/tools/build-exthost
(cd native && cargo gc build --release -p app)
native/target/release/kstudio
```

### Verification

| Command | What it checks |
| --- | --- |
| `just studio-language-check` | Bundled language packs and file associations |
| `just studio-update-recovery-check` | Test macOS update rollback and rejection without opening windows. Set `UPDATE_CHECK_PACKAGES` to also test signed packages. |
| `just studio-perf-check` | Measure Quick Open, large-file typing, scrolling and terminal input serially in a headless release build, excluding GPU rendering |
| `just studio-desktop-check` | Check localized workbench pages, save window zoom and verify the new size after restart across all 13 bundled language packs |
| `just studio-desktop-check --search zh-cn` | Check the read-only warning, restore write access, retry a whole-word replacement after an emoji and verify both files |
| `just studio-desktop-check --terminal zh-cn` | Check both terminal profile pickers and Escape without launching a shell |
| `just studio-desktop-check --indent zh-cn` | Check Enter, undo, redo and exact saved whitespace in C++, HTML, Lua and Ruby |
| `just studio-desktop-check --editing zh-cn` | IDEA shortcuts, undo and redo on disk, and editing in two groups after using the output panel |
| `just studio-desktop-check --closing zh-cn` | Cancel a close request, then keep both versions after an external edit preserves file size and modification time |
| `just studio-desktop-check --save-as zh-cn` | Save a copy with the native file dialog and verify both files |
| `just studio-desktop-check --walkthroughs zh-cn` | Switch between the video and theme steps and check localized buttons and completion labels |
| `just studio-desktop-check --notifications zh-cn` | Alerts, opening and dismissing the notification center, clearing messages, settings errors and confirmation dialogs |
| `just studio-desktop-check --recommendations zh-cn` | Repository prompts and buttons using public Open VSX metadata |
| `just studio-desktop-check --startup zh-cn` | Window restoration with and without a folder argument |
| `just studio-desktop-check --find zh-cn` | Localized in-editor Find and Replace dialog, match counter, Replace All, Escape close and saved bytes |
| `just studio-desktop-check --klang zh-cn` | Built-in K language mode indicator, Enter auto-indent, undo, redo and saved bytes |
| `just studio-desktop-check --scm zh-cn` | Localized Source Control tree, `vscode.git` activation and modified file row in a disposable repository |
| `just studio-desktop-check --terminal-run zh-cn` | Live PTY shell execution, disk output verification, Terminal Accessible Buffer readout and clean kill |
| `just studio-desktop-check --diff zh-cn` | Side-by-side and inline diff editor toggle, change navigation and isolated save of the modified file |
| `just studio-desktop-check --editor-ops zh-cn` | Multi-cursor simultaneous edit, atomic undo/redo, code folding/unfolding navigation and saved bytes |
| `just studio-desktop-check --debug zh-cn` | Localized Debug view, breakpoint toggle, Breakpoints tree exposure and removing all breakpoints |
| `just studio-formal-check` | Selected editor, startup, save and localization properties with Z3 |
| `just studio-candidate` | Local macOS package, inventory, checksums and smoke tests |

For desktop tests, use a Mac with `agent-desktop`, Accessibility and Screen Recording permissions. The harness requires a background-capable build, scopes input to isolated windows and stops if semantic input fails. Omit the locale to exercise all bundled languages. The formal checks require Python with `z3-solver`. See [local verification](docs/packaging.md#local-candidate-verification).

Each desktop run stores screenshots under its own directory in `native/target/studio-evidence/desktop/`. Only completed runs write `passed.json` with the tested executable and frame hashes. The notification check combines accessibility labels with a pixel check for visible text strokes.

## Coverage

The following generated figures track the inherited workbench port. They measure implementation progress separately from K language features and end-to-end tests.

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

Original KStudio contributions are available under the [MIT License](LICENSE.txt). RSCode and the bundled K extension retain their [Apache-2.0 license](LICENSE-APACHE.txt). The [notices](NOTICE.txt) preserve the VS Code MIT attribution. Bundled third-party components retain their respective licenses.

KStudio is independent of Microsoft. Visual Studio Code is a Microsoft trademark.
