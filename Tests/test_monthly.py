import json
from datetime import datetime, timezone
from pathlib import Path
import runpy
from tempfile import TemporaryDirectory
import unittest

collector = runpy.run_path(str(Path(__file__).resolve().parents[1] / "monthly.py"))
now = datetime(2025, 1, 14, tzinfo=timezone.utc)
stamp = "2025-01-01T00:00:00Z"


def codex(total, last, when=stamp):
    return {"timestamp": when, "type": "event_msg", "payload": {
        "type": "token_count", "info": {"total_token_usage": {"total_tokens": total},
                                        "last_token_usage": {"total_tokens": last}}}}


def claude(output):
    return {"timestamp": stamp, "type": "assistant", "requestId": "req",
            "message": {"id": "msg", "usage": {
                "input_tokens": 2, "cache_creation_input_tokens": 3,
                "cache_read_input_tokens": 4, "output_tokens": output}}}


class MonthlyTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)

    def write(self, name, rows):
        file = self.home / name
        file.parent.mkdir(parents=True, exist_ok=True)
        data = b"".join(json.dumps(row).encode() + b"\n" for row in rows)
        if file.suffix == ".zst":
            data = collector["zstd"].compress(data)
        file.write_bytes(data)
        return file

    def report(self):
        return collector["collect"](self.home, now)

    def test_archive_replay_child_and_utc_boundaries(self):
        parent = [{"type": "session_meta", "payload": {"id": "a"}},
                  codex(10, 10, "2025-01-01T00:59:00+01:00"), codex(30, 20),
                  codex(30, 20, "2025-01-02T01:00:00Z")]
        self.write(".codex/sessions/2024/parent.jsonl", parent)
        self.write(".codex/archived_sessions/parent.jsonl", parent)
        child = [{"type": "session_meta", "payload": {"id": "b", "parent_thread_id": "a"}},
                 codex(110, 10, "2024-12-31T18:00:01-06:00"),
                 codex(210, 100, "2025-01-15T00:00:00Z")]
        self.write(".codex/sessions/child.jsonl", child)
        self.assertEqual(self.report(), {"month": "2025-01", "codex": 30,
                                         "codexLast": 1735689601,
                                         "codexWindows": {"dayStart": datetime.combine(
                                             now.astimezone().date(), datetime.min.time()).timestamp(),
                                             "today": 0, "week": 0}})

    def test_compression_support(self):
        name = ".codex/archived_sessions/old.jsonl.zst"
        if collector["zstd"]:
            self.write(name, [codex(4, 4)])
            self.assertEqual(self.report()["codex"], 4)
        else:
            self.write(".codex/sessions/active.jsonl", [codex(4, 4)])
            file = self.home / name
            file.parent.mkdir(parents=True)
            file.write_bytes(b"unsupported")
            self.assertNotIn("codex", self.report())

    def test_claude_deduplicates_streams_and_counts_cache_once(self):
        self.write(".claude/projects/project/subagents/a.jsonl", [
            claude(1), claude(7), claude(7), dict(claude(100), isApiErrorMessage=True)])
        self.assertEqual(self.report(), {"month": "2025-01", "claude": 16,
                                         "claudeLast": 1735689600,
                                         "claudeWindows": {"dayStart": datetime.combine(
                                             now.astimezone().date(), datetime.min.time()).timestamp(),
                                             "today": 0, "week": 0}})

    def test_invalid_and_missing_values_are_not_zero(self):
        self.write(".codex/sessions/example.jsonl", [
            codex(1, True), codex(2, -1), codex(2**63, 2**63), codex(3, 1, "bogus")])
        self.write(".claude/projects/p/a.jsonl", [claude(-1), claude(None)])
        self.assertEqual(self.report(), {"month": "2025-01"})

    def test_local_day_and_trailing_week_cross_month(self):
        import os
        import time
        from unittest.mock import patch
        with patch.dict(os.environ, TZ="America/Denver"):
            time.tzset()
            self.addCleanup(time.tzset)
            self.write(".codex/sessions/a.jsonl", [
                codex(1, 1, "2024-12-25T07:59:59Z"),
                codex(3, 2, "2024-12-25T08:00:00Z"),
                codex(7, 4, "2025-01-01T06:59:59Z"),
                codex(15, 8, "2025-01-01T07:00:00Z")])
            self.write(".claude/projects/b.jsonl", [claude(7)])
            result = collector["collect"](self.home, datetime(2025, 1, 1, 8, tzinfo=timezone.utc))
            self.assertEqual(result["codex"], 12)
            self.assertEqual(result["codexWindows"], {"dayStart": 1735714800, "today": 8, "week": 14})
            self.assertEqual(result["claudeWindows"], {"dayStart": 1735714800, "today": 0, "week": 16})
