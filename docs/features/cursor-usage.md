# Cursor usage in AI Model Meter (proposed)
1. Start without provider navigation. Let users open Cursor usage in Brave or explicitly sign in within the app. Test launch and Google redirect routing.
2. Only read the weekly percentage and UTC reset from the Grok usage page. Use WebKit's isolated session. Never forward login requests, tokens or cookies to Brave. Test with WebKit fixtures and verify the fixed dashboard destination on a Mac.
3. Publish fresh shared limits to the menu and widget without requiring terminal reports, other providers or an extension. Keep browser and native sources distinct. Test expiry and disconnection with persisted snapshots.
4. Preserve automatic browser retries after failures. Test missing and inconsistent terminal reports with the worker harness.
No provider API changes, inferred personal limits, or automatic transfer of a browser session. Manual acceptance includes comparing a signed-in dashboard with the displayed quota.
