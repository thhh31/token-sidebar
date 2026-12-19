# Usage and privacy

## What the rings show

Each percentage is the share **remaining** in a provider-reported window. The sidebar does not estimate token counts or spending.

| Provider | Ring | Data source |
| --- | --- | --- |
| Codex | Weekly limit when available, otherwise the first reported window | `codex app-server` with `account/rateLimits/read` |
| Claude Code | Weekly limit when available, otherwise the first reported window | `claude` with the `get_usage` control request |
| Antigravity | Gemini weekly limit when available, then another weekly or available window | `agy usage --json` |

- **Hover** over a ring to see its limits. Click the ring or pin to keep the details open. Click again to unpin.
- **Open the gear** to choose providers and set separate refresh intervals. The defaults are one minute while open and two minutes while collapsed or hidden.
- **Open Limits** to see all reported windows. The app also checks on wake and shortly after reported resets. Use **Refresh Limits** in the menu bar to check immediately.
- **Open Sessions** to see up to four sessions per enabled provider from the last 24 hours. Active sessions appear first. Activity updates every four seconds while the tab is open and can lag behind a running agent.

## Privacy and local data

**Turning off a provider** cancels its pending quota check, clears its result and excludes it from Sessions. **Hide Sidebar** keeps background checks running. Use **Quit Token Sidebar** to stop the app.

Quota checks send control requests through the installed CLIs without a prompt. Token Sidebar does not read login files directly, upload session previews or collect analytics. The CLIs run under your account and have their own network and storage behavior.

Opening **Sessions** reads local records for the enabled providers. Project names, session titles and reply excerpts may contain private information. Close the tab before sharing your screen.

| Provider | Default local records | Location overrides |
| --- | --- | --- |
| Codex | `~/.codex/state_*.sqlite` and recent transcript tails under `~/.codex/sessions/` | `CODEX_HOME` |
| Claude Code | Recent transcript tails under `~/.claude/projects/` | `CLAUDE_CONFIG_DIR` |
| Antigravity | `conversation_summaries.db` under `~/.gemini/antigravity/`, `~/.gemini/antigravity-cli/` or `~/.config/antigravity/` | `ANTIGRAVITY_DATA_DIR` |

The app opens databases read-only and reads at most the last 256 KiB of each selected transcript. It keeps limits and previews in memory. Provider choices and refresh intervals are saved in macOS preferences.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| A ring shows a dash | Open **Settings → Sidebar** for the failure message. Check the CLI version, sign-in and whether your plan exposes limits. |
| A CLI works in Terminal but the app cannot find it | Finder may use a different `PATH`. The app also checks Homebrew, `~/.local/bin`, Bun, Volta, NVM and the Codex app. To try your shell environment, quit the app and run `"./Token Sidebar.app/Contents/MacOS/TokenSidebar"` from the build directory. |
| A session is missing | Check the selected providers, data location and age. Local formats can change between CLI versions. Archived or nested sessions may be filtered out. |
| The edge dot is missing | Choose **Show Sidebar** from the menu bar and check the main display outside full-screen mode. |
