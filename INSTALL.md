# Manual installation

## Requirements

- macOS 14 or later and Swift 6 from Xcode or the Command Line Tools.
- At least one of the supported CLIs (Codex, Claude Code, or Antigravity) installed and signed in for live usage data. Building and offline tests require no provider account.

The app is native SwiftUI and AppKit with no third-party package dependencies.

## Install from source

1. Clone this repository or choose **Code → Download ZIP** on GitHub and extract it. Open Terminal in the project directory.
2. If the Command Line Tools are missing, run `xcode-select --install` and finish the installer. Check the compiler with `xcrun swiftc --version`.
3. Build the app.

   ```sh
   ./build.sh
   ```

4. Open **Token Sidebar.app** in Finder, or run the following command.

   ```sh
   open "Token Sidebar.app"
   ```

You can move the app to your Applications folder in Finder. To update an existing copy, quit Token Sidebar, rebuild from the updated source, and replace the old app bundle.

All three providers are enabled on first launch. Their installed CLIs may contact their providers using your existing sign-ins. Open the gear to disable any provider you do not use.

The build script signs and verifies the app locally using an ad hoc signature. It does not notarize the app.

## Help

- [Usage, privacy and troubleshooting](docs/USAGE.md)
- [Offline tests and development](CONTRIBUTING.md)
- [Install with a coding agent](.agents/skills/install-token-sidebar/SKILL.md)
