"""Ubuntu 16.04 / Python 3.5 smoke checks. Only operate on verify.sh's scratch DB."""
import json
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path
from urllib.request import ProxyHandler, Request, build_opener


@contextmanager
def daemon(binary, directory, *flags):
    bridge = directory / 'bridge.json'
    proc = subprocess.Popen([binary, '--no-ui', '--data-dir', str(directory),
                             '--bridge-file', str(bridge)] + list(flags))
    try:
        deadline = time.monotonic() + 15
        while True:
            if proc.poll() is not None or time.monotonic() >= deadline:
                raise RuntimeError('bridge startup failed')
            try:
                info = json.loads(bridge.read_text())
                break
            except (ValueError, FileNotFoundError):
                time.sleep(0.05)
        opener = build_opener(ProxyHandler({}))

        def call(method, path, data=None):
            headers = {'Authorization': 'Bearer ' + info['token'],
                       'Content-Type': 'application/json'}
            # Exercise the Xenial QML transport as well as native PATCH.
            if method == 'PATCH' and '--mock-webdav' in flags:
                method = 'POST'
                headers['X-HTTP-Method-Override'] = 'PATCH'
            body = None if data is None else json.dumps(data).encode()
            req = Request(info['baseUrl'] + path, body, headers, method=method)
            with opener.open(req, timeout=15) as response:
                return json.loads(response.read().decode())

        yield call
    finally:
        try:
            if bridge.exists():
                bridge.unlink()
            if proc.wait(timeout=5):
                raise RuntimeError('daemon failed')
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


def sync(root, binary):
    with daemon(binary, root, '--mock-webdav') as local, daemon(binary, root / 'peer') as peer:
        if not local('GET', '/tasks?view=all'):
            raise RuntimeError('first UI launch did not persist demo tasks')
        config = local('GET', '/sync/config')
        if not config['webdavUrl'].startswith('http://127.0.0.1:'):
            raise RuntimeError('expected loopback WebDAV')
        config['webdavPassword'] = 'demo'
        peer('PUT', '/sync/config', config)
        local('POST', '/sync/test')
        task = local('POST', '/tasks', {'title': 'LWW probe'})
        path = '/tasks/' + task['id']
        local('POST', '/sync/run')
        peer('POST', '/sync/run')
        if peer('GET', path)['title'] != task['title']:
            raise RuntimeError('WebDAV round trip failed')
        if local('PATCH', path, {'notes': 'older'})['notes'] != 'older':
            raise RuntimeError('Qt PATCH override failed')
        time.sleep(0.1)
        peer('PATCH', path, {'notes': 'newer'})
        local('POST', '/sync/run')
        peer('POST', '/sync/run')
        local('POST', '/sync/run')
        for client in (local, peer):
            if client('GET', path)['notes'] != 'newer':
                raise RuntimeError('LWW divergence')
        (root / 'probe').write_text(task['id'])


def check_tree(root):
    for line in (root / 'tree.log').read_text(encoding='utf-8').splitlines():
        if line.startswith('[ui-tree] '):
            tree = json.loads(line[len('[ui-tree] '):])
            if (tree['ok'] is True and tree['synced'] is True and
                    all(tree[key] > 0 for key in ('width', 'height', 'lists', 'tasks', 'seq'))):
                print(line)
                return
    raise RuntimeError('missing or invalid QML smoke report')


def persisted(root):
    probe = (root / 'probe').read_text()
    db = json.loads((root / 'mock-webdav' / 'todo-data.json').read_text(encoding='utf-8'))
    matches = [t for t in db['tasks'] if t['id'] == probe and not t.get('deletedAt')]
    if len(matches) != 1 or matches[0]['notes'] != 'newer':
        raise RuntimeError('LWW winner missing after second launch')
    print('Mock WebDAV, LWW and restart persistence passed')


if __name__ == '__main__':
    {'tree': check_tree, 'sync': sync, 'persisted': persisted}[sys.argv[2]](
        Path(sys.argv[1]), *sys.argv[3:])
