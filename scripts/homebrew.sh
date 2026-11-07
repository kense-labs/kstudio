#!/bin/sh
# Brings KStudio's Homebrew cask up to a published release: Casks/kstudio.rb in
# kense-labs/homebrew-tap, with the release's version and the checksums
# from its SHA256SUMS.txt. One cask for macOS (the app, in Applications) and
# Linux (the app in Homebrew's folder, with an entry in the app menu); both
# put `kstudio` in the PATH.
#
#   scripts/homebrew.sh 0.5.1           # write it in a clone of the tap and commit
#   scripts/homebrew.sh 0.5.1 --push    # and push it
#
# HOMEBREW_TAP_DIR=<folder> uses a clone you already have. For a local test,
# KSTUDIO_CASK_URL replaces the download folder and KSTUDIO_SUMS_FILE the
# checksums. See RELEASING.md.
set -eu

cd "$(dirname "$0")/.."
usage="usage: scripts/homebrew.sh <version> [--push]"
version=${1:?$usage}
version=${version#v}
push=
case "${2:-}" in
    --push) push=1 ;;
    "") ;;
    *) echo "$usage" >&2; exit 2 ;;
esac

sums=$(if [ -n "${KSTUDIO_SUMS_FILE:-}" ]; then cat "$KSTUDIO_SUMS_FILE"; else gh release download "v$version" -p SHA256SUMS.txt -O -; fi)
sha() { echo "$sums" | awk -v f="$1" '$2 == f || $2 == "*" f { print $1 }'; }
macos_arm=$(sha "kstudio-$version-macos-arm64.dmg")
macos_intel=$(sha "kstudio-$version-macos-x86_64.dmg")
x86_64=$(sha "kstudio-$version-linux-x86_64.tar.gz")
aarch64=$(sha "kstudio-$version-linux-aarch64.tar.gz")
[ -n "$macos_arm" ] && [ -n "$macos_intel" ] && [ -n "$x86_64" ] && [ -n "$aarch64" ] || {
    echo "error: v$version's SHA256SUMS.txt doesn't have the macOS and Linux files" >&2
    exit 1
}
base=${KSTUDIO_CASK_URL:-'https://github.com/kense-labs/kstudio/releases/download/v#{version}'}

tap=${HOMEBREW_TAP_DIR:-}
if [ -z "$tap" ]; then
    tap=$(mktemp -d)
    gh repo clone kense-labs/homebrew-tap "$tap" -- --quiet
fi
mkdir -p "$tap/Casks"
cat > "$tap/Casks/kstudio.rb" <<EOF
cask "kstudio" do
  arch arm: "arm64", intel: "x86_64"

  version "$version"
  sha256 arm:          "$macos_arm",
         intel:        "$macos_intel",
         arm64_linux:  "$aarch64",
         x86_64_linux: "$x86_64"

  on_macos do
    url "$base/kstudio-#{version}-macos-#{arch}.dmg"

    depends_on macos: :monterey

    app "KStudio.app"
    binary "#{appdir}/KStudio.app/Contents/MacOS/kstudio"
  end
  on_linux do
    url "$base/kstudio-#{version}-linux-#{arch}.tar.gz"

    binary "KStudio/kstudio"
    artifact "KStudio/kstudio.desktop", target: "~/.local/share/applications/kstudio.desktop"

    preflight_steps do
      inreplace "KStudio/kstudio.desktop", "Exec=kstudio", "Exec={{HOMEBREW_PREFIX}}/bin/kstudio"
      inreplace "KStudio/kstudio.desktop", "Icon=kstudio", "Icon={{staged_path}}/KStudio/kstudio.png"
    end
  end

  name "KStudio"
  desc "All your machines in one app, for you and your AI agents"
  homepage "https://kstudio.dev/"

  livecheck do
    url :url
    strategy :github_latest
  end

  zap trash: [
    "~/.cache/kstudio",
    "~/.config/kstudio",
    "~/.kstudio",
    "~/Library/Caches/kstudio",
    "~/Library/Preferences/com.kense.kstudio.plist",
    "~/Library/Preferences/com.lumarylabs.kstudio.plist",
  ]
end
EOF
echo "▸ $tap/Casks/kstudio.rb: $version"

cd "$tap"
if git diff --quiet -- Casks/kstudio.rb && git ls-files --error-unmatch Casks/kstudio.rb >/dev/null 2>&1; then
    echo "▸ already at $version"
    exit 0
fi
git add Casks/kstudio.rb
git commit --quiet -m "kstudio $version"
if [ -n "$push" ]; then
    git push --quiet origin HEAD
    echo "▸ pushed: brew upgrade --cask kstudio gets it"
else
    echo "Push it from $tap: git push origin HEAD"
fi
