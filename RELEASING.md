# Releasing KStudio

A source build uses a version tag (`v1.2.3`). The **release** workflow builds the
platforms and prepares a reviewable **main-release-preparation** artifact. App
distribution uses **kense-labs/kense**, tag `kstudio-v<version>`. A tag push does
not create or publish a release. An explicitly requested draft uses
`KENSE_RELEASE_TOKEN` with access to that repository and `--latest=false`, so
kbox keeps its Latest assignment.

| File | What it is |
|---|---|
| `kstudio-<version>-macos-arm64.dmg` | The app for Apple silicon (macOS 12 or later), signed with the Developer ID and notarized |
| `kstudio-<version>-macos-x86_64.dmg` | The same for Intel Macs |
| `kstudio-<version>-linux-x86_64.tar.gz` | The app for Linux on Intel and AMD (glibc 2.35 or newer: Ubuntu 22.04, Debian 12, Fedora 36 and later), with `install.sh` |
| `kstudio-<version>-linux-aarch64.tar.gz` | The same for Linux on Arm |
| `kstudio-<version>-linux-<arch>.deb` | Debian and Ubuntu packages (x86_64 and aarch64) |
| `kstudio-<version>-linux-<arch>.rpm` | Fedora, openSUSE and RHEL 10 packages |
| `kstudio-<version>-linux-<arch>.pkg.tar.zst` | Arch packages (`pacman -U`) |
| `kstudio-<version>-linux-<arch>.AppImage` | The app for any distribution, in one file |
| `kstudio-<version>-windows-x64-setup.exe` | The Windows installer (for the user, no administrator needed) |
| `kstudio-<version>-windows-x64.zip` | The same, unpacked |
| `kstudio-<version>-windows-arm64-setup.exe` | The installer for Windows on Arm (which runs the x64 one too, emulated) |
| `kstudio-<version>-windows-arm64.zip` | The same, unpacked |
| `SHA256SUMS.txt` | Their checksums |

Each one carries the agent for every platform (`agents/`), which the app
installs on the machines it connects to. The Arm builds are made on GitHub's
Arm machines (`ubuntu-22.04-arm`, `windows-11-arm`), and each Linux and Windows
build runs its `kstudio --version` and agent there before it's kept. The Linux
packages come from `scripts/linux-packages.sh` (nfpm and appimagetool, pinned
by checksum), and each one is installed on a fresh system first: the .deb on
the runner, the .rpm in Fedora, the Arch package in Arch (x86_64), and the
AppImage run as it is.

## Making a release

```sh
git switch main && git pull
scripts/release.sh 0.2.0 --push
```

The script sets the version in `Cargo.toml` and `Cargo.lock`, commits it, tags
the commit `v0.2.0` and pushes both. Leave out `--push` to look first; then
`git push origin HEAD v0.2.0`.

You can also run it on a branch that `main` follows, like `kstudio`. Then `--push`
moves `main` up to it too, here and on GitHub. If `main` has commits the branch
doesn't, it stays where it is and the script says so.

Then:

```sh
gh run watch                                  # the build: about 30 minutes
gh run download <run-id> -n main-release-preparation  # review readiness and source identity
# Only after formal trust/readiness checks and separate publication authorization:
gh release view kstudio-v<version> --repo kense-labs/kense
gh release edit kstudio-v<version> --repo kense-labs/kense --draft=false --latest=false
scripts/homebrew.sh 0.2.0 --push              # then the Homebrew cask
scripts/aur.sh 0.2.0 --push                   # and the AUR package
```

If a job fails for a reason outside the code, like a dropped connection to
Apple's servers, run just the failed jobs again: `gh run rerun <run id> --failed`.

A Mac job cancelled after about 15 minutes with no steps means GitHub had no
Mac for it ("The job was not acquired by Runner"). Run it again, or if that keeps
happening, set the two Mac jobs in `release.yml` to `macos-15-intel`, commit that,
delete the tag here and on GitHub, and run `scripts/release.sh` again. The app stays
universal. Intel takes longer: 0.9.0's run took about 85 minutes.
The preparation record is made once every platform has built. Missing packages,
stale checksums, absent source identity or unverified macOS trust block a draft.

Published releases are public: anyone can download them from the repository's
Releases page.

## The app's update check

`src/update.rs` checks **kense-labs/kense** (the main repo), not this repo: the
DMGs and Windows installers are published there as `kstudio-v<version>`
releases. That repo also hosts kbox releases, so the check lists releases and
picks the newest `kstudio-v` tag — GitHub's `/releases/latest` would return
whichever product published most recently. Keep that prefix and the
`kstudio-<version>-<platform>-<arch>` asset names (above) when releasing, or
the in-app "update available" hint and its download link stop working.

