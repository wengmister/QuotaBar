<p align="center">
  <img src="docs/icon.png" alt="" width="88">
</p>

<h1 align="center">QuotaBar</h1>

<p align="center">
  See how much of your weekly Codex and Claude Code quota is left, right in the macOS menu bar.
</p>

<p align="center">
  <strong><a href="https://github.com/wengmister/QuotaBar/releases/download/v0.1.0/QuotaBar-0.1.0-universal.dmg">↓ Download v0.1.0 for Mac</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/wengmister/QuotaBar/releases/tag/v0.1.0">Release notes</a>
  &nbsp; · &nbsp; <a href="#build-from-source">Build from source</a>
</p>

<p align="center">
  <img src="docs/preview.png" width="844" alt="Light and dark previews with sample values. The terminal shows 72% left for Codex and the star shows 39% for Claude. The panel shows a separate countdown and local reset time for each.">
</p>

<p align="center"><sub>macOS 14+ &nbsp; · &nbsp; Apple silicon and Intel &nbsp; · &nbsp; Sample readings in light and dark mode</sub></p>

## Get started

1. Sign in to [Codex](https://developers.openai.com/codex/cli/) or [Claude Code](https://code.claude.com/docs/en/setup) on your Mac. Run `codex login` or `claude auth login` in Terminal if needed. Each works independently. QuotaBar uses the existing CLI sign-ins and needs no separate API key.
2. Open the [disk image](https://github.com/wengmister/QuotaBar/releases/download/v0.1.0/QuotaBar-0.1.0-universal.dmg), drag **QuotaBar** to **Applications**, then open it from there.
3. Look for the **terminal** (Codex) and **star** (Claude) in the menu bar. Click them to see both reset countdowns and local reset times. You can turn on **Launch at login** in the panel.

> [!IMPORTANT]
> The v0.1.0 app is ad hoc signed and has no Apple notarization. macOS may block the first launch. See [Apple’s guidance for downloaded apps](https://support.apple.com/en-us/102445) or [build from source](#build-from-source). The release includes a SHA-256 checksum.

## Reading the meters

| What you see | What it means |
| --- | --- |
| **72%** | That much of the weekly allowance remains. A shorter session limit can still apply. |
| **Resets in 3d 7h** | The countdown uses the provider’s next reset. The date beside it uses your Mac’s time zone. |
| **–** | No current reading is available. A gray meter shows the last known value and its age. Expired values disappear. |

Hover for a quick summary. QuotaBar refreshes every five minutes, checks again after a reset, and catches up after sleep. Press **⌘R** with the panel open to refresh both providers.

## How it works

QuotaBar asks the installed CLIs for usage information. The CLIs contact their providers. QuotaBar sends no model prompts, runs no server, and stores no credentials or usage history. The readings are subscription percentages. Neither meter estimates a token balance.

- **Codex** uses the [app server’s `account/rateLimits/read`](https://developers.openai.com/codex/app-server/) and selects the seven-day window by its duration.
- **Claude Code** runs in safe mode with session persistence disabled. QuotaBar reads the all-models `seven_day` window from `get_usage` and checks the account and fetch time when a matching cache exists in `~/.claude.json`. This internal CLI interface may change.

## Build from source

Use Xcode or Apple Command Line Tools with Swift 6. From a checkout, run `./build.sh install` to build for this Mac and open the app from `~/Applications`. If you already have a copy, quit it and replace it with the newly built app in Finder.

| Command | Result |
| --- | --- |
| `./build.sh` | Builds `build/QuotaBar.app` for the current Mac. |
| `./build.sh test` | Runs offline checks for quota selection, countdowns, stale readings, and CLI responses. |
| `./build.sh live` | Queries both CLIs. The output includes personal usage data and the check requires both accounts. |
| `./build.sh dmg` | Packages a universal app, verifies the disk image, and writes its SHA-256 checksum under `build/`. |

<details>
<summary><strong>Troubleshooting and removal</strong></summary>

- **CLI not found** — Check `command -v codex` and `command -v claude`. QuotaBar looks for Codex inside ChatGPT.app and Codex.app in `/Applications` or `~/Applications`. It also checks `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, and standard system directories for both commands. Apps launched from Finder do not load shell startup files.
- **Missing or different readings** — Check the same account in Codex’s `/status` or Claude Code’s [`/usage`](https://code.claude.com/docs/en/commands). The account must report a weekly limit. The menu bar rounds to whole percentages. The panel shows up to one decimal place.
- **Uninstall** — Turn off Launch at login, quit QuotaBar, and move the app to the Trash.

</details>
