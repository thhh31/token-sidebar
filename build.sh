#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

usage() {
    echo "Usage: ./build.sh [build|run|test|test-window|test-history]"
}
if (( $# > 1 )); then usage >&2; exit 64; fi
command=${1:-build}
case "$command" in
    build|run|test|test-window|test-history) ;;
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
flags+=(-target "$(uname -m)-apple-macosx$target")
if [[ $command == test-window ]]; then
    sources=()
    for source in Sources/*.swift; do
        if [[ $source != Sources/App.swift ]]; then sources+=("$source"); fi
    done
    ditto Sources/Assets .build/Assets
    xcrun swiftc "${flags[@]}" "${sources[@]}" Tests/WindowChecks.swift -o .build/WindowChecks
    exec .build/WindowChecks
fi

# Assemble and verify a fresh bundle before replacing an older local build.
app="Token Sidebar.app"
if [[ -e "$app" || -L "$app" ]]; then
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
xcrun swiftc "${flags[@]}" -O -whole-module-optimization Sources/*.swift -o "$contents/MacOS/TokenSidebar"
xcrun swiftc "${flags[@]}" Tools/Icon.swift -o .build/MakeIcon
.build/MakeIcon
iconutil -c icns .build/AppIcon.iconset -o "$contents/Resources/AppIcon.icns"
cp LICENSE "$contents/Resources/"
cp Notices/T3Code.txt Notices/BrandMarks.md "$contents/Resources/Notices/"
ditto Sources/Assets "$contents/Resources/Assets"
cp Info.plist "$contents/"
codesign --force --sign - "$stage/$app"
codesign --verify --strict "$stage/$app"

if [[ -d "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$stage/$app" "$app"
echo "Built $app"
if [[ $command == run ]]; then open "$app"; fi
