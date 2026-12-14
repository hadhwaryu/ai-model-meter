"""Register the installed app with Brave for the current macOS user."""
import json
from pathlib import Path
import os
import shutil
import sys
import tempfile

home = Path.home()
host = home / 'Applications/AI Model Meter.app/Contents/Resources/host.py'
if not os.access(host, os.X_OK):
    raise SystemExit('Install AI Model Meter in ~/Applications first.')
folder = home / 'Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts'
folder.mkdir(parents=True, exist_ok=True)
name = 'local.ai_usage.grok'
manifest = dict(name=name, description='AI Model Meter dashboard reports',
                type='stdio', allowed_origins=['chrome-extension://anofelbncadjahibnncjkeeokappbhfp/'])
launcher = home / '.local/bin/ai-usage-grok'
launcher.parent.mkdir(parents=True, exist_ok=True)
manifest['path'] = str(launcher)
target = folder / (name + '.json')
extension = home / 'Library/Application Support/AI Usage/Grok Extension'
bridge = extension.parent / 'Bridge'
files = ['host.py', 'check-usage.py']
if sys.argv[1:] == ['--update']:
    registered = json.loads(target.read_text())
    for field in ('name', 'type', 'path', 'allowed_origins'):
        if manifest[field] != registered.get(field):
            raise SystemExit('Unexpected Brave host registration.')
    for directory in (bridge, extension):
        if directory.is_symlink() or not directory.is_dir():
            raise SystemExit('Expected the installed dashboard folders.')
    # Replace only packaged files. Keep the user’s launcher and registration.
    for source in [*(host.parent / file for file in files), *(host.parent / 'extension').iterdir()]:
        destination = bridge if source.parent == host.parent else extension
        with tempfile.TemporaryDirectory(dir=destination) as tmp:
            staged = shutil.copy2(source, tmp)
            os.replace(staged, destination / source.name)
    print(extension)
    sys.exit(0)
if sys.argv[1:]:
    raise SystemExit('Expected --update or no arguments.')
if any(os.path.lexists(path) for path in (launcher, target, extension, bridge)):
    raise SystemExit('Existing registration or extension folder. Use --update for AI Model Meter.')
bridge.mkdir(mode=0o700, parents=True)
for file in files:
    shutil.copy2(host.parent / file, bridge)
with launcher.open('x') as f:
    f.write('#!/bin/sh\nexec /usr/bin/python3 -I -S "$HOME/Library/Application Support/AI Usage/Bridge/host.py" "$@"\n')
launcher.chmod(0o700)
shutil.copytree(host.parent / 'extension', extension)
with target.open('x') as f:
    json.dump(manifest, f)
print(extension)
