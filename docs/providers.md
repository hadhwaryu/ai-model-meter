# Provider data

First launch and **Settings → Providers** check known paths for installed tools and existing integrations. Confirm the tools to monitor, including any that detection missed. This version asks existing users once as well. The app stores the selection in `~/Library/Application Support/Codex Usage Monitor/enabled-providers.json`. Selecting nothing pauses collection. Disabled tools disappear from the menu and widget, and disabling a pin restores Automatic. A check already underway can finish, but its result is discarded.

Refresh checks only enabled tools. Missing limits remain visible as unavailable. Click the status beside a missing provider in the menu to manage it, even if another provider is pinned. **Check connection** retries the saved choices. A timeout triggers automatic retries. A confirmed sign-out offers sign-in. The CLI handles authentication and the meter discards its output. If the browser does not open, run `codex login` or `claude auth login` in Terminal. **Check dashboard access** means the report could not be validated. Verify the signed-in Brave profile and extension before signing in again. Existing Brave users should [update and reload the extension](../README.md#optional-brave-dashboard-support) to stop it from opening tabs for disabled tools. Previously saved provider caches and sign-ins are retained. A desktop app can be detected even if its CLI is absent. The helper only executes trusted binaries in supported locations. A CLI may contact its own service. The helper discards raw CLI responses and never sends your data to a separate monitoring service.

| Source | How the app gets the plan | How it gets limits |
| --- | --- | --- |
| Codex | Codex app server plan type | Reported windows and reset timestamps |
| Claude Code | Signed-in `claude auth status --json` subscription type, when available | Optional status line below |
| Grok Build | `cursor-agent about --format json` subscription tier, when available | Check [Grok Build usage](https://grok.com/dashboard/usage). No personal allowance feed was verified. |

For Claude Code and Grok Build, the helper looks for `claude` and `cursor-agent` in the bin directories under `~/.local`, `/opt/homebrew` and `/usr/local`. Unrecognized or missing tiers remain unavailable. A reported plan alone never supplies a percentage or a reset date.

## Connect a provider

- **Codex** — Sign in with the CLI bundled in ChatGPT or a supported [native CLI installation](../README.md#troubleshooting). Choose **Refresh**.
- **Claude** — Use the status line below for Claude Code or connect the [Brave dashboard](../README.md#optional-brave-dashboard-support).
- **Grok Build** — Use [Cursor usage](../README.md#cursor-usage) for shared weekly limits or the [optional Brave extension](../README.md#optional-brave-dashboard-support) for limits and desktop token counts. A Grok Build CLI plan alone cannot fill the ring.

## Optional Claude Code limits

For **one default Claude Code profile** only. The app never changes Claude settings. To forward [Claude Code status line data](https://code.claude.com/docs/en/statusline), pass a copy of the status line JSON on standard input to the following command. Both examples assume an installation in `/Applications`. Adjust the path if you installed elsewhere. Replace any previous system Python forwarding command when upgrading.

```sh
"/Applications/AI Model Meter.app/Contents/MacOS/MeterHelper" check-usage --claude-statusline
```

If you already have a status line script, you can insert this command before it reads stdin, using macOS Bash or Zsh. It forwards the input to your existing script, which still controls the displayed text.

```sh
exec 0< <(tee >("/Applications/AI Model Meter.app/Contents/MacOS/MeterHelper" check-usage --claude-statusline))
```

Validated rate limits, a receipt timestamp and a SHA-256 fingerprint of the signed-in email and organization ID are written to the private file `~/Library/Application Support/Codex Usage Monitor/claude-limits.json`. The helper ignores custom Claude configuration directories. It does not read conversation files. Status line data does not identify an account. The helper checks the default CLI login on receipt and again on refresh. Missing or mismatched identities suppress cached limits. The fingerprint is a local account identifier, not encryption. Close old sessions before switching accounts because a running session can still send fresh samples for its original login. Remove the forwarding command to disconnect.

When available, the helper accepts five-hour and seven-day limits and a gateway spend limit with a reported daily, weekly or monthly period. It rounds fractional consumption up to a whole percent. Reset dates come from the provider. Refreshing the menu reads the latest sample without extending its lifetime. A status line refresh is not proof of an active conversation.

Tested the CLI command shapes with Claude Code 2.1.330 and `cursor-agent` 2026.10.01-e373342. Limits were tested with synthetic inputs. No live Claude status line was configured.
