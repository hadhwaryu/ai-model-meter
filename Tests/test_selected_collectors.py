import io
import json
from pathlib import Path
import runpy
import struct
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


class SelectedCollectors(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.config = self.home / "Library/Application Support/Codex Usage Monitor/enabled-providers.json"
        self.config.parent.mkdir(parents=True)
        self.config.parent.chmod(0o700)
        user = patch("pwd.getpwuid", return_value=SimpleNamespace(pw_dir=tmp.name))
        user.start()
        self.addCleanup(user.stop)

    def test_only_selected_executables_are_probed(self):
        for choice, expected in [('["Cursor"]', {"cursor-agent"}), ('["Claude"]', {"claude"}),
                                 ('["Codex","Other"]', set()), ('{', set()), ('[]', set())]:
            self.config.write_text(choice)
            self.config.chmod(0o600)
            with patch("sys.argv", ["check-usage.py"]), patch("sys.stdout", io.StringIO()):
                probes = set()

                def absent(path, *args, **kwargs):
                    probes.add(path.name)
                    return False

                with patch("pathlib.Path.resolve", lambda path, **kwargs: path), \
                        patch("pathlib.Path.is_file", absent), patch("pathlib.Path.is_dir", absent):
                    runpy.run_path(str(ROOT / "check-usage.py"), run_name="__main__")
                self.assertEqual(probes - {"Claude.app", "Cursor.app"}, expected)

    def test_stale_dashboard_does_not_hide_claude_sign_in(self):
        self.config.write_text('["Claude"]')
        self.config.chmod(0o600)
        cli = self.home / ".local/bin/claude"
        cli.parent.mkdir(parents=True)
        cli.touch(mode=0o700)
        # Model a trusted home independently of runner temp aliases and shared parents.
        real_stat = Path.stat
        ancestors = set(self.home.parents)

        def fixture_stat(path, *args, **kwargs):
            return real_stat(self.home if path in ancestors else path, *args, **kwargs)

        dashboard = self.config.with_name("claude-dashboard.json")
        limits = {"five_hour": {"used_percentage": 40}, "seven_day": {"used_percentage": 25}}
        for age in (601, 1):
            dashboard.write_text(json.dumps({"observedAt": 10000 - age, "claude": limits}))
            dashboard.chmod(0o600)
            with patch("sys.argv", ["check-usage.py", "--selected"]), patch("time.time", return_value=10000), \
                    patch("sys.stdout", io.StringIO()) as output, \
                    patch("pathlib.Path.resolve", lambda path, **kwargs: path), \
                    patch("pathlib.Path.stat", fixture_stat), \
                    patch("subprocess.run", return_value=SimpleNamespace(stdout='{"loggedIn":false}')) as run:
                runpy.run_path(str(ROOT / "check-usage.py"), run_name="__main__")
            run.assert_called_once()
            self.assertEqual(run.call_args.args[0], [cli, "auth", "status", "--json"])
            result = json.loads(output.getvalue())
            if age == 601:
                self.assertEqual(result.get("issues"), {"Claude": "signedOut"})
            else:
                self.assertNotIn("issues", result)
                self.assertEqual(len(result["providers"][0]["quotas"]), 2)

    def test_selected_requires_a_preference(self):
        with patch("sys.argv", ["check-usage.py", "--selected"]), patch("sys.stdout", io.StringIO()) as output, \
                patch("pathlib.Path.resolve", side_effect=AssertionError("unexpected executable probe")):
            runpy.run_path(str(ROOT / "check-usage.py"), run_name="__main__")
            self.assertEqual(json.loads(output.getvalue()), {"providers": []})

    def test_disabled_statusline_ignores_input(self):
        self.config.write_text('["Codex"]')
        self.config.chmod(0o600)
        with patch("sys.argv", ["check-usage.py", "--claude-statusline"]), patch("sys.stdin") as stream, \
                patch.dict("os.environ", {"CLAUDE_CONFIG_DIR": str(self.home / ".claude")}):
            stream.buffer.read.side_effect = AssertionError("disabled Claude read")
            with self.assertRaises(SystemExit):
                runpy.run_path(str(ROOT / "check-usage.py"), run_name="__main__")

    def test_monthly_skips_disabled_logs(self):
        self.config.write_text('["Cursor"]')
        self.config.chmod(0o600)
        with patch("sys.argv", ["monthly.py", "--selected"]), patch("sys.stdout", io.StringIO()) as output, \
                patch("pathlib.Path.rglob", side_effect=AssertionError("disabled log scan")):
            runpy.run_path(str(ROOT / "monthly.py"), run_name="__main__")
            self.assertEqual(set(json.loads(output.getvalue())), {"month"})

    def message(self, data):
        payload = json.dumps(data).encode()
        origin = "chrome-extension://anofelbncadjahibnncjkeeokappbhfp/"
        with patch("sys.argv", ["host.py", origin]), patch("sys.stdin") as stream, patch("sys.stdout") as out:
            stream.buffer = io.BytesIO(struct.pack("=I", len(payload)) + payload)
            out.buffer = io.BytesIO()
            runpy.run_path(str(self.home / "host.py"), run_name="__main__")
            return json.loads(out.buffer.getvalue()[4:])

    def test_host_queries_without_writing_and_rechecks_before_save(self):
        for source in (ROOT / "Dashboard/host.py", ROOT / "check-usage.py"):
            (self.home / source.name).symlink_to(source)
        # A fresh extension must wait for confirmation even before the app starts.
        self.assertEqual(self.message({"query": "providers"}), {"providers": []})
        self.config.write_text('["Codex","Claude","Cursor"]')
        self.config.chmod(0o600)
        self.assertEqual(set(self.message({"query": "providers"})["providers"]), {"Codex", "Claude", "Cursor"})
        self.config.write_text('["Codex"]')
        self.config.chmod(0o600)
        self.assertEqual(self.message({"query": "providers"}), {"providers": ["Codex"]})
        for sample in ({"claude": {}}, {}):
            self.assertFalse(self.message(sample)["ok"])
        self.assertEqual(list(self.config.parent.iterdir()), [self.config])

    def test_host_rejects_settings_the_app_would_reject(self):
        helper = runpy.run_path(str(ROOT / "check-usage.py"))
        for contents, mode in [('["Claude", "Claude"]', 0o600), ('["Cursor", "Codex"]', 0o600),
                               ('["Claude"]', 0o700), ('["Claude"]', 0o644)]:
            self.config.write_text(contents)
            self.config.chmod(mode)
            self.assertEqual(helper["enabled_providers"](), [])
