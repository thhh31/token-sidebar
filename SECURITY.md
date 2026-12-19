# Security policy

## Reporting a vulnerability

Please use **Security → Report a vulnerability** on the GitHub repository when available. If that option is missing, open an issue asking the maintainers for a private reporting channel. Keep the issue free of technical details until you have a private channel.

Include the affected commit or app version, macOS version, relevant CLI versions, likely impact and the shortest reproduction you can provide with invented data. Never include a real token, transcript, account ID, session database or login file, even in a private report.

Fixes target the current `main` branch. The project does not maintain older release branches.

## What to review

- Token Sidebar runs as your macOS user. The [quota reader](Sources/QuotaCLI.swift) launches local executables and inherits the app environment. Only use CLI installations and search paths you trust.
- Provider switches control both quota checks and local session previews. Hiding the sidebar leaves background checks enabled. Quit the app to stop them all.
- The [Sessions tab](Sources/SessionViews.swift) can expose project names, titles and excerpts on screen. Close it before sharing your screen. See [the data sources](docs/USAGE.md#privacy-and-local-data) for the files involved.
- Source builds and downloadable releases are ad hoc signed. Releases are unnotarized and include SHA-256 checksums. The repository does not require developer certificates, API keys or provider sign-ins to build and test.
