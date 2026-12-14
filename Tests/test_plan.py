import runpy
import unittest
from pathlib import Path

extract = runpy.run_path(str(Path(__file__).resolve().parents[1] / "check-usage.py"))["codex_plan"]


class PlanTests(unittest.TestCase):
    def test_prefer_codex_meter(self):
        self.assertEqual(extract({"rateLimits": {"planType": "free"},
                                  "rateLimitsByLimitId": {"codex": {"planType": "pro"}}}), "pro")

    def test_exclude_other_meters(self):
        other = {"limitId": "extra", "planType": "plus"}
        self.assertIsNone(extract({"rateLimits": other}))
        self.assertIsNone(extract({"rateLimits": other, "rateLimitsByLimitId": {"extra": other}}))
        self.assertEqual(extract({"rateLimits": {"limitId": "codex", "planType": "pro"}}), "pro")

    def test_default_and_missing(self):
        self.assertEqual(extract({"rateLimits": {"planType": "plus"}}), "plus")
        for bad in (None, {}, "not a plan", "x" * 100):
            self.assertIsNone(extract({"rateLimits": {"planType": bad},
                                       "rateLimitsByLimitId": {"extra": {"planType": "pro"}}}))


if __name__ == "__main__":
    unittest.main()
