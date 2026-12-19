---
name: install-token-sidebar
description: Build, install, verify, or update Token Sidebar, the native macOS usage sidebar for Codex, Claude Code, and Antigravity. Use when someone asks to install or launch the app from this repository.
---

# Install Token Sidebar

The public source repository is https://github.com/thhh31/token-sidebar. Obtain the source automatically, complete the local installation, and report the installed app path and whether it launched.

1. Check macOS 14+ and Swift 6 with `sw_vers -productVersion` and `xcrun swiftc --version`. If Command Line Tools are missing, start `xcode-select --install` and continue once Apple's installer finishes.
2. Reuse a user-provided checkout or source archive if available. Otherwise, clone the public repository with `git clone https://github.com/thhh31/token-sidebar.git` into a fresh writable directory. Honor the user's preferred location, or choose a convenient one such as `~/Developer/token-sidebar`. Preserve existing files and local changes. Enter the repository root containing `build.sh` and `Info.plist`.
3. From the repository root, run `./build.sh`. This compiles the app, creates its icon, signs it ad hoc, and verifies the signature. Verify the resulting `Token Sidebar.app` with `codesign --verify --strict "Token Sidebar.app"` and check its executable at `Contents/MacOS/TokenSidebar`.
4. Install the verified bundle into the user's requested Applications directory, defaulting to `~/Applications/Token Sidebar.app`. Create the directory if needed. If replacing an existing copy, verify its bundle identifier matches the new app, quit the running copy gracefully, and replace the whole bundle. Keep the existing copy recoverable until the replacement verifies. Use `ditto` to copy the bundle, preserving macOS metadata. If installation fails, restore the previous copy.
5. If the user requests launch, use `open` with the installed app's absolute path. First launch starts quota checks through installed, signed-in provider CLIs. The app can run without them. Mention any missing CLI the user wants to monitor, and avoid changing account credentials or installing unrelated software.

The [manual installation guide](../../../INSTALL.md) covers prerequisites and build behavior. For build-only requests, leave the verified app in the repository. No API keys, package managers, or developer signing certificates are required for the build.
