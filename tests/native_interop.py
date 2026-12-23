"""Host integration: production iOS C99 codec <-> Ubuntu Release daemon.

Run with python -B tests/native_interop.py <absolute daemon executable>.
Use the same CC, CFLAGS and optional MSVC_LINK as test-ios-host.sh.
No external server, device, or user database required.
"""
import argparse
import ctypes as ct
from http.server import HTTPServer
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import threading
from urllib.error import HTTPError
from urllib.request import Request, ProxyHandler, build_opener

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'apps/ubuntu-touch/scripts'))
from smoke import daemon
sys.path.insert(0, str(ROOT / 'apps/ios6/tests'))
from mock_webdav import DAV


def build_codec(work):
    source = ROOT / 'apps/ios6/CoreC/mht_crypto.c'
    compiler = os.environ.get('CC') or shutil.which('clang') or 'gcc'
    flags = [compiler, '-std=c99', '-O2', *shlex.split(os.getenv('CFLAGS', ''))]
    if os.environ.get('MSVC_LINK'):
        subprocess.run(flags + ['-c', str(source), '-o', 'codec.obj'], cwd=work, check=True)
        command = [os.environ['MSVC_LINK'], '-nologo', '-dll', '-out:codec.dll',
                   '-export:mht1_encrypt', '-export:mht1_decrypt', '-export:mht_crypto_free',
                   'codec.obj', 'libcmt.lib', 'oldnames.lib']
    else:
        mode = '-dynamiclib' if sys.platform == 'darwin' else '-shared'
        command = flags + [mode, '-fPIC', str(source), '-o', 'codec.dll']
    subprocess.run(command, cwd=work, check=True)


def exercise(work, binary):
    # Run this part in a child so Windows releases the DLL before temp cleanup.
    codec = ct.CDLL(str(work / 'codec.dll'))
    codec.mht_crypto_free.argtypes = [ct.c_void_p, ct.c_size_t]
    codec.mht_crypto_free.restype = None
    password = 'test-only-互通'.encode()

    def transform(fn, data):
        result, size = ct.c_void_p(), ct.c_size_t()
        fn.argtypes = [ct.c_char_p, ct.c_size_t, ct.c_char_p, ct.c_size_t,
                       ct.POINTER(ct.c_void_p), ct.POINTER(ct.c_size_t)]
        if fn(password, len(password), data, len(data), ct.byref(result), ct.byref(size)) != 1:
            raise RuntimeError('MHT1 conversion failed')
        try:
            return ct.string_at(result, size.value)
        finally:
            codec.mht_crypto_free(result, size)

    with daemon(str(binary), work, '--mock-webdav') as api:
        config = api('GET', '/sync/config')
        config.update(webdavEncrypt=True, webdavPassphrase=password.decode())
        url = config['webdavUrl'] + 'MacroHardTodo/data.json'
        if not url.startswith('http://127.0.0.1:'):
            raise RuntimeError('expected loopback WebDAV')
        api('PUT', '/sync/config', config)
        source = (ROOT / 'tests/fixtures/legacy-native-roundtrip.json').read_bytes()
        opener = build_opener(ProxyHandler({}))
        put = Request(url, transform(codec.mht1_encrypt, source), method='PUT')
        opener.open(put, timeout=10).close()
        api('POST', '/sync/run')
        api('PATCH', '/tasks/edit-me', {'title': 'After'})
        api('POST', '/sync/run')
        with opener.open(url, timeout=10) as response:
            actual = json.loads(transform(codec.mht1_decrypt, response.read()))
        expected = json.loads(source)
        expected['deviceId'] = actual['deviceId']
        expected['tasks'][0].update(title='After', updatedBy=actual['deviceId'],
                                    updatedAt=actual['tasks'][0]['updatedAt'])
        if actual != expected:
            raise AssertionError('unexpected change to shared fixture')
        print('PASS: C99 encrypt -> Rust WebDAV edit -> C99 decrypt (full document)')


def exercise_sync_failures(work, binary):
    # Reuse the iOS server's exact 207/507 body and weak-ETag conflict sequence.
    wire = work / 'dav/MacroHardTodo/data.json'
    wire.parent.mkdir(parents=True)
    data = json.loads((ROOT / 'tests/fixtures/legacy-native-roundtrip.json').read_bytes())
    data['futureRoot'] = {'sub': {'cached': 1, 'updated': 1}}
    wire.write_bytes(json.dumps(data).encode())
    with HTTPServer(('127.0.0.1', 0), DAV) as server:
        server.root = work
        server.retry = None
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            with daemon(str(binary), work / 'client') as api:
                api('PUT', '/sync/config', {
                    'webdavUrl': 'http://127.0.0.1:%d/dav/' % server.server_port,
                    'webdavUser': 'host', 'webdavPassword': 'dummy-password',
                    'webdavAllowInsecure': True, 'webdavAutoSyncOnChange': False,
                })
                api('POST', '/sync/run')
                api('PATCH', '/tasks/edit-me', {'title': 'pending'})
                for flag, error in [('defer-put', 'WebDAV HTTP 202'), ('reject-put', 'WebDAV HTTP 207'),
                                    ('weak-conflict', 'WEBDAV_CONFLICT')]:
                    before = wire.read_bytes()
                    (work / flag).touch()
                    try:
                        api('POST', '/sync/run')
                    except HTTPError as exc:
                        exc.close()  # Bridge error bodies are intentionally generic.
                    else:
                        raise AssertionError('unexpected success: ' + flag)
                    status = api('GET', '/state')['sync']
                    if status['error'] != error or status['message'] == 'SYNCED':
                        raise AssertionError((flag, status))
                    if before != wire.read_bytes() or (work / 'unexpected-put').exists():
                        raise AssertionError('unsafe write: ' + flag)
                (work / 'weak-served').unlink()
                data['tasks'][1].update(deletedAt=1, updatedAt=100)
                data['futureRoot'] = {'sub': {'peer': 2, 'updated': 2}}
                data['settings']['token'] = {'label': 'design-only'}
                wire.write_bytes(json.dumps(data).encode())
                for _ in range(2):
                    api('POST', '/sync/run')
                    out = json.loads(wire.read_bytes())
                    if ([t['id'] for t in out['tasks']] != ['edit-me', 'rich-1'] or
                            out['futureRoot']['sub'] != {'cached': 1, 'updated': 2, 'peer': 2} or
                            out['settings'] != data['settings'] or out['tasks'][0]['title'] != 'pending'):
                        raise AssertionError('lost edit, extension or deletion on retry')
                print('PASS: iOS WebDAV mock -> Rust daemon: 202, 207/507, weak 412, retry and purge')
        finally:
            server.shutdown()
            worker.join()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('binary', type=Path)
    parser.add_argument('--exercise', type=Path, help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.exercise:
        exercise(args.exercise, args.binary)
    else:
        with tempfile.TemporaryDirectory() as tmp:
            exercise_sync_failures(Path(tmp), args.binary.resolve())
            build_codec(Path(tmp))
            subprocess.run([sys.executable, '-B', __file__, str(args.binary.resolve()),
                            '--exercise', tmp], check=True)
