#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

preset="${LEVELUP_MACOS_PRESET:-macos-native-release}"
built="$PWD/build/$preset/LevelUp.app"
if [[ "$preset" == macos-native-release ]]; then
    : "${LEVELUP_MACOS_DMG_ONLY:=1}"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$built/Contents/Info.plist")" == 26.0 ]]
fi
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$built/Contents/Info.plist")"
build_number="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$built/Contents/Info.plist")"
if [[ "$build_number" == "${version}b"* ]]; then
    : "${LEVELUP_MACOS_PACKAGE_SUFFIX:=beta${build_number##*b}}"
fi
binary="$built/Contents/MacOS/LevelUp"
[[ "$(lipo -archs "$binary")" == arm64 ]] || { echo "Expected an arm64 bundle" >&2; exit 1; }
if ! otool -L "$binary" | awk 'NR > 1 && $1 !~ /^\/(usr\/lib|System\/Library)\// { print; bad=1 } END { exit bad }'; then
    echo "The application depends on a non-system dynamic library." >&2
    exit 1
fi

mkdir -p "$PWD/dist"
stage="$(mktemp -d "$PWD/dist/.macos-package.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/LevelUp.app"
# Swift leaves compiler dependency files beside the executable. Stage only runtime files.
mkdir -p "$app/Contents/MacOS"
ditto "$binary" "$app/Contents/MacOS/LevelUp"
ditto "$built/Contents/Info.plist" "$app/Contents/Info.plist"
ditto "$built/Contents/Resources" "$app/Contents/Resources"
licenses="$app/Contents/Resources/Licenses"
deps="$PWD/build/macos-deps"
mkdir -p "$licenses"
cp LICENSE "$licenses/LevelUp-GPL-3.0.txt"
cp "$deps/libdatachannel/LICENSE" "$licenses/libdatachannel.txt"
cp "$deps/libdatachannel/deps/json/LICENSE.MIT" "$licenses/nlohmann-json.txt"
cp "$deps/libdatachannel/deps/libjuice/LICENSE" "$licenses/libjuice.txt"
cp "$deps/libdatachannel/deps/libsrtp/LICENSE" "$licenses/libsrtp.txt"
cp "$deps/libdatachannel/deps/plog/LICENSE" "$licenses/plog.txt"
cp "$deps/libdatachannel/deps/usrsctp/LICENSE.md" "$licenses/usrsctp.md"
cp "$deps/openssl-openssl-3.5.6/LICENSE.txt" "$licenses/OpenSSL.txt"
cp "$deps/opus-1.6.1/COPYING" "$licenses/Opus.txt"
cp extern/borealis/LICENSE "$licenses/Borealis.txt"
cp extern/borealis/library/lib/extern/SDL3/LICENSE.txt "$licenses/SDL3.txt"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"

image="LevelUp-${version}-macOS-arm64${LEVELUP_MACOS_PACKAGE_SUFFIX:+-$LEVELUP_MACOS_PACKAGE_SUFFIX}.dmg"
mkdir "$stage/image"
mv "$app" "$stage/image/LevelUp.app"
ln -s /Applications "$stage/image/Applications"
hdiutil create -srcfolder "$stage/image" -volname "LevelUp ${version}" -format UDZO "$stage/$image"
# DiskImages may still hold the file immediately after create. Never ship without verification.
for attempt in 1 2 3 4 5 6; do
    if hdiutil verify "$stage/$image"; then break; fi
    if [[ "$attempt" == 6 ]]; then exit 1; fi
    if [[ "$attempt" == 2 ]]; then
        # Verify and ship an independent copy if DiskImages still holds the original inode.
        mv "$stage/$image" "$stage/created.dmg"
        cp "$stage/created.dmg" "$stage/$image"
        cmp "$stage/created.dmg" "$stage/$image"
    fi
    sleep "$attempt"
done
if [[ "${LEVELUP_MACOS_DMG_ONLY:-0}" != 1 ]]; then
    ditto "$stage/image/LevelUp.app" "$PWD/dist/LevelUp.app"
    codesign --verify --deep --strict --verbose=2 "$PWD/dist/LevelUp.app"
fi
mv -f "$stage/$image" "$PWD/dist/$image"
(
    cd dist
    shasum -a 256 "$image" | tee "$image.sha256"
)
