"""Run the Foundation suite against a disposable, loopback-only WebDAV peer."""
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading
import time


class DAV(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body=b'', **headers):
        self.send_response(status)
        for key, value in headers.items():
            self.send_header(key, value)
        if status != 304:
            self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_dav(self):
        root = self.server.root
        auth = b'Basic ' + base64.b64encode(b'host:dummy-password')
        if self.headers.get('Authorization') != auth.decode():
            return self.reply(401)
        if not re.fullmatch(r'/(dav|empty)/(MacroHardTodo/(data\.json|attachments(/|/[a-f0-9-]+\.[a-z]+)?)?)?', self.path):
            return self.reply(404)
        target = root / self.path[1:]
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if self.command == 'PROPFIND':
            if self.path != '/dav/' or self.headers.get('Depth') != '0' or b'd:resourcetype' not in body:
                return self.reply(400)
            (root / 'probed').touch()
            return self.reply(207, b'<d:multistatus xmlns:d="DAV:"/>')
        if self.command == 'MKCOL':
            if target.exists():
                return self.reply(405)
            if not target.parent.is_dir():
                return self.reply(409)
            target.mkdir()
            return self.reply(201)
        database = target.name == 'data.json'
        if not database and target.parent.name != 'attachments':
            return self.reply(400)
        if self.command == 'GET' and database:
            if self.headers.get('Accept-Encoding') != 'identity':
                return self.reply(400)
            if (root / 'throttle').exists():
                (root / 'throttle').rename(root / '429')
                self.server.retry = time.monotonic()
                return self.reply(429, **{'Retry-After': '0'})
            if self.server.retry is not None:
                elapsed = time.monotonic() - self.server.retry
                self.server.retry = None
                (root / 'backoff').write_text(str(elapsed), encoding='ascii')
            if (root / 'pause').exists():
                (root / 'waiting').touch()
                deadline = time.monotonic() + 10
                while (root / 'pause').exists():
                    if time.monotonic() > deadline:
                        return self.reply(504)
                    time.sleep(.01)
        old = target.read_bytes() if target.is_file() else None
        tag = '"' + hashlib.sha256(old).hexdigest() + '"' if old is not None else None
        if self.command == 'GET':
            if not database:
                (root / ('get-' + target.name)).touch()
            if old is None:
                return self.reply(404)
            if database and (root / 'weak-reload').exists():
                (root / 'weak-reload').rename(root / 'weak-served')
                return self.reply(200, old, ETag='W/' + tag)
            if self.headers.get('If-None-Match') == tag:
                (root / '304').touch()
                return self.reply(304, ETag=tag)
            return self.reply(200, old, ETag=tag)
        if not target.parent.is_dir():
            return self.reply(409)
        if database:
            if (root / 'weak-served').exists():
                (root / 'unexpected-put').touch()
                return self.reply(412)
            if tag is None:
                if self.headers.get('If-None-Match') != '*':
                    return self.reply(428)
            elif self.headers.get('If-Match') != tag:
                return self.reply(412)
            if (root / 'weak-conflict').exists():
                (root / 'weak-conflict').rename(root / 'weak-reload')
                return self.reply(412)
            if (root / 'defer-put').exists():
                (root / 'defer-put').rename(root / '202')
                return self.reply(202, ETag=tag)
            if (root / 'reject-put').exists():
                (root / 'reject-put').rename(root / '207')
                return self.reply(207, b'<d:multistatus xmlns:d="DAV:"><d:response>'
                                  b'<d:status>HTTP/1.1 507 Insufficient Storage</d:status>'
                                  b'</d:response></d:multistatus>', ETag=tag)
            if (root / 'conflict').exists():
                # A second device commits between the GET and conditional PUT.
                doc = json.loads(old)
                event = next(t for t in doc['tasks'] if t['id'] == 'event-1')
                event.update(title='Peer edit', updatedAt=42, updatedBy='peer')
                doc['settings']['peerOnly'] = [None, False]
                target.write_bytes(json.dumps(doc).encode())
                (root / 'conflict').rename(root / '412')
                return self.reply(412)
        target.write_bytes(body)
        return self.reply(201 if old is None else 204, ETag='"' + hashlib.sha256(body).hexdigest() + '"')

    do_GET = do_PUT = do_MKCOL = do_PROPFIND = handle_dav


def run(binary, fixture):
    with tempfile.TemporaryDirectory() as tmp, HTTPServer(('127.0.0.1', 0), DAV) as server:
        server.root = Path(tmp)
        server.retry = None
        remote = server.root / 'dav/MacroHardTodo'
        remote.mkdir(parents=True)
        (remote / 'data.json').write_bytes(Path(fixture).read_bytes())
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            subprocess.run([binary, fixture, tmp, str(server.server_port)], check=True, timeout=120)
        finally:
            server.shutdown()
            worker.join()


if __name__ == '__main__':
    run(*sys.argv[1:])
