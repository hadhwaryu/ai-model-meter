# AI Model Meter

The user requested the full rename everywhere and immediate implementation. Session b2e7da9ee848417ca0cb8ea9b98f2ea8 in hadhwaryu/ai-model-meter starts from main a2ec39b. Use Build 17 at c629d53 from PR #15 per user direction. After Build 17 landed on main in 0f06e34, the requested delivery is a separate reviewed PR. Leave it open.

1. Check the bundle names and release fixture first. Rename Swift sources, app, widget, dashboard labels, metadata and build and release paths together. Pass native tests and verify signed bundles and archive naming.
2. Update upgrade paths and current documentation. Verify existing dashboard installations can update without changing provider names, storage, widget kinds or registration IDs.
3. The user extended the rename to GitHub, the local project directory and the installed app. Verify the new clone URL, linked checkouts, app process and widget registration. Keep PR #16 open.
