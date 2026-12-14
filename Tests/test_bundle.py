import hashlib
import json
import base64
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

class DashboardInstall(unittest.TestCase):
    def test_clean_registration(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            resources = home / "Applications/AI Model Meter.app/Contents/Resources"
            resources.mkdir(parents=True)
            subprocess.run(["/usr/bin/python3", "-I", "-S", ROOT/"Dashboard/package.py", resources], check=True)
            for filename in ("host.py", "check-usage.py"):
                self.assertTrue((resources/filename).is_file())
            import shutil
            shutil.copy2(ROOT/"Dashboard/install.py", resources)
            helper = resources.parent/"MacOS/MeterHelper"
            helper.parent.mkdir()
            helper.touch(mode=0o755)
            install = ["/usr/bin/python3", "-I", "-S", resources/"install.py"]
            env = {"HOME": tmp}
            subprocess.run(install, env=env, check=True, capture_output=True)
            support = home/"Library/Application Support"
            ext = support/"AI Usage/Grok Extension"
            manifest = json.loads((ext/"manifest.json").read_text())
            self.assertEqual(manifest["name"], "AI Model Meter for Claude and Grok")
            digest = hashlib.sha256(base64.b64decode(manifest["key"])).hexdigest()[:32]
            identity = ''.join(chr(97+int(c,16)) for c in digest)
            registration = support/"BraveSoftware/Brave-Browser/NativeMessagingHosts/local.ai_usage.grok.json"
            host = json.loads(registration.read_text())
            self.assertEqual(host["allowed_origins"], ["chrome-extension://" + identity + "/"])
            self.assertIn(identity, (resources/"host.py").read_text())
            for group in manifest["content_scripts"]:
                for file in group["js"]:
                    self.assertTrue((ext/file).is_file())
            self.assertTrue(Path(host["path"]).is_file())
            self.assertNotEqual(subprocess.run(install, env=env, capture_output=True).returncode, 0)
            (ext/"reader.js").write_text("old")
            subprocess.run(install+["--update"], env=env, check=True, capture_output=True)
            self.assertEqual((ext/"reader.js").read_bytes(), (resources/"extension/reader.js").read_bytes())
            launcher = Path(host["path"])
            launcher.write_text("custom launcher")
            self.assertNotEqual(subprocess.run(install+["--update"], env=env, capture_output=True).returncode, 0)
            self.assertEqual(launcher.read_text(), "custom launcher")
