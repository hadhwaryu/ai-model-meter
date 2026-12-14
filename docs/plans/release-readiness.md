# Direct download preparation

User requested publication readiness and README checks for hadhwaryu/ai-model-meter on main at 536ed81869fcb4a5e393de74ec55fdb6c3b4aea6, session 4876c53adcb74da1aaab4cbc321e8c75. Verify locally. No upload, release, merge, licensing or account changes.

1. Add an offline release rehearsal to release.sh and Tests/test_release.sh. Prove it checks the packaged app without calling Apple and catches mismatched metadata. Preserve the explicit submission path.
2. Refresh README.md and docs/release.md for download, prerequisites, Apple setup and acceptance. Check links, offline suites, build, signatures and secret scans. Real notarization and a second Mac remain release gates.

## Release candidate

The user subsequently requested a new build and publication. Prepare 1.0 build 20 for main at 4d8a0dd5d74b328891a99092da2a41de47530781. Include the bundled runtime, setup guidance, icon and Grok Build branding. Check matching metadata, rendered menus and widgets, offline tests, release rehearsal, archive integrity and secret scans. Publish the independently reviewed source through a PR. Keep human merge, signing, notarization and second-Mac acceptance gates in place.

## PR 18 runner capacity

The user approved switching the required macOS job to macOS 26 and adding an Apple Silicon fallback. On a capacity failure, rerun the job in GitHub Actions to use macOS 15. New runs start on macOS 26. Both paths must run the same tests and signed build under the original check name. Check the workflow against its parent, run the local suites, independently review and publish the correction against main 203c750. Human merge remains required.
