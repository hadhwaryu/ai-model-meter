"""Register the installed app with Brave for the current macOS user."""
import json
from pathlib import Path
import os
import shlex
import shutil
import sys
import tempfile

home = Path.home()
resources = Path(__file__).resolve().parent
helper = resources.parent / 'MacOS/MeterHelper'
if not os.access(helper, os.X_OK):
    raise SystemExit('Run the installer from the installed AI Model Meter app.')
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
command = '#!/bin/sh\nexec ' + shlex.quote(str(helper)) + ' host "$@"\n'
legacy = '#!/bin/sh\nexec /usr/bin/python3 -I -S "$HOME/Library/Application Support/AI Usage/Bridge/host.py" "$@"\n'
if sys.argv[1:] == ['--update']:
    registered = json.loads(target.read_text())
    for field in ('name', 'type', 'path', 'allowed_origins'):
        if manifest[field] != registered.get(field):
            raise SystemExit('Unexpected Brave host registration.')
    if extension.is_symlink() or not extension.is_dir():
        raise SystemExit('Expected the installed dashboard folder.')
    if launcher.is_symlink() or not launcher.is_file() or launcher.read_text() not in (legacy, command):
        raise SystemExit('Unexpected Brave launcher. Preserve custom changes before reinstalling.')
    for source in (resources / 'extension').iterdir():
        with tempfile.TemporaryDirectory(dir=extension) as tmp:
            staged = shutil.copy2(source, tmp)
            os.replace(staged, extension / source.name)
    with tempfile.TemporaryDirectory(dir=launcher.parent) as tmp:
        staged = Path(tmp) / launcher.name
        staged.write_text(command)
        staged.chmod(0o700)
        os.replace(staged, launcher)
    print(extension)
    sys.exit(0)
if sys.argv[1:]:
    raise SystemExit('Expected --update or no arguments.')
if any(os.path.lexists(path) for path in (launcher, target, extension)):
    raise SystemExit('Existing registration or extension folder. Use --update for AI Model Meter.')
with launcher.open('x') as f:
    f.write(command)
launcher.chmod(0o700)
shutil.copytree(resources / 'extension', extension)
with target.open('x') as f:
    json.dump(manifest, f)
print(extension)
