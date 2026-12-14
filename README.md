# Codex Usage for macOS

Check your Codex plan, weekly allowance and next reset from the desktop. The menu bar ring shows **how much you have left**. Click it for all allowance windows, today’s tokens and a manual refresh.

![Small light and medium dark widgets showing the Enterprise plan, 18% remaining and 372K tokens reported across three days](docs/images/plan-widgets.png)

*SwiftUI previews with sample data. The small widget stacks the readings. The medium widget puts them side by side.*

[Install](#install-from-source) · [Read the widget](#read-the-widget) · [Privacy](#data-and-privacy) · [Troubleshoot](#troubleshooting) · [Development](#development)

## Choose what to track

The original Codex widgets stay available. Add **Single** for one ring, **Detailed** for up to three limits, or **Overview** for a stable column per detected provider. Overview expands to show limits when there is just one provider. The percentage is the allowance left. Each reset is shown in local time. A dotted ring means the provider did not supply a usable limit.

Click the menu bar ring to see the plan, all reported limits and their warnings. Choose a provider to pin it for the menu, Single and Detailed. Choose **Automatic** to follow recent increases in reported consumption. The app favors providers with usable quotas, then the latest increase within five minutes, then the number of polling intervals with increases over the past week while running. History stays in memory. This detects changes between checks, not individual messages or live sessions. Codex keeps its weekly ring when available. A warning beside the ring flags another low limit.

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

Right-click the desktop, choose **Edit Widgets**, search for **Codex Usage**, then add **Small** or **Medium**. Keep the menu bar app running. macOS decides when to redraw widgets.

## Read the widget

| Reading | Meaning |
| --- | --- |
| Enterprise | The plan reported by the CLI. The label disappears when the plan is missing, unrecognized or ten minutes old. |
| 18% | Weekly allowance remaining. Green means 26–100%, orange means 10–25%, and red means 0–9%. |
| Resets | The next reported reset in your Mac’s local time. |
| 372K · 3/7 days | 372,000 tokens across three reported days in the last seven, including today in the window. Missing days do not count as zero. |
| Stale | An allowance has reached its reset time. The widget drops readings ten minutes after the last successful refresh. |

Hover over the menu bar ring for the plan and allowance status. Click for exact token totals and individual quota warnings. Tokens and allowance update independently. A token count cannot tell you which plan you have.

## Data and privacy

```mermaid
flowchart LR
    CLI["Signed-in Codex CLI"] -->|Plan and quotas| App["Menu bar app"]
    CLI -->|Daily token counts| App
    App --> Menu["Ring and popover"]
    App -->|Writes usage.json| Cache["Local snapshot"]
    Cache -->|Read only| Widget["Desktop widget"]
```

The app starts the [CLI helper](check-usage.py) on launch, about every two minutes and when you click **Refresh**. It uses the CLI’s existing sign-in. The Codex plan comes from the quota response without a separate account lookup.

The [snapshot](UsageSnapshot.swift) stores the plan type, allowance windows, daily counts and refresh timestamps in `~/Library/Application Support/Codex Usage Monitor/usage.json`. The widget reads that file. The app restricts the folder and file to the current macOS user. It stores no sign-in credentials. The snapshot is unencrypted and visible to processes running as that user.

**Switching Codex accounts?** Click **Refresh** after you sign out or switch. Each refresh replaces the snapshot. Missing readings clear instead of carrying over from the previous account. A failed refresh clears both readings. Until the app refreshes and macOS redraws the widget, an earlier reading may still be visible. If macOS blocks both saving and deleting the snapshot, the previous file can remain on disk. The widget stops using it after ten minutes. Remove the widget before sharing your screen if that matters.

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| Dotted ring or unavailable allowance | Check Codex sign-in, then click **Refresh**. Some accounts report no weekly window. |
| No plan label | Refresh and check that the CLI reports a supported plan. Older snapshots have no plan field. |
| Widget lags behind the menu | Check the popover’s update time. Leave the app running while macOS schedules the redraw. |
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
/usr/bin/python3 -I -m unittest discover -s Tests
bash Tests/test_release.sh
bash build.sh
```

The [model tests](Tests/main.swift) cover thresholds, stale readings, token coverage and cache compatibility. The [helper tests](Tests/test_plan.py) use synthetic quota responses. Keep account data, logs and real usage snapshots out of issue reports.

Codex Usage is an independent project.
