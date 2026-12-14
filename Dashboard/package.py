"""Build the opt-in dashboard resources from tracked source."""
import json
from pathlib import Path
import shutil
import sys

source = Path(__file__).resolve().parent
resources = Path(sys.argv[1])
extension = resources / "extension"
extension.mkdir(exist_ok=True)
shutil.copy2(source.parent / "check-usage.py", resources)
shutil.copy2(source / "host.py", resources)
manifest = json.loads((source / "manifest.json").read_text())
# Chromium derives the unpacked extension's stable ID from its public key.
manifest["key"] = "".join((source / "extension-public.pem").read_text().splitlines()[1:-1])
(extension / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
for script in source.glob("*.js"):
    shutil.copy2(script, extension)
