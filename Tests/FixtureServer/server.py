"""Loopback-only HTTPS station and in-memory backup for simulator tests."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import json
import ssl
import sys
import time

ROOT = "https://localhost:18443"
START = time.monotonic()
SEGMENTS = [path.read_bytes() for path in sorted(Path(__file__).parent.glob("part*.ts"))]


class Station(BaseHTTPRequestHandler):
    backup = None

    def send(self, code, payload=b"", kind="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.path == "/feed":
            channel = dict(id="blue", name="Test station", resolver=ROOT + "/resolve")
            self.send(200, json.dumps(dict(version=1, provider="fixture", channels=[channel])).encode())
        elif self.path == "/resolve":
            self.send(200, json.dumps(dict(url=ROOT + "/live.m3u8")).encode())
        elif self.path == "/live.m3u8":
            number = int((time.monotonic() - START) // 2)
            playlist = f"#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:{number}\n#EXT-X-DISCONTINUITY-SEQUENCE:{number // len(SEGMENTS)}\n"
            for index in range(number, number + 10):
                if index > number and index % len(SEGMENTS) == 0:
                    playlist += "#EXT-X-DISCONTINUITY\n"
                playlist += f"#EXTINF:2.0,\n/segment.ts?n={index}\n"
            self.send(200, playlist.encode(), "application/vnd.apple.mpegurl")
        elif self.path.startswith("/segment.ts?"):
            self.send(200, SEGMENTS[int(self.path.partition("=")[2]) % len(SEGMENTS)], "video/mp2t")
        elif self.path == "/backup" and Station.backup is not None:
            self.send(200, Station.backup)
        else:
            self.send(404)

    def do_PUT(self):
        if self.path != "/backup" or self.headers.get("If-None-Match") != "*":
            self.send(400)
        elif Station.backup is not None:
            self.send(412)
        else:
            Station.backup = self.rfile.read(int(self.headers["Content-Length"]))
            self.send(201)


if __name__ == "__main__":
    server = HTTPServer(("127.0.0.1", 18443), Station)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(sys.argv[1], sys.argv[2])
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()
