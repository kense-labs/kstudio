# KStudio

Pure-K code editor for macOS, Linux, and Windows, implemented with KUI and KGPUI. The shared editor and rendering path stays in K, while each host uses its native SDL GPU backend and distribution format.

For macOS 0.3.34 see [release verification](build/release/v0.3.34/acceptance.md). The K v0.9.3 uncached builtin proof covers 8,474 obligations, with zero unknown or failed results. The release also runs 36-screen headless GPU smoke. `make -j1 rust-visual-gate` checks the [1,735 approved titlebar pixels](parity/product_differences.md) and requires zero other differences in both captures. The older cross-platform matrix is historical. Windows and Linux remain on 0.3.32.

## macOS stable distribution

Run `kact workflow_dispatch -W packaging/release/kact.yml -j macos -P self-hosted=-self-hosted -b` on Apple Silicon with Rosetta, K v0.9.3, CMake, Xcode and GitHub CLI. This generates a universal candidate for macOS 13 and later. The local packaging signature is for testing. Use the notarized DMG for distribution.

The release branch installs `packaging/release/stable.yml` as `.github/workflows/macos-stable.yml`. The staging job checks the reviewed candidate hash, signs and notarizes the bundle and disk image, then adds assets to a draft. Run `bash packaging/release/check.sh` with both original 0.3.32 ZIPs in `build/release/previous` before recording the approved digests. The publication job checks every draft file against the approval manifest and removes the unsigned staging archive before promotion. The macOS ZIP feeds retain the 1.150.0 comparison base with release 4. The studio version is 0.3.34. The K updater consumes the architecture-specific tar archives and SHA256SUMS.

The 0.3.33 updater can fail while fetching SHA256SUMS. Install the 0.3.34 DMG manually to replace that version. The patch omits query parameters and fragments from diagnostics and rejects overlong paths before writing to the fixed-size capture buffer. With the 0.3.34 test binary, run `scripts/run_isolated.py ./build/update_e2e --previous-release` while 0.3.33 is latest, and `scripts/run_isolated.py ./build/update_e2e --published` after promotion.

## Workbench regression tests

Run `make -j1 PYTHON=/usr/bin/python3 bombadil-workbench` with Bombadil 0.9.0 installed. The external driver steps through seven scripted KUI scenarios with disposable preferences. The workspace search test compares the drawn hint at both caret phases. These events run inside KUI. Native window tests and GPU screenshots run separately.

On macOS, build the current app and `build/update_e2e`, then run `/usr/bin/python3 -B scripts/run_isolated.py ./build/update_e2e --previous-app /path/to/old/KStudio.app`. Use a 0.1.0 preview as input and a Developer ID signed build as the candidate. The current updater works on a temporary copy against a local release server, checks that a corrupt digest leaves the old binary intact, installs the signed release and runs its smoke test. This does not publish an update or change older clients' polling behavior.

## Features

- **Cross-platform desktop window**: Shared SDL window, input and hit-test behavior on macOS, Linux and Windows. macOS adds its native traffic-light chrome when available.
- **Appearance and layout**. The Activity Bar always includes a theme button. New profiles follow the system appearance. Click the button to pin the opposite appearance or choose **Color Theme → System** from the gear menu to resume automatic switching. The gear menu also offers layout density, interface zoom, language, profiles and file icons.
- **Stable updates**. KStudio checks for compatible releases when the saved update setting allows it. Set `KSTUDIO_DISABLE_AUTO_UPDATE=1` to disable checks and installation for a session. The macOS installer checks SHA-256, the application identifier and Developer ID team before replacing a bundle.
- **Optical CJK/Latin Aligned Typography**: Exact optical midpoint calibration between Latin (`H`) and CJK (`中`) glyphs.
- **IDE workbench**. Edit files across tabs and run local K checks and proofs from the Problems and Output panel.

## Preferences and shortcuts

See the [settings reference](docs/preferences.md) for defaults, scope, JSON values and runtime requirements.

The gear menu opens choices beside the selected row. Press Escape once to dismiss the choices and again to close the menu. **Advanced Settings** contains the searchable settings editor, JSON editor shortcut, keyboard shortcuts and the user and workspace scopes. **Workbench** includes sidebar position and status bar visibility. **Text Editor** includes the auto save delay.

