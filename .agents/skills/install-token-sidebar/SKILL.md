---
name: install-token-sidebar
description: Download, install, verify, or update Token Sidebar, the native macOS usage sidebar for Codex, Claude Code, and Antigravity. Use when someone asks to install or launch the app.
---

# Install Token Sidebar

Prefer the ready-to-install universal app from [GitHub Releases](https://github.com/thhh31/token-sidebar/releases/latest). Complete the local installation and report the installed app path and whether it launched.

## Download and verify

1. Check macOS 14+ with `sw_vers -productVersion`. The app supports Apple silicon and Intel. This installation requires no Swift compiler or Command Line Tools.
2. Locate a single release on the official GitHub repository, using the latest release unless the user requests a version. Download `TokenSidebar-macOS-universal.zip` and `SHA256SUMS.txt` from that same tagged release into a fresh temporary directory. The [public release API](https://api.github.com/repos/thhh31/token-sidebar/releases/latest) exposes the tagged asset URLs. Use `curl --fail --location --output` or the agent's equivalent download tool.
3. Compare the ZIP's SHA-256 with its entry in `SHA256SUMS.txt`. From the download directory, run `shasum -a 256 TokenSidebar-macOS-universal.zip` and confirm the digest matches. Stop if the checksum differs.
4. Extract to a fresh directory with `ditto -x -k TokenSidebar-macOS-universal.zip unpacked`. Verify `unpacked/Token Sidebar.app` with `codesign --verify --strict`. Its bundle identifier in `Contents/Info.plist` must be `local.tokens.sidebar`, and `Contents/MacOS/TokenSidebar` must exist and be executable. If the release notes say it is notarized, also require a successful assessment with `spctl --assess --type execute --verbose "unpacked/Token Sidebar.app"`.

## Install and launch

Install the verified app into the user's requested Applications directory, defaulting to `~/Applications/Token Sidebar.app`. Create the directory if needed. If replacing an existing copy, verify its bundle identifier matches, quit the running copy gracefully, and replace the whole bundle. Keep the existing copy recoverable until the replacement verifies. Use `ditto` to copy the bundle, preserving macOS metadata. If installation fails, restore the previous copy.

If the user requests launch, use `open` with the installed app's absolute path. Releases through v1.0.1 are ad hoc signed and unnotarized. If Gatekeeper blocks a verified unnotarized release, leave macOS protections enabled and direct the user to [Apple's documented first-launch approval](https://support.apple.com/en-us/102445) for a trusted unnotarized app. If a release advertised as notarized fails assessment or Gatekeeper blocks it, report the failure to the user.

First launch starts quota checks through installed, signed-in provider CLIs. The app can run without them. Mention any missing CLI the user wants to monitor, and avoid changing account credentials or installing unrelated software.

## Build from source

Use source builds when the user requests one, supplies source to modify, or agrees to a source fallback if release files are unavailable.

Confirm Swift 6 and the macOS SDK with `xcrun swiftc --version`. If Command Line Tools are missing, start `xcode-select --install` and continue once Apple's installer finishes. Reuse an existing checkout, or clone `https://github.com/thhh31/token-sidebar.git` into a fresh writable directory. Run `./build.sh` from the repository root and verify the resulting `Token Sidebar.app` with `codesign --verify --strict`. Then follow the installation steps above.

See the [installation guide](../../../INSTALL.md) for the Finder installation and source build options.
