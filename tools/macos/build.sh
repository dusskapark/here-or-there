#!/bin/bash
# Build from a public checkout, without a distribution identity or any Apple credentials.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:?Provide an absolute output directory}
build=${2:?Provide the numeric build number}
[[ "$out" = /* && "$build" =~ ^[1-9][0-9]*$ ]]
if [[ -e ios/project.local.yml ]]; then
    echo "Use a clean checkout without local signing, analytics or private resources." >&2
    exit 1
fi
mkdir -p "$out"
ios/generate.sh
# Use the same optimized sandboxed editor, helpers and StorePlugins as TestFlight.
# Re-sign the complete bundle in an isolated job after all build scripts have exited.
xcodebuild -project ios/SpatialCapture.xcodeproj -scheme SpatialCaptureMac \
    -configuration AppStore -destination 'generic/platform=macOS' \
    -derivedDataPath "$out/DerivedData" -onlyUsePackageVersionsFromResolvedFile \
    -skipPackageUpdates -quiet CURRENT_PROJECT_VERSION="$build" ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    CODE_SIGN_ENTITLEMENTS= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
app="$out/DerivedData/Build/Products/AppStore/Here or There.app"
test -f "$app/Contents/Frameworks/HomeEngine.framework/Resources/runtime.zip"
test -x "$app/Contents/Helpers/HereOrThereMCP"
test -x "$app/Contents/Helpers/HereOrThereReconstruct"
test -z "$(find "$app" \( -name '*GoogleService-Info*' -o -name '*.provisionprofile' -o -name AIPlugins \) -print)"
cmp ios/Distribution/StoreMCP.json "$app/Contents/Resources/StorePlugins/plugins/here-or-there/.mcp.json"
for bin in "$app/Contents/MacOS/Here or There" "$app/Contents/Helpers/"* "$app/Contents/Frameworks/HomeEngine.framework/HomeEngine"; do
    archs=$(lipo -archs "$bin")
    [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
done
cp LICENSE "$app/Contents/Resources/LICENSE"
ditto -c -k --keepParent --norsrc "$app" "$out/editor.zip"
