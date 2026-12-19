#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

usage() {
    echo "Usage: ./build.sh [build|run|release|test|test-window|test-history]"
}
if (( $# > 1 )); then usage >&2; exit 64; fi
command=${1:-build}
case "$command" in
    build|run|release|test|test-window|test-history) ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 64 ;;
esac
if [[ $(uname -s) != Darwin ]]; then
    echo "Token Sidebar requires macOS and Swift 6." >&2
    exit 1
fi

mkdir -p .build
toolchain="$(cd "$(dirname "$(xcrun --find swiftc)")/.." && pwd -P)"
flags=(-parse-as-library -swift-version 6)
tests=(test --disable-xctest)

# Some Command Line Tools upgrades leave duplicate SwiftBridging modules.
# The overlay affects this build only. Never change the system toolchain.
headers="$toolchain/include/swift"
if [[ -f "$headers/module.modulemap" && -f "$headers/bridging.modulemap" ]] &&
    grep -q 'module SwiftBridging' "$headers/module.modulemap" &&
    grep -q 'module SwiftBridging' "$headers/bridging.modulemap"; then
    vfs="$PWD/.build/overlay.yaml"
    : > .build/empty
    cat > "$vfs" <<YAML
{ 'version': 0, 'overlay-relative': true, 'roots': [
    { 'type': 'file', 'name': '$headers/bridging.modulemap', 'external-contents': 'empty' }
] }
YAML
    flags+=(-vfsoverlay "$vfs" -Xcc -ivfsoverlay -Xcc "$vfs")
    tests+=(-Xswiftc -vfsoverlay -Xswiftc "$vfs" -Xcc -ivfsoverlay -Xcc "$vfs")
fi

if [[ $command == test ]]; then
    # Standalone Command Line Tools can ship Swift Testing outside the SDK.
    frameworks="$toolchain/../Library/Developer/Frameworks"
    if [[ -d "$frameworks/Testing.framework" ]]; then
        tests+=(-Xswiftc -F -Xswiftc "$frameworks" -Xlinker -rpath -Xlinker "$frameworks"
                -Xswiftc -plugin-path -Xswiftc "$toolchain/lib/swift/host/plugins/testing")
        if [[ ! -d "$frameworks/_Testing_Foundation.framework/Modules" ]]; then
            tests+=(-Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays)
        fi
    fi

    # Ignore a stale Swift 5 private interface left by an in-place CLT upgrade.
    module="$toolchain/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/$(uname -m)-apple-macos"
    if [[ -f "$module.private.swiftinterface" && -f "$module.swiftinterface" ]] &&
        grep -q 'swift-compiler-version: Apple Swift version 5\.' "$module.private.swiftinterface" &&
        grep -q 'swift-compiler-version: Apple Swift version 6\.' "$module.swiftinterface"; then
        cat > .build/manifest.yaml <<YAML
{ 'version': 0, 'roots': [
    { 'type': 'file', 'name': '$module.private.swiftinterface', 'external-contents': '$module.swiftinterface' }
] }
YAML
        tests+=(-Xbuild-tools-swiftc -vfsoverlay -Xbuild-tools-swiftc "$PWD/.build/manifest.yaml"
                -Xbuild-tools-swiftc -module-cache-path -Xbuild-tools-swiftc "$PWD/.build/manifest-cache")
    fi
    exec xcrun swift "${tests[@]}"
fi

if [[ $command == test-history ]]; then
    # This optional fixture suite targets the host, just like Homebrew's zstd.
    for prefix in /opt/homebrew/opt/zstd /usr/local/opt/zstd; do
        if [[ -f "$prefix/lib/libzstd.a" ]]; then
            flags+=(-I CZstd -Xcc "-I$prefix/include" "$prefix/lib/libzstd.a")
            break
        fi
    done
    xcrun swiftc "${flags[@]}" Sources/{Provider,Pointer}.swift Tools/History/*.swift Tests/ReaderChecks.swift -o .build/HistoryChecks
    exec .build/HistoryChecks
fi

target="$(plutil -extract LSMinimumSystemVersion raw Info.plist)"
host_flags=("${flags[@]}" -target "$(uname -m)-apple-macosx$target")
if [[ $command == test-window ]]; then
    sources=()
    for source in Sources/*.swift; do
        if [[ $source != Sources/App.swift ]]; then sources+=("$source"); fi
    done
    ditto Sources/Assets .build/Assets
    xcrun swiftc "${host_flags[@]}" "${sources[@]}" Tests/WindowChecks.swift -o .build/WindowChecks
    exec .build/WindowChecks
fi

# Assemble and verify a fresh bundle before replacing an older local build.
app="Token Sidebar.app"
if [[ $command != release && ( -e "$app" || -L "$app" ) ]]; then
    expected="$(plutil -extract CFBundleIdentifier raw Info.plist)"
    if [[ -L "$app" || ! -f "$app/Contents/MacOS/TokenSidebar" ||
          "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$expected" ]]; then
        echo "Refusing to replace an unexpected file at $app" >&2
        exit 1
    fi
fi
stage="$(mktemp -d .build/bundle.XXXXXXXX)"
cleanup_bundle() {
    if [[ -d "$stage/previous.app" && ! -e "$app" ]]; then
        mv "$stage/previous.app" "$app" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup_bundle EXIT
contents="$stage/$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Notices" .build/AppIcon.iconset
if [[ $command == release ]]; then
    # Compile both supported architectures against the same deployment target.
    for architecture in arm64 x86_64; do
        xcrun swiftc "${flags[@]}" -target "$architecture-apple-macosx$target" \
            -O -whole-module-optimization Sources/*.swift -o "$stage/TokenSidebar-$architecture"
    done
    xcrun lipo -create "$stage/TokenSidebar-arm64" "$stage/TokenSidebar-x86_64" \
        -output "$contents/MacOS/TokenSidebar"
    xcrun lipo "$contents/MacOS/TokenSidebar" -verify_arch arm64 x86_64
else
    xcrun swiftc "${host_flags[@]}" -O -whole-module-optimization Sources/*.swift -o "$contents/MacOS/TokenSidebar"
fi
xcrun swiftc "${host_flags[@]}" Tools/Icon.swift -o .build/MakeIcon
.build/MakeIcon
iconutil -c icns .build/AppIcon.iconset -o "$contents/Resources/AppIcon.icns"
cp LICENSE "$contents/Resources/"
cp Notices/T3Code.txt Notices/BrandMarks.md "$contents/Resources/Notices/"
ditto Sources/Assets "$contents/Resources/Assets"
cp Info.plist "$contents/"
codesign --force --sign - "$stage/$app"
codesign --verify --strict "$stage/$app"

if [[ $command == release ]]; then
    # Produce the Finder-ready disk image and agent-friendly ZIP from the same
    # verified bundle. The local working app is left available for development.
    package="$stage/release"
    zip_name="TokenSidebar-macOS-universal.zip"
    dmg_name="TokenSidebar-macOS-universal.dmg"
    mkdir -p "$package" "$stage/disk-image" "$stage/zip-check"

    ditto -c -k --sequesterRsrc --keepParent "$stage/$app" "$package/$zip_name"
    unzip -tq "$package/$zip_name"
    ditto -x -k "$package/$zip_name" "$stage/zip-check"
    codesign --verify --strict "$stage/zip-check/$app"
    xcrun lipo "$stage/zip-check/$app/Contents/MacOS/TokenSidebar" -verify_arch arm64 x86_64
    diff -r "$stage/$app" "$stage/zip-check/$app"

    ditto "$stage/$app" "$stage/disk-image/$app"
    ln -s /Applications "$stage/disk-image/Applications"
    hdiutil create -volname "Token Sidebar" -srcfolder "$stage/disk-image" \
        -fs HFS+ -format UDZO -imagekey zlib-level=9 "$package/$dmg_name"
    hdiutil verify "$package/$dmg_name"

    (
        cd "$package"
        shasum -a 256 "$dmg_name" "$zip_name" > SHA256SUMS.txt
        shasum -a 256 -c SHA256SUMS.txt
    )

    mkdir -p .build/release
    for asset in "$dmg_name" "$zip_name" SHA256SUMS.txt; do
        mv -f "$package/$asset" ".build/release/$asset"
    done
    echo "Built universal release in .build/release"
    exit 0
fi

if [[ -d "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$stage/$app" "$app"
echo "Built $app"
if [[ $command == run ]]; then open "$app"; fi
