#!/usr/bin/env python3
"""A tiny stand-in for the Opush server, used by the tests.

Every request is appended to the log file as one JSON line:
{"method", "path", "content_type", "user_agent", "body", "json"}.

- Push endpoints answer like the real server.
- The device key BADKEY0000000000000000 answers 400 with a message.
- /hb/... answers "ok" as plain text.

Usage: mock_server.py PORT LOG_FILE
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
LOG = sys.argv[2]


class Handler(BaseHTTPRequestHandler):
    def _handle(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        text = raw.decode("utf-8", errors="replace")
        parsed = None
        if "json" in (self.headers.get("Content-Type") or ""):
            try:
                parsed = json.loads(text)
            except ValueError:
                parsed = None
        entry = {
            "method": self.command,
            "path": self.path,
            "content_type": self.headers.get("Content-Type"),
            "user_agent": self.headers.get("User-Agent"),
            "body": text,
            "json": parsed,
        }
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(json.dumps(entry, ensure_ascii=False) + "\n")

        path = self.path.split("?", 1)[0]
        if "/hb/" in path:
            self._send(200, "ok", "text/plain")
            return
        if isinstance(parsed, dict) and parsed.get("device_key") == "BADKEY0000000000000000":
            self._send(
                400,
                json.dumps({"code": 400, "message": "failed to get device token: device key not found", "timestamp": 1}),
                "application/json",
            )
            return
        if "/c/" in path:
            data = {"channel": "Ops", "devices": 2, "sent": 2, "failed": 0}
            self._send(200, json.dumps({"code": 200, "message": "success", "timestamp": 1, "data": data}), "application/json")
            return
        self._send(200, json.dumps({"code": 200, "message": "success", "timestamp": 1}), "application/json")

    def _send(self, status, body, content_type):
        data = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = do_HEAD = _handle

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
