<p align="center">
  <img src="port/assets/icon.png" width="128" height="128" alt="Kense">
</p>

<h1 align="center">KStudio</h1>

<p align="center">A native code editor from Kense with built-in support for K.</p>

KStudio builds on [RSCode](https://github.com/rokartur/rscode), a Rust and GPUI implementation of the VS Code 1.150.0 workbench. It runs VS Code extensions on Bun.

## Quick start

From the repository root, run `just dev` to open KStudio or pass a file or folder.

```sh
just dev .
just dev path/to/main.k
```

The first launch prepares the toolchains, downloads VS Code sources and builds the editor. Subsequent launches reuse those files. See [Build](#build) for manual setup.

KStudio keeps user settings and extensions in `~/.kstudio` and shared storage in `~/.kstudio-shared`. Workspace settings in `.kstudio` take priority over `.rscode`, `.vsrustium` and `.vscode`.

## K language

Open a `.k` file to use the built-in [K Language extension](port/extensions/klang/readme.md). It includes syntax highlighting, K snippets and highlighting inside Markdown code fences. Type `main` and select the entry point snippet to start a program.

Install the [K compiler](https://github.com/kense-labs/klang) for language services and execution. In a trusted workspace, KStudio looks for `k` in the project and on PATH. Set `klang.compilerPath` to select a specific executable. A compiler with `k lsp` provides diagnostics, hover and go to definition. Older compilers use `k check` on saved files.

Open the Command Palette and choose **K: Check Program**, **K: Run with JIT** or **K: Build Executable**.

## Machines and sessions

Run `just dev-studio .` to build the session tools and launch the editor. The editor command is `kstudio`. The session client is `kstudio-cli`, built with its agent from the pinned [0.3.0 source](https://github.com/kense-labs/kstudio/tree/90037090f48598ac7ebf77472ad80285aa9f9bdc) in this repository’s history. Shallow checkouts fetch that commit on first use. To use an existing 0.3.x client, run `just dev .` and choose **Studio: Select KStudio Executable**.

Open **Studio** in a trusted workspace. Choose **Connect Sessions** on an existing configured machine. KStudio may install its agent and inspect Git when you connect. Choose a running session to read its screen, answer a question or attach its terminal. Closing the terminal leaves the session running. Choose **Disconnect Sessions** to stop refreshing that machine. **Studio: Show Recent Activity** lists the last 100 actions recorded in this window. Open the matching local folder to review changes and check a saved K file.

For a read-only preview, set `kstudio.demo` to `true` in user settings. The demo uses the CLI's sample machines. Studio does not manage containers.

![Studio showing sample sessions and a pending question](port/assets/studio.png)

Run `just studio-check` on macOS or Linux with a graphical session, Git and a K compiler on PATH (or set `K_BIN` to its absolute path). It creates temporary editor profiles, a local Git checkout and a disposable shell session. See the [integration plan and test coverage](port/plans/kstudio-integration.zh-CN.md).

## Development

The following tables track the inherited VS Code port. They do not measure K language support.

## Coverage

<!-- coverage:start -->
**546 of 558 items done (97%).** 439 of the 439 parts of VS Code 1.150.0 the port covers match upstream 1:1. 12 work items are still open: 12 for Windows. 155 more parts are left out on purpose. A part is one upstream folder: a feature, a service or a built-in extension; a work item is one row of a milestone's work (Linux, Windows, the uplift). Both are counted from the port's ledger, [port/ledger.md](port/ledger.md) and [port/ledger/](port/ledger).

```mermaid
%%{init: {"theme": "base", "themeVariables": {"pie1": "#2da44e", "pie2": "#d4a72c", "pie3": "#cf222e", "pie4": "#8c959f", "pieStrokeColor": "#ffffff", "pieOuterStrokeColor": "#ffffff", "pieSectionTextColor": "#ffffff", "pieLegendTextColor": "#8c959f", "pieTitleTextColor": "#8c959f"}}}%%
pie showData
    "Matches VS Code 1:1" : 439
    "Works, with open gaps" : 0
    "Work items still open" : 12
    "Left out on purpose" : 155
```

<details><summary>By area</summary>

| What | Matches 1:1 | With gaps | Left out | Done |
|---|---:|---:|---:|---|
| Platform services: files, configuration, keybindings, windows, updates | 69 | 0 | 43 | `████████████████████` 100% |
| Workbench features: debug, Git, terminal, search, settings, extensions view | 72 | 0 | 33 | `████████████████████` 100% |
| Workbench services: editors, views, layout, themes, storage | 66 | 0 | 30 | `████████████████████` 100% |
| Built-in extensions: languages, themes, Git, Markdown, npm | 89 | 0 | 6 | `████████████████████` 100% |
| Extension API: the calls extensions make into the editor | 59 | 0 | 31 | `████████████████████` 100% |
| Editor features: find, folding, suggest, hover, multi-cursor | 57 | 0 | 3 | `████████████████████` 100% |
| Window parts: title bar, activity bar, side bar, panel, status bar | 12 | 0 | 2 | `████████████████████` 100% |
| Extension host: runs unmodified VS Code extensions | 7 | 0 | 0 | `████████████████████` 100% |
| Base library | 0 | 0 | 5 | all left out |
| Whole-app checks: look, memory, no telemetry, Open VSX gallery | 5 | 0 | 0 | `████████████████████` 100% |
| Text editor core: model, view, cursor | 2 | 0 | 2 | `████████████████████` 100% |
| Port-only features: settings import from VS Code | 1 | 0 | 0 | `████████████████████` 100% |
| **All** | **439** | **0** | **155** | `████████████████████` 100% |

"Matches 1:1" means upstream's tests or a named check against VS Code pass. No part works with open gaps.

| Milestone work | Done | Open | Progress |
|---|---:|---:|---|
| M24 Windows | 24 | 12 | `█████████████░░░░░░░` 66% |
| M23 Linux | 29 | 0 | `████████████████████` 100% |
| M21 uplift | 54 | 0 | `████████████████████` 100% |

</details>
<!-- coverage:end -->

Left out on purpose: AI features, Microsoft services, telemetry, remote and tunnels, by decision ([port/notes.md](port/notes.md)), and upstream's test infrastructure and the Electron process, IPC and DOM layers the native app replaces.

## Translation

<!-- translation:start -->
**1500 of 3114 UI strings of the port go through the display language (48%).** The port takes its translations from the language packs of the 13 languages VS Code 1.150.0 ships, the latest on Open VSX. The rest of the UI shows English in every language. A UI string is a string the port shows that equals one of upstream's `localize` messages.

| Language | Pack | Translated |
|---|---|---|
| 中文(繁體) (zh-tw) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| 中文(简体) (zh-cn) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| 日本語 (ja) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| 한국어 (ko) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| Deutsch (de) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| français (fr) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| español (es) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| русский (ru) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| italiano (it) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| português (Brasil) (pt-br) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| Türkçe (tr) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| čeština (cs) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
| polski (pl) | 1.148.0 | `█████████░░░░░░░░░░░` 48% |
<!-- translation:end -->

## Build

Rust (stable) with [cargo-gc](https://cargo-gc.leostera.dev) 0.2.0, [Bun](https://bun.sh) 1.4.5, Node.js 24 and [Zig](https://ziglang.org) 0.17 (it builds the terminal's libghostty-vt):

```sh
git clone --branch 1.150.0 --depth 1 https://github.com/microsoft/vscode upstream
(cd upstream && npx -y pnpm@12.16.0 install && npx -y pnpm@12.16.0 run compile)
cargo install cargo-gc --version 0.2.0 --locked
bun port/tools/build-exthost
(cd native && cargo gc build --release -p app)
native/target/release/kstudio
```

[CI](.github/workflows/ci.yml) runs the ledger, README coverage and license checks, and `cargo test --workspace` on macOS arm64 and Linux x64 and arm64, on every push to main and pull request. Windows runs by hand in [windows.yml](.github/workflows/windows.yml) while it is paused.

`port/tools/package-app` (macOS) and `port/tools/package-linux` make the release app. How the work is tracked and checked: [CONTRIBUTING.md](CONTRIBUTING.md). Security issues: [SECURITY.md](SECURITY.md). Community rules: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## License

[Apache-2.0](LICENSE.txt): KStudio includes RSCode by Artur Rok, derived from VS Code by Microsoft, whose MIT notice [NOTICE.txt](NOTICE.txt) keeps. Third-party notices: VS Code's `ThirdPartyNotices.txt` in `upstream/`, which the packaged app ships with the licenses of the packages it adds.

<sub>Not affiliated with Microsoft. Visual Studio Code is a trademark of Microsoft.</sub>
