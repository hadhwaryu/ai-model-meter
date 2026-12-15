import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "check-usage.py"))
now = 1800000000  # Jan 15, 2027 UTC
cursor = dict(observedAt=now, cursor=0, build=100, used=47, reset="Jan 21, 2027",
              month="2027-01", plan="Pro+")
window = dict(used_percentage=50, resets_at=now + 10)
claude = dict(observedAt=now, claude=dict(five_hour=window, seven_day=dict(window, resets_at=None)),
              plan="Max 5x")


class DashboardTests(unittest.TestCase):
    def test_cursor_week_and_month(self):
        parse = helper["grok_reading"]
        report = parse(cursor, now)
        self.assertEqual((report["cursorTokens"], report["buildTokens"]), (0, 100))
        self.assertEqual((report["plan"], report["tokenMonth"]), ("Pro+", "2027-01"))
        self.assertEqual(report["quotas"], [dict(meter="Grok shared", windowDurationMins=10080,
                                               usedPercent=47, resetDay="Jan 21, 2027 UTC")])
        for change in (dict(cursor=True), dict(build=2**53), dict(used=101),
                       dict(reset="Jan 14, 2027"), dict(reset="Jan 25, 2027"), dict(reset=[])):
            self.assertIsNone(parse(dict(cursor, **change), now))
        for month in ([], "2026-12"):
            self.assertIsNone(parse(dict(cursor, month=month), now)["tokenMonth"])

    def test_cursor_without_terminal(self):
        report = helper["grok_reading"](dict(cursor, build=None), now)
        self.assertIsNone(report["buildTokens"])
        self.assertEqual(report["cursorTokens"], 0)
        self.assertEqual(report["quotas"][0]["usedPercent"], 47)

    def test_claude_independent_reset(self):
        parse = helper["claude_dashboard"]
        self.assertEqual(len(parse(claude, now)["quotas"]), 2)
        self.assertEqual(parse(claude, now + 10)["quotas"],
                         [dict(usedPercent=50, windowDurationMins=10080, resetsAt=None)])
        for bad in (dict(window, used_percentage=False), dict(window, resets_at=now+86400),
                    dict(window, extra="x"), None):
            self.assertIsNone(parse(dict(claude, claude=dict(claude["claude"], five_hour=bad)), now))

    def test_expiry_and_provider_specific_plans(self):
        for name, data, foreign in (("claude_dashboard", claude, "Pro+"),
                                    ("grok_reading", cursor, "Max 5x")):
            parse = helper[name]
            for stamp in (now - 600, now + 1, True, float("nan")):
                self.assertIsNone(parse(dict(data, observedAt=stamp), now))
            for plan in (foreign, [], "untrusted"):
                self.assertIsNone(parse(dict(data, plan=plan), now)["plan"])

    def test_private_cache(self):
        with tempfile.TemporaryDirectory() as tmp, patch("time.time", return_value=now):
            path = Path(tmp) / "report.json"

            def read():
                return helper["read_dashboard"](path, helper["grok_reading"])

            unavailable = {"dashboardUnavailable": True}
            self.assertIsNone(read())
            path.write_text(json.dumps(cursor))
            path.chmod(0o644)
            self.assertEqual(read(), unavailable)
            path.chmod(0o600)
            self.assertEqual(read()["plan"], "Pro+")
            target = path.rename(path.with_suffix(".other"))
            path.symlink_to(target)
            self.assertEqual(read(), unavailable)
            path.unlink()
            for payload in ("{", "{}", json.dumps(cursor) + " " * 1024):
                path.write_text(payload)
                path.chmod(0o600)
                self.assertEqual(read(), unavailable)

    def test_cli_fallback_and_browser_override(self):
        merge = helper["merge_dashboard"]
        cli = dict(name="Claude", plan="Pro", quotas=[dict(usedPercent=25)])
        rows = [cli.copy()]
        merge(rows, "Claude", {"dashboardUnavailable": True})
        self.assertEqual(rows, [cli])
        report = helper["claude_dashboard"](claude, now)
        merge(rows, "Claude", report)
        self.assertEqual(rows, [dict(report, name="Claude", cliPlan="Pro")])
        merge(rows, "Cursor", None)
        self.assertEqual(len(rows), 1)
        merge(rows, "Cursor", helper["grok_reading"](cursor, now))
        self.assertEqual(rows[1]["name"], "Cursor")