Interface zoom scales the whole window from 80% to 150% in ten percentage point steps. Press Cmd on macOS or Ctrl on Windows and Linux with +, − or 0 to enlarge, shrink or reset the interface. In the VS Code preset, Ctrl+− remains available for navigation. The editor font size is independent of zoom.

New profiles use the IntelliJ IDEA preset. Select **Advanced Settings → Keyboard Shortcuts** to switch between IntelliJ IDEA and VS Code. Custom shortcuts take priority over either preset. The following IDEA actions use KStudio’s existing editor and workspace tools.

| Action | macOS | Windows and Linux |
| --- | --- | --- |
| Quick Open | ⇧⌘O or double Shift | Ctrl+Shift+N or double Shift |
| Command Palette | ⇧⌘A | Ctrl+Shift+A |
| Go to Definition | ⌘B | Ctrl+B |
| Find / Replace | ⌘F / ⌘R | Ctrl+F / Ctrl+R |
| Go to Line | ⌘L | Ctrl+G |
| Duplicate / Delete Line | ⌘D / ⌘⌫ | Ctrl+D / Ctrl+Y |
| Move Line Up / Down | ⌥⇧↑ / ⌥⇧↓ | Alt+Shift+Up / Alt+Shift+Down |
| Format Document | ⌥⌘L | Ctrl+Alt+L |
| Project / Terminal | ⌘1 / ⌥F12 | Alt+1 / Alt+F12 |
| Settings | ⌘, | Ctrl+Alt+S |

The profile stores `workbench.colorTheme` (system, light, dark), `window.zoomPercent` (80–150) and `workbench.keymap` (idea, vscode) in `desktop.json`. Legacy profiles with `dark` set to true keep dark mode. Legacy light defaults follow the system.

## File icons

The default [Material Icon Theme](assets/material-icons/SOURCES.md) is bundled with the app. Explorer rows, tabs and breadcrumbs use the same artwork. Folder icons reflect expansion, and files can match names such as `Dockerfile` or compound extensions such as `.d.ts`. Unrecognized folders use the blue-grey Material folder.

Choose a file icon theme directly from the gear menu. To preview installed themes, search for `workbench.action.selectIconTheme` or `workbench.iconTheme` in the command palette. Use ↑ and ↓ to preview a theme after 200 ms. Enter applies the choice and Esc restores the saved theme. Select None to hide file and folder icons.

A background worker parses installed themes and decodes requested artwork. While a load is pending, the IDE shows Material and refreshes the visible icons when ready. References to the same normalized path share a cache entry. Changing the selection, disabling the extension or revoking workspace trust invalidates outstanding results.

User and workspace settings accept `"material-icon-theme"`, `null` or an ID from `contributes.iconThemes`. The workspace setting takes precedence. Themes from project extensions require workspace trust.

