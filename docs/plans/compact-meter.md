# Compact meter

Session 0976bb30ba0d42fcaffb960655753df6 targets hadhwaryu/ai-model-meter main at 24216458740a546b2963577b1574a5343e8b5536. The user requested implementation of the menu-first design with a percentage in the ring and the latest provider behavior. Standing instructions cover publication, corrections and eligible protected merge only. No changes to authentication, storage, widget data, installation or release settings. A human must merge without a verified operator.

1. In AIModelMeter.swift route widget activity and reopen to one transient popover. Use a separate reusable Settings window for provider setup and recovery. Verify routing and settings with synthetic switching tests.
2. Simplify the dropdown, expose reset and provider percentages, and label the template ring. Test the rendered center at zero, single, double and triple digits and inspect previews. Keep missing values distinct.
3. Update README and menu preview, verify documented suites and relocated build. Require independent review and CI.
