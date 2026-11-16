#!/bin/sh
# Builds KStudio.app (release build + Info.plist + icon) into dist/.
# The bundle runs the same binary: with no arguments it opens the window, and
# `KStudio.app/Contents/MacOS/kstudio mcp` still works for agents. Its bundle id
# is com.kense.kstudio.
#
#   --universal    one app for Apple silicon and Intel Macs.
#   --release      --universal, signed for notarization: hardened runtime and a
#                  secure timestamp. Needs the Developer ID certificate.
#                  scripts/notarize-macos.sh then notarizes it and makes per-arch DMGs.
#   --skip-agents  use the agent builds already in dist/agents (CI builds them
#                  in a job of their own).
set -eu

cd "$(dirname "$0")/.."

# Gate the build on the icon contract. A stale kstudio.icns can leave an old
# logo in the Dock even when dock-1024.png looks correct, so this must fail
# the bundle rather than warn.
python3 scripts/check-brand-icons.py >/dev/null

release=
universal=
skip_agents=
for arg in "$@"; do
    case $arg in
        --release) release=1 universal=1 ;;
        --universal) universal=1 ;;
        --skip-agents) skip_agents=1 ;;
        *) echo "usage: $0 [--universal | --release] [--skip-agents]" >&2; exit 2 ;;
    esac
done
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -n1)
app=dist/KStudio.app

if [ -n "$universal" ]; then
    cargo build --release --locked --target aarch64-apple-darwin
    cargo build --release --locked --target x86_64-apple-darwin
    mkdir -p target/universal
    lipo -create -output target/universal/kstudio \
        target/aarch64-apple-darwin/release/kstudio target/x86_64-apple-darwin/release/kstudio
    binary=target/universal/kstudio
else
    cargo build --release --locked
    binary=target/release/kstudio
fi
# The agent builds the app installs on each machine it connects to.
if [ -z "$skip_agents" ]; then
    KSTUDIO_RELEASE=$release ./scripts/build-agents.sh >/dev/null
fi
ls dist/agents/kstudio-agent-* >/dev/null 2>&1 || { echo "error: no agent builds in dist/agents" >&2; exit 1; }
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/agents"
cp "$binary" "$app/Contents/MacOS/kstudio"
cp assets/brand/kstudio.icns "$app/Contents/Resources/kstudio.icns"
cp dist/agents/kstudio-agent-* "$app/Contents/Resources/agents/"
# Its license, and the third-party ones that must ship with every copy.
cp LICENSE NOTICE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>KStudio</string>
  <key>CFBundleDisplayName</key><string>KStudio</string>
  <key>CFBundleIdentifier</key><string>com.kense.kstudio</string>
  <key>CFBundleExecutable</key><string>kstudio</string>
  <key>CFBundleIconFile</key><string>kstudio</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© Kense</string>
  <key>NSLocalNetworkUsageDescription</key><string>KStudio 需要直接连接局域网内你的机器，以提供比 ssh 或 VPN 更快的连接和流畅的桌面画面。</string>
</dict>
</plist>
PLIST

# Signed with the Developer ID when there is one (KSTUDIO_SIGN_IDENTITY, else the
# first in the keychain), so the app keeps one identity across builds: macOS
# keeps its Keychain items (cloud sign-ins) and permissions. Not --deep: the
# agents inside are already signed with their own identifier, which the
# permissions on the user's Macs (Screen Recording, Accessibility) belong to.
# By fingerprint: a keychain can hold several certificates of the same name,
# and codesign refuses an ambiguous one.
identity=${KSTUDIO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/^ *[0-9][0-9]*) \([0-9A-F]\{40\}\) "Developer ID Application: .*/\1/p' | head -n1)}
if [ -n "$release" ]; then
    [ -n "$identity" ] || { echo "error: a release needs a Developer ID Application certificate in the keychain" >&2; exit 1; }
    codesign --force --options runtime --timestamp --identifier com.kense.kstudio -s "$identity" "$app"
    codesign --verify --strict --verbose=2 "$app"
elif [ -n "$identity" ]; then
    codesign --force --timestamp=none --identifier com.kense.kstudio -s "$identity" "$app" >/dev/null 2>&1 || echo "warning: signing with $identity failed" >&2
else
    codesign --force --sign - "$app" >/dev/null 2>&1 || echo "warning: codesign failed; the app still runs locally" >&2
fi
echo "Built $app ($version)"
