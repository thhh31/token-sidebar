# Contributing to Token Sidebar

Small, focused pull requests are welcome. For a provider integration, describe the proposed CLI command or local data source before adding a dependency. For a suspected security issue, follow [SECURITY.md](SECURITY.md).

## Develop on macOS

Use a Swift 6 toolchain and the macOS SDK. Open `Package.swift` in Xcode for editing or work in a terminal.

| Command | What it checks |
| --- | --- |
| `./build.sh test` | Runs the Swift Testing suite, including temporary CLI programs, synthetic session databases, provider selection, timers and pointer geometry. |
| `./build.sh` | Builds the optimized menu bar app, generates its icon, includes the licenses and verifies its ad hoc signature. |
| `./build.sh release` | Builds a universal app for Apple silicon and Intel, then packages and verifies a DMG, ZIP and SHA-256 checksum file in `.build/release/`. |
| `./build.sh test-window` | Opens a temporary panel to check focus, hit regions, settings, pinning and collapse. Keep the desktop unlocked, the right edge clear and the pointer away from it. |
| `./build.sh test-history` | Exercises the older spending readers separately. An optional Homebrew `zstd` installation adds a compressed fixture. |
| `./build.sh run` | Builds and launches the app with your normal preferences and CLI environment. This can contact providers. |

The tests use synthetic data and require no accounts. With a standard Xcode installation, `swift test` also runs the main suite. The script handles some standalone Command Line Tools installations with duplicate module definitions or a stale SwiftPM interface using temporary compiler overlays in `.build/`. It leaves system files alone.

Run the main tests and app build before submitting a code change. Run the window checks for panel changes. The [macOS workflow](.github/workflows/ci.yml) runs the offline suites and verifies the app bundle.

## Find the relevant code

- [App.swift](Sources/App.swift) starts the menu bar agent. [Overlay.swift](Sources/Overlay.swift) owns the panel and preferences. [Pointer.swift](Sources/Pointer.swift) describes its interactive regions.
- [Provider.swift](Sources/Provider.swift) defines stable preference IDs. Keep existing raw values when adding a provider. The animated outline in [Sidebar.swift](Sources/Sidebar.swift) stores three row widths. Retired preference IDs stay reserved.
- [Assets](Sources/Assets) contains the project logo and original provider marks. Keep added provider artwork unmodified and document its source in [Brand marks](Notices/BrandMarks.md).
- [QuotaFeed.swift](Sources/QuotaFeed.swift) schedules checks. [QuotaCLI.swift](Sources/QuotaCLI.swift) handles processes. [Quotas.swift](Sources/Quotas.swift) converts responses into remaining percentages and reset times.
- [Sessions.swift](Sources/Sessions.swift) queries local indexes. [SessionActivity.swift](Sources/SessionActivity.swift) extracts a limited set of events from transcript tails.
- [Tools/History](Tools/History) is a standalone fixture harness for earlier cost calculations. Its pricing data, generator and optional Zstandard module are excluded from the app and Swift package.

## Tests and privacy

Use invented IDs, paths and messages in fixtures. Never paste a full CLI response or a real transcript. Keep quota requests free of prompts and avoid logging provider output. Add a failure case for unavailable or malformed data. If a change affects what the app reads, displays, saves or sends, update the [user documentation](docs/USAGE.md) in the same pull request.

Keep third-party notices with their sources. Contributions are under the [MIT license](LICENSE).

Token Sidebar uses quota normalization derived from [T3 Code](https://github.com/pingdotgg/t3code) under its [MIT notice](Notices/T3Code.txt). The separate history tests use [LiteLLM pricing data](Notices/LiteLLM.txt) and optionally [Zstandard](Notices/Zstandard.txt). Neither ships in the app. Provider names and marks belong to their respective owners.

## Publish a release

Update the version in `Info.plist`, run the offline tests, and build the release archives with `./build.sh release`. The [release workflow](.github/workflows/release.yml) builds and publishes the assets when a matching version tag (for example, `v1.0.0`) is pushed to GitHub. The build is ad hoc signed and does not include Apple notarization.
