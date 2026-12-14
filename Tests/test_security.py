import json
import os
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "check-usage.py"))


class DiscoveryTests(unittest.TestCase):
    def test_executable_policy(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            prefix = root / "brew"
            prefix.mkdir()
            target = prefix / "codex"
            target.write_text("fixture")
            target.chmod(0o755)
            check = helper["trusted_executable"]
            self.assertEqual(check(target, prefix), target)
            alias = prefix / "alias"
            alias.symlink_to(target)
            self.assertEqual(check(alias, prefix), target)
            target.chmod(0o777)
            self.assertIsNone(check(alias, prefix))
            target.chmod(0o644)
            self.assertIsNone(check(target, prefix))
            outside = root / "other"
            outside.touch(mode=0o755)
            target.unlink()
            target.symlink_to(outside)
            self.assertIsNone(check(target, prefix))
            self.assertIsNone(check(prefix, prefix))

    limits = {"rateLimits": {"planType": "plus", "primary": {"usedPercent": 24}}}
    usage = {"dailyUsageBuckets": [{"startDate": "2026-12-14", "tokens": 19}]}

    def offline_result(self, limits, usage):
        with tempfile.TemporaryDirectory() as tmp:
            server = Path(tmp) / "fixture"
            server.write_text("""#!/usr/bin/python3 -I
import json, sys
values = json.loads(%r)
for line in sys.stdin:
    request = json.loads(line)
    if "id" not in request:
        continue
    print(json.dumps({"id": request["id"], "result": values[request["id"]]}), flush=True)
""" % json.dumps([None, {}, limits, usage]))
            server.chmod(0o700)
            return helper["read_usage"](server)

    def test_offline_server(self):
        result = self.offline_result(self.limits, self.usage)
        self.assertEqual(result["planType"], "plus")
        self.assertEqual(result["quotas"][0]["usedPercent"], 24)
        self.assertEqual(result["buckets"][0]["tokens"], 19)

    def test_bad_limits_keep_tokens(self):
        bad = {"rateLimits": {"planType": "plus", "primary": {"resetsAt": 100}}}
        self.assertEqual(self.offline_result(bad, self.usage), {"buckets": self.usage["dailyUsageBuckets"]})

    def test_bad_usage_keeps_limits(self):
        result = self.offline_result(self.limits, ["unexpected"])
        self.assertNotIn("buckets", result)
        self.assertEqual(result["planType"], "plus")
        self.assertEqual(result["quotas"][0]["usedPercent"], 24)

    def test_unusable_meter_id_keeps_tokens(self):
        result = self.offline_result({"rateLimits": {"limitId": ["invalid"]}}, self.usage)
        self.assertEqual(result, {"buckets": self.usage["dailyUsageBuckets"]})

    def test_nonfinite_bucket_cannot_break_json_output(self):
        result = self.offline_result(self.limits, {"dailyUsageBuckets": [{"startDate": "2026-12-14", "tokens": float("nan")}]})
        self.assertEqual(result["planType"], "plus")
        self.assertNotIn("buckets", result)
        json.dumps(result, allow_nan=False)

    def test_inherited_path_and_node_options_are_ignored(self):
        with patch.dict(os.environ, {"PATH": ".:/tmp", "NODE_OPTIONS": "untrusted"}):
            env = helper["cli_environment"]()
            self.assertNotIn("NODE_OPTIONS", env)
            self.assertNotIn("/tmp", env["PATH"])
            self.assertTrue(all(Path(p).is_absolute() for p in env["PATH"].split(":")))


if __name__ == "__main__":
    unittest.main()
