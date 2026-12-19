#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

usage() {
    echo "Usage: ./build.sh [build|run|release|release-notarized|test|test-window|test-history]"
}
if (( $# > 1 )); then usage >&2; exit 64; fi
command=${1:-build}
case "$command" in
    build|run|release|release-notarized|test|test-window|test-history) ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 64 ;;
esac
if [[ $(uname -s) != Darwin ]]; then
    echo "Token Sidebar requires macOS and Swift 6." >&2
    exit 1
fi

mkdir -p .build
release_directory=.build/release
if [[ $command == release-notarized ]]; then
    requested_identity="${TOKEN_SIDEBAR_SIGN_IDENTITY:?Set TOKEN_SIDEBAR_SIGN_IDENTITY to a Developer ID Application identity}"
    notary_profile="${TOKEN_SIDEBAR_NOTARY_PROFILE:?Set TOKEN_SIDEBAR_NOTARY_PROFILE to your notarytool keychain profile}"
    identity_args=(-v -p codesigning)
    signing_args=(--timestamp)
    notary_args=(--keychain-profile "$notary_profile")
    if [[ -n ${TOKEN_SIDEBAR_SIGNING_KEYCHAIN:-} ]]; then
        identity_args+=("$TOKEN_SIDEBAR_SIGNING_KEYCHAIN")
        signing_args+=(--keychain "$TOKEN_SIDEBAR_SIGNING_KEYCHAIN")
        notary_args+=(--keychain "$TOKEN_SIDEBAR_SIGNING_KEYCHAIN")
    fi
    identity=$(security find-identity "${identity_args[@]}" | awk -v requested="$requested_identity" '
        /"Developer ID Application: / && (toupper($2) == toupper(requested) || index($0, "\"" requested "\"")) { print $2 }
    ')
    if [[ ! $identity =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "Select one valid Developer ID Application identity with its private key (security find-identity -v -p codesigning)." >&2
        exit 1
    fi
    signing_args+=(--sign "$identity")
    release_directory=.build/release-notarized
    notary_logs="$(mktemp -d .build/notarization.XXXXXXXX)"

    notarize_file() {
        local archive="$1" label="$2"
        local response="$notary_logs/$label-submission.json" result=0 status submission_id log
        echo "Submitting $(basename "$archive") to Apple. Logs: $notary_logs"
        xcrun notarytool submit "$archive" "${notary_args[@]}" --wait --timeout 45m \
            --output-format json > "$response" || result=$?
        cat "$response"
        status=$(plutil -extract status raw -o - "$response" 2>/dev/null || true)
        if [[ $status == Accepted || $status == Invalid || $status == Rejected ]]; then
            submission_id=$(plutil -extract id raw -o - "$response")
            log="$notary_logs/$label-log.json"
            xcrun notarytool log "$submission_id" "$log" "${notary_args[@]}"
            cat "$log"
        fi
        if [[ $status != Accepted || $result -ne 0 ]]; then
            echo "Notarization did not succeed. See $response" >&2
            return 1
        fi
    }
fi

if [[ $command == release* ]] && ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))'; then
    echo "Release packaging requires Python 3.11 or later." >&2
    exit 1
fi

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
if [[ $command != release* && ( -e "$app" || -L "$app" ) ]]; then
    expected="$(plutil -extract CFBundleIdentifier raw Info.plist)"
    if [[ -L "$app" || ! -f "$app/Contents/MacOS/TokenSidebar" ||
          "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$expected" ]]; then
        echo "Refusing to replace an unexpected file at $app" >&2
        exit 1
    fi
