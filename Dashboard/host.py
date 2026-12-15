"""Brave native messaging host. Accept a single bounded report per invocation."""
import json
import os
from pathlib import Path
import runpy
import stat
import struct
import sys
import tempfile
import time


def receive():
    size, = struct.unpack('=I', sys.stdin.buffer.read(4))
    if size > 1024:
        return {}
    payload = json.loads(sys.stdin.buffer.read(size))
    if payload == {'query': 'providers'}:
        return payload
    if isinstance(payload, dict) and set(payload) == {'claude','plan'}:
        if payload['plan'] not in ('Free','Pro','Max','Max 5x','Max 20x','Team','Enterprise'):
            payload.pop('plan')
        return payload
    if isinstance(payload, dict) and set(payload) == {'cursor','build','reset','used','month','plan'}:
        if payload['plan'] not in ('Free','Hobby','Pro','Pro+','Super','Ultra','Teams','Business','Enterprise'):
            payload.pop('plan')
        else:
            if payload['month'] != time.strftime('%Y-%m', time.gmtime()):
                payload.pop('month')
            return payload
    if isinstance(payload, dict) and set(payload) in ({'cursor','build','reset','used'}, {'claude'}, {'cursor','build','reset','used','month'}):
        if payload.get('month') != time.strftime('%Y-%m', time.gmtime()):
            payload.pop('month', None)
        return payload
    return {}


def save(path, data):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    directory = path.parent.lstat()
    if not (stat.S_ISDIR(directory.st_mode) and directory.st_uid == os.getuid()
            and not directory.st_mode & 0o077):
        raise PermissionError
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as stream:
        try:
            json.dump(data, stream)
            stream.flush()
            os.replace(stream.name, path)
        finally:
            Path(stream.name).unlink(missing_ok=True)


if __name__ == '__main__':
    if sys.argv[1:2] != ['chrome-extension://anofelbncadjahibnncjkeeokappbhfp/']:
        sys.exit(1)
    helper = runpy.run_path(str(Path(__file__).with_name('check-usage.py')))
    try:
        sample = receive()
    except (ValueError, struct.error, RecursionError):
        sample = {}
    enabled = helper['enabled_providers'](required=True)
    claude = 'claude' in sample
    if sample == {'query': 'providers'}:
        reply = {'providers': enabled}
    elif ('Claude' if claude else 'Cursor') not in enabled:
        reply = {'ok': False}
    else:
        sample['observedAt'] = time.time()
        parse = helper['claude_dashboard' if claude else 'grok_reading']
        ok = bool(parse(sample, sample['observedAt']))
        save(helper['CLAUDE_DASHBOARD' if claude else 'GROK'], sample if ok else {})
        reply = {'ok': ok}
    response = json.dumps(reply).encode()
    sys.stdout.buffer.write(struct.pack('=I',len(response)) + response)
