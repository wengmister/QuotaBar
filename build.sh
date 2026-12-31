#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
swiftc=(xcrun swiftc -swift-version 6 -warnings-as-errors)
native=("${swiftc[@]}" -target "$(uname -m)-apple-macos14.0")
mode=${1:-app}

case "$mode" in
    test|live)
        testfile=Tests/Checks.swift
        if [[ $mode == live ]]; then testfile=Tests/Live.swift; fi
        "${native[@]}" Sources/{Usage,Clients}.swift "$testfile" -o "build/$mode"
        exec "build/$mode"
        ;;
    app|install|dmg) ;;
    *) echo 'Use ./build.sh [app|test|live|install|dmg]' >&2; exit 2 ;;
esac

# Assemble a release in a clean directory so local build files cannot enter the DMG.
root=build
if [[ $mode == dmg ]]; then
    root=$(mktemp -d build/dmg.XXXXXXXX)
    trap 'rm -rf "$root"' EXIT
fi
bundle="$root/QuotaBar.app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources" build/QuotaBar.iconset
plutil -lint Info.plist
cp Info.plist "$bundle/"
executable="$bundle/MacOS/QuotaBar"
if [[ $mode == dmg ]]; then
    for arch in arm64 x86_64; do
        "${swiftc[@]}" -target "$arch-apple-macos14.0" -O Sources/*.swift -o "build/QuotaBar-$arch"
    done
    xcrun lipo -create build/QuotaBar-arm64 build/QuotaBar-x86_64 -output "$executable"
    for arch in arm64 x86_64; do xcrun lipo "$executable" -verify_arch "$arch"; done
else
    "${native[@]}" -O Sources/*.swift -o "$executable"
fi
"${native[@]}" Icon.swift -o build/icon
build/icon build/QuotaBar.iconset
iconutil -c icns build/QuotaBar.iconset -o "$bundle/Resources/QuotaBar.icns"
codesign --force --sign - "$root/QuotaBar.app"
codesign --verify --strict --all-architectures "$root/QuotaBar.app"

if [[ $mode == dmg ]]; then
    version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
    image="QuotaBar-$version-universal.dmg"
    ln -s /Applications "$root/Applications"
    hdiutil create -ov -format UDZO -fs HFS+ -volname QuotaBar -srcfolder "$root" "build/$image"
    hdiutil verify "build/$image"
    (cd build && shasum -a 256 "$image" > "$image.sha256")
elif [[ $mode == install ]]; then
    target="$HOME/Applications/QuotaBar.app"
    if [[ -e "$target" || -L "$target" ]]; then
        echo "Already installed. Quit QuotaBar and replace it with build/QuotaBar.app in Finder." >&2
        exit 1
    fi
    mkdir -p "$HOME/Applications"
    ditto build/QuotaBar.app "$target"
    codesign --verify --strict "$target"
    open "$target"
fi
