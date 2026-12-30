#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
target="27.3"
flags=(-sdk "$sdk" -target "$(uname -m)-apple-macosx$target" -swift-version 6
       -strict-concurrency=complete -parse-as-library)

copy_localizations() {
    local dir destination
    for dir in Resources/*.lproj; do
        destination="$1/${dir##*/}"
        mkdir -p "$destination"
        cp "$dir"/*.strings "$destination/"
    done
}

mkdir -p build
stage="$(mktemp -d build/.cmdtab.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
if [[ "${1:-}" == "--test" ]]; then
    copy_localizations "$stage"
    xcrun swiftc "${flags[@]}" -warnings-as-errors -D TESTING Sources/*.swift Tests/*.swift -o "$stage/CmdTabTests"
    "$stage/CmdTabTests"
    exit 0
elif [[ "$#" != 0 ]]; then
    echo "Usage: ./build.sh [--test]" >&2
    exit 2
fi

icon="Resources/CmdTab.icns"
if [[ ! -f "$icon" || Support/DrawIcon.swift -nt "$icon" ]]; then
    iconset="$stage/CmdTab.iconset"
    mkdir -p "$iconset"
    xcrun swift Support/DrawIcon.swift "$iconset"
    iconutil -c icns "$iconset" -o "$icon"
fi

app="$stage/CmdTab.app"
mkdir -p "$app/Contents/MacOS"
copy_localizations "$app/Contents/Resources"
cp "$icon" "$app/Contents/Resources/CmdTab.icns"
cp Info.plist "$app/Contents/"
plutil -insert LSMinimumSystemVersion -string "$target" "$app/Contents/Info.plist"
xcrun swiftc "${flags[@]}" -O -whole-module-optimization -module-name CmdTab Sources/*.swift \
    -o "$app/Contents/MacOS/CmdTab"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
if [[ -e build/CmdTab.app ]]; then
    mv build/CmdTab.app "$stage/previous.app"
fi
mv "$app" build/CmdTab.app
echo "Built $PWD/build/CmdTab.app"