fi
stage="$(mktemp -d .build/bundle.XXXXXXXX)"
mounted_image=""
cleanup_bundle() {
    if [[ -n $mounted_image ]]; then
        hdiutil detach "$mounted_image" || return 1
    fi
    if [[ -d "$stage/previous.app" && ! -e "$app" ]]; then
        mv "$stage/previous.app" "$app" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup_bundle EXIT
contents="$stage/$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Notices" .build/AppIcon.iconset
if [[ $command == release* ]]; then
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
if [[ $command == release-notarized ]]; then
    codesign --force --options runtime "${signing_args[@]}" "$stage/$app"
    codesign --verify --strict "$stage/$app"
    # ZIP files cannot carry a ticket. Notarize, then staple the app itself
    # before packaging it for either distribution format.
    ditto -c -k --sequesterRsrc --keepParent "$stage/$app" "$stage/notary-app.zip"
    notarize_file "$stage/notary-app.zip" app
    xcrun stapler staple "$stage/$app"
    xcrun stapler validate "$stage/$app"
    syspolicy_check distribution "$stage/$app"
else
    codesign --force --sign - "$stage/$app"
fi
codesign --verify --strict "$stage/$app"

if [[ $command == release* ]]; then
    # Produce the Finder-ready disk image and agent-friendly ZIP from the same
    # verified bundle. The local working app is left available for development.
    package="$stage/release"
    zip_name="TokenSidebar-macOS-universal.zip"
    dmg_name="TokenSidebar-macOS-universal.dmg"
    mkdir -p "$package" "$stage/installer" "$stage/zip-check"

    ditto -c -k --sequesterRsrc --keepParent "$stage/$app" "$package/$zip_name"
    unzip -tq "$package/$zip_name"
    ditto -x -k "$package/$zip_name" "$stage/zip-check"
    codesign --verify --strict "$stage/zip-check/$app"
    xcrun lipo "$stage/zip-check/$app/Contents/MacOS/TokenSidebar" -verify_arch arm64 x86_64
    diff -r "$stage/$app" "$stage/zip-check/$app"
    if [[ $command == release-notarized ]]; then
        xcrun stapler validate "$stage/zip-check/$app"
    fi

    # Render Retina artwork and build the Finder layout without a GUI session.
    xcrun swiftc "${host_flags[@]}" Tools/Installer/Background.swift -o "$stage/MakeInstallerBackground"
    "$stage/MakeInstallerBackground" "$stage/installer"
    python3 -m venv "$stage/installer-tools"
    installer_python="$stage/installer-tools/bin/python"
    "$installer_python" -m pip --disable-pip-version-check install --only-binary=:all: \
        --require-hashes -r Tools/Installer/requirements.txt
    "$installer_python" -m dmgbuild -s Tools/Installer/layout.py \
        -D "app=$PWD/$stage/$app" -D "background=$PWD/$stage/installer/background.tiff" \
        "Token Sidebar" "$package/$dmg_name"
    if [[ $command == release-notarized ]]; then
        identifier="$(plutil -extract CFBundleIdentifier raw Info.plist).dmg"
        codesign --force --identifier "$identifier" "${signing_args[@]}" "$package/$dmg_name"
        notarize_file "$package/$dmg_name" dmg
        xcrun stapler staple "$package/$dmg_name"
        xcrun stapler validate "$package/$dmg_name"
        codesign --verify --strict "$package/$dmg_name"
        spctl --assess --type open --context context:primary-signature --verbose=4 "$package/$dmg_name"
    fi
    hdiutil verify "$package/$dmg_name"

    # Check the final mounted image, including the installer artwork and shortcut.
    mount_point="$PWD/$stage/dmg-check"
    mkdir "$mount_point"
    hdiutil attach -readonly -nobrowse -mountpoint "$mount_point" "$package/$dmg_name"
    mounted_image="$mount_point"
    codesign --verify --strict "$mounted_image/$app"
    diff -r "$stage/$app" "$mounted_image/$app"
    test -L "$mounted_image/Applications"
    test "$(readlink "$mounted_image/Applications")" = /Applications
    test -s "$mounted_image/.DS_Store"
    test -s "$mounted_image/.background.tiff"
    if [[ $command == release-notarized ]]; then
        xcrun stapler validate "$mounted_image/$app"
    fi
    hdiutil detach "$mounted_image"
    mounted_image=""

    (
        cd "$package"
        shasum -a 256 "$dmg_name" "$zip_name" > SHA256SUMS.txt
        shasum -a 256 -c SHA256SUMS.txt
    )

    mkdir -p "$release_directory"
    for asset in "$dmg_name" "$zip_name" SHA256SUMS.txt; do
        mv -f "$package/$asset" "$release_directory/$asset"
    done
    echo "Built universal release in $release_directory"
    exit 0
fi

if [[ -d "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$stage/$app" "$app"
echo "Built $app"
if [[ $command == run ]]; then open "$app"; fi
