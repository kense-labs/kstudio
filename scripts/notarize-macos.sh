#!/bin/sh
# Notarizes dist/KStudio.app (built by scripts/bundle-macos.sh --release), staples
# it, and packs one DMG per architecture into
# dist/kstudio-<version>-macos-<arch>.dmg (arm64 and/or x86_64), each signed,
# notarized and stapled, so it opens without a warning even offline.
#
#   --no-notarize  only make the DMGs, as they are (for a test build: macOS warns
#                  about an app that isn't notarized).
#
# Apple's notary service needs one of:
#   APPLE_API_KEY_PATH, APPLE_API_KEY_ID, APPLE_API_ISSUER_ID: an App Store
#       Connect API key (what CI uses), or
#   a notarytool keychain profile, KSTUDIO_NOTARY_PROFILE (default "kstudio"),
#       saved once with `xcrun notarytool store-credentials kstudio ...`.
# See RELEASING.md.
set -eu

cd "$(dirname "$0")/.."
notarize=1
case "${1:-}" in
    --no-notarize) notarize= ;;
    "") ;;
    *) echo "usage: $0 [--no-notarize]" >&2; exit 2 ;;
esac
app=dist/KStudio.app
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -n1)
[ -d "$app" ] || { echo "error: no $app: run scripts/bundle-macos.sh --release first" >&2; exit 1; }
bin="$app/Contents/MacOS/kstudio"
identity=${KSTUDIO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/^ *[0-9][0-9]*) \([0-9A-F]\{40\}\) "Developer ID Application: .*/\1/p' | head -n1)}

if [ -n "${APPLE_API_KEY_PATH:-}" ]; then
    set -- --key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID"
else
    set -- --keychain-profile "${KSTUDIO_NOTARY_PROFILE:-kstudio}"
fi

# Sends a file to the notary service and waits; shows Apple's log when it's refused.
notarize() { # <file> <credentials...>
    file=$1
    shift
    echo "▸ notarizing $(basename "$file")"
    submit_ok=1
    out=$(xcrun notarytool submit "$file" "$@" --wait --timeout 20m --output-format json) || submit_ok=0
    status=$(printf '%s' "$out" | python3 scripts/notary-result.py status) || status=Malformed
    id=$(printf '%s' "$out" | python3 scripts/notary-result.py id) || id=
    if [ "$submit_ok" != 1 ] || [ "$status" != "Accepted" ]; then
        echo "error: notarization ${status:-failed}: $out" >&2
        [ -n "$id" ] && xcrun notarytool log "$id" "$@" >&2 || true
        exit 1
    fi
}

# Attaches the notary ticket. Apple's ticket server can drop the connection, or
# not have the ticket yet right after notarizing, so it tries a few times.
staple() { # <file>
    for try in 1 2 3 4 5; do
        if xcrun stapler staple "$1" && xcrun stapler validate "$1"; then return; fi
        [ "$try" = 5 ] && break
        echo "▸ stapling failed; trying again in 20 seconds" >&2
        sleep 20
    done
    echo "error: couldn't staple $1" >&2
    exit 1
}

# lipo's arch name → package arch tag (kense release style: macos-arm64 / macos-x86_64).
pkg_arch() {
    case $1 in
        arm64) echo arm64 ;;
        x86_64) echo x86_64 ;;
        *) echo "$1" ;;
    esac
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

arches=$(lipo -archs "$bin")
[ -n "$arches" ] || { echo "error: no architectures in $bin" >&2; exit 1; }

for lipo_arch in $arches; do
    arch=$(pkg_arch "$lipo_arch")
    dmg=dist/kstudio-$version-macos-$arch.dmg
    arch_app=$work/kstudio-$arch.app
    echo "▸ packing $dmg"
    rm -rf "$arch_app"
    ditto "$app" "$arch_app"
    # Thin when the app is universal; a single-arch build is already right.
    if [ "$(lipo -archs "$arch_app/Contents/MacOS/kstudio")" != "$lipo_arch" ]; then
        lipo "$bin" -thin "$lipo_arch" -output "$arch_app/Contents/MacOS/kstudio"
    fi
    if [ -n "$identity" ]; then
        codesign --force --options runtime --timestamp --identifier com.kense.kstudio -s "$identity" "$arch_app"
        codesign --verify --strict "$arch_app"
    fi
    if [ -n "$notarize" ]; then
        [ -n "$identity" ] || { echo "error: notarization requires Developer ID signing" >&2; exit 1; }
        ditto -c -k --keepParent "$arch_app" "$work/kstudio-$arch.zip"
        notarize "$work/kstudio-$arch.zip" "$@"
        staple "$arch_app"
        spctl --assess --type execute --verbose=4 "$arch_app"
    fi

    dmgdir=$work/dmg-$arch
    rm -rf "$dmgdir"
    mkdir "$dmgdir"
    ditto "$arch_app" "$dmgdir/KStudio.app"
    ln -s /Applications "$dmgdir/Applications"
    # Finder window: dotted backdrop, icon positions and the black brand bar.
    # These are checked-in resources (see scripts/make-dmg-assets.sh); copying
    # them needs no Finder scripting or extra tools, so CI builds look the same.
    for f in assets/dmg/DS_Store assets/dmg/background.tiff; do
        [ -f "$f" ] || {
            echo "error: missing DMG layout resource $f (see scripts/make-dmg-assets.sh)" >&2
            exit 1
        }
    done
    cp assets/dmg/DS_Store "$dmgdir/.DS_Store"
    cp assets/dmg/background.tiff "$dmgdir/.background.tiff"
    rm -f "$dmg"
    # The Finder layout's background alias is bound to the volume name used
    # when scripts/make-dmg-assets.sh built it, so keep it fixed. Version and
    # architecture are already in the filename (and in the Finder title bar).
    hdiutil create -quiet -volname "KStudio" -srcfolder "$dmgdir" -fs HFS+ -format UDZO "$dmg"
    if [ -n "$identity" ]; then
        codesign --force --timestamp -s "$identity" "$dmg"
    fi
    if [ -n "$notarize" ]; then
        notarize "$dmg" "$@"
        staple "$dmg"
        spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
    fi
    # The final bytes, after signing and stapling, are the only published digest.
    python3 scripts/prepare-main-release.py --macos-report "$dmg" --app "$arch_app" --notarized "${notarize:-0}"
    echo "Built $dmg ($(du -h "$dmg" | cut -f1))"
done
