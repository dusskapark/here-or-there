#!/bin/bash
# Build host only. The end user's Mac never installs or downloads dependencies.
set -euo pipefail
tools="$(cd "$(dirname "$0")" && pwd)"
scripts="$tools/../../ios/AIPlugins/plugins/here-or-there/skills/reconstruct/scripts"
output="$1"
identity="$2"
# Direct invocations use the same default as the Xcode target.
if [[ -z "${HOT_BUNDLE_ID:-}" ]]; then
    HOT_BUNDLE_ID=$(xcodegen dump --spec "$tools/../../ios/project.yml" --type json |
        /usr/bin/plutil -extract settings.base.HOT_BUNDLE_ID raw -)
    export HOT_BUNDLE_ID
fi
[[ "$output" = /*/HomeEngine.framework && -n "$identity" ]]
root="${HOT_ENGINE_CACHE:-$HOME/Library/Caches/HereOrThereEngine/v1}"
[[ "$root" = /* ]]
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export UV_PYTHON_INSTALL_DIR="$root/managed" UV_CACHE_DIR="$root/cache" MACOSX_DEPLOYMENT_TARGET=14.0
unset PYTHONPATH PYTHONHOME ARCHFLAGS CFLAGS CXXFLAGS LDFLAGS
mkdir -p "$root"
cd "$root"
if [[ "$(/usr/bin/uname -m)" == arm64 ]]; then host=aarch64; else host=x86_64; fi
p="$root/managed/cpython-3.13.9-macos-$host-none"
deps=$(cat "$tools"/{requirements.txt,opencv.sh,build.sh} | shasum -a 256 | cut -d' ' -f1)
sourceURL=https://files.pythonhosted.org/packages/36/2f/5b2b3ba52c864848885ba988f24b7f105052f68da9ab0e693cc7c25b0b30/opencv-python-headless-4.11.0.86.tar.gz
sourceSHA=996eb282ca4b43ec6a3972414de0e2331f5d9cda2b41091a49739c19fb843798
if [[ ! -f "$root/prepared-$deps" || ! -x "$p/bin/python3" || ! -d cvbuild/lib/python3 ]]; then
    command -v uv >/dev/null && command -v cmake >/dev/null || { echo 'error: Install uv and CMake on the build Mac.' >&2; exit 1; }
    uv python install --no-bin cpython-3.13.9-macos-aarch64-none cpython-3.13.9-macos-x86_64-none
    for arch in aarch64 x86_64; do
        uv pip install --require-hashes --python "$p/bin/python3" --target "$root/vendor/$arch" \
            --python-platform "$arch-apple-darwin" --only-binary :all: -r "$tools/requirements.txt"
    done
    if ! echo "$sourceSHA  cv.tar.gz" | shasum -a 256 -c - >/dev/null 2>&1; then
        curl -fsSL --retry 3 "$sourceURL" -o cv.tar.gz
    fi
    echo "$sourceSHA  cv.tar.gz" | shasum -a 256 -c -
    mkdir -p cvsrc
    tar -xzf cv.tar.gz -C cvsrc --strip-components=2 --include '*/opencv/*'
    bash "$tools/opencv.sh" "$root" "$p"
    touch "$root/prepared-$deps"
fi
signature=$(cat "$tools/"*.py "$scripts/"*.py <(printf '%s' "$deps" "$identity" "$HOT_BUNDLE_ID") | shasum -a 256 | cut -d' ' -f1)
if [[ -f "$output/Versions/A/Resources/build-id" && "$(cat "$output/Versions/A/Resources/build-id")" = "$signature" ]] &&
    codesign --verify --strict --deep "$output"; then exit 0; fi
work=$(mktemp -d "$root/stage.XXXXXX")
trap 'rm -r "$work"' EXIT
fw="$work/HomeEngine.framework"
"$p/bin/python3" -IB "$tools/assemble.py" "$root" "$scripts" "$fw"
printf '%s' "$signature" > "$fw/Versions/A/Resources/build-id"
chmod -R a+rX "$fw"
find "$fw/Versions/A/Frameworks" -type f -print0 | xargs -0 -P 5 -n 1 codesign --force --options runtime --timestamp=none --sign "$identity"
codesign --force --options runtime --timestamp=none --sign "$identity" "$fw"
codesign --verify --strict --deep "$fw"
if [[ -e "$output" ]]; then mv "$output" "$work/old.framework"; fi
mv "$fw" "$output"
