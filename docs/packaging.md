# Packaging, signing and the update feed

How a build becomes the app a user downloads, and how an installed app replaces itself with a newer one. This file goes one level under [ARCHITECTURE.md](../ARCHITECTURE.md), section "Build, packaging, release". The code is `port/tools/package-app`, `port/tools/package-linux`, `port/tools/app-files.ts` and `app/src/update.rs` with `app/src/update/install.rs`. Upstream is `build/gulpfile.vscode.ts` for the package and `src/vs/platform/update` for the service; the part Electron leaves to Squirrel.Mac is ported too. The feed format, the version rules and the publish steps are in `port/notes.md`, section "Milestone 19: product shell, privacy, accessibility, release", entries "Update feed", "Update service", "Packaging" and "Signing": this file does not repeat them.

## What lives where

| File | Job |
|---|---|
| `port/tools/app-files.ts` | The app folder, the same on every OS: `buildProduct`, `copyAppFiles`, `rebuildNativeModule`, `displayVersion`, `writeFeedEntries`. |
| `port/tools/shipped-files.ts` | Which built-in extensions and packages ship. `port/tools/telemetry-source-check` reads the same list, so the check covers what ships. |
| `port/tools/package-app` | macOS: the bundle around the app folder, Info.plist, the icon, signing, notarization, the update zip, the feed entries. |
| `port/tools/package-linux` | Linux: the archive folder, the `.tar.gz`, the AppImage (`port/tools/linux/appimage`), the feed entries. |
| `app/src/update.rs` | The update service: states, schedule, the feed check, the download. |
| `app/src/update/install.rs` | What Squirrel.Mac does upstream: the writable check, verification, the helper that swaps the bundle. |
| `app/src/update/unattended_restart.rs` | The scheduler that restarts to apply an update while the screen is locked (`unattendedRestartScheduler.ts`). |
| `app/src/workbench/update.rs`, `app/src/workbench/update_title_bar.rs`, `app/src/workbench/release_notes.rs` | The commands, menu items, title bar entry and release notes over the service. |

## What a package contains

