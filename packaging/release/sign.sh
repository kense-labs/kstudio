#!/bin/bash
# Hosted macOS runner only. Never execute staged code while signing credentials exist.
set -euo pipefail
umask 077
stage="$RUNNER_TEMP/signed"
mkdir -p "$stage"/{dist,volume}
cd "$stage"
ditto -x -k "$RUNNER_TEMP/KStudio-universal.zip" .
app=KStudio.app
bin="$app/Contents/MacOS/KStudio"
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = com.kense.kstudio
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = 0.3.33
test "$(lipo -archs "$bin")" = "x86_64 arm64"
keychain="$RUNNER_TEMP/ks.keychain-db"
key="$RUNNER_TEMP/AuthKey_$APPLE_API_KEY_ID.p8"
p12="$RUNNER_TEMP/signing.p12"
cleanup() {
  rm -f "$key" "$p12"
  security delete-keychain "$keychain" || true
}
trap cleanup EXIT
printf %s "$APPLE_CERTIFICATE_P12" | base64 -D > "$p12"
printf %s "$APPLE_API_PRIVATE_KEY" | base64 -D > "$key"
password=$(uuidgen)
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security import "$p12" -k "$keychain" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" login.keychain-db
rm -f "$p12"
unset APPLE_CERTIFICATE_P12 APPLE_CERTIFICATE_PASSWORD APPLE_API_PRIVATE_KEY password
notarize() {
  local result="$1.json"
  xcrun notarytool submit "$1" --key "$key" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" --wait --timeout 30m --output-format json >"$result"
  cat "$result"
  test "$(plutil -extract status raw "$result")" = Accepted
  xcrun stapler staple "$2"
  xcrun stapler validate "$2"
  codesign --verify --strict --deep "$2"
}
codesign --force --timestamp --options runtime --sign "$APPLE_SIGNING_IDENTITY" "$app"
codesign --verify --strict --deep -R '=anchor apple generic and identifier "com.kense.kstudio" and certificate leaf[subject.OU] = "5L9P7TS6DM" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
ditto -c -k --keepParent "$app" submit.zip
notarize submit.zip "$app"
spctl --assess --type execute -vv "$app"
ditto "$app" "volume/$app"
ln -s /Applications volume/Applications
dmg=KStudio-0.3.33-universal.dmg
hdiutil create -volname 'KStudio 0.3.33' -srcfolder volume -format UDZO -fs HFS+ "$dmg"
codesign --timestamp --sign "$APPLE_SIGNING_IDENTITY" "$dmg"
notarize "$dmg" "$dmg"
spctl --assess --type open --context context:primary-signature -vv "$dmg"
hdiutil verify "$dmg"
mv "$dmg" dist/
ditto -c -k --keepParent "$app" dist/KStudio-0.3.33-darwin-arm64.zip
cp dist/KStudio-0.3.33-darwin-{arm64,x64}.zip
tar -czf dist/KStudio-K-v0.3.33-darwin-arm64.tar.gz "$app"
cp dist/KStudio-K-v0.3.33-darwin-{arm64,x64}.tar.gz
