#!/bin/bash
# On a fresh runner, install from the actual release disk image and use its plugin.
set -euo pipefail
cd "$(dirname "$0")/../.."
dmg=${1:?Provide an absolute path to the signed DMG}
[[ "$dmg" = /* ]]
(cd "$(dirname "$dmg")" && shasum -a 256 -c "$(basename "$dmg").sha256")
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
mount=$(mktemp -d)
trap 'hdiutil detach "$mount" >/dev/null || true; rmdir "$mount" || true' EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg"
app='/Applications/Here or There.app'
[[ ! -e "$app" && ! -L "$app" ]] || { echo 'Cannot test on top of an existing install'; exit 1; }
[[ "$(readlink "$mount/Applications")" == /Applications ]]
ditto "$mount/Here or There.app" "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"
spctl --assess --type execute --verbose=2 "$app"
python3 -B tools/macos/verify_mcp.py
