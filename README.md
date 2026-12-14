# AI Model Meter for macOS

Check Codex and Claude limits, shared Grok allowance and Cursor token usage before you start a long task. Pin one provider in the menu bar or let **Automatic** follow recent activity. The desktop widget keeps the others in view.

[Install](#install-from-source) · [Connect providers](#connect-providers) · [Read the widget](#read-the-widget) · [Privacy](#data-and-privacy) · [Troubleshooting](#troubleshooting) · [Development](#development)

<img src="docs/images/overview-compact.png" width="364" alt="Compact Overview with synthetic data. Codex has 43% left this week, Claude has 100% left over five hours and Cursor shows 96% left.">

*Compact Overview · Sample data rendered by the [SwiftUI preview tests](Tests/widget-preview/main.swift).*

**43% left and 8.43M tokens** describe two different things. The ring shows how much of the weekly Codex allowance remains. The number below it counts tokens recorded on this Mac since the start of the UTC month. You can still see a token total when a provider has no usable limit.

## Install from source

This is a local build for **macOS 14 or later**. You need Apple’s Command Line Tools with the macOS 14 SDK or newer and a supported provider. Codex readings require the signed-in Codex CLI. The app uses the developer tools’ Python 3 at runtime. The build signs the app locally. For distribution, see [Developer ID signing and notarization](docs/release.md).

1. Open Terminal. If the developer tools are missing, run `xcode-select --install` and finish the installer.
2. Sign in to your provider. For Codex, confirm the CLI is signed in. The app checks the CLI bundled with ChatGPT in /Applications first, then the Homebrew locations listed below.
3. Build and launch from Terminal.

```sh
git clone https://github.com/hadhwaryu/ai-model-meter.git
cd ai-model-meter
bash build.sh
open "build/AI Model Meter.app"
```

Look near the clock for the ring. Click it and choose **Refresh** to check the first reading.

### Add the desktop widget

Right-click the desktop, choose **Edit Widgets**, search for **AI Model Meter**, then choose either size of **Overview**. Keep the menu bar app running. macOS decides when to redraw widgets.

## Connect providers

Start with one signed-in provider. You can use the menu bar without installing the Brave extension. A plan name alone tells you nothing about the remaining allowance.

| Provider | Where the ring comes from | What the monthly total covers |
| --- | --- | --- |
| Codex | The signed-in CLI reports allowance windows and reset times. | **This Mac** includes local sessions, archives and subagents across accounts. |
| Claude | Use the [Claude Code status line](docs/providers.md#optional-claude-code-limits) or the optional Brave dashboard. | **Code only** counts local Claude Code logs and excludes Claude web. |
| Cursor | The optional Grok dashboard supplies a **shared Grok** weekly limit. The Cursor CLI can report a plan on its own. | **Dashboard** counts Cursor tokens for a validated month. |

The Cursor ring shows a shared allowance. You cannot infer a personal Cursor quota from the Cursor token count. See [provider setup and limitations](docs/providers.md) for supported CLI locations and account matching.

<details>
<summary><strong>Optional Brave dashboard setup, updates and removal</strong></summary>

For dashboard plans and limits, quit the app and place the built **AI Model Meter.app** in `~/Applications`. From this checkout, run

```sh
/usr/bin/python3 -I -S Dashboard/install.py
```

In Brave, visit `brave://extensions`, enable developer mode, choose **Load unpacked**, and select the printed folder. Sign in to the Claude and Grok accounts you want to track. Launch the installed app.

For an existing setup, quit the previous app, update any login item and Claude status line paths to use the new name, run the same installer with `--update`, then reload the extension in Brave.

The extension opens temporary background dashboard tabs every five minutes. It sends plan labels, usage percentages, reset times and product totals to the local native host. It uses your signed-in browser sessions. Dashboard accounts may differ from CLI accounts. Click the extension to retry after a failed Grok report.

Remove the extension to stop polling. To remove the bridge, remove only its `local.ai_usage.grok.json` registration under Brave’s NativeMessagingHosts folder, `~/.local/bin/ai-usage-grok`, and the Bridge and Grok Extension folders under `~/Library/Application Support/AI Usage`.

</details>

## Read the widget

<img src="docs/images/overview-expanded.png" width="364" alt="Expanded Overview with synthetic readings showing reset times, last activity and monthly token totals for each provider.">

*Expanded Overview · Sample data. Two providers show recent activity. The outline marks Codex as selected.*

| Indicator | How to read it |
| --- | --- |
| Solid ring | Allowance remaining. Green means 31–100%, orange 10–30% and red 0–9%. |
| Dotted ring | No usable allowance. A missing reading is different from 0% left. |
| Reset | Timed resets use local time. A date marked UTC is a day supplied by the dashboard. |
| Recent | A mint background and green dot mark a usage increase detected within five minutes. Gray means idle. WidgetKit can pause the pulse. |
| Dash in the token field | The monthly count is unavailable. |

**Pin a provider** to keep it selected even if its readings disappear. Hover over the menu bar icon to check for another low allowance. Codex keeps its weekly ring when available.

**Choose Automatic** to favor providers with usable quotas, then the latest increase within five minutes, then the most polling intervals with increases over the past week while the app was running. Activity reflects changes between checks. It cannot tell you which conversation is open.

## Data and privacy

```mermaid
flowchart TD
    CLI["Signed-in CLIs"] --> Helper["Quota helper"]
    Brave["Optional Brave extension"] -.-> Host["Local native host"]
    Host --> Helper
    Status["Optional Claude status line"] -.-> Helper
    Helper --> App["Menu bar app"]
    Logs["Local logs"] --> Totals["Monthly counter"]
    Totals --> App
    App --> Menu["Menu and ring"]
    App --> File["Local usage.json"]
    File --> Widget["Read-only widget"]
```

The app starts the [CLI helper](check-usage.py) on launch, about every two minutes and when you click **Refresh**. It uses the CLI’s existing sign-in. The Codex plan comes from the quota response without a separate account lookup.

The [snapshot](UsageSnapshot.swift) stores the plan type, allowance windows, daily counts, monthly totals, activity and refresh timestamps in `~/Library/Application Support/Codex Usage Monitor/usage.json`. The widget reads that file. The app restricts the folder and file to the current macOS user. It stores no sign-in credentials. The snapshot is unencrypted and visible to processes running as that user.

The [monthly counter](monthly.py) reads local usage logs. The app saves your selection before requesting a widget reload. macOS schedules the redraw. Expired windows disappear at reset and quota samples age out after ten minutes.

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

AI Model Meter is an independent project. Monthly totals use local logs, preferring Homebrew Python when present. Compressed logs require Python with zstd support.
