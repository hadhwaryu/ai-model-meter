# Codex Usage for macOS

The menu bar shows the selected provider’s symbol and remaining allowance. Click to switch providers, refresh, change the activity label or check the running version and build.

[Install](#install-from-source) · [Read the widget](#read-the-widget) · [Privacy](#data-and-privacy) · [Troubleshoot](#troubleshooting) · [Development](#development)

## Choose what to track

Choose **Overview** in Compact (medium) or Expanded (large). The percentage is the allowance left. Each reset is shown in local time. A dotted ring means the provider did not supply a usable limit.

Overview outlines the selected provider. A mint background and green dot mark usage detected within five minutes. WidgetKit may pause the pulse. The large Overview adds reset details. Gray means no recent increase was detected. Red means the allowance is unavailable. Choose a provider to pin it for the menu. Choose **Automatic** to follow recent increases in reported consumption. The app favors providers with usable quotas, then the latest increase within five minutes, then the number of polling intervals with increases over the past week while running. The latest activity timestamps are shared with the widget. This detects changes between checks, not individual messages or live sessions. Codex keeps its weekly ring when available. Hover over the icon to check for another low allowance.

See [provider setup and limitations](docs/providers.md) for Claude Code status line setup and Cursor plan support. The app never calculates a reset date from the name of a plan.

## Install from source

This is a local build for **macOS 14 or later**. You need Apple’s Command Line Tools with the macOS 14 SDK or newer and a supported provider. Codex readings require the signed-in Codex CLI. The app uses the developer tools’ Python 3 at runtime. The build signs the app locally. For distribution, see [Developer ID signing and notarization](docs/release.md).

1. Open Terminal. If the developer tools are missing, run `xcode-select --install` and finish the installer.
2. Sign in to your provider. For Codex, sign in to Codex. The app checks the CLI bundled with ChatGPT in /Applications first, then the Homebrew locations listed below.
3. Build and launch from Terminal.

```sh
git clone https://github.com/hadhwaryu/codex-usage-mac.git
cd codex-usage-mac
bash build.sh
open "build/Codex Usage.app"
```

Look near the clock for the ring. Click it and choose **Refresh** to check the first reading.

### Add the desktop widget

Right-click the desktop, choose **Edit Widgets**, search for **AI Usage** (or **Codex Usage** for a source build), then choose either size of **Overview**. Keep the menu bar app running. macOS decides when to redraw widgets.

## Read the widget

| Reading | Meaning |
| --- | --- |
| Enterprise | The plan reported by the provider CLI or supported dashboard. The label disappears when the plan is missing, unrecognized or ten minutes old. |
| 18% | Weekly allowance remaining. Green means 31–100%, orange means 10–30%, and red means 0–9%. |
| Resets | The next reported reset in your Mac’s local time. |
| Tokens this month | UTC calendar month to date in Overview. A dash means unavailable. |
| Dotted ring | No usable quota. Expired windows disappear at reset and readings expire after ten minutes. |

The app saves a selection before requesting a widget reload. macOS schedules the redraw. A manual selection stays selected even if that provider has no usable data.

## Data and privacy

```mermaid
flowchart LR
    CLI["Signed-in Codex CLI"] -->|Plan and quotas| App["Menu bar app"]
    Sessions -->|Monthly token totals| App
    App --> Menu["Ring and popover"]
    App -->|Writes usage.json| Cache["Local snapshot"]
    Cache -->|Read only| Widget["Desktop widget"]
```

The app starts the [CLI helper](check-usage.py) on launch, about every two minutes and when you click **Refresh**. It uses the CLI’s existing sign-in. The Codex plan comes from the quota response without a separate account lookup.

The [snapshot](UsageSnapshot.swift) stores the plan type, allowance windows, daily counts, monthly totals, activity and refresh timestamps in `~/Library/Application Support/Codex Usage Monitor/usage.json`. The widget reads that file. The app restricts the folder and file to the current macOS user. It stores no sign-in credentials. The snapshot is unencrypted and visible to processes running as that user.

**Monthly coverage** — This Mac includes Codex sessions, archives and subagents across local accounts. Claude Code totals cover local logs only. Claude web is excluded. Cursor uses a validated dashboard month when the dashboard bridge is installed. The shared Grok allowance is separate from Cursor tokens.

**Switching Codex accounts?** Click **Refresh** after you sign out or switch. Each refresh replaces the snapshot. Missing readings clear instead of carrying over from the previous account. A failed refresh clears both readings. Until the app refreshes and macOS redraws the widget, an earlier reading may still be visible. If macOS blocks both saving and deleting the snapshot, the previous file can remain on disk. The widget stops using it after ten minutes. Remove the widget before sharing your screen if that matters.

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| Dotted ring or unavailable allowance | Check Codex sign-in, then click **Refresh**. Some accounts report no weekly window. |
| No plan label | Refresh and check that the CLI reports a supported plan. Older snapshots have no plan field. |
| Widget lags behind the menu | Check the menu selection and make sure only one copy is running. Leave the app running while macOS schedules the redraw. |
| CLI works only in Terminal | The app ignores shell PATH. Use the ChatGPT bundle or a native CLI at `/opt/homebrew/bin/codex` or `/usr/local/bin/codex`. Symlinks must stay under the same installation prefix. Custom Node version managers are unsupported. |

To uninstall, quit the app, remove the widget and move the built app and snapshot to the Trash. Your Codex CLI installation is separate.

## Development

Run these offline checks from the repository root. The build verifies the app and embedded widget signatures.

```sh
mkdir -p build
swiftc UsageSnapshot.swift Tests/main.swift -o build/tests
build/tests
swiftc -D WIDGET_PREVIEW -parse-as-library UsageSnapshot.swift QuotaRing.swift UsageWidget.swift Tests/widget-preview/main.swift -o build/widget-tests
build/widget-tests
bash Tests/switching/run.sh
/usr/bin/python3 -I -m unittest discover -s Tests
bash Tests/test_release.sh
bash build.sh
```

The [model tests](Tests/main.swift) cover thresholds, stale readings, token coverage and cache compatibility. The [helper tests](Tests/test_plan.py) use synthetic quota responses. Keep account data, logs and real usage snapshots out of issue reports.

Codex Usage is an independent project.

The standard build uses local CLIs. Dashboard/upgrade.sh is only for existing dashboard-enabled AI Usage installations with the matching Brave extension and native host. It preserves their extra readers. Monthly totals scan local session logs with Python 3, preferring Homebrew when present. Compressed logs require Python with zstd support.

For dashboard upgrades, update the existing native host with Dashboard/host.py and the existing extension with Dashboard/reader.js, Dashboard/worker.js and Dashboard/claude.js, then reload the extension in Brave. The host accepts earlier reports without plan badges. Dashboard support requires the existing dashboard-enabled installation.