The check is cheap: results are cached with the response's ETag for twelve
hours, and later requests send `If-None-Match` so an unchanged release returns
304, which doesn't count against the unauthenticated API's 60 requests/hour.
Failures show timestamped historical data as **unconfirmed**, never as proof
that the app is current; automatic checks retry with backoff. Manual and
scheduled checks share a request slot. Changing the setting wakes the scheduler.

### Native installation (first implementation: macOS)

Version **0.2.2 is the first installer bootstrap version** and requires manual
installation. The published 0.2.1 has no installer and cannot install 0.2.2 by
itself. Subsequent updates require a genuinely newer supported build.

About and General settings share download, cancellation, verification and
installation state. Downloads must match the exact version/architecture and
SHA256 entry. The candidate DMG and app must pass Developer ID signing with the
running app's Team, bundle ID, executable version/architecture and **spctl**
trust checks. No quarantine or Gatekeeper bypass is provided. Missing packages
and package-manager installations retain their manual/original-channel route.

Installation uses a protected journal and same-volume `RENAME_SWAP`, after
normal old-process exit. A signed copy of the old app runs only the restricted
helper entry, before Engine initialization. New GUI processes are created
suspended; their actual PID, path and birth identity are persisted before they
run. The old app is retained until the new GUI has rendered two frames, returned
through its UI event loop and confirmed its actual configuration/preferences.
Timeout or launch failure restores the old app with bounded recovery. Journals
never contain resource commands, credentials, drafts or selection state.

Two-frame acknowledgments and filesystem/process tests do not replace native
interaction evidence. Formal N→N+1 acceptance requires real notarized builds,
actual window interaction and successful/fault recovery evidence. A missing
notary profile or unavailable native tooling leaves that acceptance open.

### Main-repository release preparation

```sh
python3 scripts/prepare-main-release.py --snapshot /path/to/source.json
# Use the printed hash for every build; source.json includes dirty/untracked files.
export KSTUDIO_SOURCE_SHA256=<printed-sha256>
scripts/bundle-macos.sh --release --skip-agents
# Companion browser builds by default (needs Hutch). Reuse browser/build with --skip-browser.
# Apple upload requires the task owner's authorization and valid notary credentials.
scripts/notarize-macos.sh
dist/KStudio.app/Contents/MacOS/kstudio _update-contract > /path/to/contract.json
# Place all six contracted platform packages, final trust reports and SHA256SUMS.txt in dist.
python3 scripts/prepare-main-release.py --snapshot /path/to/source.json --contract /path/to/contract.json
# Only when explicitly authorized and preparation.ready is true:
python3 scripts/prepare-main-release.py --snapshot /path/to/source.json --contract /path/to/contract.json --draft
```

The default command writes `dist/main-release/preparation.json` and release
notes without an upload. Its source manifest binds the actual compiled source,
not only HEAD. Formal Mac reports bind final bytes after signing/stapling, Team,
version, architecture and system assessment. `--no-notarize` outputs are marked
unverified test builds and cannot pass formal preparation. Release notes call
out the first manual bootstrap. The preparation and notary JSON parsers have
positive/negative self-tests in CI. No script publishes a prepared draft.
`--draft` also requires the reviewed `kstudio-v<version>` tag to exist in the
main repository (`--verify-tag`); it never creates a tag on an unrelated HEAD.

### Testing the update check

```sh
python3 scripts/e2e/check-update-wiring.py       # every hop: API -> CLI -> About page
cargo build --locked -p kstudio --bin kstudio    # debug build (mock overrides)
python3 scripts/e2e/update_e2e.py               # real CLI against a local mock API
python3 scripts/e2e/update_e2e.py --live        # one real GitHub request, opt-in
cargo test --bin kstudio live_check -- --ignored --nocapture
```

The E2E script drives the CLI through a local stand-in for the main repo's
releases API: 200/304/503/connection failure, mixed `kbox-*` and `kstudio-*`
tags, draft and prerelease releases, per-platform asset names, and the ETag
cache. `--live` and `live_check` are opt-in because the unauthenticated GitHub
API allows only 60 requests/hour per IP; CI runs the mock cases only. Debug
builds accept `KSTUDIO_UPDATE_URL` (localhost only) and `KSTUDIO_UPDATE_CACHE`;
release builds ignore both.


## Local daily install without notarization