KStudio reads local SVG and PNG files from enabled extensions. It supports simple class styles, local shapes and symbols, repeating and reflected gradients, masks, transformed strokes and selected blur, shadow and blend effects. Short ASCII labels use the two bundled Latin fonts. The renderer rejects script and link elements, including empty ones. Unsupported or transparent artwork falls back to Material for that entry. A missing provider keeps its saved ID so re-enabling the extension can restore it. In the pinned VSCode Icons 13.0.0 test, 1,656 of 1,664 SVG files render visible pixels. The eight remaining files contain script or link elements. See [file icon compatibility and tests](parity/implementation.md#file_icon_theme).

[Font icon themes](parity/implementation.md#icon_font) can supply local TrueType or WOFF1 fonts. KStudio loads the font on the icon worker and draws glyphs on demand. It honors `fontId`, `fontSize`, `fontColor` and the label foreground. Colors supplied by the theme stay fixed. Uncolored glyphs follow each label independently, including active tabs, inactive tabs and Git decorations. A theme can mix glyphs with SVG or PNG artwork. The app reads `%name%` labels from the extension's default `package.nls.json`. Unsupported glyphs fall back individually. WOFF2, CFF outlines and product icon themes remain unsupported.

The editor and file icons share [language associations](parity/implementation.md#file_associations). KStudio reads `files.associations` from the profile’s `desktop.json` and project settings. For example, add `"files.associations": {"**/templates/*.inc": "html"}` to `.kstudio/settings.json` in your project. Save the file in KStudio or reload extensions after editing it elsewhere. A project value of `null` masks the same key in lower layers.

Enabled extensions can contribute `extensions`, `filenames`, `filenamePatterns` and `firstLine` under `contributes.languages`. Project extensions require workspace trust. A theme's exact filename or suffix artwork takes precedence over `languageIds`. Manual language mode changes stay scoped to the current document and rebind its editor, JS host and supported language service. Files without a path association use the first line, including shebang, XML, SVG, shell modeline, cloud-config and Raku hints. The detector reads at most 1000 Unicode scalars and 4000 bytes, rejects malformed input and never executes the interpreter. Built-in detection remains available for file types without a dedicated lexer, including Swift, PHP, C#, Ruby and JSON Lines.

## Preview data and migration

An explicit `KSTUDIO_DATA_DIR` takes priority. When macOS launches the app from `/` (normally via Finder), the default profile is `~/Library/Application Support/KStudio`. Other launches use `./kstudio` relative to the working directory. Start the CLI from a directory you control. Opening a project keeps this profile in place. Project files under `.kstudio/` retain their existing meaning. Review the [implementation and verification notes](parity/implementation.md) and [Rust migration inventory](parity/README.md) before switching.

To import an existing Rust KStudio profile, run `./build/kstudio --migrate-rust-profile /path/to/rust-profile`. The command creates `./kstudio` when needed, imports only `desktop.json` and `keybindings.json`, never overwrites an existing target file, and writes `./kstudio/migration-report.json`. Workspace state, extension state and installed extensions are intentionally rebuilt by KStudio. Keep the original Rust profile for rollback until the report has been reviewed. There is no separate `.kstudio-k` personal profile.

The shared KUI and KGPUI layer routes native behavior through `src/infrastructure/platform_adapter.k`. `make platform-audit` records the host, compiler, expected GPU backend, required tools and package target without claiming evidence for an OS that was not run. Clipboard, IME and drag-and-drop stay in the shared editor path. macOS, Linux and Windows packaging is selected by `packaging/package.py`.

Virtual machines are not required for ordinary KStudio development or host builds. They are only an optional way to collect real window, input, GPU and packaging evidence when a macOS, Linux or Windows host is unavailable. Kense OS VM and KAP evidence are outside the current product target.

The layout picker also stores bounded workspace presets in the profile’s `workspace_state.json`. Open **View: Customize Layout**, type `save <name>`, then press Enter to save the current sidebars, panel, density and widths. Selecting a saved preset applies it immediately and persists the choice. The registry accepts 16 presets and rejects invalid dimensions or duplicate names safely.

The extension host now supports configuration defaults, `get`, `has`, `inspect`, `update` and `onDidChangeConfiguration` events. Configuration events cross the K worker boundary through a bounded queue and are covered by the live worker transport test.

## Build, Run & Verify

```sh
k task dev   # Build the current host package and launch KStudio
make test    # Layer and parity checks, native verification, isolated tests
make test-integrity  # Icons, document, search, Git, worker and trust checks
make p0-data-integrity  # Focused save, undo, workspace-settings and replacement safety gate
make parity-report  # Write the 598-unit migration ledger report
make parity-batches  # Group outstanding units by phase and dependency
make visual-gate VISUAL_BASELINE=... VISUAL_CANDIDATE=...  # Compare PNG baselines with geometry and DeltaE00
make release-gate   # Require every applicable migration unit to be verified
make test-icon-theme VSIX=/path/to/icons.vsix  # Optional, pinned VSCode Icons 13.0.0
make test-font-theme VSIX=/path/to/seti.vsix  # Optional, Seti 1.95.3 or Seti folder 1.3.0
make desktop-e2e     # Live gallery and macOS accessibility checks
make verify          # Native K contracts plus proof-audit coverage
make app     # Build the release binary and package it for the current host
python3 -B scripts/build_host.py  # Cross-platform build entry without make
make platform-audit  # Record host prerequisites and expected GPU backend
make smoke   # Render headless GPU screenshots to build/smoke/
python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery  # Save light and dark sample windows to build/audit/ on macOS
python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --vscode-icons-vsix /path/to/icons.vsix --icon-artwork
python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --seti-vsix /path/to/seti.vsix
python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --associations  # requires Pillow
```

The repository can run the ledger audit, locked K checks, isolated tests and the macOS development-host bridge in CI. Linux and Windows jobs require native runners so their graphics, input and packaging evidence comes from the target operating system. Kense OS native graphics records are historical and remain separate from the current release-gate ledger.
