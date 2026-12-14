"""Exercise the actual signed bundle after moving it, without a user toolchain."""
from pathlib import Path
from datetime import datetime, timezone
import json
import plistlib
import shutil
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory() as directory:
    home = Path(directory)
    app = home / "Applications/AI Model Meter.app"
    shutil.copytree(sys.argv[1], app, symlinks=True)
    info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
    widget = app/'Contents/PlugIns/AIModelMeterWidget.appex/Contents/Info.plist'
    embedded = plistlib.loads(widget.read_bytes())
    for key in ('CFBundleShortVersionString', 'CFBundleVersion', 'LSMinimumSystemVersion'):
        assert info[key] == embedded[key], key
    assert embedded['CFBundleIdentifier'].startswith(info['CFBundleIdentifier'] + '.')
    icon = app/'Contents/Resources'/info['CFBundleIconFile']
    assert icon.read_bytes()[:4] == b'icns'
    helper = app / "Contents/MacOS/MeterHelper"
    env = dict(HOME=directory, CLAUDE_CONFIG_DIR=directory, PATH="/nonexistent", PYTHONHOME="/nonexistent",
               PYTHONPATH=directory, DEVELOPER_DIR="/nonexistent")
    def run(*args, ok=True):
        result = subprocess.run([helper, *args], cwd=home, env=env, capture_output=True,
                                timeout=20, text=True)
        assert (result.returncode == 0) == ok, (args, result.stderr)
        return result.stdout

    run('check-usage', '--claude-statusline')
    # A single raw block in a Zstandard frame exercises the bundled decoder.
    row = json.dumps(dict(timestamp=datetime.now(timezone.utc).isoformat(), type="assistant",
                          message=dict(id="fixture", usage=dict(input_tokens=7, output_tokens=4)))).encode()
    log = home / '.claude/projects/session.jsonl.zst'
    log.parent.mkdir(parents=True)
    log.write_bytes(bytes.fromhex("28b52ffd20") + bytes([len(row)]) +
                    ((len(row) << 3) | 1).to_bytes(3, "little") + row)
    assert json.loads(run('monthly'))['claude'] == 11
    run('-c', 'print(123)', ok=False)
    run('host', 'invalid-origin', ok=False)
    extension = Path(run('install').strip())
    assert (extension/'manifest.json').is_file()
    launcher = home/'.local/bin/ai-usage-grok'
    assert 'MeterHelper' in launcher.read_text()
    launcher.write_text('#!/bin/sh\nexec /usr/bin/python3 -I -S "$HOME/Library/Application Support/AI Usage/Bridge/host.py" "$@"\n')
    run('install', '--update')
    assert 'MeterHelper' in launcher.read_text()
    assert subprocess.run([launcher, 'invalid-origin'], env=env, timeout=10).returncode == 1
    subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
    print('Relocated helper and dashboard checks passed')
