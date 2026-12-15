<img src="docs/images/icon.png" width="80" alt="">

# AI Model Meter for macOS

Check Codex and Claude limits, shared Grok allowance and Grok Build token usage before you start a long task. Pin one provider in the menu bar or let **Automatic** follow recent activity. The desktop widget keeps the others in view.

[Install](#install) · [Release notes](docs/release-notes.md) · [Connect providers](#connect-providers) · [Read the widget](#read-the-widget) · [Privacy](#data-and-privacy) · [Troubleshooting](#troubleshooting) · [Development](#development)

<img src="docs/images/overview-compact.png" width="364" alt="Compact Overview with synthetic data. Codex has 43% left this week, Claude has 100% left over five hours and Grok Build shows 96% left.">

*Compact Overview · Sample data rendered by the [SwiftUI preview tests](Tests/widget-preview/main.swift).*

**43% left and 8.43M tokens** describe two different things. The ring shows how much of the weekly Codex allowance remains. The number below it counts tokens recorded on this Mac since local midnight. You can still see a token total when a provider has no usable limit.

Open the menu bar ring to compare **Today**, **Last 7 days** (the trailing 168 hours) and **This month** (UTC) for Codex or Claude Code. Grok Build reports only the monthly count. Counts use K for thousands, M for millions and B for billions, always with two decimal places. For example, 1,234,567,890 tokens appears as **1.23B**. Counts under 1,000 stay exact.

## Install

You need **macOS 14 or later** and a supported provider. The app includes its own runtime. You can use a downloaded build without installing Python, Homebrew, Xcode or Apple’s Command Line Tools.

Check [GitHub Releases](https://github.com/hadhwaryu/ai-model-meter/releases) for a signed build. If there’s no matching app ZIP, [build from source](#install-from-source). GitHub’s automatic source archives contain code only.

1. On an Apple silicon Mac, download `AI-Model-Meter-arm64.zip`. The 1.0 candidate has only been tested on Apple silicon.
2. Double-click the ZIP and drag **AI Model Meter.app** into **Applications**.
3. Open the app and click the ring near the clock. If you’re already signed in to a [supported provider](docs/providers.md), your readings should appear automatically. Otherwise, sign in to the provider and choose **Refresh**.

To verify a download, compare `shasum -a 256 ~/Downloads/AI-Model-Meter-*.zip` with the matching release digest. If macOS blocks the app, report the warning and keep Gatekeeper enabled.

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

### Add the desktop widget

Right-click the desktop, choose **Edit Widgets**, search for **AI Model Meter**, then choose either size of **Overview**. Click the widget to open the same dropdown as the menu bar ring. The number inside the ring is the percentage remaining. Keep the menu bar app running. macOS decides when to redraw widgets.

## Connect providers

On first launch, confirm which tools to check. AI Model Meter suggests tools found in known app, CLI and integration locations on your Mac. Detection does not sign you in. Choose **Continue** to start checking usage.

Open **Settings → Providers** to change the list or check for new tools. Turn every provider off to pause. One selection gets a single large ring. Two or three share the widget. **Automatic** and pinning appear with multiple selections. If a reading expires, the provider stays visible while the app retries.

Select the tools you use. The meter checks existing connections first. Click the connection status beside a provider in the menu or choose **Settings → Providers → Manage**. **Check connections** retries saved selections. A failed refresh alone does not mean your login expired.

**Sign in** starts the selected provider’s CLI login. Complete it in your browser. For Claude limits, use the status line or choose **Connect Brave**. Confirm the local installation, then enable the unpacked extension in Brave as described below. Only the extension can send readings from your Brave session. **Update Brave integration** runs the bundled updater and requires reloading the extension.

Start with one signed-in provider. You can use the menu bar without installing the Brave extension. A plan name alone tells you nothing about the remaining allowance.

| Provider | Where the ring comes from | What the token count covers |
| --- | --- | --- |
| Codex | The signed-in CLI reports allowance windows and reset times. | **This Mac** includes local sessions, archives and subagents across accounts. |
| Claude | Use the [Claude Code status line](docs/providers.md#optional-claude-code-limits) or the optional Brave dashboard. | **Code only** counts local Claude Code logs and excludes Claude web. |
| Grok Build | The optional Grok dashboard supplies a **shared Grok** weekly limit. The Grok Build CLI can report a plan on its own. | **Dashboard** counts desktop tokens for a validated month, excluding terminal usage. |

The Grok Build ring shows a shared allowance. You cannot infer a personal Grok Build quota from the Grok Build token count. See [provider setup and limitations](docs/providers.md) for supported CLI locations and account matching.

### Cursor usage

Open **Settings → Providers → Manage Cursor / Grok Build…**. No other provider needs to be connected.

- **View dashboard in Brave** opens Cursor’s usage page with your browser session. Cursor may redirect to Grok. Viewing the dashboard requires no extension and does not send a reading back to the app.
- **Cursor sign-in for weekly limits…** opens a separate in-app session. Use email for the shared weekly ring. Google opens Brave for viewing only. After a successful reading, you can close the window. AI Model Meter checks every five minutes while running. After a successful in-app reading, checks resume on launch while Grok Build stays enabled. Disabling it stops background checks. Reopen Cursor sign-in to resume after enabling it again. Choose **Disconnect** to clear this in-app session.

The in-app reader expects the shared weekly meter and UTC reset. It cannot show legacy monthly pools. A fresh in-app reading replaces the extension’s Cursor row, including its plan and token totals, so the app never combines accounts. When the reading expires or you disconnect, the next refresh can use the optional extension again.

### Optional Brave dashboard support

<details>
<summary><strong>Optional Brave dashboard setup, updates and removal</strong></summary>

For dashboard plans and limits, quit the installed app. Run the following in Terminal. If you installed in your own Applications folder, replace `/Applications` with `$HOME/Applications`.

```sh
"/Applications/AI Model Meter.app/Contents/MacOS/MeterHelper" install
```

In Brave, visit `brave://extensions`, enable developer mode, choose **Load unpacked**, and select the printed folder. Sign in to the Claude and Grok accounts you want to track. Launch the installed app. For an existing setup, quit the previous app, update any login item and Claude status line paths to use the new name, run the same command with `--update` after `install` to replace the old system Python launcher, then reload the extension in Brave.

The extension opens temporary background dashboard tabs every five minutes. It sends plan labels, usage percentages, reset times and product totals to the local native host. It uses your signed-in browser sessions. Dashboard accounts may differ from CLI accounts. The updated extension checks your selection before opening dashboard tabs and retries failed reports every five minutes. Existing users must run the installer with `--update` and reload the extension in Brave. Older copies can still open tabs for disabled providers. Click the extension for an immediate retry. An unavailable terminal report no longer blocks desktop usage. Remove the extension to stop polling. To remove the bridge, remove only its `local.ai_usage.grok.json` registration under Brave’s NativeMessagingHosts folder, `~/.local/bin/ai-usage-grok`, and the Bridge and Grok Extension folders under `~/Library/Application Support/AI Usage`.

</details>

## Read the widget

<img src="docs/images/menu.png" width="264" alt="Menu showing Automatic selected and 72% of the Codex allowance left">

<img src="docs/images/overview-expanded.png" width="364" alt="Expanded Overview with synthetic readings showing reset times, last activity and daily Codex and Claude counts and the monthly Grok Build count.">

*Expanded Overview · Sample data. Two providers show recent activity. The outline marks Codex as selected.*

| Indicator | How to read it |
| --- | --- |
| Solid ring | Allowance remaining. Green means 31–100%, orange 10–30% and red 0–9%. |
| Dotted ring | No usable allowance. A missing reading is different from 0% left. |
| Reset | Timed resets use local time. A date marked UTC is a day supplied by the dashboard. |
| Recent | A mint background and green dot mark a usage increase detected within five minutes. Gray means idle. WidgetKit can pause the pulse. |
| Dash in the token field | The token count is unavailable. |

**Pin a provider** to keep it selected even if its readings disappear. Hover over the menu bar icon to check for another low allowance. Codex keeps its weekly ring when available.

**Choose Automatic** to favor providers with usable quotas, then the latest increase within five minutes, then the most polling intervals with increases over the past week while the app was running. Activity reflects changes between checks. It cannot tell you which conversation is open.

## Data and privacy

<img src="docs/images/architecture.svg" width="764" alt="Codex, Claude Code and Grok Build supply readings through CLI tools and optional integrations. The app combines these readings with token counts from local logs, updates the menu bar and saves usage.json for the compact and expanded widgets.">

The app starts the [CLI helper](check-usage.py) on launch, about every two minutes and when you click **Refresh**. It uses the CLI’s existing sign-in. The Codex plan comes from the quota response. If that response is missing, the helper checks CLI login status.

The [snapshot](UsageSnapshot.swift) stores the plan type, allowance windows, daily, seven-day and monthly totals, activity and refresh timestamps in `~/Library/Application Support/Codex Usage Monitor/usage.json`. The widget reads that file. The app restricts the folder and file to the current macOS user. It stores no sign-in credentials. The snapshot is unencrypted and visible to processes running as that user.

Optional integrations can also write `claude-limits.json`, `claude-dashboard.json` and `grok.json` beside the snapshot. The Claude status line cache includes a local account fingerprint. Provider tools and signed-in browser tabs may contact their services.

The [token counter](monthly.py) reads local usage logs. The app saves your selection before requesting a widget reload. macOS schedules the redraw. Expired windows disappear at reset and quota samples age out after ten minutes.

**Switching Codex accounts?** Click **Refresh** after you sign out or switch. Each refresh replaces the snapshot. Missing readings clear instead of carrying over from the previous account. A failed refresh clears both readings. Until the app refreshes and macOS redraws the widget, an earlier reading may still be visible. If macOS blocks both saving and deleting the snapshot, the previous file can remain on disk. The widget stops using it after ten minutes. Remove the widget before sharing your screen if that matters.

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| Dash or unavailable allowance | Click the affected provider’s status in the menu and check its connection. Some accounts report no weekly window. |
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
# Optional on a Mac with a desktop session
build/switch-tests --windows
/usr/bin/python3 -I -m unittest discover -s Tests
for test in Tests/*.js; do node "$test" || exit 1; done
bash Tests/test_release.sh
bash build.sh
```

The [model tests](Tests/main.swift) cover thresholds, stale readings, token coverage and cache compatibility. The [helper tests](Tests/test_plan.py) use synthetic quota responses. Keep account data, logs and real usage snapshots out of issue reports.

AI Model Meter is an independent project. The bundled runtime supports Zstandard-compressed monthly logs. Runtime licenses are in the app’s Contents/Resources folder.
