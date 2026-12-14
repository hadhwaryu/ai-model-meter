# Show the Codex plan

Local update only. Preserve the original checkout. Security review is read-only.

1. Test check-usage.py with synthetic quota replies. Forward only the Codex plan type, including legacy replies. Ignore missing fields and other meters.
2. Test UsageSnapshot.swift with old caches, known and unknown plans and stale data in Tests/main.swift. Update CodexUsage.swift and UsageWidget.swift to show a compact plan name in both widget sizes, the popover and menu description. Never infer a plan from usage. Verify native layouts and the signed local build.
3. Reorganize README.md around first-time installation, previews, data flow, privacy and troubleshooting. Check links and commands. Report security findings separately without publishing or changing CI.

First complete the pending popover on main, retaining partial token coverage and per-window stale checks. Test, independently review and push that commit before plan work per user direction.

## Release preparation follow-up

User authorized fixing the reported security issues, testing and pushing the combined changes. No merge, public release or Apple submission. Preserve the original checkout.

- Restrict helper discovery to known installation roots, validate permissions and symlinks and isolate subprocess environments. Test rejected paths and legitimate installs in Python.
- Replace snapshots on every response so partial data and sign-out cannot inherit another account's readings. Test private storage, expiration and failure handling in Swift. Check widget and menu builds.
- Prepare opt-in Developer ID signing and notarization in release.sh and docs/release.md. Test offline with missing and simulated credentials. Rerun all checks and require independent review before push.

- User approved CI changes. Pin checkout and verify the scanner archive before extraction. Run helper and mocked release checks on macOS.
