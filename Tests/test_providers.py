import json
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "check-usage.py"))
now = 1800000000
window = {"used_percentage": 44.1, "resets_at": now + 123}


class ProviderTests(unittest.TestCase):
    def test_independent_windows_and_spend_cycle(self):
        for period in ("daily", "weekly", "monthly"):
            limits = {"five_hour": window, "seven_day": window,
                      "spend_limit": dict(window, period=period)}
            quotas = helper["claude_quotas"](limits, now)
            self.assertEqual([q["windowDurationMins"] for q in quotas[:2]], [300, 10080])
            self.assertEqual(quotas[2]["period"], period)
            self.assertEqual(quotas[2]["meter"], "Spend")
            self.assertEqual(quotas[2]["usedPercent"], 45)
            self.assertEqual(quotas[2]["resetsAt"], now + 123)

    def test_untrusted_and_expired_inputs(self):
        for value in [True, None, -1, 101, float("nan"), "50", {}]:
            self.assertEqual(helper["claude_quotas"](
                {"five_hour": dict(window, used_percentage=value)}, now), [])
        self.assertEqual(helper["claude_quotas"]({"seven_day": window}, now + 123), [])

    def test_private_cache(self):
        account = {"loggedIn": True, "email": "test@example.org", "orgId": "one"}
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "private" / "limits.json"
            data = {"transcript_path": "private", "rate_limits": {"five_hour": window}}
            helper["store_limits"](path, data, now, account)
            self.assertNotIn("private", path.read_text())
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(helper["load_limits"](path, now, account), (now, helper["claude_quotas"](data["rate_limits"], now)))
            for date in (now - 1, now + 600):
                self.assertEqual(helper["load_limits"](path, date, account), (None, []))
            path.chmod(0o644)
            self.assertEqual(helper["load_limits"](path, now, account), (None, []))

    def test_claude_usage_requires_sign_in_and_keeps_timestamp(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "private" / "limits.json"
            helper["store_limits"](path, {"rate_limits": {"five_hour": window}}, now, {"loggedIn": True, "email": "private", "orgId": "one"})
            overrides = {"find_agent": lambda name: Path("/mock"), "LIMITS": path}
            for signed_in in (True, False):
                reply = {"loggedIn": signed_in, "subscriptionType": "max", "email": "private", "orgId": "one"}
                report = subprocess.CompletedProcess([], 0, json.dumps(reply))
                with patch.dict(helper["discover"].__globals__, overrides), patch("time.time", return_value=now + 1):
                    with patch("subprocess.run", return_value=report):
                        result = helper["discover"](True)
                self.assertEqual(result[0], {"name": "Codex", "quotas": []})
                self.assertEqual(result[1].get("observedAt"), now if signed_in else None)
                self.assertEqual(bool(result[1]["quotas"]), signed_in)
                self.assertNotIn("private", json.dumps(result))

    def test_plan_only_and_isolation(self):
        reports = [subprocess.TimeoutExpired("claude", 4),
                   subprocess.CompletedProcess([], 0, json.dumps({"subscriptionTier": "pro", "userEmail": "secret"}))]
        with patch.dict(helper["discover"].__globals__, {"find_agent": lambda name: Path("/mock")}):
            with patch("subprocess.run", side_effect=reports):
                providers = helper["discover"](False)
        self.assertEqual(providers, [{"name": "Claude", "quotas": []},
                                     {"name": "Cursor", "plan": "Pro", "quotas": []}])

    def test_connection_issues_do_not_expose_account_or_guess_expiry(self):
        for response, reason in [
            (subprocess.CalledProcessError(1, "claude", '{"loggedIn":false,"email":"private"}'), "signedOut"),
            (subprocess.TimeoutExpired("claude", 5), "retry"),
            (subprocess.CompletedProcess([], 0, '{"loggedIn":true,"email":"private"}'), "setup"),
        ]:
            issues = {}
            with patch.dict(helper["discover"].__globals__, {"find_agent": lambda name: Path("/mock"),
                                                            "load_limits": lambda *args: (None, [])}), \
                    patch("subprocess.run", side_effect=[response]):
                rows = helper["discover"](False, ["Claude"], issues)
            self.assertEqual(issues, {"Claude": reason})
            self.assertNotIn("private", json.dumps(rows))

    def test_sign_in_is_explicit_selected_and_bounded(self):
        login = helper["sign_in"]
        with patch.dict(login.__globals__, {"find_agent": lambda name: Path("/mock/claude"),
                                           "find_codex": lambda: Path("/mock/codex")}), \
                patch("subprocess.run", return_value=subprocess.CompletedProcess([], 0)) as run:
            self.assertFalse(login("Claude", ["Codex"]))
            self.assertFalse(login("Cursor", ["Cursor"]))
            run.assert_not_called()
            self.assertTrue(login("Claude", ["Claude"]))
            self.assertEqual(run.call_args.args[0], [Path("/mock/claude"), "auth", "login"])
            self.assertEqual(run.call_args.kwargs["stdout"], subprocess.DEVNULL)
            self.assertTrue(login("Codex", ["Codex"]))
            self.assertEqual(run.call_args.args[0], [Path("/mock/codex"), "login"])
            self.assertLessEqual(run.call_args.kwargs["timeout"], 180)
            run.side_effect = subprocess.TimeoutExpired("codex", 180)
            self.assertFalse(login("Codex", ["Codex"]))

    def test_codex_requires_positive_sign_out_evidence(self):
        with patch("subprocess.run") as run:
            for code, message, expected in [(1, b"Not logged in", "signedOut"),
                                            (1, b"failed", "retry"), (0, b"Logged in", "retry")]:
                run.return_value = subprocess.CompletedProcess([], code, stderr=message)
                self.assertEqual(helper["codex_issue"](Path("/mock"), {}), expected)
            run.reset_mock()
            self.assertEqual(helper["codex_issue"](None, {}), "setup")
            self.assertEqual(helper["codex_issue"](Path("/mock"), {"quotas": []}), "noLimits")
            run.assert_not_called()

    def test_plans(self):
        self.assertEqual(helper["agent_plan"]("Claude", {"loggedIn": True, "subscriptionType": "max"}), "Max")
        self.assertIsNone(helper["agent_plan"]("Claude", {"loggedIn": False, "subscriptionType": "pro"}))
        self.assertIsNone(helper["agent_plan"]("Cursor", {"subscriptionTier": "secret"}))

    def test_same_plan_account_switch(self):
        account = {"loggedIn": True, "email": "one@example.org", "orgId": "team", "subscriptionType": "max"}
        other = dict(account, email="two@example.org")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "private" / "limits.json"
            data = {"rate_limits": {"five_hour": window}}
            helper["store_limits"](path, data, now, account)
            self.assertNotIn("example.org", path.read_text())
            self.assertTrue(helper["load_limits"](path, now, account)[1])
            for changed in (other, {}, dict(account, orgId="other")):
                self.assertEqual(helper["load_limits"](path, now, changed), (None, []))
