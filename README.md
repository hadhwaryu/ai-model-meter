<img src="docs/images/icon.png" width="80" alt="">

# AI Model Meter for macOS

Check how much AI usage you have left without leaving your Mac’s menu bar. Pin Codex, Claude or Grok Build, or let the app follow recent activity. Add the Overview widget to compare reset windows and monthly tokens.

![Compact Overview with sample Codex, Claude and Grok Build readings](docs/images/overview.png)

*Sample data from the widget tests. The Grok Build ring shows the shared Grok allowance when connected. It does not measure a personal Grok Build quota.*

[Install](#install) · [Release notes](docs/release-notes.md) · [Provider setup](docs/providers.md) · [Privacy](#data-and-privacy) · [Troubleshoot](#troubleshooting) · [Development](#development)

## Install

You need **macOS 14 or later** and a supported provider. The app includes its own runtime. You can use a downloaded build without installing Python, Homebrew, Xcode or Apple’s Command Line Tools.

Check [GitHub Releases](https://github.com/hadhwaryu/ai-model-meter/releases) for a signed build. If there’s no matching app ZIP, [build from source](#install-from-source). GitHub’s automatic source archives contain code only.

1. On an Apple silicon Mac, download `AI-Model-Meter-arm64.zip`. The 1.0 candidate has only been tested on Apple silicon.
2. Double-click the ZIP and drag **AI Model Meter.app** into **Applications**.
3. Open the app and click the ring near the clock. If you’re already signed in to a [supported provider](docs/providers.md), your readings should appear automatically. Otherwise, sign in to the provider and choose **Refresh**.

To verify a download, compare `shasum -a 256 ~/Downloads/AI-Model-Meter-*.zip` with the matching release digest. If macOS blocks the app, report the warning and keep Gatekeeper enabled.

## Choose what to track

Click the menu bar icon to pin a provider. **Automatic** favors usable quotas, then recent increases in consumption, then the number of checks that detected increases over the past week. Hover over the icon to check for another low allowance. If there is no reading, select a provider for setup tips.

<img src="docs/images/menu.png" width="264" alt="Menu showing Automatic selected and 72% of the Codex allowance left">

The Overview widget outlines the selected provider. Green with a **Recent** label indicates increased usage within five minutes. Gray means no recent increase was detected. Activity is measured between checks, so it can miss individual messages. The large widget adds reset details.

<img src="docs/images/expanded.png" width="364" alt="Large Overview showing sample plan labels, usage windows and monthly totals for three providers">

*The menu and widget previews use synthetic readings.*

See [provider setup and limitations](docs/providers.md) for Claude Code status line setup and Grok Build plan support. The app never calculates a reset date from the name of a plan.

## Install from source

The local build uses the macOS 14 SDK or newer and an ad hoc signature. Maintainers can follow the [Developer ID release guide](docs/release.md).

1. For source builds only, run `xcode-select --install` if Apple’s Command Line Tools are missing. The first build downloads a pinned [standalone CPython runtime](https://github.com/astral-sh/python-build-standalone) and verifies its SHA-256 before extraction. Later builds reuse the verified archive in `build/`.
2. Sign in to your provider. The app checks the CLI bundled with ChatGPT in /Applications first, then the Homebrew locations listed below.
3. Build and launch from Terminal.

```sh
git clone https://github.com/hadhwaryu/ai-model-meter.git
cd ai-model-meter
bash build.sh
open "build/AI Model Meter.app"
```

Look near the clock for the ring. Click it and choose **Refresh** to check the first reading.

### Optional Brave dashboard support

For dashboard plans and limits, quit the installed app. Run the following in Terminal. If you installed in your own Applications folder, replace `/Applications` with `$HOME/Applications`.

```sh
"/Applications/AI Model Meter.app/Contents/MacOS/MeterHelper" install
```

In Brave, visit `brave://extensions`, enable developer mode, choose **Load unpacked**, and select the printed folder. Sign in to the Claude and Grok accounts you want to track. Launch the installed app. For an existing setup, quit the previous app, update any login item and Claude status line paths to use the new name, run the same command with `--update` after `install` to replace the old system Python launcher, then reload the extension in Brave.

The extension opens temporary background dashboard tabs every five minutes. It sends plan labels, usage percentages, reset times and product totals to the local native host. It uses your signed-in browser sessions. Dashboard accounts may differ from CLI accounts. Click the extension to retry after a failed Grok report. Remove the extension to stop polling. To remove the bridge, remove only its `local.ai_usage.grok.json` registration under Brave’s NativeMessagingHosts folder, `~/.local/bin/ai-usage-grok`, and the Bridge and Grok Extension folders under `~/Library/Application Support/AI Usage`.

### Add the desktop widget

Right-click the desktop, choose **Edit Widgets**, search for **AI Model Meter**, then choose either size of **Overview**. Keep the menu bar app running. macOS decides when to redraw widgets.

## Read the widget

| Reading | Meaning |
| --- | --- |
| Enterprise | The plan reported by the provider CLI or supported dashboard. The label disappears when the plan is missing, unrecognized or ten minutes old. |
| 18% | Allowance remaining in the displayed window. Green means 31–100%, orange means 10–30%, and red means 0–9%. |
| Resets | The next reported reset in your Mac’s local time. |
| Tokens this month | UTC calendar month to date in Overview. A dash means unavailable. |
| Dotted ring | No usable quota. Expired windows disappear at reset and readings expire after ten minutes. |

The app saves a selection before requesting a widget reload. macOS schedules the redraw. A manual selection stays selected even if that provider has no usable data.

## Data and privacy

```mermaid
flowchart TD
    CLI["Signed-in Codex CLI"] -->|Plan and quotas| App["Menu bar app"]
    Brave["Optional Brave dashboards"] -->|Local reports| App
    Sessions -->|Monthly token totals| App
    App --> Menu["Ring and popover"]
    App -->|Writes usage.json| Cache["Local snapshot"]
    Cache -->|Read only| Widget["Desktop widget"]
```

The app starts the [CLI helper](check-usage.py) on launch, about every two minutes and when you click **Refresh**. It uses the CLI’s existing sign-in. The Codex plan comes from the quota response without a separate account lookup.

The [snapshot](UsageSnapshot.swift) stores the plan type, allowance windows, daily counts, monthly totals, activity and refresh timestamps in `~/Library/Application Support/Codex Usage Monitor/usage.json`. The widget reads that file. The app restricts the folder and file to the current macOS user. It stores no sign-in credentials. The snapshot is unencrypted and visible to processes running as that user.

Optional integrations can also write `claude-limits.json`, `claude-dashboard.json` and `grok.json` beside the snapshot. The Claude status line cache includes a local account fingerprint. Provider tools and signed-in browser tabs may contact their services.

**Monthly coverage** — This Mac includes Codex sessions, archives and subagents across local accounts. Claude Code totals cover local logs only. Claude web is excluded. Grok Build uses a validated dashboard month when the dashboard bridge is installed. The shared Grok allowance is separate from the desktop token count, which excludes terminal usage.

**Switching Codex accounts?** Click **Refresh** after you sign out or switch. Each refresh replaces the snapshot. Missing readings clear instead of carrying over from the previous account. A failed refresh can leave readings unavailable. Until the app refreshes and macOS redraws the widget, an earlier reading may still be visible. If macOS blocks both saving and deleting the snapshot, the previous file can remain on disk. The widget stops using it after ten minutes. Remove the widget before sharing your screen if that matters.

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| Dotted ring or unavailable allowance | Check Codex sign-in, then click **Refresh**. Some accounts report no weekly window. |
| No plan label | Refresh and check that the CLI reports a supported plan. Older snapshots have no plan field. |
| Widget lags behind the menu | Check the menu selection and make sure only one copy is running. Leave the app running while macOS schedules the redraw. |
| CLI works only in Terminal | The app ignores shell PATH. Use the ChatGPT bundle or a native CLI at `/opt/homebrew/bin/codex` or `/usr/local/bin/codex`. Symlinks must stay under the same installation prefix. Custom Node version managers are unsupported. |

To uninstall, quit the app and remove the widget. Disconnect any Claude status line command and [Brave integration](#optional-brave-dashboard-support) you installed. Move the app and its usage files listed above to the Trash. Leave your provider installations and session logs in place.

[Report an issue](https://github.com/hadhwaryu/ai-model-meter/issues) with your macOS version, chip, app build and steps to reproduce. Omit account details, tokens, logs and real snapshots.

## Development

Run these checks from the repository root with Node.js installed for the dashboard tests. After the first runtime download they work offline. The build verifies signatures and tests a relocated copy using synthetic data.

```sh
mkdir -p build
swiftc UsageSnapshot.swift Tests/main.swift -o build/tests
build/tests
swiftc -D WIDGET_PREVIEW -parse-as-library UsageSnapshot.swift QuotaRing.swift UsageWidget.swift Tests/widget-preview/main.swift -o build/widget-tests
build/widget-tests
bash Tests/switching/run.sh
/usr/bin/python3 -I -m unittest discover -s Tests
for test in Tests/*.js; do node "$test" || exit 1; done
bash Tests/test_release.sh
bash build.sh
```

The [model tests](Tests/main.swift) cover thresholds, stale readings, token coverage and cache compatibility. The [helper tests](Tests/test_plan.py) use synthetic quota responses. Keep account data, logs and real usage snapshots out of issue reports.

AI Model Meter is an independent project. The bundled runtime supports Zstandard-compressed monthly logs. Runtime licenses are in the app’s Contents/Resources folder.
