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

    def test_offline_server(self):
        with tempfile.TemporaryDirectory() as tmp:
            server = Path(tmp) / "fixture"
            server.write_text("""#!/usr/bin/python3 -I
import json, sys
for line in sys.stdin:
    request = json.loads(line)
    if "id" not in request:
        continue
    value = {1: {}, 2: {"rateLimits": {"planType": "plus", "primary": {"usedPercent": 24}}},
             3: {"dailyUsageBuckets": [{"startDate": "2026-12-14", "tokens": 19}]}}
    print(json.dumps({"id": request["id"], "result": value[request["id"]]}), flush=True)
""")
            server.chmod(0o700)
            result = helper["read_usage"](server)
            self.assertEqual(result["planType"], "plus")
            self.assertEqual(result["quotas"][0]["usedPercent"], 24)
            self.assertEqual(result["buckets"][0]["tokens"], 19)

    def test_inherited_path_and_node_options_are_ignored(self):
        with patch.dict(os.environ, {"PATH": ".:/tmp", "NODE_OPTIONS": "untrusted"}):
            env = helper["cli_environment"]()
            self.assertNotIn("NODE_OPTIONS", env)
            self.assertNotIn("/tmp", env["PATH"])
            self.assertTrue(all(Path(p).is_absolute() for p in env["PATH"].split(":")))


if __name__ == "__main__":
    unittest.main()
