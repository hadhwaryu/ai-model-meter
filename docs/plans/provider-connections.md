# Provider connections

Update 160e921ac427481f921f12939166bd92 in hadhwaryu/ai-model-meter from main 468ed674db43a57b35b5d17cd83ca5f36e82d03f. The user requested implementation of the discussed connection and recovery flow after selecting providers, plus clearer widget states. Local verification only under the sensitive change exclusion. Human review required for publication. Preserve existing worktrees and user settings. No sign-in on behalf of users, cookie extraction, browser permission changes or new dependencies.

1. Check helper diagnostics with synthetic CLI replies in Tests/test_providers.py. Return bounded reasons for selected tools only in check-usage.py. Never pass raw errors or account data.
2. Test connection states and actions in Tests/switching and Tests/CursorUsageTests.swift. Update AIModelMeter.swift, ProviderChoices.swift, UsageSnapshot.swift and CursorUsage.swift. Surface missing providers even when another is active. Use existing CLI sessions, the opt-in Brave bridge and explicit Cursor connection. Retry transient errors, expose sign-in on evidence and pause disabled tools.
3. Verify clear quota and monthly labels in UsageWidget.swift and QuotaRing.swift with Tests/widget-preview. Document recovery in README.md and docs/providers.md. Run offline suites, signed build, previews and diff checks. Real account consent stays with the user.