The built-in K extension in `port/extensions/klang` is the contents of the `extension/` directory in Kense Labs’ [K Language VSIX](https://github.com/kense-labs/klang/tree/main/vscode) 0.4.0. To update it, replace the directory with the corresponding contents of the newly built VSIX, including the bundled JavaScript, grammar, snippets, icons and license. Development uses `app/src/main.rs::scan_system_extensions` and packaging uses `port/tools/shipped-files.ts::portBuiltins`. The K compiler is installed separately.

A package is two layers. The inner one is the app folder, which `port/tools/app-files.ts::copyAppFiles` fills the same way for every OS. The outer one is per OS.

| Part | Comes from |
|---|---|
| The `kstudio` binary | `cargo gc build --release -p app`, from `native/target/release` or the target triple's folder for another arch. |
| `bun` beside the binary | The host's own bun, or for another arch the pinned release that `port/tools/package-app` downloads and checks against a SHA-256 in the script. |
| `product.json` | `port/tools/app-files.ts::buildProduct`: upstream's `product.json`, then `port/product.json`, then `version`, `quality`, `commit` and `date`. |
| `out-exthost/bootstrap-exthost.js` | `port/tools/build-exthost`. |
| `extensions/` | The built extensions folder that `VSCODE_GPUI_EXTENSIONS` names, filtered by `port/tools/shipped-files.ts::shippedBuiltins`, with `port/patches/extensions-*.patch` applied to the copy. |
| `node_modules/` | The pnpm entries the host bundle and the shipped extension code load, copied whole with their relative links; each built-in, and each of its direct subfolders with a package.json of its own (`port/tools/shipped-files.ts::packageDirs`, the language servers' `server/`), links the ones its code loads from its own `node_modules`. |
| Media under `src/vs/` | The upstream files the workbench reads at run time, listed in `copyAppFiles`. |
| `ThirdPartyNotices.txt`, `LICENSE.txt`, `LICENSE-APACHE.txt`, `NOTICE.txt` | Upstream's notices plus the licenses of what the port adds. |
| `bin/code` (macOS), `bin/<applicationName>` (Linux) | Upstream's `code.sh` with the port's names. |
| Info.plist, icons | The compiled checkout's build/lib/electron.ts document types, upstream's `resources/darwin` for their icons, `port/AppIcon.icon` compiled by `actool` for the app's. |

The binary finds the app folder by its position: `app/src/product.rs::BUNDLED_APP` is the path from the bundle, and `app/src/product.rs::is_bundled` tells a package from a checkout run. `exthost/src/lib.rs::Runtime` takes the `bun` beside the executable before one on `PATH`.

**Invariant:** a new file the app reads at run time is added to `copyAppFiles`. A checkout run reads it from `upstream/`, so every test passes and only the packaged app fails. `port/tools/app-smoke` starts the package from outside the checkout to catch this.

**Invariant:** every native binary in a package has the package's arch. `port/tools/package-app` rebuilds a `.node` of another arch with `node-gyp` and then fails on any Mach-O that `lipo -archs` reports as another arch; `port/tools/package-linux` does the same for ELF files. There are no universal builds.

**Trap:** `port/tools/package-app` fails when `out-exthost` is older than `port/tools/build-exthost`, `port/product.json` or a `port/patches/src-*.patch`. It compares with the port's inputs only, so after a change in `upstream/` run `port/tools/build-exthost` yourself.

## Signing and notarization

All of it is in `port/tools/package-app`, in this order. The order is the contract: each step seals what the earlier ones wrote.

1. Sign every Mach-O in the app folder (native modules, ripgrep), with the hardened runtime and no entitlements.
2. Sign `bun` with the entitlements `allow-jit`, `allow-unsigned-executable-memory` and `disable-library-validation`: JavaScriptCore needs the first two, and bun loads native modules signed by others.
3. Sign the bundle, with the same entitlements.
4. With `NOTARIZE=1`: zip, `notarytool submit --wait`, `stapler staple`.
5. Verify the app with `codesign --verify --deep --strict`. Distribution builds also require a valid stapled ticket, active Gatekeeper assessments and a passing `spctl` assessment.
6. Create the ZIP without resource forks or extended attributes, extract it to a new directory and repeat the signature checks against the extracted payload. Reject missing session executables, missing built-ins and external symlinks. Generate the component inventory and SHA-256 checksums. Only then create distribution feed entries.

What it needs, by name. No private key and no password is in the repository; `port/notes.md`, "Signing", names the identity and its Team ID:

| Name | What it is |
|---|---|
| `IDENTITY` | Environment variable: the name of a Developer ID Application identity. Its private key is in the login keychain of the build machine. Local candidates require ad-hoc signing. |
| `NOTARY_PROFILE` | The name of a `notarytool` keychain profile on the build machine, stored once with `xcrun notarytool store-credentials`. It holds the Apple ID, the team and an app-specific password. |
| `FOREIGN_IDENTITY` | Environment variable of `port/tools/update-check` only: a second signing identity, for the update that must be refused. |

No workflow in `.github/workflows` signs, notarizes or publishes, and none reads a repository secret: they use only the run's own `github.token`.

**Trap:** the login keychain stays locked in an ssh session, so codesign with a Developer ID fails there with `errSecInternalComponent`. `inGuiSession` in `port/tools/package-app` writes the commands to a `.command` file that Terminal opens in the GUI session and waits for its exit code. A build machine with no user logged in at the screen cannot sign with a Developer ID.

**Trap:** an ad-hoc signed app can be packaged and started, but it can never update: `app/src/update/install.rs::verify_signature` refuses when the installed bundle has no Team ID. A test of the update path needs a Developer ID.

## Update check and apply

There is one `app/src/update.rs::UpdateService` per app, created with the first window by `app/src/update.rs::service`; upstream's lives in the main process. Windows subscribe to its `State` events. The decisions are upstream's (`abstractUpdateService.ts`, `updateService.darwin.ts`); the release channel is a port addition.

The service is `Disabled` unless the app runs from a package and its `product.json` has `updateUrl`, `commit` and `date`. Only the packaging scripts write `commit` and `date`, so a checkout run never checks.

What must pass before the installed app is replaced, in order:

1. The bundle and its parent folder are writable and the app is not translocated (`app/src/update/install.rs::check_writable`), before the feed is read.
2. The feed entry is newer than the running build and has a SHA-256 hash, and its URL is https, or http on a loopback host (`app/src/update.rs::parse_feed`).
3. The downloaded zip has that hash, and holds exactly one `.app` (`app/src/update/install.rs::verify_download`).
4. The bundle's signature is valid and satisfies the installed bundle's designated requirement, with the same identifier and Team ID (`verify_signature`).
5. After the app quit, the helper checks 4 again on the staged bundle, then swaps (`app/src/update/install.rs::apply_update`).

**Invariant:** trust comes from the installed app's own signature, not from the feed. The feed and the hash in it are served from the same place as the zip, so the hash proves only that the download is whole. Step 4 is what stops a foreign build, and it must stay a check against the installed bundle.

**Invariant:** the helper verifies again because the staged bundle waits in a cache folder the user can write, for as long as the app keeps running. Do not pass the result of step 4 to the helper instead.

**Recovery.** On macOS, `app/src/update/install.rs::replace` reserves each destination with an exclusive rename. A previous recovery copy blocks the update and stays in place. Across volumes, the helper verifies the copied bundle before moving the original. If publishing fails, it tries to restore the original. If the replacement process cannot spawn, `restart_after_swap` restores and restarts the original. A failed rollback retains the original at the backup path. A crash after a successful spawn is outside this check.

The helper is the app's own executable: `app/src/main.rs` hands `app/src/update/install.rs::APPLY_UPDATE` to `apply_update` before it starts anything else. `spawn_helper` puts it in its own process group so it outlives the app. It starts on app quit, from `Ready` (a plain Quit, no relaunch) and from `Restarting` (Restart to Update). Its log is `ShipIt_stderr.log` in `app/src/update/install.rs::shipit_dir`.

**Trap:** the staging folder is removed at startup and when a check or a download fails. A `Ready` update that was not installed on quit is downloaded again.

**Trap:** the feed's platform is `exthost/src/gallery.rs::CURRENT_TARGET_PLATFORM`, fixed at compile time: an x64 build under Rosetta stays on the x64 feed. Linux and Windows have no apply path. A found update waits in `AvailableForDownload`, and Download opens `downloadUrl` or the archive's link in the browser (`updateService.linux.ts`). `spawn_helper` on Windows only fails. No feed names the AppImage.

## What a release needs

The macOS release workflow builds Apple Silicon and Intel packages on separate Apple Silicon runners. The Intel job needs Rosetta for the packaged smoke test and builds both Rust binaries with `--target x86_64-apple-darwin`. Set `ARCH=x64` for both `port/tools/package-app` and `port/tools/package-installer` when reproducing that job. The publish job waits for both architectures and verifies both checksum lists before uploading the assets and rolling feeds.

For a manual release, `port/notes.md` has the steps ("Update feed", "Publishing a release"). What must be true:

- Set `studioVersion` in `port/product.json` to the KCode workspace version and increment `release` for each release. Run `port/tools/build-exthost` afterwards. The Git tag, archive names and app version use `studioVersion`. Existing clients compare the upstream `productVersion`, revision and timestamp, so keep the upstream version in the feed.
- One run of `port/tools/package-app` per arch, with `IDENTITY`, `NOTARY_PROFILE` and `NOTARIZE=1`, on a machine with a GUI session. `PRERELEASE=1` makes an Insiders build; `TAG` must be the tag the files are uploaded to, because the feed entry's URL names it.
- A stable release writes both feed entries, a pre-release only the pre-release one (`port/tools/app-files.ts::writeFeedEntries`). Both channels read fixed URLs, so an entry uploaded to the wrong release is an update nobody sees.
- `.github/workflows/linux.yml` builds the Linux package as an artifact; it does not upload to a release. Publishing a release starts `.github/workflows/update-flake.yml` and `.github/workflows/update-issue-release-options.yml`, which commit to the default branch.

## Run the macOS release locally

Use an Apple Silicon Mac with the development checkout prepared by `just dev --version`, Xcode with Metal, Rosetta, kact, jq, GitHub CLI, and the pinned Bun and Zig tools. The following commands run directly on that Mac. The workflow is outside GitHub's workflow directory. The hosted release workflow is a manual fallback. Tags on commits with this configuration do not start a second build.

```sh
mac_release=(kact workflow_dispatch -W port/tools/kact-macos.yml -P self-hosted=-self-hosted)
"${mac_release[@]}" --env KSTUDIO_TASK=sync
# Review and commit any version change before signing.
"${mac_release[@]}" --env KSTUDIO_TASK=candidate
"${mac_release[@]}" --env KSTUDIO_TASK=signed --env NOTARY_PROFILE="$NOTARY_PROFILE"
"${mac_release[@]}" --env KSTUDIO_TASK=verify
"${mac_release[@]}" --env KSTUDIO_TASK=publish --env KSTUDIO_PUBLISH_TAG="v$(jq -r .studioVersion port/product.json)"
```

The optional sync job reads the sibling KCode workspace version from `../kcode/Cargo.toml` (override with `--env KCODE_MANIFEST=...`). A higher version updates `studioVersion` and advances the legacy update counter once. The job refuses downgrades and leaves the upstream extension API version unchanged.

The default candidate job builds both architectures with ad hoc signatures and no update URL. Each run writes to its own directory in `native/target/macos-<version>`. Signing needs a clean checkout, an accessible Developer ID Application certificate and an Apple notarytool keychain profile. Only pass the profile name to kact. Keep passwords and private keys outside the workflow. The signed job stages files under `signed/`. Verification checks both update feeds, signatures, notarization, the installers' embedded archives and the packaged apps. Publishing requires a matching explicit tag and a GitHub CLI login with release access. The rolling pre-release feed must already exist.

## Local candidate verification

On macOS run `just studio-candidate` in a GUI session. It checks the extracted app in a temporary profile and runs language and startup integration tests. Find the ZIP under native/target. This command does not publish.


`port/tools/release-evidence.ts` `distributionMode` separates local candidates, loopback update fixtures and distribution builds. A local package carries no update URL. A distribution build requires a clean checkout and the product feed, and refuses overrides. The loopback fixture is reserved for `port/tools/update-check`.

The ZIP's .cdx.json lists packaged manifests, executable hashes and the editor Cargo lock inventory, including dependencies that may only run at build time or on other platforms. It cannot identify every dependency compiled into a binary. Verify the ZIP and inventory together with `shasum -a 256 -c KStudio-local.zip.sha256`. Checksums detect accidental changes. Distribution still requires signing and notarization.

## Check a change

- `port/tools/cargo-test -p app update::` runs the feed, state and install tests; `a_failed_move_in_puts_the_installed_app_back` is the one for the swap.
- `port/tools/studio --lane 'port/tools/app-smoke'` starts that package from outside the checkout.
- `port/tools/update-check` is the end to end check: it packages an old build, a new one, a pre-release and a foreign-signed one, serves them with `port/tools/update-feed`, and runs each update and each refusal. Its header has the two commands; it needs `IDENTITY` and `FOREIGN_IDENTITY`.
- `port/tools/check-licenses` after a new crate, `port/tools/telemetry-source-check` after a change to what ships.

## Package a release tag in local QEMU guests

Use `port/tools/kact-qemu.yml` from the checkout on the Mac. The workflow accepts one target per invocation. The SSH alias must resolve to 127.0.0.1 through the QEMU port forward, with key authentication and the guest host key already verified. Keep VM images, connection settings and credentials outside the repository.

Prepare each guest with a clean checkout at `~/kstudio` on the same release commit as the local tag. Include the VS Code 1.150.0 checkout in `upstream` with its dependencies and compiled extensions. Use the Rust version in `native/rust-toolchain.toml`, cargo-gc, Zig 0.17.1, Node 24 and Bun 1.4.5 for the guest architecture.

- For Linux, install the libraries and tools in `port/tools/linux/Dockerfile`, plus the development headers for Kerberos and xkbfile. The guest script includes `~/tools/bin` and `~/.cargo/bin` on PATH.
- For Windows, use Git Bash, MSVC Build Tools with the Windows SDK, 7-Zip, jq and Inno Setup 6. Use a disposable build account without KStudio installed. The job tests the installer and uninstaller in that account. The Windows path still needs validation on both architectures.

```bash
kact workflow_dispatch -W port/tools/kact-qemu.yml -P self-hosted=-self-hosted \
  --env KSTUDIO_TARGET=linux-arm64 --env KSTUDIO_GUEST="$GUEST_ALIAS"
```

The targets are `linux-arm64`, `linux-x64`, `win32-arm64` and `win32-x64`. To accelerate Linux x64, also pass `--env KSTUDIO_CROSS_GUEST="$ARM_GUEST_ALIAS"`. That ARM64 Linux guest needs the Rust x86_64-unknown-linux-gnu target, Clang, LLD and an x64 sysroot at `~/sysroot` with the target guest's headers, libraries and pkg-config files. The x64 guest builds the native Node modules, packages the result and runs the smoke tests.

A successful job prints the directory under `native/target/qemu-<version>` containing the archives, installer, checksums and update manifests. The job does not publish files.

### Stage Windows archives in Linux and finish in Windows

For a local QEMU build with slow Windows CPU emulation, set `--env KSTUDIO_WIN_STAGE=1` on the kact invocation with a Windows target and the ARM64 Linux guest alias. This job stops at the ZIP, manifests and checksums. The following steps use the Windows SDK and an interactive Windows VM for each target.

1. Prepare the Linux guest with cargo-xwin, both MSVC Rust targets, LLVM 20, 7-Zip and the matching SDK and CRT in the cargo-xwin cache. Use Node 24.24.0 headers in the node-gyp cache, node-gyp in `~/gyp` and the matching official Node import library and Bun 1.4.5 executable in each of `~/tools/win-x64` and `~/tools/win-arm64`. Verify the downloads against the upstream checksums. Run `port/tools/windows/build-addons` in that guest.
2. In a Windows SDK command prompt, run `port/tools/windows/compile-shaders.cmd` in the directory containing the GPUI build's generated `shader.hlsl`. Copy the source and all generated headers to `~/tools/fxc` in Linux. Install `port/tools/windows/fxc-cache` as `~/tools/fxc-cache`. It rejects stale shader input and unexpected compiler options.
3. After kact verifies the staged archive, use the Mac with mtools, zip and Python 3 to prepare a fresh disk. Set `ARCH` to `x64` or `arm64`, `STAGE` to the verified directory, `DISK` to an absolute path outside this checkout and `MINGIT` to a verified target MinGit ZIP.

```bash
port/tools/windows/qemu-media prepare "$ARCH" "$DISK" "$STAGE" "$MINGIT"
```

4. Attach the raw disk as USB storage to the matching Windows VM. Install Inno Setup 6 for all users. In a clean interactive account, run `powershell -NoProfile -ExecutionPolicy Bypass -File D:\pkg.ps1` using the KBUILD drive letter. The script checks the archive, builds the unsigned user installer, installs it, checks version and architecture, runs the Git, Emmet and save tests, and uninstalls. Inspect `build.log` on failure.
5. After `KSTUDIO_PASS`, safely eject and detach the disk. Run `port/tools/windows/qemu-media collect "$ARCH" "$DISK" "$STAGE"` to verify the installer against the guest digest and regenerate checksums. Publish archives and installers before the update manifests. Windows and Linux open a download link for updates.
