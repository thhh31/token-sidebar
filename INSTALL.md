# Install Token Sidebar

## Ready-to-install app

Requires macOS 14 or later. The universal app runs on Apple silicon and Intel Macs without Swift or the Command Line Tools.

1. [Download the macOS disk image](https://github.com/thhh31/token-sidebar/releases/latest/download/TokenSidebar-macOS-universal.dmg).
2. Open the downloaded DMG and drag **Token Sidebar.app** to **Applications**.
3. Open Token Sidebar from Applications. It appears in the menu bar and at the right edge of your display.

A ZIP containing the same app is also available on the [latest release page](https://github.com/thhh31/token-sidebar/releases/latest), along with SHA-256 checksums. To check a downloaded DMG, compare the output of the following command with the same release's `SHA256SUMS.txt`.

```sh
shasum -a 256 ~/Downloads/TokenSidebar-macOS-universal.dmg
```

Check the release notes for the signing status of your download. Releases through v1.0.1 are ad hoc signed and have not been notarized. If macOS blocks an unnotarized release and you have verified the download and trust its source, Apple's [instructions for opening an unnotarized app](https://support.apple.com/en-us/102445) explain how to approve this specific app in Privacy & Security.

To update, quit Token Sidebar and replace the old app with the newest download.

## Build from source

Source builds require Swift 6 from Xcode or the Command Line Tools. The app is native SwiftUI and AppKit with no third-party package dependencies.

1. Open Terminal. If the Command Line Tools are missing, run `xcode-select --install` and finish the installer. Check the compiler with `xcrun swiftc --version`.
2. Clone the public repository.

   ```sh
   git clone https://github.com/thhh31/token-sidebar.git
   cd token-sidebar
   ```

3. Build and open the app.

   ```sh
   ./build.sh
   open "Token Sidebar.app"
   ```

You can move the app to Applications in Finder. Source builds are signed and verified locally using an ad hoc signature.

## Live usage

Install and sign in to whichever of the Codex, Claude Code, or Antigravity CLIs you want to monitor. All three are enabled on first launch, and installed CLIs may contact their providers using your existing sign-ins. Open the gear to disable any provider you do not use.

## Help

- [Usage, privacy and troubleshooting](docs/USAGE.md)
- [Offline tests and development](CONTRIBUTING.md)
- [Install with a coding agent](.agents/skills/install-token-sidebar/SKILL.md)
