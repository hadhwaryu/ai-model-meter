import io
import json
from pathlib import Path
import runpy
import struct
import unittest
from unittest.mock import patch

host = runpy.run_path(str(Path(__file__).resolve().parents[1]/"Dashboard"/"host.py"))

class MonthBridgeTests(unittest.TestCase):
    def test_month_must_match_utc_without_discarding_quota(self):
        for value in ["2026-12", "2026-11", None, 123]:
            message = dict(month=value, used=4, reset="Dec 20, 2026", cursor=123, build=0)
            payload = json.dumps(message).encode()
            with patch("sys.stdin") as stream, patch("time.strftime", return_value="2026-12"):
                stream.buffer = io.BytesIO(struct.pack("=I",len(payload)) + payload)
                report = host["receive"]()
            self.assertEqual(report["cursor"],123)
            self.assertEqual(report.get("month"),"2026-12" if value=="2026-12" else None)
