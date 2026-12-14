# Provider rings
User requested application of recommendations and testing before merge. Based on draft #10.
1. check-usage.py and Tests — fixture-test trusted CLI discovery, allowlisted plans and Claude rate limits. Accept missing providers and isolate failures.
2. UsageSnapshot.swift and Tests/main.swift — test independent expiry, daily, weekly, calendar month, pinning and observed activity. No fabricated percentages or account carryover.
3. CodexUsage.swift and UsageWidget.swift — test rendering with fixtures, keep original badge and widget and add adaptive ring layouts. Run README checks, signed build and review. No publishing or merge.

## Local verification
Checked the packaged helper with installed providers. Codex supplied quota data and Claude supplied a plan. Grok Build supplied neither in this environment. See docs/providers.md for versions and setup. Rendered five SwiftUI fixtures. Verified the local signed build, Swift model tests, Python tests, offline release checks and working-directory secret scan. Live gallery installation, Claude forwarding and hosted CI remain untested. Selection is shared across Single and Detailed. Recent usage is measured from changes between polls during this run.

Review follow-up tests cover same-tier account changes, malformed Codex fields and automatic versus pinned selection at expiry. The private Claude cache includes an account fingerprint. Only one default Claude profile at a time is supported.
