# AI Model Meter 1.0 (build 19)

Release candidate for Apple silicon Macs running macOS 14 or later.

## What you can do

- Check remaining usage from the menu bar. Pin Codex, Claude or Grok Build, or let Automatic follow recent usage.
- Compare providers in the medium and large Overview widgets. The large widget adds reset times when available.
- See monthly token totals alongside the allowance for each provider. The totals reset at the start of each UTC month.
- Follow setup tips in the menu if a reading is missing.

## Installation and upgrades

Once a signed download is available, extract `AI-Model-Meter-arm64.zip`, drag **AI Model Meter** into **Applications** and open it. Look for the ring near the clock. The app bundles its own runtime, including support for compressed session logs.

Quit older copies before replacing them. If you use the optional integrations, update the [Claude Code forwarding command](providers.md#optional-claude-code-limits) and rerun the [Brave installer](../README.md#optional-brave-dashboard-support) with `--update`. Check any login item still pointing at the old app.

## Coverage and limits

Provider accounts and clients are separate. Codex requires a supported signed-in CLI. Claude Code token totals exclude web chats. The Grok Build ring shows the Grok allowance shared across products. Monthly tokens cover the desktop app only. Browser and CLI accounts can differ.

Keep the app running for fresh data. macOS schedules widget redraws. A dotted ring means the allowance is unavailable. [Read about local data and privacy](../README.md#data-and-privacy).
