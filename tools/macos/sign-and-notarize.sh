#!/bin/bash
# Run only on the disposable release runner. Never execute the editor in this job.
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "${GITHUB_ACTIONS:-}" == true && "${HOT_RUNNER:-}" == github-hosted ]]
input=${1:?Missing editor archive}
out=${2:?Missing output directory}
[[ "$input" = /* && "$out" = /* && "$GITHUB_REF_NAME" =~ ^mac-v[0-9]+\.[0-9]+\.[0-9]+$ ]]
version=${GITHUB_REF_NAME#mac-v}
work=$(mktemp -d "$RUNNER_TEMP/hot-sign.XXXXXXXX")
keychain="$work/signing.keychain-db"
cleanup() {
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$out" "$work/volume"
ditto -x -k "$input" "$work/volume"
app="$work/volume/Here or There.app"
plist="$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == kr.co.metadata.hot ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
# Never sign a framework link or nested library that points outside the staged app.
python3 - "$app" <<'PY'
from pathlib import Path
import sys
app = Path(sys.argv[1])
if app.is_symlink() or list(app.parent.iterdir()) != [app]:
    sys.exit("Unexpected archive structure")
for path in app.rglob('*'):
    if path.is_symlink() and app not in path.resolve(strict=True).parents:
        sys.exit("Invalid bundle link")
PY
umask 077
printf '%s' "$DEVELOPER_ID_CERTIFICATE_BASE64" | base64 -D > "$work/identity.p12"
printf '%s' "$NOTARY_KEY_BASE64" | base64 -D > "$work/notary.p8"
unset DEVELOPER_ID_CERTIFICATE_BASE64 NOTARY_KEY_BASE64
password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/identity.p12" -k "$keychain" -P "$DEVELOPER_ID_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
unset DEVELOPER_ID_CERTIFICATE_PASSWORD
rm "$work/identity.p12"
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
unset password
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
identity=$(security find-identity -v -p codesigning "$keychain" | awk -v team="($APPLE_TEAM_ID)" '/Developer ID Application:/ && index($0,team) {print $2}')
[[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "Expected one valid Developer ID Application identity"; exit 1; }

notarize() {
    local artifact="$1" result="$work/submission.json"
    local args=(--key "$work/notary.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
    xcrun notarytool submit "$artifact" "${args[@]}" --wait --timeout 45m --output-format json > "$result"
    local status id
    status=$(plutil -extract status raw "$result")
    id=$(plutil -extract id raw "$result")
    echo "$(basename "$artifact")  $status  $id"
    if [[ "$status" != Accepted ]]; then
        xcrun notarytool log "$id" "${args[@]}" "$work/report.json" || true
        plutil -extract issues json -o - "$work/report.json" || true
        exit 1
    fi
}
staple() {
    for delay in 0 10 30 60; do
        sleep "$delay"
        if xcrun stapler staple "$1" && xcrun stapler validate "$1"; then return 0; fi
    done
    return 1
}
# The public build has no Firebase installation. Keep the sandbox and file grants,
# omitting the App Store provisioning profile's restricted keychain entitlement.
plutil -remove keychain-access-groups -o "$work/editor.plist" ios/Distribution/Mac.entitlements
umask 022
sign=(/usr/bin/codesign --force --timestamp --options runtime --sign "$identity")
engine="$app/Contents/Frameworks/HomeEngine.framework"
# The build job uses temporary signatures without timestamps. Replace every one.
find "$engine/Versions/A/Frameworks" -type f -print0 | xargs -0 -n 1 -P 4 "${sign[@]}"
for framework in "$app"/Contents/Frameworks/*.framework; do
    "${sign[@]}" "$framework"
done
for pair in HereOrThereMCP:mcp HereOrThereReconstruct:reconstruction; do
    "${sign[@]}" --identifier "kr.co.metadata.hot.${pair#*:}" \
        --entitlements ios/Distribution/Helper.entitlements "$app/Contents/Helpers/${pair%:*}"
done
"${sign[@]}" --entitlements "$work/editor.plist" "$app"
codesign --verify --strict --deep --verbose=2 "$app"
ditto -c -k --keepParent --norsrc "$app" "$work/editor.zip"
notarize "$work/editor.zip"
staple "$app"
spctl --assess --type execute --verbose=2 "$app"

ln -s /Applications "$work/volume/Applications"
name="Here-or-There-$version.dmg"
hdiutil create -ov -format UDZO -fs HFS+ -volname "Here or There" -srcfolder "$work/volume" "$out/$name"
codesign --force --timestamp --sign "$identity" --identifier kr.co.metadata.hot.dmg "$out/$name"
notarize "$out/$name"
staple "$out/$name"
codesign --verify --verbose=2 "$out/$name"
spctl --assess --type open --context context:primary-signature --verbose=2 "$out/$name"
(cd "$out" && shasum -a 256 "$name" > "$name.sha256")
