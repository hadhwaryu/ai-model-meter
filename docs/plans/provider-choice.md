# Provider selection
Session e2d5b0fa3f574ef48f5d58cc7c072fe2. User requested applying the hybrid provider proposal on current hadhwaryu/ai-model-meter main 7987575ba324f89e0900e3043a3180b99fb113f3, including delivery. Publish and correct through CI. Human merge required for collection preferences and missing protected operator. Exclude existing PRs, new authentication methods, CI changes and release distribution.
- Lead owns AIModelMeter.swift, setup UI, saved choices, helper invocation, switching tests and docs. Verify onboarding, migration, selection races, disabled pins, menu renders and refresh.
- Collector worker owns Python readers and dashboard bridge with offline tests. Verify disabled sources never start and temporary failures retry.
- Widget worker owns UsageSnapshot.swift and UsageWidget.swift with model and preview tests. Verify stable selected rows and layouts for zero through three.
- Persist a JSON array of Codex, Claude, Cursor IDs in Library/Application Support/Codex Usage Monitor/enabled-providers.json and optional enabledProviders in snapshots. Preserve legacy unconfigured data semantics. Run full suites, package and scan, then independent review.