`scripts/notarize-macos.sh --no-notarize` produces Developer ID–signed DMGs that are **not** notarized. Gatekeeper may block double-click open until the user allows the app (System Settings › Privacy & Security, or right-click › Open once). This path is for local daily-usable evidence on a machine that trusts the signing identity; it is **not** a notarized release Pass and must not be described as one.


## Homebrew

`brew install --cask kense-labs/tap/kstudio` installs KStudio on macOS and Linux
from [kense-labs/homebrew-tap](https://github.com/kense-labs/homebrew-tap).
Its cask, `Casks/kstudio.rb`, points at a release's files by their checksums, so
it moves up only once the release is published: `scripts/homebrew.sh <version>
--push` writes it from the release's `SHA256SUMS.txt`, commits and pushes it.
`brew upgrade --cask kstudio` gets it from then on.

## The AUR

`yay -S kstudio-bin` installs KStudio on Arch from the
[AUR](https://aur.archlinux.org/packages/kstudio-bin): a PKGBUILD that unpacks a
release's Linux tarball into `/usr/lib/kstudio`, like the release's own Arch
package. `scripts/aur.sh <version> --push` writes the PKGBUILD and `.SRCINFO`
from the release's `SHA256SUMS.txt`, commits and pushes them with your AUR ssh
key, once the release is published.

To try the pipeline without a release, run the workflow by hand (Actions ›
release › Run workflow, or `gh workflow run release`). It builds the same files
and keeps them on the run as artifacts.

## Signing and notarization (once)

Without these secrets the workflow still builds everything, but the macOS app
is an **unsigned test build** (macOS refuses to open it until you allow it in
System Settings › Privacy & Security), and the draft says so.

**1. The Developer ID certificate.** In Keychain Access, under login › My
Certificates, right-click **Developer ID Application: Kense
(WYY7PK57DM)** › Export, as a `.p12` with a password. Then:

```sh
base64 -i DeveloperID.p12 | gh secret set MACOS_CERT_P12 -R kense-labs/kstudio
gh secret set MACOS_CERT_PASSWORD -R kense-labs/kstudio     # asks for the password
rm DeveloperID.p12
```

**2. An App Store Connect API key, for the notary service.** In
[App Store Connect](https://appstoreconnect.apple.com/access/integrations/api)
› Users and Access › Integrations › Team Keys, generate a key with the
**Developer** role and download `AuthKey_<id>.p8` (Apple lets you download it
once). Note its **Key ID** and the **Issuer ID** above the list. Then:

```sh
gh secret set APPLE_API_KEY_P8 -R kense-labs/kstudio < AuthKey_<id>.p8
gh secret set APPLE_API_KEY_ID -R kense-labs/kstudio --body <key id>
gh secret set APPLE_API_ISSUER_ID -R kense-labs/kstudio --body <issuer id>
```

**3. On your Mac too** (to notarize a local build), save the same key for
`notarytool`:

```sh
xcrun notarytool store-credentials kstudio --key AuthKey_<id>.p8 --key-id <key id> --issuer <issuer id>
```

Keep the `.p8` somewhere safe, like a password manager: Apple won't show it
again.

## Building by hand

| Platform | Command | Output |
|---|---|---|
| macOS | `scripts/bundle-macos.sh` | `dist/KStudio.app`, for this Mac (what you use day to day); includes `Contents/Resources/browser/` when Hutch/`browser/build` available |
| macOS release | `scripts/bundle-macos.sh --release && scripts/notarize-macos.sh` | notarized `dist/kstudio-<version>-macos-arm64.dmg` and `…-x86_64.dmg` (CI uses `--skip-browser` until Hutch is on the runner; local Hutch builds can omit that flag) |
| Agents | `scripts/build-agents.sh` | `dist/agents/`, every platform (needs zig and cargo-zigbuild) |
| Linux | `scripts/package-linux.sh` | `dist/kstudio-<version>-linux-<arch>.tar.gz` |
| Windows | `scripts\package-windows.ps1` | the installer and zip (agents from a Mac or Linux first) |

## Not done yet

- **Windows code signing**: the installer isn't signed, so SmartScreen warns
  ("Windows protected your PC" › More info › Run anyway) until it is.
- Windows/Linux native replacement and full AX/VoiceOver acceptance are not
  covered by the first macOS installer. Native macOS N→N+1 acceptance remains
  open until real notarized artifacts and actual GUI evidence are recorded.

## CI

`.github/workflows/ci.yml` runs on every push to `main` and every pull request:
the tests on macOS and Linux, and a Windows build. macOS minutes count ten
times against a private repository's Actions minutes, Windows twice.
